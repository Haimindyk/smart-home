import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { as, db, memberA, memberB, setupHousehold, stranger, userA, userB } from "./schema";

const tokenA = "a".repeat(64);
const endpoint = "https://push.example/endpoint-1";

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql"]);
  // Stand-ins for the production tables and helpers this migration tightens, with their previous open policies.
  await db.exec(`
    create function private.app_admin_ids() returns uuid[] language sql stable security definer set search_path = '' as $$
      select array['${memberA}'::uuid]; $$;
    create table public.apns_devices(id uuid primary key default gen_random_uuid(), member_id uuid references public.members(id),
      token text unique, environment text default 'production', updated_at timestamptz);
    create table public.push_subscriptions(id uuid primary key default gen_random_uuid(), member_id uuid references public.members(id),
      endpoint text unique, p256dh text, auth text);
    create table public.notification_prefs(member_id uuid primary key references public.members(id), muted boolean default false);
    create table public.activity_log(id uuid primary key default gen_random_uuid(), entity_type text, entity_id uuid, action text,
      actor_id uuid, summary text, created_at timestamptz default now(), seq bigserial);
    create function public.log_activity() returns trigger language plpgsql as $$ begin return null; end; $$;
    create function public.log_chore_completion() returns trigger language plpgsql as $$ begin return null; end; $$;
    create function public.trim_activity_log() returns trigger language plpgsql as $$ begin return null; end; $$;
    alter table public.apns_devices enable row level security;
    alter table public.push_subscriptions enable row level security;
    alter table public.notification_prefs enable row level security;
    alter table public.activity_log enable row level security;
    create policy "members full access to apns_devices" on public.apns_devices for all using (public.is_member()) with check (public.is_member());
    create policy "members full access to push_subscriptions" on public.push_subscriptions for all using (public.is_member()) with check (public.is_member());
    create policy "members full access to notification_prefs" on public.notification_prefs for all using (public.is_member()) with check (public.is_member());
    create policy "members full access to activity_log" on public.activity_log for all using (public.is_member()) with check (public.is_member());
    create schema storage;
    create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text);
    create function storage.foldername(name text) returns text[] language sql immutable as $$
      select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1]; $$;
    alter table storage.objects enable row level security;
    create policy "members read avatars bucket" on storage.objects for select using (bucket_id = 'avatars' and public.is_member());
    create policy "members write avatars bucket" on storage.objects for insert with check (bucket_id = 'avatars' and public.is_member());
    create policy "members update avatars bucket" on storage.objects for update using (bucket_id = 'avatars' and public.is_member());
    create policy "members delete avatars bucket" on storage.objects for delete using (bucket_id = 'avatars' and public.is_member());
    grant usage on schema storage to authenticated, service_role;
    grant all on storage.objects to authenticated, service_role;
    grant execute on function storage.foldername(text) to authenticated;
    insert into storage.objects(bucket_id, name) values ('avatars', '${memberA}/1.jpg');
    grant all on all tables in schema public to anon, authenticated, service_role;
    grant usage, select on all sequences in schema public to authenticated;
    insert into public.activity_log(entity_type, entity_id, action, actor_id, summary)
      values ('task', gen_random_uuid(), 'created', '${memberA}', 'milk');
  `);
  await db.exec(readFileSync(new URL("../../supabase/migrations/20261213130000_security_round_2.sql", import.meta.url), "utf8"));
});

afterAll(async () => {
  await db.close();
});

describe("security round 2", () => {
  it("lets a member edit only their own profile", async () => {
    await as("authenticated", userB, "update public.members set display_name = 'hijacked' where id = $1", [memberA]);
    await as("authenticated", userB, "update public.members set display_name = 'B2' where id = $1", [memberB]);
    const rows = await as<{ id: string; display_name: string }>("service_role", null, "select id, display_name from public.members order by id");
    expect(rows.find((r) => r.id === memberA)?.display_name).toBe("A");
    expect(rows.find((r) => r.id === memberB)?.display_name).toBe("B2");
  });

  it("keeps push devices to their owner and hands a device over when another member registers it", async () => {
    await as("authenticated", userA, "insert into public.apns_devices(member_id, token) values ($1, $2)", [memberA, tokenA]);
    expect(await as("authenticated", userB, "select * from public.apns_devices")).toHaveLength(0);
    await as("authenticated", userB, "delete from public.apns_devices");
    await as("authenticated", userB, "update public.apns_devices set member_id = $1", [memberB]);
    await expect(
      as("authenticated", userB, "insert into public.apns_devices(member_id, token) values ($1, $2)", [memberA, "b".repeat(64)]),
    ).rejects.toThrow(/row-level security/);
    let owners = await as<{ member_id: string }>("service_role", null, "select member_id from public.apns_devices");
    expect(owners.map((r) => r.member_id)).toEqual([memberA]);

    // The same phone, now signed in with B's code, registers its token again.
    await as("authenticated", userB, "insert into public.apns_devices(member_id, token) values ($1, $2)", [memberB, tokenA]);
    owners = await as<{ member_id: string }>("service_role", null, "select member_id from public.apns_devices");
    expect(owners.map((r) => r.member_id)).toEqual([memberB]);
  });

  it("hands a web push endpoint over through the website's upsert, and keeps re-subscribing working", async () => {
    const upsert =
      "insert into public.push_subscriptions(member_id, endpoint, p256dh, auth) values ($1, $2, 'k', $3) on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth, member_id = excluded.member_id";
    await as("authenticated", userA, upsert, [memberA, endpoint, "a1"]);
    await as("authenticated", userA, upsert, [memberA, endpoint, "a2"]);
    expect(await as("authenticated", userB, "select * from public.push_subscriptions")).toHaveLength(0);
    await as("authenticated", userB, upsert, [memberB, endpoint, "b1"]);
    const rows = await as<{ member_id: string; auth: string }>("service_role", null, "select member_id, auth from public.push_subscriptions");
    expect(rows).toEqual([{ member_id: memberB, auth: "b1" }]);
  });

  it("keeps notification preferences to their owner", async () => {
    await as("authenticated", userA, "insert into public.notification_prefs(member_id, muted) values ($1, false)", [memberA]);
    expect(await as("authenticated", userB, "select * from public.notification_prefs")).toHaveLength(0);
    await as("authenticated", userB, "update public.notification_prefs set muted = true where member_id = $1", [memberA]);
    await expect(
      as("authenticated", userB, "insert into public.notification_prefs(member_id, muted) values ($1, true) on conflict (member_id) do update set muted = true", [memberA]),
    ).rejects.toThrow(/row-level security/);
    const [a] = await as<{ muted: boolean }>("service_role", null, "select muted from public.notification_prefs where member_id = $1", [memberA]);
    expect(a.muted).toBe(false);
  });

  it("lets members read history, only the admin broadcast, and nobody forge or rewrite it", async () => {
    expect(await as("authenticated", userB, "select * from public.activity_log")).toHaveLength(1);
    expect(await as("authenticated", stranger, "select * from public.activity_log")).toHaveLength(0);
    const broadcast = "insert into public.activity_log(entity_type, entity_id, action, actor_id, summary) values ($1, gen_random_uuid(), 'message', $2, $3)";
    await as("authenticated", userA, broadcast, ["broadcast", memberA, "hello"]);
    await expect(as("authenticated", userB, broadcast, ["broadcast", memberB, "not the admin"])).rejects.toThrow(/row-level security/);
    await expect(as("authenticated", userB, broadcast, ["broadcast", memberA, "pretending"])).rejects.toThrow(/row-level security/);
    await expect(as("authenticated", userA, broadcast, ["task", memberA, "fake history"])).rejects.toThrow(/row-level security/);
    await expect(as("authenticated", userA, broadcast, ["broadcast", memberA, "x".repeat(501)])).rejects.toThrow(/row-level security/);
    await expect(as("authenticated", userB, "delete from public.activity_log")).rejects.toThrow(/permission denied/);
    await expect(as("authenticated", userB, "update public.activity_log set summary = 'x'")).rejects.toThrow(/permission denied/);
    expect(await as("service_role", null, "select * from public.activity_log")).toHaveLength(2);
  });

  it("tells the app who the admin is", async () => {
    const admin = async (user: string) => (await as<{ a: boolean }>("authenticated", user, "select public.is_app_admin() a"))[0].a;
    expect(await admin(userA)).toBe(true);
    expect(await admin(userB)).toBe(false);
    expect(await admin(stranger)).toBe(false);
    await expect(as("anon", null, "select public.is_app_admin()")).rejects.toThrow(/permission denied/);
  });

  it("lets members change only their own profile photo", async () => {
    await as("authenticated", userB, "delete from storage.objects where name = $1", [`${memberA}/1.jpg`]);
    await as("authenticated", userB, "update storage.objects set name = $2 where name = $1", [`${memberA}/1.jpg`, `${memberA}/2.jpg`]);
    await expect(
      as("authenticated", userB, "insert into storage.objects(bucket_id, name) values ('avatars', $1)", [`${memberA}/evil.jpg`]),
    ).rejects.toThrow(/row-level security/);
    await as("authenticated", userB, "insert into storage.objects(bucket_id, name) values ('avatars', $1)", [`${memberB}/1.jpg`]);
    expect(await as("authenticated", userB, "select name from storage.objects order by name")).toEqual([
      { name: `${memberA}/1.jpg` },
      { name: `${memberB}/1.jpg` },
    ]);
    await as("authenticated", userA, "delete from storage.objects where name = $1", [`${memberA}/1.jpg`]);
    expect(await as("service_role", null, "select name from storage.objects")).toEqual([{ name: `${memberB}/1.jpg` }]);
  });

  it("gives the calendar feed key to members only and lets only the admin replace it", async () => {
    await expect(as("anon", null, "select public.calendar_feed_key()")).rejects.toThrow(/permission denied/);
    const [none] = await as<{ k: string | null }>("authenticated", stranger, "select public.calendar_feed_key() k");
    expect(none.k).toBeNull();
    const [{ k: key }] = await as<{ k: string }>("authenticated", userB, "select public.calendar_feed_key() k");
    expect(key).toMatch(/^[0-9a-f]{64}$/);

    await expect(as("authenticated", userB, "select public.calendar_feed_key_valid($1)", [key])).rejects.toThrow(/permission denied/);
    const valid = async (k: string) =>
      (await as<{ v: boolean }>("service_role", null, "select public.calendar_feed_key_valid($1) v", [k]))[0].v;
    expect(await valid(key)).toBe(true);
    expect(await valid("0".repeat(64))).toBe(false);
    expect(await valid("")).toBe(false);

    await expect(as("authenticated", userB, "select public.rotate_calendar_feed_key()")).rejects.toThrow(/admin_only/);
    const [{ k: next }] = await as<{ k: string }>("authenticated", userA, "select public.rotate_calendar_feed_key() k");
    expect(next).toMatch(/^[0-9a-f]{64}$/);
    expect(next).not.toBe(key);
    expect(await valid(key)).toBe(false);
    expect(await valid(next)).toBe(true);
  });
});
