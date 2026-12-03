-- Flexible "remind me": several reminders per task and member, repeating daily
-- or weekly, or set relative to the task's due date ("a day before").
--   repeat = 'none'   one reminder at remind_at
--   repeat = 'daily'  at remind_at, then every day at the same time
--   repeat = 'weekly' at remind_at, then every week on the same weekday/time
--   before_due_minutes: remind_at follows the task's due date (due_at minus
--   that many minutes) and moves when the due date changes.
-- Repeating reminders stop when the task is completed or deleted.
alter table public.task_reminders drop constraint if exists task_reminders_task_id_member_id_key;
alter table public.task_reminders add column if not exists repeat text not null default 'none'
  check (repeat in ('none', 'daily', 'weekly'));
alter table public.task_reminders add column if not exists before_due_minutes integer
  check (before_due_minutes is null or before_due_minutes between 0 and 60 * 24 * 60);
create index if not exists task_reminders_task_idx on public.task_reminders(task_id);

-- A reminder relative to the due date takes its time from the task.
create or replace function public.task_reminders_follow_due()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_due timestamptz;
begin
  if new.before_due_minutes is not null then
    select due_at into v_due from public.tasks where id = new.task_id;
    if v_due is null then
      raise exception 'task_has_no_due_date' using errcode = '22023';
    end if;
    new.remind_at := v_due - make_interval(mins => new.before_due_minutes);
    new.repeat := 'none';
  end if;
  return new;
end;
$$;
drop trigger if exists task_reminders_follow_due on public.task_reminders;
create trigger task_reminders_follow_due before insert or update of before_due_minutes, task_id on public.task_reminders
  for each row execute function public.task_reminders_follow_due();

-- Moving (or removing) a task's due date moves (or removes) the reminders that depend on it.
create or replace function public.tasks_due_moves_reminders()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.due_at is distinct from old.due_at then
    if new.due_at is null then
      delete from public.task_reminders where task_id = new.id and before_due_minutes is not null;
    else
      update public.task_reminders
        set remind_at = new.due_at - make_interval(mins => before_due_minutes), sent_at = null
        where task_id = new.id and before_due_minutes is not null;
    end if;
  end if;
  return null;
end;
$$;
drop trigger if exists tasks_due_moves_reminders on public.tasks;
create trigger tasks_due_moves_reminders after update of due_at on public.tasks
  for each row execute function public.tasks_due_moves_reminders();

-- Sending: one-time reminders are marked sent; repeating ones move to their next time.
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

  -- Finished or deleted tasks: nothing more to remind about (repeating ones stop too).
  update public.task_reminders tr set sent_at = now()
  from public.tasks t
  where t.id = tr.task_id and tr.sent_at is null and tr.remind_at <= now()
    and (t.deleted_at is not null or t.is_completed);

  for r in
    select tr.id, tr.member_id, tr.task_id, tr.repeat, tr.remind_at, tr.before_due_minutes, t.title, t.emoji, t.due_at
    from public.task_reminders tr
    join public.tasks t on t.id = tr.task_id
    where tr.sent_at is null and tr.remind_at <= now()
    order by tr.remind_at
    limit 100
    for update of tr skip locked
  loop
    if r.repeat = 'none' then
      update public.task_reminders set sent_at = now() where id = r.id;
    else
      -- Next occurrence after now, keeping the original time of day (skips any missed ones).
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
