import { PGlite } from "@electric-sql/pglite";
import { readFileSync } from "node:fs";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

// Minimal stand-ins for the production household schema (the columns and
// helper functions the migration and its policies depend on), then the real
// migration on top, exercised as anon / a signed-in non-member / members.
const userA = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const userB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const stranger = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const memberA = "a0000000-0000-4000-8000-000000000001";
const memberB = "b0000000-0000-4000-8000-000000000002";
const householdSection = "50000000-0000-4000-8000-000000000001";
const boardSection = "50000000-0000-4000-8000-000000000002";
const board = "b0a40000-0000-4000-8000-000000000001";

let db: PGlite;

async function as<T = Record<string, unknown>>(role: "anon" | "authenticated" | "service_role", sub: string | null, sql: string, params: unknown[] = []) {
  await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${sub ?? ""}', false); set role ${role};`);
  try {
    return (await db.query<T>(sql, params)).rows;
  } finally {
    await db.exec("reset role;");
  }
}

beforeAll(async () => {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema auth; create schema private;
    create table auth.users(id uuid primary key);
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid$$;
    grant usage on schema auth, public to anon, authenticated, service_role;
    grant usage on schema private to service_role;
    grant execute on function auth.uid() to anon, authenticated;
    insert into auth.users values ('${userA}'), ('${userB}'), ('${stranger}');

    create table public.members(id uuid primary key, email text unique, user_id uuid unique references auth.users(id),
      display_name text not null, avatar_emoji text, color text, locale text, avatar_photo_url text, gender text,
      pin text, created_at timestamptz default now(), updated_at timestamptz default now());
    create table public.boards(id uuid primary key, name text);
    create table public.board_members(board_id uuid references public.boards(id), member_id uuid references public.members(id), primary key(board_id, member_id));
    create table public.sections(id uuid primary key, name text, board_id uuid references public.boards(id), deleted_at timestamptz);
    create table public.tasks(id uuid primary key default gen_random_uuid(), section_id uuid references public.sections(id), title text,
      emoji text, notes text, is_note boolean default false, due_at timestamptz, due_end_at timestamptz, deleted_at timestamptz, updated_at timestamptz default now());
    create table public.family_events(id uuid primary key default gen_random_uuid(), title text, emoji text, event_date date, end_date date,
      recurrence text default 'none', notes text, deleted_at timestamptz, updated_at timestamptz default now());
    create table public.ai_private_messages(id uuid primary key default gen_random_uuid(), member_id uuid references public.members(id), body text);
    create table public.ai_usage(day date primary key, calls int);

    create function public.is_member() returns boolean language sql stable as $$ select true; $$;
    create function public.current_member_id() returns uuid language sql stable security definer set search_path = public as $$
      select id from public.members where user_id = auth.uid(); $$;
    create function public.can_access_board(p_board_id uuid) returns boolean language sql stable security definer set search_path = public as $$
      select case when p_board_id is null then public.is_member()
        else exists (select 1 from public.board_members where board_id = p_board_id and member_id = public.current_member_id()) end; $$;
    create function public.can_access_section(p_section_id uuid) returns boolean language sql stable security definer set search_path = public as $$
      select public.can_access_board((select board_id from public.sections where id = p_section_id)); $$;
    create function public.increment_ai_usage() returns integer language sql security definer as $$ select 1; $$;
    create function public.get_push_config(p_secret text) returns text language sql security definer as $$ select 'x'; $$;
    create function public.notify_push() returns trigger language plpgsql security definer as $$ begin return null; end; $$;

    alter table public.members enable row level security;
    alter table public.sections enable row level security;
    alter table public.tasks enable row level security;
    alter table public.family_events enable row level security;
    alter table public.ai_private_messages enable row level security;
    alter table public.ai_usage enable row level security;
    create policy "members are readable by members" on public.members for select using (public.is_member());
    create policy "members can insert new members" on public.members for insert with check (public.is_member());
    create policy "members can update their own row" on public.members for update using (public.is_member()) with check (public.is_member());
    create policy "board-aware access to sections" on public.sections for all using (public.can_access_board(board_id)) with check (public.can_access_board(board_id));
    create policy "board-aware access to tasks" on public.tasks for all using (public.can_access_section(section_id)) with check (public.can_access_section(section_id));
    create policy "members full access to family_events" on public.family_events for all using (public.is_member()) with check (public.is_member());
    create policy "members full access to ai_private_messages" on public.ai_private_messages for all using (public.is_member()) with check (public.is_member());
    create policy "members full access to ai_usage" on public.ai_usage for all using (public.is_member()) with check (public.is_member());
    grant all on all tables in schema public to anon, authenticated, service_role;

    insert into public.members(id, email, user_id, display_name, pin) values
      ('${memberA}', 'a@kh.family', '${userA}', 'A', null), ('${memberB}', 'b@kh.family', '${userB}', 'B', null);
    insert into public.boards values ('${board}', 'private');
    insert into public.board_members values ('${board}', '${memberA}');
    insert into public.sections values ('${householdSection}', 'Home', null, null), ('${boardSection}', 'Private', '${board}', null);
    insert into public.tasks(section_id, title, due_at) values
      ('${householdSection}', 'milk', '2026-12-01T10:00:00Z'), ('${boardSection}', 'secret gift', '2026-12-02T10:00:00Z');
    insert into public.family_events(title, event_date) values ('birthday', '2026-12-24');
    insert into public.ai_private_messages(member_id, body) values ('${memberA}', 'for A'), ('${memberB}', 'for B');
  `);
  await db.exec(
    readFileSync(new URL("../../supabase/migrations/20261130090000_household_member_auth.sql", import.meta.url), "utf8"),
  );
});

afterAll(async () => {
  await db.close();
});

describe("household member authorization", () => {
  it("gives the public key no access to household tables", async () => {
    await expect(as("anon", null, "select * from public.tasks")).rejects.toThrow(/permission denied/);
    await expect(as("anon", null, "select * from public.members")).rejects.toThrow(/permission denied/);
    await expect(
      as("anon", null, "update public.members set email = 'x@evil' where id = $1", [memberA]),
    ).rejects.toThrow(/permission denied/);
  });

  it("shows nothing to a signed-in user who is not a household member", async () => {
    expect(await as("authenticated", stranger, "select * from public.tasks")).toHaveLength(0);
    expect(await as("authenticated", stranger, "select * from public.members")).toHaveLength(0);
    expect(await as("authenticated", stranger, "select * from public.family_events")).toHaveLength(0);
  });

  it("keeps household and board visibility for members", async () => {
    const forA = await as<{ title: string }>("authenticated", userA, "select title from public.tasks order by title");
    expect(forA.map((r) => r.title)).toEqual(["milk", "secret gift"]);
    const forB = await as<{ title: string }>("authenticated", userB, "select title from public.tasks");
    expect(forB.map((r) => r.title)).toEqual(["milk"]);
  });

  it("lets members edit profiles but not sign-in linkage, and not add members directly", async () => {
    await as("authenticated", userA, "update public.members set display_name = 'B2' where id = $1", [memberB]);
    const [b] = await as<{ display_name: string }>("service_role", null, "select display_name from public.members where id = $1", [memberB]);
    expect(b.display_name).toBe("B2");
    await expect(
      as("authenticated", userA, "update public.members set email = 'x@evil' where id = $1", [memberB]),
    ).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userA, "update public.members set user_id = $2 where id = $1", [memberB, userA]),
    ).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userA, "insert into public.members(id, display_name) values (gen_random_uuid(), 'new')"),
    ).rejects.toThrow(/permission denied/);
  });

  it("drops the plaintext PIN column", async () => {
    const cols = await as<{ column_name: string }>(
      "service_role",
      null,
      "select column_name from information_schema.columns where table_name = 'members' and column_name = 'pin'",
    );
    expect(cols).toHaveLength(0);
  });

  it("shows each member only their own private messages", async () => {
    const rows = await as<{ body: string }>("authenticated", userB, "select body from public.ai_private_messages");
    expect(rows.map((r) => r.body)).toEqual(["for B"]);
  });

  it("keeps AI counters and push secrets server-only", async () => {
    await expect(as("authenticated", userA, "select public.increment_ai_usage()")).rejects.toThrow(/permission denied/);
    await expect(as("anon", null, "select public.get_push_config('x')")).rejects.toThrow(/permission denied/);
    await expect(as("authenticated", userA, "select * from public.ai_usage")).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userA, "select public.increment_ai_member_usage($1)", [memberA]),
    ).rejects.toThrow(/permission denied/);
    const first = await as<{ n: number }>("service_role", null, "select public.increment_ai_member_usage($1) n", [memberA]);
    const second = await as<{ n: number }>("service_role", null, "select public.increment_ai_member_usage($1) n", [memberA]);
    const other = await as<{ n: number }>("service_role", null, "select public.increment_ai_member_usage($1) n", [memberB]);
    expect([first[0].n, second[0].n, other[0].n]).toEqual([1, 2, 1]);
  });

  it("issues private, rotatable calendar links scoped to what the member can see", async () => {
    await expect(as("anon", null, "select public.my_calendar_feed_token()")).rejects.toThrow(/permission denied/);
    await expect(as("authenticated", stranger, "select public.my_calendar_feed_token()")).rejects.toThrow(/unauthorized/);

    const [{ t: tokenB }] = await as<{ t: string }>("authenticated", userB, "select public.my_calendar_feed_token() t");
    const [{ t: again }] = await as<{ t: string }>("authenticated", userB, "select public.my_calendar_feed_token() t");
    expect(tokenB).toMatch(/^[0-9a-f]{64}$/);
    expect(again).toBe(tokenB);

    await expect(
      as("authenticated", userB, "select public.calendar_feed_items($1)", [tokenB]),
    ).rejects.toThrow(/permission denied/);

    type Feed = { f: { events: { title: string }[]; tasks: { title: string }[] } | null };
    const [{ f: feedB }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", [tokenB]);
    expect(feedB?.events.map((e) => e.title)).toEqual(["birthday"]);
    expect(feedB?.tasks.map((t) => t.title)).toEqual(["milk"]);

    const [{ t: tokenA }] = await as<{ t: string }>("authenticated", userA, "select public.my_calendar_feed_token() t");
    const [{ f: feedA }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", [tokenA]);
    expect(feedA?.tasks.map((t) => t.title).sort()).toEqual(["milk", "secret gift"]);

    const [{ t: rotated }] = await as<{ t: string }>("authenticated", userB, "select public.my_calendar_feed_token(true) t");
    expect(rotated).not.toBe(tokenB);
    const [{ f: stale }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", [tokenB]);
    expect(stale).toBeNull();
    const [{ f: unknown }] = await as<Feed>("service_role", null, "select public.calendar_feed_items($1) f", ["0".repeat(64)]);
    expect(unknown).toBeNull();
  });
});
