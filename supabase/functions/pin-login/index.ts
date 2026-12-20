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
/** The auth session a fresh access token belongs to (its `session_id` claim). */
function sessionId(accessToken: string): string | null {
  try {
    const part = accessToken.split(".")[1];
    const padded = part.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(part.length / 4) * 4, "=");
    const claim = JSON.parse(atob(padded)).session_id;
    return typeof claim === "string" ? claim : null;
  } catch {
    return null;
  }
}
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  try {
    const input = await body(req);
    const admin = adminClient();
    // "Sign in from the iPhone" on the watch: the iPhone app, already signed in, asks for a watch sign-in for its own
    // member and hands it to the watch over the paired link. Only the watch slot can be filled this way, and only for
    // the member the caller's token belongs to: it gives nothing the iPhone does not already have.
    if (input.handoff === true) {
      if (input.client !== "watch") return json({ error: "invalid_request" }, 400);
      const bearer = req.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? "";
      const { data: caller } = bearer ? await admin.auth.getUser(bearer) : { data: { user: null } };
      if (!caller?.user) return json({ error: "unauthorized" }, 401);
      const { data: owner } = await admin.from("members").select("id, email, user_id").eq("user_id", caller.user.id).maybeSingle();
      if (!owner) return json({ error: "unauthorized" }, 401);
      // A handful an hour is plenty for a real watch; more means something is looping or misusing the token.
      const { data: allowed, error: limitError } = await admin.rpc("watch_handoff_allowed", { p_member: owner.id });
      if (limitError) return json({ error: "not_configured" });
      if (!allowed) return json({ error: "rate_limited", retryAfter: 3600 });
      return await issue(admin, owner as Member, "watch");
    }
    if (typeof input.pin !== "string" || !/^\d{4}$/.test(input.pin))
      return json({ error: "invalid_pin" });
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
    const platform = input.client === "web" ? "web" : input.client === "watch" ? "watch" : "ios";
    return await issue(admin, member as Member, platform);
  } catch {
    return json({ error: "unexpected" });
  }
});

type Member = { id: string; email: string; user_id: string | null };

/** Signs the member in on one kind of client (claiming that client's slot) and returns the tokens. */
async function issue(admin: ReturnType<typeof adminClient>, member: Member, platform: "web" | "watch" | "ios") {
    // One sign-in per code on each kind of client (20261213120000_single_sign_in.sql, 20261214120000_watch_sign_in.sql):
    // the iPhone app, the Apple Watch app and the website. Apps that do not say which they are (earlier versions) are
    // the iPhone app.
    // Both reads at once: each is a round trip to the database, and sign-in waits for them.
    const [slot, pepperResult] = await Promise.all([
      admin.rpc("pin_login_slot_taken", { p_member: member.id, p_platform: platform }),
      admin.rpc("get_pin_login_pepper"),
    ]);
    const { data: taken, error: takenError } = slot;
    if (takenError) return json({ error: "not_configured" });
    if (taken) return json({ error: "already_signed_in" });
    const { data: pepper, error: pepperError } = pepperResult;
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
    const claimed = sessionId(session.access_token);
    const { error: claimError } = claimed
      ? await admin.rpc("pin_login_claim", { p_member: member.id, p_platform: platform, p_session: claimed })
      : { error: new Error("no_session_id") };
    if (claimError) {
      // Without the slot the rule would not hold: end this sign-in instead of handing it out.
      await admin.auth.admin.signOut(session.access_token, "local");
      return json({ error: "sign_in_failed" });
    }
    return json({
      memberId: member.id,
      access_token: session.access_token,
      refresh_token: session.refresh_token,
    });
}
