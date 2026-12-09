-- Categories shared with some of the household, appointment and document categories, and attachments that stay as
-- private as the item they belong to.
--
-- 1. Two new category kinds:
--    * 'medical': treatments and doctor's appointments. Each appointment is a task: due_at is when, the assignees are
--      who it is for, and the new provider / location columns say with whom and where. Reminders, the conversation
--      and the calendar work as for any task.
--    * 'documents': receipts, warranties and other important papers. Each document is a task with its files attached
--      (due_at, if set, is when it expires).
-- 2. Shared boards. A category can already be on a board (sections.board_id; can_access_board limits it to the board's
--    members), and every member has a personal board (20261202090000_personal_sections.sql). Members can now create a
--    board for some of the household and change who is on it.
-- 3. Attachments used to be readable by every member, files included, even on a personal category. A file now follows
--    its task or chore: whoever cannot see the item cannot list or download its files.

-- 1. Kinds and appointment details --------------------------------------------------------------------------------
alter table public.sections drop constraint if exists sections_kind_check;
alter table public.sections add constraint sections_kind_check
  check (kind in ('tasks', 'shopping', 'chores', 'info', 'medical', 'documents'));

alter table public.tasks add column if not exists provider text;
alter table public.tasks add column if not exists location text;
alter table public.tasks drop constraint if exists tasks_provider_length;
alter table public.tasks add constraint tasks_provider_length check (provider is null or char_length(provider) <= 120);
alter table public.tasks drop constraint if exists tasks_location_length;
alter table public.tasks add constraint tasks_location_length check (location is null or char_length(location) <= 200);

-- 2. Shared boards --------------------------------------------------------------------------------------------------
-- A new board for the caller and the given members (unknown ids are ignored). Returns the board to put a category on.
create or replace function public.create_shared_board(p_member_ids uuid[])
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_me uuid := public.current_member_id();
  v_board uuid;
begin
  if v_me is null then raise exception 'unauthorized' using errcode = '42501'; end if;
  if cardinality(coalesce(p_member_ids, '{}')) > 50 then raise exception 'invalid_members'; end if;
  insert into public.boards (name, emoji, created_by) values ('משותף', '👥', v_me) returning id into v_board;
  insert into public.board_members (board_id, member_id)
    select v_board, m.id from public.members m where m.id = any(coalesce(p_member_ids, '{}') || v_me)
    on conflict do nothing;
  return v_board;
end;
$$;
revoke all on function public.create_shared_board(uuid[]) from public, anon;
grant execute on function public.create_shared_board(uuid[]) to authenticated, service_role;

-- Who is on a shared board. Only a member of the board may change it, never a personal board, and never to remove
-- themselves (so a board cannot end up with nobody on it).
create or replace function public.set_board_members(p_board uuid, p_member_ids uuid[])
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me uuid := public.current_member_id();
  v_keep uuid[] := coalesce(p_member_ids, '{}') || v_me;
begin
  if v_me is null then raise exception 'unauthorized' using errcode = '42501'; end if;
  if cardinality(v_keep) > 51 then raise exception 'invalid_members'; end if;
  if not exists (
    select 1 from public.boards b join public.board_members bm on bm.board_id = b.id
    where b.id = p_board and b.personal_member_id is null and bm.member_id = v_me
  ) then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  delete from public.board_members where board_id = p_board and member_id <> all(v_keep);
  insert into public.board_members (board_id, member_id)
    select p_board, m.id from public.members m where m.id = any(v_keep)
    on conflict do nothing;
end;
$$;
revoke all on function public.set_board_members(uuid, uuid[]) from public, anon;
grant execute on function public.set_board_members(uuid, uuid[]) to authenticated, service_role;

-- 3. Attachments follow their item ----------------------------------------------------------------------------------
create or replace function public.can_access_attachment(p_task uuid, p_chore uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when p_task is not null then public.can_access_task(p_task)
    when p_chore is not null then coalesce((select public.can_access_section(c.section_id) from public.chores c where c.id = p_chore), false)
    else false
  end;
$$;
revoke all on function public.can_access_attachment(uuid, uuid) from public, anon;
grant execute on function public.can_access_attachment(uuid, uuid) to authenticated, service_role;

-- Files are stored as "<task or chore id>/<file>", so the folder names the item.
create or replace function public.can_access_attachment_path(p_name text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  v_folder text := split_part(p_name, '/', 1);
  v_id uuid;
begin
  if v_folder !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then return false; end if;
  v_id := v_folder::uuid;
  if exists (select 1 from public.tasks where id = v_id) then return public.can_access_task(v_id); end if;
  return coalesce((select public.can_access_section(c.section_id) from public.chores c where c.id = v_id), false);
end;
$$;
revoke all on function public.can_access_attachment_path(text) from public, anon;
grant execute on function public.can_access_attachment_path(text) to authenticated, service_role;

drop policy if exists "members full access to attachments" on public.attachments;
drop policy if exists "attachments follow their item" on public.attachments;
create policy "attachments follow their item" on public.attachments for all to authenticated
  using (public.is_member() and public.can_access_attachment(task_id, chore_id))
  with check (public.is_member() and public.can_access_attachment(task_id, chore_id));

drop policy if exists "members read attachments bucket" on storage.objects;
drop policy if exists "members write attachments bucket" on storage.objects;
drop policy if exists "members update attachments bucket" on storage.objects;
drop policy if exists "members delete attachments bucket" on storage.objects;
create policy "members read attachments bucket" on storage.objects for select
  using (bucket_id = 'attachments' and public.is_member() and public.can_access_attachment_path(name));
create policy "members write attachments bucket" on storage.objects for insert
  with check (bucket_id = 'attachments' and public.is_member() and public.can_access_attachment_path(name));
create policy "members update attachments bucket" on storage.objects for update
  using (bucket_id = 'attachments' and public.is_member() and public.can_access_attachment_path(name));
create policy "members delete attachments bucket" on storage.objects for delete
  using (bucket_id = 'attachments' and public.is_member() and public.can_access_attachment_path(name));

-- 4. The public calendar feed (calendar-feed) leaves out medical appointments and documents, even on household
--    categories: health details and document expiry dates stay inside the app.
create or replace function public.calendar_feed_items()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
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
        and s.deleted_at is null and s.board_id is null and s.kind not in ('medical', 'documents')
    ), '[]'::jsonb)
  );
$$;
revoke execute on function public.calendar_feed_items() from public, anon, authenticated;
grant execute on function public.calendar_feed_items() to service_role;
