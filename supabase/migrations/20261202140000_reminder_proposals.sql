-- Suggesting a reminder to another household member: it is stored as
-- 'proposed' and does nothing until that member approves it (then it is an
-- ordinary reminder of theirs) or declines it (it is deleted). The member is
-- notified of the suggestion at once, and whoever suggested it hears when it
-- is approved. Nobody can create an active reminder for someone else.
alter table public.task_reminders add column if not exists status text not null default 'active'
  check (status in ('active', 'proposed'));
alter table public.task_reminders add column if not exists proposed_by uuid references public.members(id) on delete set null;
create index if not exists task_reminders_proposed_by_idx on public.task_reminders(proposed_by);

-- Whether a given member (not necessarily the caller) can see a task.
create or replace function public.member_can_access_task(p_member uuid, p_task uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.tasks t join public.sections s on s.id = t.section_id
    where t.id = p_task and t.deleted_at is null
      and (s.board_id is null or exists (select 1 from public.board_members bm where bm.board_id = s.board_id and bm.member_id = p_member))
  );
$$;
revoke execute on function public.member_can_access_task(uuid, uuid) from public, anon;
grant execute on function public.member_can_access_task(uuid, uuid) to authenticated, service_role;

drop policy if exists "members manage their own reminders" on public.task_reminders;
create policy "members see their reminders and the ones they suggested" on public.task_reminders
  for select using (member_id = public.current_member_id() or proposed_by = public.current_member_id());
create policy "members add their own reminders or suggest one to someone else" on public.task_reminders
  for insert with check (
    public.can_access_task(task_id)
    and (
      (member_id = public.current_member_id() and status = 'active' and proposed_by is null)
      or (proposed_by = public.current_member_id() and status = 'proposed' and member_id <> proposed_by
          and public.member_can_access_task(member_id, task_id))
    )
  );
-- Only the reminder's own member changes it (approving a suggestion included).
create policy "members change their own reminders" on public.task_reminders
  for update using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id());
-- The member declines or removes it; whoever suggested it can withdraw it while it is still a suggestion.
create policy "members remove their reminders or withdraw a suggestion" on public.task_reminders
  for delete using (member_id = public.current_member_id() or (proposed_by = public.current_member_id() and status = 'proposed'));

-- Push the suggestion to its member, and the approval back to whoever suggested it.
create or replace function public.notify_reminder_proposal()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret text;
  v_task record;
  v_kind text;
  v_to uuid;
begin
  if tg_op = 'INSERT' and new.status = 'proposed' then
    v_kind := 'reminder_proposal'; v_to := new.member_id;
  elsif tg_op = 'UPDATE' and old.status = 'proposed' and new.status = 'active' and new.proposed_by is not null then
    v_kind := 'reminder_accepted'; v_to := new.proposed_by;
  else
    return null;
  end if;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_trigger_secret';
  if v_secret is null then
    return null;
  end if;
  select title, emoji, due_at into v_task from public.tasks where id = new.task_id;
  perform net.http_post(
    url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
    body := jsonb_build_object(
      'kind', v_kind, 'reminder_id', new.id, 'to_member_id', v_to, 'member_id', new.member_id,
      'proposed_by', new.proposed_by, 'task_id', new.task_id, 'title', v_task.title, 'emoji', v_task.emoji,
      'due_at', v_task.due_at, 'remind_at', new.remind_at, 'repeat', new.repeat, 'before_due_minutes', new.before_due_minutes)
  );
  return null;
end;
$$;
revoke execute on function public.notify_reminder_proposal() from public, anon, authenticated;
drop trigger if exists task_reminders_notify_proposal on public.task_reminders;
create trigger task_reminders_notify_proposal after insert or update of status on public.task_reminders
  for each row execute function public.notify_reminder_proposal();

-- Suggestions are never sent as reminders until approved.
create or replace function public.send_due_reminders()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret text;
  v_count integer := 0;
  r record;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_trigger_secret';
  if v_secret is null then
    return 0;
  end if;

  update public.task_reminders tr set sent_at = now()
  from public.tasks t
  where t.id = tr.task_id and tr.status = 'active' and tr.sent_at is null and tr.remind_at <= now()
    and (t.deleted_at is not null or t.is_completed);

  for r in
    select tr.id, tr.member_id, tr.task_id, tr.repeat, tr.remind_at, tr.before_due_minutes, t.title, t.emoji, t.due_at
    from public.task_reminders tr
    join public.tasks t on t.id = tr.task_id
    where tr.status = 'active' and tr.sent_at is null and tr.remind_at <= now()
    order by tr.remind_at
    limit 100
    for update of tr skip locked
  loop
    if r.repeat = 'none' then
      update public.task_reminders set sent_at = now() where id = r.id;
    else
      update public.task_reminders
        set remind_at = r.remind_at + (case when r.repeat = 'daily' then interval '1 day' else interval '7 days' end)
          * (floor(extract(epoch from (now() - r.remind_at)) / extract(epoch from case when r.repeat = 'daily' then interval '1 day' else interval '7 days' end)) + 1)
        where id = r.id;
    end if;
    perform net.http_post(
      url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
      body := jsonb_build_object(
        'kind', 'reminder', 'reminder_id', r.id, 'member_id', r.member_id,
        'task_id', r.task_id, 'title', r.title, 'emoji', r.emoji, 'due_at', r.due_at,
        'repeat', r.repeat, 'before_due_minutes', r.before_due_minutes)
    );
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke execute on function public.send_due_reminders() from public, anon, authenticated;

-- Suggestions show up at once on the other member's screen (RLS limits what each one receives).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'task_reminders') then
    alter publication supabase_realtime add table public.task_reminders;
  end if;
end;
$$;
