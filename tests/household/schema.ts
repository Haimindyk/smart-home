import { PGlite } from "@electric-sql/pglite";
import { readFileSync } from "node:fs";

// Minimal stand-ins for the production household schema (the columns and
// helper functions the migrations and their policies depend on). Tests apply
// the real migrations on top and exercise them as anon / a signed-in
// non-member / members.
export let db: PGlite;
export const userA = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
export const userB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
export const stranger = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
export const memberA = "a0000000-0000-4000-8000-000000000001";
export const memberB = "b0000000-0000-4000-8000-000000000002";
export const householdSection = "50000000-0000-4000-8000-000000000001";
export const boardSection = "50000000-0000-4000-8000-000000000002";
export const board = "b0a40000-0000-4000-8000-000000000001";


export async function as<T = Record<string, unknown>>(role: "anon" | "authenticated" | "service_role", sub: string | null, sql: string, params: unknown[] = []) {
  await db.exec(`reset role; select set_config('request.jwt.claim.sub', '${sub ?? ""}', false); set role ${role};`);
  try {
    return (await db.query<T>(sql, params)).rows;
  } finally {
    await db.exec("reset role;");
  }
}

export async function setupHousehold(migrations: string[]) {
  db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema auth; create schema private; create schema vault; create schema net;
    create table vault.decrypted_secrets(name text primary key, decrypted_secret text);
    insert into vault.decrypted_secrets values ('push_trigger_secret', 'test-secret');
    create table net.requests(id serial primary key, url text, headers jsonb, body jsonb);
    create function net.http_post(url text, headers jsonb, body jsonb) returns bigint language sql as $$
      insert into net.requests(url, headers, body) values (url, headers, body) returning id; $$;
    create table auth.users(id uuid primary key);
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid$$;
    grant usage on schema auth, public to anon, authenticated, service_role;
    grant usage on schema private to service_role;
    grant execute on function auth.uid() to anon, authenticated;
    insert into auth.users values ('${userA}'), ('${userB}'), ('${stranger}');

    create table public.members(id uuid primary key, email text unique, user_id uuid unique references auth.users(id),
      display_name text not null, avatar_emoji text, color text, locale text, avatar_photo_url text, gender text,
      pin text, created_at timestamptz default now(), updated_at timestamptz default now());
    create table public.boards(id uuid primary key default gen_random_uuid(), name text, emoji text, created_by uuid);
    create table public.board_members(board_id uuid references public.boards(id), member_id uuid references public.members(id), primary key(board_id, member_id));
    create table public.sections(id uuid primary key, name text, board_id uuid references public.boards(id), deleted_at timestamptz);
    create table public.tasks(id uuid primary key default gen_random_uuid(), section_id uuid references public.sections(id), title text,
      emoji text, notes text, is_note boolean default false, is_completed boolean default false, created_by uuid, assignee_member_ids uuid[] default '{}', due_at timestamptz, due_end_at timestamptz, deleted_at timestamptz, updated_at timestamptz default now());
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
  for (const name of migrations) {
    await db.exec(readFileSync(new URL(`../../supabase/migrations/${name}`, import.meta.url), "utf8"));
  }
  return db;
}

