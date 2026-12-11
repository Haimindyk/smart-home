// Test builds of the iPhone app, installed over the air from the site's /install page (admin only).
//   POST {action:"upload"}   GitHub Actions identity token → records the build, returns a signed upload URL.
//   POST {action:"publish"}  GitHub Actions identity token → marks the uploaded build ready, prunes old ones.
//   POST {action:"list"}     signed-in admin → newest builds, each with an itms-services install link.
//   GET  ?manifest=<token>   the install manifest iOS downloads (tokens are short-lived and signed here).
// See supabase/migrations/20261210120000_app_test_builds.sql.
import { createRemoteJWKSet, jwtVerify } from "npm:jose@5.9.6";
import { adminClient, cors, json, requireUser } from "../_shared/health-http.ts";

const BUCKET = "app-builds";
const REPOSITORY = "haimindyk/smart-home";
const WORKFLOW = `${REPOSITORY}/.github/workflows/native-ios-checks.yml@`;
const AUDIENCE = "smart-home-app-builds";
const KEEP = 8;
const LINK_SECONDS = 60 * 60;
const github = createRemoteJWKSet(new URL("https://token.actions.githubusercontent.com/.well-known/jwks"));

type Build = {
  id: string; version: string; build: string; bundle_id: string; pr: number | null; branch: string | null;
  sha: string; title: string | null; path: string; created_at: string;
};

/** Only a workflow run of this repository's iOS checks may upload (forks get no identity token). */
async function requireWorkflow(req: Request) {
  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "");
  if (!token) throw new Error("unauthorized");
  const { payload } = await jwtVerify(token, github, { issuer: "https://token.actions.githubusercontent.com", audience: AUDIENCE })
    .catch(() => { throw new Error("unauthorized"); });
  const repository = String(payload.repository ?? "").toLowerCase();
  const workflow = String(payload.job_workflow_ref ?? payload.workflow_ref ?? "").toLowerCase();
  if (repository !== REPOSITORY || !workflow.startsWith(WORKFLOW)) throw new Error("unauthorized");
}

const encoder = new TextEncoder();
async function hmacKey() {
  const secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!secret) throw new Error("not_configured");
  return crypto.subtle.importKey("raw", encoder.encode(`app-builds/v1/${secret}`), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
}
const b64url = (bytes: ArrayBuffer) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
async function sign(id: string, expires: number) {
  const signature = await crypto.subtle.sign("HMAC", await hmacKey(), encoder.encode(`${id}.${expires}`));
  return `${id}.${expires}.${b64url(signature)}`;
}
async function verify(token: string) {
  const [id, expires, signature] = token.split(".");
  if (!/^[0-9a-f-]{36}$/.test(id ?? "") || !/^\d{10}$/.test(expires ?? "") || !signature) return null;
  if (Number(expires) < Date.now() / 1000) return null;
  const expected = (await sign(id, Number(expires))).split(".")[2];
  if (expected.length !== signature.length) return null;
  let diff = 0;
  for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ signature.charCodeAt(i);
  return diff === 0 ? id : null;
}

function functionUrl() {
  return `${Deno.env.get("SUPABASE_URL")}/functions/v1/app-builds`;
}

const xml = (v: string) => v.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
function manifest(build: Build, ipaUrl: string) {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>items</key>
  <array>
    <dict>
      <key>assets</key>
      <array>
        <dict>
          <key>kind</key><string>software-package</string>
          <key>url</key><string>${xml(ipaUrl)}</string>
        </dict>
      </array>
      <key>metadata</key>
      <dict>
        <key>bundle-identifier</key><string>${xml(build.bundle_id)}</string>
        <key>bundle-version</key><string>${xml(build.version)}</string>
        <key>kind</key><string>software</string>
        <key>title</key><string>${xml(`K&H ${build.version} (${build.pr ? `PR #${build.pr}` : build.sha.slice(0, 7)})`)}</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
`;
}

async function readBody(req: Request) {
  const text = await req.text();
  if (text.length > 5000) throw new Error("body_too_large");
  let value: unknown;
  try { value = JSON.parse(text); } catch { throw new Error("invalid_input"); }
  if (!value || typeof value !== "object") throw new Error("invalid_input");
  return value as Record<string, unknown>;
}
const text = (value: unknown, max: number) => (typeof value === "string" ? value.slice(0, max) : null);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  const admin = adminClient();
  try {
    if (req.method === "GET") {
      const id = await verify(new URL(req.url).searchParams.get("manifest") ?? "");
      if (!id) return new Response("expired", { status: 410 });
      const { data: build } = await admin.from("app_test_builds").select("*").eq("id", id).eq("published", true).maybeSingle();
      if (!build) return new Response("not_found", { status: 404 });
      const { data: signed, error } = await admin.storage.from(BUCKET).createSignedUrl(build.path, LINK_SECONDS);
      if (error || !signed) throw new Error("failed");
      return new Response(manifest(build as Build, signed.signedUrl), {
        headers: { "Content-Type": "text/xml; charset=utf-8", "Cache-Control": "no-store" },
      });
    }
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
    const input = await readBody(req);

    if (input.action === "list") {
      const { member } = await requireUser(req);
      const { data: isAdmin, error } = await admin.rpc("member_is_app_admin", { p_member: member.id });
      if (error) throw new Error("failed");
      if (!isAdmin) return json({ error: "admin_only" }, 403);
      const { data: builds, error: listError } = await admin.from("app_test_builds")
        .select("id,version,build,pr,branch,sha,title,created_at").eq("published", true).order("created_at", { ascending: false }).limit(KEEP);
      if (listError) throw new Error("failed");
      const expires = Math.floor(Date.now() / 1000) + LINK_SECONDS;
      const items = await Promise.all((builds ?? []).map(async (b) => {
        const manifestUrl = `${functionUrl()}?manifest=${encodeURIComponent(await sign(b.id, expires))}`;
        return { ...b, installUrl: `itms-services://?action=download-manifest&url=${encodeURIComponent(manifestUrl)}` };
      }));
      return json({ builds: items });
    }

    if (input.action === "upload") {
      await requireWorkflow(req);
      const version = text(input.version, 20), build = text(input.build, 20), bundleId = text(input.bundleId, 200), sha = text(input.sha, 40);
      if (!version || !build || !bundleId || !sha) throw new Error("invalid_input");
      const id = crypto.randomUUID();
      const path = `${id}.ipa`;
      const { error } = await admin.from("app_test_builds").insert({
        id, version, build, bundle_id: bundleId, sha, path,
        pr: Number.isInteger(input.pr) && (input.pr as number) > 0 ? input.pr : null,
        branch: text(input.branch, 200), title: text(input.title, 300),
      });
      if (error) throw new Error("invalid_input");
      const { data: upload, error: uploadError } = await admin.storage.from(BUCKET).createSignedUploadUrl(path);
      if (uploadError || !upload) throw new Error("failed");
      return json({ id, uploadUrl: upload.signedUrl });
    }

    if (input.action === "publish") {
      await requireWorkflow(req);
      const id = text(input.id, 36);
      if (!id || !/^[0-9a-f-]{36}$/.test(id)) throw new Error("invalid_input");
      const { data: files, error: findError } = await admin.storage.from(BUCKET).list("", { search: `${id}.ipa`, limit: 1 });
      if (findError || !files?.some((f) => f.name === `${id}.ipa`)) throw new Error("not_found");
      const { error } = await admin.from("app_test_builds").update({ published: true }).eq("id", id);
      if (error) throw new Error("failed");
      // Keep the newest published builds; drop older ones and uploads that never finished.
      const { data: all } = await admin.from("app_test_builds").select("id,path,published,created_at").order("created_at", { ascending: false });
      const dayAgo = Date.now() - 86_400_000;
      const published = (all ?? []).filter((b) => b.published);
      const stale = [
        ...published.slice(KEEP),
        ...(all ?? []).filter((b) => !b.published && Date.parse(b.created_at) < dayAgo),
      ];
      if (stale.length) {
        await admin.storage.from(BUCKET).remove(stale.map((b) => b.path));
        await admin.from("app_test_builds").delete().in("id", stale.map((b) => b.id));
      }
      return json({ ok: true });
    }
    return json({ error: "invalid_input" }, 400);
  } catch (e) {
    const code = e instanceof Error ? e.message : "failed";
    const status = code === "unauthorized" ? 401 : code === "invalid_input" || code === "body_too_large" ? 400
      : code === "not_found" ? 404 : code === "release_pending" || code === "not_configured" ? 503 : 500;
    return json({ error: ["unauthorized", "invalid_input", "body_too_large", "not_found", "release_pending", "not_configured"].includes(code) ? code : "failed" }, status);
  }
});
