-- A short conversation on a task ("which conditioner?"). Each message is
-- pushed at once to the people involved in the task — its assignees, whoever
-- created it and everyone who already wrote in it — except the writer, so a
-- question reaches the assignees and the answer comes straight back.
-- Only members who can see the task can read or write its messages.
create table if not exists public.task_comments (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  author_id uuid not null references public.members(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists task_comments_task_idx on public.task_comments(task_id, created_at);
create index if not exists task_comments_author_idx on public.task_comments(author_id);

alter table public.task_comments enable row level security;
revoke all on public.task_comments from anon;
grant select, insert, delete on public.task_comments to authenticated;

create policy "members read messages on tasks they can see" on public.task_comments
  for select using (public.can_access_task(task_id));
create policy "members write as themselves on tasks they can see" on public.task_comments
  for insert with check (author_id = public.current_member_id() and public.can_access_task(task_id));
create policy "members delete their own messages" on public.task_comments
  for delete using (author_id = public.current_member_id());

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'task_comments') then
    alter publication supabase_realtime add table public.task_comments;
  end if;
end;
$$;

-- Who hears about a new message: assignees, the task's creator and earlier
-- writers, minus the writer; on a private board only its members.
create or replace function public.task_comment_recipients(p_task_id uuid, p_author uuid)
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  with task as (
    select t.id, t.created_by, coalesce(t.assignee_member_ids, '{}'::uuid[]) as assignees, s.board_id
    from public.tasks t join public.sections s on s.id = t.section_id
    where t.id = p_task_id
  ), people as (
    select unnest(assignees) as member_id from task
    union select created_by from task
    union select author_id from public.task_comments where task_id = p_task_id
  )
  select coalesce(array_agg(distinct p.member_id), '{}'::uuid[])
  from people p, task
  where p.member_id is not null and p.member_id <> p_author
    and (task.board_id is null or exists (
      select 1 from public.board_members bm where bm.board_id = task.board_id and bm.member_id = p.member_id));
$$;
revoke execute on function public.task_comment_recipients(uuid, uuid) from public, anon, authenticated;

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
  v_recipients := public.task_comment_recipients(new.task_id, new.author_id);
  if coalesce(array_length(v_recipients, 1), 0) = 0 then
    return null;
  end if;
  select title into v_title from public.tasks where id = new.task_id;
  perform net.http_post(
    url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
    body := jsonb_build_object(
      'kind', 'comment', 'comment_id', new.id, 'task_id', new.task_id, 'author_id', new.author_id,
      'task_title', v_title, 'body', left(new.body, 300), 'recipient_ids', to_jsonb(v_recipients))
  );
  return null;
end;
$$;
revoke execute on function public.notify_task_comment() from public, anon, authenticated;
drop trigger if exists task_comments_notify on public.task_comments;
create trigger task_comments_notify after insert on public.task_comments
  for each row execute function public.notify_task_comment();
