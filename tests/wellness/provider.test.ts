import { describe, it, expect, vi } from "vitest";
import {
  configured,
  createProvider,
  GEMINI_IMAGE_MODEL,
  GEMINI_MODELS,
} from "../../supabase/functions/_shared/wellness-provider";
const settings: Record<string, string> = {
  WELLNESS_AI_ENABLED: "true",
  GEMINI_API_KEY: "g-test-key",
};
const env = (key: string) => settings[key];
const answer = (text: string) =>
  new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text }] } }] }));

describe("Gemini-only provider", () => {
  it("is configured only when AI is enabled and a Gemini key is set, and never contacts Cloudflare", async () => {
    expect(configured(env)).toBe(true);
    expect(configured((k) => (k === "GEMINI_API_KEY" ? "k" : undefined))).toBe(false);
    expect(configured((k) => (k === "WELLNESS_AI_ENABLED" ? "true" : undefined))).toBe(false);
    const request = vi.fn<typeof fetch>(async () => answer("{}"));
    await createProvider(env, request).structured("Plan", {});
    expect(String(request.mock.calls[0][0])).toMatch(/^https:\/\/generativelanguage\.googleapis\.com\//);
  });
  it("sends the key in a header, never in the URL, and the photo inline", async () => {
    const request = vi.fn<typeof fetch>(async () => answer('{"items":[]}'));
    const provider = createProvider(env, request);
    expect(await provider.gemini("Estimate", { description: "ביצה" }, { type: "object" }, new Uint8Array([0xff, 0xd8, 1]))).toEqual({ items: [] });
    const [url, init] = request.mock.calls[0];
    expect(String(url)).toContain(GEMINI_MODELS[0]);
    expect(String(url)).not.toContain("g-test-key");
    expect((init?.headers as Record<string, string>)["x-goog-api-key"]).toBe("g-test-key");
    const body = JSON.parse(String(init?.body));
    expect(body.contents[0].parts[1].inline_data.mime_type).toBe("image/jpeg");
    expect(body.systemInstruction.parts[0].text).toContain("Schema:");
    // Newer models are asked to think little, so an estimate does not run out of time.
    expect(body.generationConfig.thinkingConfig).toEqual({ thinkingLevel: "low" });
  });
  it("asks a model that refuses the thinking level once more without it, before moving on", async () => {
    const errors = vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi
      .fn<typeof fetch>()
      .mockResolvedValueOnce(new Response(JSON.stringify({ error: { status: "INVALID_ARGUMENT", message: "thinking level" } }), { status: 400 }))
      .mockResolvedValueOnce(answer('{"ok":true}'));
    expect(await createProvider(env, request).gemini("Estimate", {}, {})).toEqual({ ok: true });
    expect(String(request.mock.calls[1][0])).toContain(GEMINI_MODELS[0]);
    expect(JSON.parse(String(request.mock.calls[1][1]?.body)).generationConfig.thinkingConfig).toBeUndefined();
    errors.mockRestore();
  });
  it("turns thinking off for 2.5 Flash", async () => {
    const request = vi
      .fn<typeof fetch>()
      .mockResolvedValueOnce(new Response("{}", { status: 503 }))
      .mockResolvedValueOnce(answer('{"ok":true}'));
    const errors = vi.spyOn(console, "error").mockImplementation(() => {});
    await createProvider(env, request).gemini("Estimate", {});
    expect(String(request.mock.calls[1][0])).toContain("gemini-2.5-flash");
    expect(JSON.parse(String(request.mock.calls[1][1]?.body)).generationConfig.thinkingConfig).toEqual({ thinkingBudget: 0 });
    errors.mockRestore();
  });
  it("asks for plain JSON without a schema line for the coach and chat prompts", async () => {
    const request = vi.fn<typeof fetch>(async () => answer('{"message":"ok"}'));
    expect(await createProvider(env, request).structured("Coach", { q: 1 }, 1600)).toEqual({ message: "ok" });
    const body = JSON.parse(String(request.mock.calls[0][1]?.body));
    expect(body.systemInstruction.parts[0].text).not.toContain("Schema:");
    expect(body.generationConfig.responseMimeType).toBe("application/json");
    expect(body.generationConfig.maxOutputTokens).toBeGreaterThanOrEqual(1600);
  });
  it("tries the next Gemini model when the first is out of quota, and logs without the key", async () => {
    const errors = vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi
      .fn<typeof fetch>()
      .mockResolvedValueOnce(new Response(JSON.stringify({ error: { status: "RESOURCE_EXHAUSTED", message: "quota" } }), { status: 429 }))
      .mockResolvedValueOnce(answer('{"ok":true}'));
    expect(await createProvider(env, request).gemini("Estimate", {}, {})).toEqual({ ok: true });
    expect(String(request.mock.calls[1][0])).toContain(GEMINI_MODELS[1]);
    expect(JSON.stringify(errors.mock.calls)).toContain("RESOURCE_EXHAUSTED");
    expect(JSON.stringify(errors.mock.calls)).not.toContain("g-test-key");
    errors.mockRestore();
  });
  it("tries the next model on unparseable JSON", async () => {
    const errors = vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi.fn<typeof fetch>().mockResolvedValueOnce(answer("not json")).mockResolvedValueOnce(answer('{"ok":1}'));
    expect(await createProvider(env, request).gemini("E", {})).toEqual({ ok: 1 });
    errors.mockRestore();
  });
  it("is not configured without a key, and makes no request", async () => {
    const request = vi.fn<typeof fetch>();
    await expect(createProvider((k) => (k === "GEMINI_API_KEY" ? undefined : env(k)), request).gemini("Estimate", {}, {})).rejects.toThrow("not_configured");
    expect(request).not.toHaveBeenCalled();
  });
  it("fails as a provider failure when every Gemini model failed", async () => {
    const errors = vi.spyOn(console, "error").mockImplementation(() => {});
    const request = vi.fn<typeof fetch>(async () => new Response("{}", { status: 503 }));
    await expect(createProvider(env, request).gemini("E", {}, {})).rejects.toThrow("provider_failed");
    expect(request).toHaveBeenCalledTimes(GEMINI_MODELS.length);
    errors.mockRestore();
  });
  it("draws illustrations with Gemini's image model and rejects data that is not an image", async () => {
    const png = btoa(String.fromCharCode(0x89, 0x50, 0x4e, 0x47, 1, 2));
    const image = (data: string) => new Response(JSON.stringify({ candidates: [{ content: { parts: [{ inlineData: { mimeType: "image/png", data } }] } }] }));
    const request = vi.fn<typeof fetch>(async () => image(png));
    const bytes = await createProvider(env, request).illustration("squat");
    expect(bytes[0]).toBe(0x89);
    expect(String(request.mock.calls[0][0])).toContain(GEMINI_IMAGE_MODEL);
    await expect(createProvider(env, async () => image(btoa("hello"))).illustration("squat")).rejects.toThrow("invalid_output");
  });
  it("reports hosted Google provenance", () => {
    expect(createProvider(env).provenance("coach_program")).toEqual({ source: "hosted", provider: "google", base: GEMINI_MODELS[0] });
  });
});
