-- "A day before" an all-day task (due at midnight, Israel time) fired at midnight. Like calendar events, an all-day
-- due date now counts from 09:00 on its day: "on the day" is 09:00, "a day before" is 09:00 the day before.
-- A task with a due time keeps counting from that time.
create or replace function public.task_reminder_base(p_due timestamptz)
returns timestamptz
language sql
immutable
set search_path = public
as $$
  select case
    when (p_due at time zone 'Asia/Jerusalem')::time = time '00:00'
      then ((p_due at time zone 'Asia/Jerusalem')::date + time '09:00') at time zone 'Asia/Jerusalem'
    else p_due
  end;
$$;
revoke execute on function public.task_reminder_base(timestamptz) from public, anon;
grant execute on function public.task_reminder_base(timestamptz) to authenticated, service_role;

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
    new.remind_at := public.task_reminder_base(v_due) - make_interval(mins => new.before_due_minutes);
    new.repeat := 'none';
  end if;
  return new;
end;
$$;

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
        set remind_at = public.task_reminder_base(new.due_at) - make_interval(mins => before_due_minutes), sent_at = null
        where task_id = new.id and before_due_minutes is not null;
    end if;
  end if;
  return null;
end;
$$;
revoke execute on function public.task_reminders_follow_due() from public, anon, authenticated;
revoke execute on function public.tasks_due_moves_reminders() from public, anon, authenticated;

-- Pending reminders before an all-day due date move to the new base time.
update public.task_reminders r
  set remind_at = public.task_reminder_base(t.due_at) - make_interval(mins => r.before_due_minutes)
  from public.tasks t
  where t.id = r.task_id and r.before_due_minutes is not null and r.sent_at is null and t.due_at is not null
    and public.task_reminder_base(t.due_at) <> t.due_at;
