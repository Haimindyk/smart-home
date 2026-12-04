-- Safety tools for conversations, and deleting one's own account.
--
-- * A member can report a message; reports are kept for the app's operator to review.
-- * A member can block another member: the blocked member's messages are hidden for the
--   blocker, and the blocker gets no notification for them.
-- * delete_member_account removes a member and everything personal to them. Shared household
--   content they created stays with the household; it is only no longer attributed to them.
-- Additive: no existing row changes.

create table if not exists public.content_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.members(id) on delete cascade,
  comment_id uuid references public.task_comments(id) on delete set null,
  reported_member_id uuid references public.members(id) on delete set null,
  body_snapshot text,
  reason text not null default '' check (char_length(reason) <= 500),
  status text not null default 'open' check (status in ('open', 'resolved')),
  created_at timestamptz not null default now()
);
create index if not exists content_reports_reporter_idx on public.content_reports(reporter_id);
create index if not exists content_reports_comment_idx on public.content_reports(comment_id);
create index if not exists content_reports_reported_idx on public.content_reports(reported_member_id);
alter table public.content_reports enable row level security;
drop policy if exists "members file reports as themselves" on public.content_reports;
create policy "members file reports as themselves" on public.content_reports
  for insert with check (reporter_id = public.current_member_id());
drop policy if exists "members see their own reports" on public.content_reports;
create policy "members see their own reports" on public.content_reports
  for select using (reporter_id = public.current_member_id());
grant select, insert on public.content_reports to authenticated;

create table if not exists public.member_blocks (
  blocker_id uuid not null references public.members(id) on delete cascade,
  blocked_id uuid not null references public.members(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index if not exists member_blocks_blocked_idx on public.member_blocks(blocked_id);
alter table public.member_blocks enable row level security;
drop policy if exists "members manage their own blocks" on public.member_blocks;
create policy "members manage their own blocks" on public.member_blocks
  for all using (blocker_id = public.current_member_id()) with check (blocker_id = public.current_member_id());
grant select, insert, delete on public.member_blocks to authenticated;

-- Recipients as before, minus anyone who blocked the writer.
create or replace function public.comment_recipients(p_task_id uuid, p_section_id uuid, p_author uuid, p_mentions uuid[])
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  with subject as (
    select coalesce(t.section_id, p_section_id) as section_id,
           t.created_by,
           coalesce(t.assignee_member_ids, '{}'::uuid[]) as assignees
    from (select 1) one
    left join public.tasks t on t.id = p_task_id
  ), board as (
    select s.board_id from public.sections s, subject where s.id = subject.section_id
  ), people as (
    select unnest(coalesce(p_mentions, '{}'::uuid[])) as member_id
    union select unnest(assignees) from subject
    union select created_by from subject
    union select author_id from public.task_comments
      where (p_task_id is not null and task_id = p_task_id) or (p_section_id is not null and section_id = p_section_id)
  )
  select coalesce(array_agg(distinct p.member_id), '{}'::uuid[])
  from people p
  where p.member_id is not null and p.member_id <> p_author
    and exists (select 1 from public.members m where m.id = p.member_id)
    and not exists (select 1 from public.member_blocks b where b.blocker_id = p.member_id and b.blocked_id = p_author)
    and (not exists (select 1 from board where board_id is not null)
         or exists (select 1 from public.board_members bm, board where bm.board_id = board.board_id and bm.member_id = p.member_id));
$$;
revoke execute on function public.comment_recipients(uuid, uuid, uuid, uuid[]) from public, anon, authenticated;

-- Removes a member: their messages, reminders, devices, personal boards and sign-in code go with
-- them (cascades); shared tasks, chores and events they made stay, unattributed. Health data is
-- removed when the sign-in user is deleted (owner_user_id cascades). Service role only.
create or replace function public.delete_member_account(p_member uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.tasks set assignee_member_ids = array_remove(assignee_member_ids, p_member)
    where p_member = any(assignee_member_ids);
  update public.chores set assignee_member_ids = array_remove(assignee_member_ids, p_member)
    where p_member = any(assignee_member_ids);
  update public.task_comments set mentions = array_remove(mentions, p_member)
    where p_member = any(mentions);
  delete from public.members where id = p_member;
end;
$$;
revoke execute on function public.delete_member_account(uuid) from public, anon, authenticated;
grant execute on function public.delete_member_account(uuid) to service_role;
