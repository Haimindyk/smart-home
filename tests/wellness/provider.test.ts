import { describe, it, expect, vi } from "vitest";
import {
  createProvider,
  MODELS,
} from "../../supabase/functions/_shared/wellness-provider";
const settings: Record<string, string> = {
  WELLNESS_AI_ENABLED: "true",
  CLOUDFLARE_FREE_ONLY: "true",
  CLOUDFLARE_ACCOUNT_ID: "a".repeat(32),
  CLOUDFLARE_AI_TOKEN: "test-only",
};
const env = (key: string) => settings[key];
describe("free-only provider adapter", () => {
  it("never contacts a provider unless explicitly enabled with the free-only guard", async () => {
    const request = vi.fn();
    await expect(
      createProvider(
        (k) => (k === "CLOUDFLARE_FREE_ONLY" ? "false" : env(k)),
        request,
      ).structured("test", {}),
    ).rejects.toThrow("not_configured");
    expect(request).not.toHaveBeenCalled();
  });
  it("uses the allowlisted model, bounded structured output, and no retry", async () => {
    const request = vi.fn<typeof fetch>(
      async () =>
        new Response(
          JSON.stringify({
            success: true,
            result: { response: '{"ok":true}' },
          }),
        ),
    );
    expect(
      await createProvider(env, request).structured("Return JSON", {
        description: "אכלתי ביצה",
      }),
    ).toEqual({ ok: true });
    expect(request).toHaveBeenCalledTimes(1);
    expect(request.mock.calls[0][0]).toContain(MODELS.text);
    const options = request.mock.calls[0][1] as RequestInit;
    const payload = JSON.parse(String(options.body));
    expect(payload.max_tokens).toBe(2500);
    expect(payload.response_format.type).toBe("json_object");
  });
  it("passes the real JSON schema and accepts the provider's object response", async () => {
    const request = vi.fn<typeof fetch>(
      async () =>
        new Response(
          JSON.stringify({
            result: { response: { items: [] } },
            success: true,
          }),
        ),
    );
    const schema = { type: "object", properties: { items: { type: "array" } } };
    expect(
      await createProvider(env, request).structured(
        "Extract",
        {},
        100,
        "nutrition_text",
        schema,
      ),
    ).toEqual({ items: [] });
    const payload = JSON.parse(String(request.mock.calls[0][1]!.body));
    expect(payload.response_format).toEqual({
      type: "json_schema",
      json_schema: schema,
    });
  });
  it("uses the explicitly selected photo normalizer only for photo requests", async () => {
    const request = vi.fn<typeof fetch>(
      async () =>
        new Response(
          JSON.stringify({
            result: { response: { foods: [] } },
            success: true,
          }),
        ),
    );
    await createProvider(env, request).structured(
      "Photo",
      {},
      1800,
      "nutrition_text",
      { type: "object" },
      true,
    );
    expect(request.mock.calls[0][0]).toContain(MODELS.mealText);
    expect(request).toHaveBeenCalledTimes(1);
  });
  it("stops on quota exhaustion with no paid fallback", async () => {
    const request = vi.fn<typeof fetch>(
      async () => new Response("", { status: 429 }),
    );
    await expect(
      createProvider(env, request).structured("test", {}),
    ).rejects.toThrow("rate_limited");
    expect(request).toHaveBeenCalledTimes(1);
  });
  it("rejects malformed model JSON and non-image illustration data", async () => {
    await expect(
      createProvider(
        env,
        async () =>
          new Response(JSON.stringify({ result: { response: "oops" } })),
      ).structured("test", {}),
    ).rejects.toThrow("invalid_output");
    await expect(
      createProvider(
        env,
        async () =>
          new Response(
            JSON.stringify({ result: { image: btoa("not a JPEG") } }),
          ),
      ).illustration("test"),
    ).rejects.toThrow("invalid_output");
  });
});

describe("vision fallback", () => {
  it("tries the other hosted vision model once when the first one fails, with the image as a chat message", async () => {
    const errors = vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi.fn<typeof fetch>(async (url) =>
      String(url).includes(MODELS.vision)
        ? new Response(JSON.stringify({ success: false, errors: [{ code: 5007, message: "No such model" }] }), { status: 400 })
        : new Response(JSON.stringify({ success: true, result: { response: "a plate of rice" } })),
    );
    const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
    expect(await createProvider(env, request).vision(jpeg, "Describe the food")).toBe("a plate of rice");
    expect(request).toHaveBeenCalledTimes(2);
    expect(String(request.mock.calls[1][0])).toContain(MODELS.visionFallback);
    const payload = JSON.parse(String(request.mock.calls[1][1]!.body));
    expect(payload.messages[0].content[1].image_url.url.startsWith("data:image/jpeg;base64,")).toBe(true);
    // The failure is logged with Cloudflare's code and message, never the request or the token.
    const logged = errors.mock.calls.map((c) => String(c[0])).join("\n");
    expect(logged).toContain("5007");
    expect(logged).not.toContain("test-only");
    errors.mockRestore();
  });
  it("tries a third vision model when the second fails too", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi.fn<typeof fetch>(async (url) =>
      String(url).includes(MODELS.visionLast)
        ? new Response(JSON.stringify({ success: true, result: { response: "soup" } }))
        : new Response("{}", { status: 500 }),
    );
    expect(await createProvider(env, request).vision(new Uint8Array([0xff, 0xd8]), "x")).toBe("soup");
    expect(request).toHaveBeenCalledTimes(3);
  });
  it("uses a given model first for a later text attempt", async () => {
    const request = vi.fn<typeof fetch>(async () => new Response(JSON.stringify({ success: true, result: { response: '{"items":[]}' } })));
    await createProvider(env, request).structured("x", {}, 100, "nutrition_text", undefined, false, MODELS.mealText);
    expect(String(request.mock.calls[0][0])).toContain(MODELS.mealText);
  });
  it("does not fall back on a rate limit", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi.fn<typeof fetch>(async () => new Response("{}", { status: 429 }));
    await expect(createProvider(env, request).vision(new Uint8Array([0xff, 0xd8]), "x")).rejects.toThrow("rate_limited");
    expect(request).toHaveBeenCalledTimes(1);
  });
});
