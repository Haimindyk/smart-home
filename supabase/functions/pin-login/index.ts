import { createClient } from "npm:@supabase/supabase-js@2.110.1";
import { adminClient, json, cors, body } from "../_shared/health-http.ts";
async function derivePassword(pepper: string, memberId: string) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(pepper),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return Array.from(
    new Uint8Array(
      await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(memberId)),
    ),
  )
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}
/** A one-way hash of the caller's IP address: enough to slow down one client, without storing the address. */
async function clientHash(req: Request) {
  const ip =
    req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    req.headers.get("x-real-ip") ||
    "unknown";
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(`pin-login:${ip}`),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const input = await body(req);
    if (typeof input.pin !== "string" || !/^\d{4}$/.test(input.pin))
      return json({ error: "invalid_pin" });
    const admin = adminClient();
    // Online guessing guard (see migration 20261209120000_pin_login_lockout.sql). Fails closed.
    const client = await clientHash(req);
    const { data: wait, error: waitError } = await admin.rpc("pin_login_wait", {
      p_client: client,
    });
    if (waitError) return json({ error: "not_configured" });
    if ((wait as number) > 0)
      return json({ error: "rate_limited", retryAfter: wait });
    const { data: rows, error } = await admin.rpc("verify_health_pin", {
      p_pin: input.pin,
    });
    const member = rows?.[0];
    if (!error) {
      const { data: imposed } = await admin.rpc("pin_login_record", {
        p_client: client,
        p_success: !!member,
      });
      if (!member && (imposed as number) > 0)
        return json({ error: "rate_limited", retryAfter: imposed });
    }
    if (error) {
      if (error.message.includes("rate_limited"))
        return json({ error: "rate_limited" });
      // PINs are only ever checked against the hashed credentials. The old
      // plaintext members.pin column is gone; never reintroduce a plaintext or
      // browser-side PIN match.
      return json({ error: "not_configured" });
    }
    if (!member) return json({ error: "invalid_pin" });
    const { data: pepper, error: pepperError } = await admin.rpc(
      "get_pin_login_pepper",
    );
    if (pepperError || !pepper) return json({ error: "not_configured" });
    const password = await derivePassword(pepper, member.id);
    let userId = member.user_id;
    const anon = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      { auth: { persistSession: false } },
    );
    const signIn = () =>
      anon.auth.signInWithPassword({ email: member.email, password });
    let session: { access_token: string; refresh_token: string } | null = null;
    if (userId) {
      // The password is derived, not chosen. Resetting it on every login signs the member out everywhere else (the
      // phone app and the web app kept logging each other out), so only reset it when signing in fails.
      session = (await signIn()).data.session;
      if (!session) {
        const { error } = await admin.auth.admin.updateUserById(userId, {
          password,
        });
        if (error) return json({ error: "sign_in_failed" });
        session = (await signIn()).data.session;
      }
    } else {
      const { data, error } = await admin.auth.admin.createUser({
        email: member.email,
        password,
        email_confirm: true,
        app_metadata: { health_pin_account: true },
      });
      if (error || !data.user) return json({ error: "provisioning_failed" });
      userId = data.user.id;
      const { error: linkError } = await admin
        .from("members")
        .update({ user_id: userId })
        .eq("id", member.id)
        .is("user_id", null);
      if (linkError) return json({ error: "provisioning_failed" });
      session = (await signIn()).data.session;
    }
    if (!session) return json({ error: "sign_in_failed" });
    return json({
      memberId: member.id,
      access_token: session.access_token,
      refresh_token: session.refresh_token,
    });
  } catch {
    return json({ error: "unexpected" });
  }
});
