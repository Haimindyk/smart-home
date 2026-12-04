-- Conversations started from the home "+" menu: a message about a task OR a
-- whole category, sent to the members the writer picks. Recipients get a push
-- and answer in the same thread.
--
-- Additive: task_comments keeps every existing row. A message now has exactly
-- one subject (task_id or section_id) and an optional list of picked members.

alter table public.task_comments alter column task_id drop not null;
alter table public.task_comments add column if not exists section_id uuid references public.sections(id) on delete cascade;
alter table public.task_comments add column if not exists mentions uuid[] not null default '{}'::uuid[];
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'task_comments_one_subject') then
    alter table public.task_comments add constraint task_comments_one_subject check ((task_id is null) <> (section_id is null));
  end if;
end;
$$;
create index if not exists task_comments_section_idx on public.task_comments(section_id, created_at) where section_id is not null;

-- Who can see a message: whoever can see its task, or its category.
create or replace function public.can_access_comment_subject(p_task_id uuid, p_section_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p_task_id is not null then public.can_access_task(p_task_id)
    when p_section_id is not null then coalesce((select public.can_access_section(id) from public.sections where id = p_section_id), false)
    else false
  end;
$$;
revoke execute on function public.can_access_comment_subject(uuid, uuid) from public, anon;
grant execute on function public.can_access_comment_subject(uuid, uuid) to authenticated, service_role;

drop policy if exists "members read messages on tasks they can see" on public.task_comments;
drop policy if exists "members write as themselves on tasks they can see" on public.task_comments;
create policy "members read messages on tasks they can see" on public.task_comments
  for select using (public.can_access_comment_subject(task_id, section_id));
create policy "members write as themselves on tasks they can see" on public.task_comments
  for insert with check (author_id = public.current_member_id() and public.can_access_comment_subject(task_id, section_id));

-- Recipients: the picked members, plus (for a task) its assignees and creator,
-- plus everyone who already wrote in the thread; never the writer, and on a
-- private board only its members.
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
    and (not exists (select 1 from board where board_id is not null)
         or exists (select 1 from public.board_members bm, board where bm.board_id = board.board_id and bm.member_id = p.member_id));
$$;
revoke execute on function public.comment_recipients(uuid, uuid, uuid, uuid[]) from public, anon, authenticated;

create or replace function public.notify_task_comment()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret text;
  v_recipients uuid[];
  v_title text;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_trigger_secret';
  if v_secret is null then
    return null;
  end if;
  v_recipients := public.comment_recipients(new.task_id, new.section_id, new.author_id, new.mentions);
  if coalesce(array_length(v_recipients, 1), 0) = 0 then
    return null;
  end if;
  if new.task_id is not null then
    select title into v_title from public.tasks where id = new.task_id;
  else
    select coalesce(emoji || ' ', '') || name into v_title from public.sections where id = new.section_id;
  end if;
  perform net.http_post(
    url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
    body := jsonb_build_object(
      'kind', 'comment', 'comment_id', new.id, 'task_id', new.task_id, 'section_id', new.section_id, 'author_id', new.author_id,
      'task_title', v_title, 'body', left(new.body, 300), 'recipient_ids', to_jsonb(v_recipients))
  );
  return null;
end;
$$;
revoke execute on function public.notify_task_comment() from public, anon, authenticated;
