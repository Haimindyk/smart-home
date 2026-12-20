-- 1. Supermarket mode learns for the whole household --------------------------------------------------------------
-- What supermarket mode learned for a shopping list (the department chosen for an item, and the order the household
-- walks the store) used to stay on one phone. One row per list, shared by everyone who can see the list.
-- `data` is {"overrides": {"<folded item name>": "<aisle id>"}, "ranks": {"<aisle id>": 0..1}, "trips": {"<aisle id>": n}}.
create table if not exists public.shopping_aisles (
  section_id uuid primary key references public.sections(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_by uuid references public.members(id) on delete set null,
  updated_at timestamptz not null default now(),
  constraint shopping_aisles_data_object check (jsonb_typeof(data) = 'object'),
  constraint shopping_aisles_data_size check (pg_column_size(data) < 65536)
);
create index if not exists shopping_aisles_updated_by_idx on public.shopping_aisles(updated_by);
alter table public.shopping_aisles enable row level security;
drop policy if exists "shopping aisles follow their list" on public.shopping_aisles;
create policy "shopping aisles follow their list" on public.shopping_aisles for all to authenticated
  using (public.can_access_section(section_id)) with check (public.can_access_section(section_id));
grant select, insert, update, delete on public.shopping_aisles to authenticated;

-- 2. Gift ideas, hidden from the person they are for ------------------------------------------------------------------
-- Ideas for a birthday (or any occasion): for a household member and/or a calendar event. The member a gift is for
-- never sees it, and nobody can add one as if it were for themselves. `taken_by` marks "I'm buying this one".
create table if not exists public.gift_ideas (
  id uuid primary key default gen_random_uuid(),
  for_member_id uuid references public.members(id) on delete cascade,
  event_id uuid references public.family_events(id) on delete set null,
  for_name text,
  title text not null,
  url text,
  price numeric(10, 2),
  notes text,
  taken_by uuid references public.members(id) on delete set null,
  created_by uuid references public.members(id) on delete set null default public.current_member_id(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint gift_ideas_title_length check (char_length(title) between 1 and 200),
  constraint gift_ideas_for_name_length check (for_name is null or char_length(for_name) <= 80),
  constraint gift_ideas_url check (url is null or (char_length(url) <= 1000 and url ~* '^https?://')),
  constraint gift_ideas_notes_length check (notes is null or char_length(notes) <= 2000),
  constraint gift_ideas_price check (price is null or price >= 0),
  constraint gift_ideas_for_someone check (for_member_id is not null or event_id is not null or for_name is not null)
);
create index if not exists gift_ideas_for_member_idx on public.gift_ideas(for_member_id);
create index if not exists gift_ideas_event_idx on public.gift_ideas(event_id);
create index if not exists gift_ideas_taken_by_idx on public.gift_ideas(taken_by);
create index if not exists gift_ideas_created_by_idx on public.gift_ideas(created_by);
alter table public.gift_ideas enable row level security;
drop policy if exists "gift ideas are hidden from who they are for" on public.gift_ideas;
create policy "gift ideas are hidden from who they are for" on public.gift_ideas for all to authenticated
  using (public.current_member_id() is not null and for_member_id is distinct from public.current_member_id())
  with check (public.current_member_id() is not null and for_member_id is distinct from public.current_member_id());
grant select, insert, update, delete on public.gift_ideas to authenticated;

create or replace function public.gift_ideas_touch() returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end; $$;
drop trigger if exists gift_ideas_touch on public.gift_ideas;
create trigger gift_ideas_touch before update on public.gift_ideas for each row execute function public.gift_ideas_touch();

-- 3. View-only guest links -----------------------------------------------------------------------------------------
-- A link to one list for someone without an account (a babysitter, a relative doing the shopping). The link only
-- shows the list's name and items through guest_list(); it cannot change anything and stops working when revoked
-- or expired. Only a member who can see the list can make a link to it.
create table if not exists public.guest_links (
  id uuid primary key default gen_random_uuid(),
  token text not null unique,
  section_id uuid not null references public.sections(id) on delete cascade,
  created_by uuid references public.members(id) on delete set null,
  expires_at timestamptz not null,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  constraint guest_links_token check (token ~ '^[0-9a-f]{64}$')
);
create index if not exists guest_links_section_idx on public.guest_links(section_id);
create index if not exists guest_links_created_by_idx on public.guest_links(created_by);
alter table public.guest_links enable row level security;
drop policy if exists "guest links follow their list" on public.guest_links;
create policy "guest links follow their list" on public.guest_links for select to authenticated
  using (public.can_access_section(section_id));
drop policy if exists "members revoke guest links to their lists" on public.guest_links;
create policy "members revoke guest links to their lists" on public.guest_links for update to authenticated
  using (public.can_access_section(section_id)) with check (public.can_access_section(section_id));
grant select, update (revoked_at) on public.guest_links to authenticated;

create or replace function public.create_guest_link(p_section uuid, p_days integer default 7)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_token text := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
begin
  if public.current_member_id() is null or not public.can_access_section(p_section) then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  if p_days is null or p_days < 1 or p_days > 90 then raise exception 'invalid_days'; end if;
  insert into public.guest_links(token, section_id, created_by, expires_at)
    values (v_token, p_section, public.current_member_id(), now() + make_interval(days => p_days));
  return v_token;
end;
$$;
revoke all on function public.create_guest_link(uuid, integer) from public, anon;
grant execute on function public.create_guest_link(uuid, integer) to authenticated;

-- The list behind a guest link: its name and items, nothing else (no members, no notes of other lists).
create or replace function public.guest_list(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'name', s.name,
    'emoji', s.emoji,
    'kind', s.kind,
    'expiresAt', l.expires_at,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object('title', t.title, 'emoji', t.emoji, 'quantity', t.quantity, 'unit', t.unit,
        'done', t.is_completed, 'note', t.is_note, 'dueAt', t.due_at) order by t.is_completed, t.position)
      from public.tasks t
      where t.section_id = s.id and t.deleted_at is null and t.parent_task_id is null
        and (not t.is_completed or t.completed_at > now() - interval '1 day')
    ), '[]'::jsonb))
  from public.guest_links l join public.sections s on s.id = l.section_id
  where p_token ~ '^[0-9a-f]{64}$' and l.token = p_token and l.revoked_at is null and l.expires_at > now()
    and s.deleted_at is null;
$$;
revoke all on function public.guest_list(text) from public;
grant execute on function public.guest_list(text) to anon, authenticated;

-- 4. Watch sign-in from the iPhone: at most a few per hour per member ---------------------------------------------
create table if not exists private.watch_handoffs (
  member_id uuid not null,
  at timestamptz not null default now()
);
create index if not exists watch_handoffs_member_at_idx on private.watch_handoffs(member_id, at);
create or replace function public.watch_handoff_allowed(p_member uuid)
returns boolean language plpgsql security invoker set search_path = '' as $$
begin
  delete from private.watch_handoffs where at < now() - interval '1 day';
  if (select count(*) from private.watch_handoffs where member_id = p_member and at > now() - interval '1 hour') >= 5 then
    return false;
  end if;
  insert into private.watch_handoffs(member_id) values (p_member);
  return true;
end;
$$;
revoke all on function public.watch_handoff_allowed(uuid) from public, anon, authenticated;
grant execute on function public.watch_handoff_allowed(uuid) to service_role;
grant select, insert, delete on private.watch_handoffs to service_role;

-- 5. Live updates ---------------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'shopping_aisles') then
      alter publication supabase_realtime add table public.shopping_aisles;
    end if;
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'gift_ideas') then
      alter publication supabase_realtime add table public.gift_ideas;
    end if;
  end if;
end;
$$;
