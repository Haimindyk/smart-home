-- Reminders for calendar events: a member asks to be reminded about an event, some minutes before it starts
-- (an all-day event counts from 09:00 on its day). The time follows the event when it is moved, and a yearly
-- event (a birthday) reminds again every year. Like task reminders, it is set by the member and goes only to them.

create table if not exists public.event_reminders (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.family_events(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  minutes_before integer not null default 0 check (minutes_before between 0 and 60 * 24 * 30),
  remind_at timestamptz,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique (event_id, member_id)
);
create index if not exists event_reminders_due_idx on public.event_reminders(remind_at) where sent_at is null;
create index if not exists event_reminders_member_idx on public.event_reminders(member_id);

alter table public.event_reminders enable row level security;
revoke all on public.event_reminders from anon;
grant select, insert, update, delete on public.event_reminders to authenticated;
drop policy if exists "members manage their own event reminders" on public.event_reminders;
create policy "members manage their own event reminders" on public.event_reminders
  for all using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id());

-- When the reminder for this event should fire: the next start (this year's or next year's for a yearly event)
-- that is still ahead once the minutes before are taken off. Null for a past one-off event or a deleted one.
create or replace function public.event_reminder_time(p_event_id uuid, p_minutes integer)
returns timestamptz
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  e record;
  v_start timestamp;
  v_at timestamptz;
  y integer;
begin
  select event_date, start_time, recurrence, deleted_at into e from public.family_events where id = p_event_id;
  if not found or e.deleted_at is not null then return null; end if;
  v_start := e.event_date + coalesce(e.start_time, time '09:00');
  v_at := (v_start at time zone 'Asia/Jerusalem') - make_interval(mins => p_minutes);
  if e.recurrence = 'yearly' then
    y := 0;
    while v_at <= now() and y < 200 loop
      y := y + 1;
      v_at := ((v_start + make_interval(years => y)) at time zone 'Asia/Jerusalem') - make_interval(mins => p_minutes);
    end loop;
  end if;
  return case when v_at > now() - interval '1 minute' then v_at else null end;
end;
$$;
revoke execute on function public.event_reminder_time(uuid, integer) from public, anon;
grant execute on function public.event_reminder_time(uuid, integer) to authenticated, service_role;

create or replace function public.event_reminders_set_time()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.remind_at := public.event_reminder_time(new.event_id, new.minutes_before);
  if tg_op = 'INSERT' or new.minutes_before is distinct from old.minutes_before or new.remind_at is distinct from old.remind_at then
    new.sent_at := null;
  end if;
  return new;
end;
$$;
drop trigger if exists event_reminders_set_time on public.event_reminders;
create trigger event_reminders_set_time before insert or update of minutes_before, event_id on public.event_reminders
  for each row execute function public.event_reminders_set_time();

-- Moving an event (date, time, yearly) moves its reminders and arms them again.
create or replace function public.family_events_move_reminders()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.event_date is distinct from old.event_date or new.start_time is distinct from old.start_time
     or new.recurrence is distinct from old.recurrence or new.deleted_at is distinct from old.deleted_at then
    update public.event_reminders r
      set remind_at = public.event_reminder_time(new.id, r.minutes_before), sent_at = null
      where r.event_id = new.id;
  end if;
  return new;
end;
$$;
drop trigger if exists family_events_move_reminders on public.family_events;
create trigger family_events_move_reminders after update on public.family_events
  for each row execute function public.family_events_move_reminders();

-- Runs every minute: hands each due reminder to send-push and marks it sent; a yearly event's reminder moves to
-- next year instead.
create or replace function public.send_due_event_reminders()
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
  if v_secret is null then return 0; end if;
  for r in
    -- occurs_on: the day of this occurrence (a yearly event's event_date is its first year).
    select er.id, er.member_id, er.event_id, er.minutes_before, e.title,
           ((er.remind_at + make_interval(mins => er.minutes_before)) at time zone 'Asia/Jerusalem')::date as occurs_on, e.emoji, e.event_date, e.start_time, e.end_time,
           e.location, e.recurrence
    from public.event_reminders er
    join public.family_events e on e.id = er.event_id
    where er.sent_at is null and er.remind_at is not null and er.remind_at <= now() and e.deleted_at is null
    order by er.remind_at
    limit 100
    for update of er skip locked
  loop
    if r.recurrence = 'yearly' then
      update public.event_reminders set remind_at = public.event_reminder_time(r.event_id, r.minutes_before) where id = r.id;
    else
      update public.event_reminders set sent_at = now() where id = r.id;
    end if;
    perform net.http_post(
      url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
      body := jsonb_build_object(
        'kind', 'event_reminder', 'reminder_id', r.id, 'member_id', r.member_id, 'event_id', r.event_id,
        'title', r.title, 'emoji', r.emoji, 'event_date', r.occurs_on,
        'start_time', to_char(r.start_time, 'HH24:MI'), 'end_time', to_char(r.end_time, 'HH24:MI'),
        'location', r.location, 'minutes_before', r.minutes_before)
    );
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke execute on function public.send_due_event_reminders() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('send-event-reminders', '* * * * *', 'select public.send_due_event_reminders()');
  end if;
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'event_reminders') then
    alter publication supabase_realtime add table public.event_reminders;
  end if;
end;
$$;

-- Trigger functions are never called directly; keep them out of the REST API (security advisor).
revoke execute on function public.family_events_move_reminders() from public, anon, authenticated;
revoke execute on function public.event_reminders_set_time() from public, anon, authenticated;
do $$
begin
  if to_regprocedure('public.tasks_due_moves_reminders()') is not null then
    revoke execute on function public.tasks_due_moves_reminders() from public, anon, authenticated;
  end if;
end;
$$;
