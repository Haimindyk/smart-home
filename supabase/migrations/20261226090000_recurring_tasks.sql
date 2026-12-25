-- Recurring tasks. tasks.recurrence holds {"freq": "daily" | "weekly" | "monthly" | "yearly", "interval": 1..365}.
-- Completing a recurring task that has a due date creates its next time: a copy with the due date (and the end of a
-- multi-day range) moved forward, in Israel time so the time of day and the day of the month are kept (the 31st falls
-- back to the month's last day). An early completion moves on one period; a late one skips to the first time after now.
-- The copy keeps the "before the due date" reminders, and its checklist comes back unticked. Unchecking the task again removes the copy, if no one touched it.
alter table public.tasks add column if not exists recurred_from uuid references public.tasks(id) on delete set null;
create index if not exists tasks_recurred_from_idx on public.tasks(recurred_from) where recurred_from is not null;

alter table public.tasks drop constraint if exists tasks_recurrence_shape;
alter table public.tasks add constraint tasks_recurrence_shape check (
  recurrence is null or (
    jsonb_typeof(recurrence) = 'object'
    and recurrence->>'freq' in ('daily', 'weekly', 'monthly', 'yearly')
    and (recurrence->'interval' is null or (jsonb_typeof(recurrence->'interval') = 'number'
         and (recurrence->>'interval')::numeric between 1 and 365 and (recurrence->>'interval')::numeric = trunc((recurrence->>'interval')::numeric)))
  )
);

-- The first time after p_after, counting whole periods from p_due in Israel time (null for an unknown rule).
create or replace function public.task_next_due(p_due timestamptz, p_rule jsonb, p_after timestamptz)
returns timestamptz
language plpgsql
immutable
set search_path = public
as $$
declare
  v_every integer := greatest(1, least(365, coalesce((p_rule->>'interval')::integer, 1)));
  v_step interval;
  v_local timestamp := p_due at time zone 'Asia/Jerusalem';
  v_n integer := 1;
begin
  v_step := case p_rule->>'freq'
    when 'daily' then make_interval(days => v_every)
    when 'weekly' then make_interval(days => 7 * v_every)
    when 'monthly' then make_interval(months => v_every)
    when 'yearly' then make_interval(years => v_every)
  end;
  if v_step is null or p_due is null then
    return null;
  end if;
  while (v_local + v_step * v_n) at time zone 'Asia/Jerusalem' <= p_after and v_n < 20000 loop
    v_n := v_n + 1;
  end loop;
  return (v_local + v_step * v_n) at time zone 'Asia/Jerusalem';
end;
$$;
revoke execute on function public.task_next_due(timestamptz, jsonb, timestamptz) from public, anon;
grant execute on function public.task_next_due(timestamptz, jsonb, timestamptz) to authenticated, service_role;

create or replace function public.tasks_recur_on_complete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_next timestamptz;
  v_id uuid;
begin
  if new.recurrence is null or new.deleted_at is not null or new.is_completed = old.is_completed then
    return null;
  end if;
  if new.is_completed then
    if new.due_at is null or exists (select 1 from public.tasks where recurred_from = new.id and deleted_at is null) then
      return null;
    end if;
    v_next := public.task_next_due(new.due_at, new.recurrence, greatest(new.due_at, now()));
    if v_next is null then
      return null;
    end if;
    insert into public.tasks (
      section_id, parent_task_id, position, title, notes, emoji, priority, due_at, due_end_at, recurrence, tags, is_note,
      assignee_member_id, assignee_kind, assignee_member_ids, quantity, unit, price, currency, brand, image_url,
      provider, location, created_by, updated_by, recurred_from
    ) values (
      new.section_id, new.parent_task_id, new.position, new.title, new.notes, new.emoji, new.priority, v_next,
      case when new.due_end_at is not null then v_next + (new.due_end_at - new.due_at) end, new.recurrence, new.tags, new.is_note,
      new.assignee_member_id, new.assignee_kind, new.assignee_member_ids, new.quantity, new.unit, new.price, new.currency,
      new.brand, new.image_url, new.provider, new.location, coalesce(new.completed_by, new.updated_by, new.created_by),
      coalesce(new.completed_by, new.updated_by, new.created_by), new.id
    ) returning id into v_id;
    -- Its checklist comes back unticked.
    insert into public.tasks (section_id, parent_task_id, position, title, notes, emoji, tags, is_note, assignee_member_id,
      assignee_kind, assignee_member_ids, quantity, unit, created_by, updated_by)
      select section_id, v_id, position, title, notes, emoji, tags, is_note, assignee_member_id, assignee_kind,
        assignee_member_ids, quantity, unit, created_by, coalesce(new.completed_by, new.updated_by, new.created_by)
      from public.tasks where parent_task_id = new.id and deleted_at is null;
    perform set_config('app.recurring_copy', 'on', true);
    insert into public.task_reminders (task_id, member_id, remind_at, repeat, before_due_minutes, status, proposed_by)
      select v_id, member_id, now(), 'none', before_due_minutes, status, proposed_by
      from public.task_reminders
      where task_id = new.id and before_due_minutes is not null and status = 'active';
    perform set_config('app.recurring_copy', 'off', true);
  else
    with removed as (
      update public.tasks set deleted_at = now()
        where recurred_from = new.id and deleted_at is null and not is_completed and updated_at = created_at
        returning id
    )
    update public.tasks set deleted_at = now()
      where parent_task_id in (select id from removed) and deleted_at is null;
  end if;
  return null;
end;
$$;
revoke execute on function public.tasks_recur_on_complete() from public, anon, authenticated;
drop trigger if exists tasks_recur_on_complete on public.tasks;
create trigger tasks_recur_on_complete after update of is_completed on public.tasks
  for each row execute function public.tasks_recur_on_complete();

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
  -- Reminders carried over to the next time of a recurring task were already announced once.
  if current_setting('app.recurring_copy', true) = 'on' then
    return null;
  end if;
  if tg_op = 'INSERT' and new.status = 'proposed' then
    v_kind := 'reminder_proposal'; v_to := new.member_id;
  elsif tg_op = 'INSERT' and new.status = 'active' and new.proposed_by is not null and new.proposed_by <> new.member_id then
    v_kind := 'reminder_set'; v_to := new.member_id;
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
