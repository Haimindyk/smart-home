-- Household data belongs to signed-in household members only.
--
-- Since 0002_open_access.sql, is_member() returned true for everyone, so the
-- public (anon) key that every browser downloads could read, change and add
-- household rows, including members' emails and sign-in linkage. Every client
-- (web PIN gate, iPhone app) now signs in through pin-login before it touches
-- household data, and the Edge Functions that read household data
-- (assistant, calendar-feed, send-push) use the service role, so the gate can
-- finally mean what it says.

-- 1. A member is a signed-in user linked to a members row. Security definer so
--    the lookup itself is not subject to the members policy that calls it.
create or replace function public.is_member()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.members where user_id = auth.uid());
$$;

-- 2. Members: no direct inserts from clients (health-account registers new
--    members with the service role), no deletes, and only profile columns are
--    editable. email/user_id are sign-in linkage and stay server-managed.
drop policy if exists "members can insert new members" on public.members;
revoke insert, delete, update, truncate, references, trigger on public.members from anon, authenticated;
grant update (display_name, avatar_emoji, color, locale, avatar_photo_url, gender, updated_at)
  on public.members to authenticated;

-- The pre-hash PIN column: every member signs in through
-- private.member_credentials and the release gate is open, so the server-only
-- compatibility lookup in pin-login is removed together with this column.
alter table public.members drop column if exists pin;

-- 3. The anon role has no business with household tables at all.
do $$
declare
  t text;
begin
  foreach t in array array[
    'sections','tasks','chores','chore_completions','family_events','members',
    'activity_log','activity_log_reactions','ai_private_messages','ai_suggestions',
    'ai_usage','apns_devices','attachments','barcode_products','board_members',
    'boards','family_facts','notification_prefs','push_subscriptions'
  ] loop
    if to_regclass('public.' || t) is not null then
      execute format('revoke all on public.%I from anon', t);
    end if;
  end loop;
end;
$$;

-- The global AI counter is only ever touched by the assistant function.
revoke all on public.ai_usage from authenticated;

-- 4. A member's private messages are theirs alone (previously only the UI hid
--    other members' rows).
drop policy if exists "members full access to ai_private_messages" on public.ai_private_messages;
create policy "members read and dismiss their own private messages" on public.ai_private_messages
  for all using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id());

-- 5. Function privileges. Functions are executable by PUBLIC by default, so
--    revoke from PUBLIC as well as anon.
revoke execute on function public.increment_ai_usage() from public, anon, authenticated;
grant execute on function public.increment_ai_usage() to service_role;
revoke execute on function public.get_push_config(text) from public, anon, authenticated;
grant execute on function public.get_push_config(text) to service_role;
revoke execute on function public.notify_push() from public, anon, authenticated;
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.can_access_board(uuid)', 'public.can_access_section(uuid)',
    'public.can_access_chore(uuid)', 'public.current_member_id()',
    'public.create_board(text, text, uuid[])'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('revoke execute on function %s from public, anon', f);
      execute format('grant execute on function %s to authenticated, service_role', f);
    end if;
  end loop;
end;
$$;

-- 6. Per-member assistant budget, so one member (or a runaway loop) cannot
--    use up the whole household's day. Only the assistant function calls it.
create table if not exists public.ai_member_usage (
  day date not null,
  member_id uuid not null references public.members(id) on delete cascade,
  calls integer not null default 0,
  primary key (day, member_id)
);
alter table public.ai_member_usage enable row level security;
revoke all on public.ai_member_usage from anon, authenticated;
create index if not exists ai_member_usage_member_idx on public.ai_member_usage(member_id);

create or replace function public.increment_ai_member_usage(p_member_id uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_calls integer;
begin
  insert into public.ai_member_usage (day, member_id, calls)
  values (current_date, p_member_id, 1)
  on conflict (day, member_id) do update set calls = public.ai_member_usage.calls + 1
  returning calls into v_calls;
  return v_calls;
end;
$$;
revoke execute on function public.increment_ai_member_usage(uuid) from public, anon, authenticated;
grant execute on function public.increment_ai_member_usage(uuid) to service_role;

-- 7. Private calendar feed links. The ICS feed used to be readable by anyone
--    who knew the project URL; now each member has their own secret link,
--    which they can replace (invalidating the old one) at any time.
create table if not exists private.calendar_feed_tokens (
  member_id uuid primary key references public.members(id) on delete cascade,
  token text not null unique,
  created_at timestamptz not null default now()
);
revoke all on private.calendar_feed_tokens from public, anon, authenticated;

create or replace function public.my_calendar_feed_token(p_rotate boolean default false)
returns text
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_member uuid := public.current_member_id();
  v_token text;
begin
  if v_member is null then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  if not p_rotate then
    select token into v_token from private.calendar_feed_tokens where member_id = v_member;
    if v_token is not null then
      return v_token;
    end if;
  end if;
  -- Two random UUIDs without dashes: 64 hex characters, 244 random bits.
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into private.calendar_feed_tokens (member_id, token) values (v_member, v_token)
  on conflict (member_id) do update set token = excluded.token, created_at = now();
  return v_token;
end;
$$;
revoke execute on function public.my_calendar_feed_token(boolean) from public, anon;
grant execute on function public.my_calendar_feed_token(boolean) to authenticated;

-- Everything the feed shows for one member: household events plus dated
-- tasks in sections that member can see (household sections and boards they
-- belong to). Null when the token is unknown.
create or replace function public.calendar_feed_items(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private
as $$
declare
  v_member uuid;
begin
  if p_token is null or length(p_token) < 32 then
    return null;
  end if;
  select member_id into v_member from private.calendar_feed_tokens where token = p_token;
  if v_member is null then
    return null;
  end if;
  return jsonb_build_object(
    'events', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id, 'title', e.title, 'emoji', e.emoji, 'event_date', e.event_date,
        'end_date', e.end_date, 'recurrence', e.recurrence, 'notes', e.notes,
        'updated_at', e.updated_at))
      from public.family_events e
      where e.deleted_at is null
    ), '[]'::jsonb),
    'tasks', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id, 'title', t.title, 'emoji', t.emoji, 'due_at', t.due_at,
        'due_end_at', t.due_end_at, 'notes', t.notes, 'updated_at', t.updated_at))
      from public.tasks t
      join public.sections s on s.id = t.section_id
      where t.deleted_at is null and t.is_note = false and t.due_at is not null
        and s.deleted_at is null
        and (s.board_id is null or exists (
          select 1 from public.board_members bm where bm.board_id = s.board_id and bm.member_id = v_member))
    ), '[]'::jsonb)
  );
end;
$$;
revoke execute on function public.calendar_feed_items(text) from public, anon, authenticated;
grant execute on function public.calendar_feed_items(text) to service_role;
