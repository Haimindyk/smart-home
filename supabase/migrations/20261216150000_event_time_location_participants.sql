-- Calendar events get an optional time of day, a location and participants (household members).
-- An event without a start time stays an all-day event; an end time needs a start time, and on a one-day
-- event it cannot be before the start.
alter table public.family_events add column if not exists start_time time;
alter table public.family_events add column if not exists end_time time;
alter table public.family_events add column if not exists location text;
alter table public.family_events add column if not exists participant_ids uuid[] not null default '{}';

alter table public.family_events drop constraint if exists family_events_time_valid;
alter table public.family_events add constraint family_events_time_valid check (
  (end_time is null or start_time is not null)
  and (end_time is null or (end_date is not null and end_date > event_date) or end_time >= start_time)
);
alter table public.family_events drop constraint if exists family_events_location_length;
alter table public.family_events add constraint family_events_location_length
  check (location is null or char_length(location) between 1 and 300);
alter table public.family_events drop constraint if exists family_events_participants_count;
alter table public.family_events add constraint family_events_participants_count
  check (cardinality(participant_ids) <= 30);

-- The calendar feed carries the time, place and participants' names, so a subscribed calendar shows them.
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
        'start_time', to_char(e.start_time, 'HH24:MI'), 'end_time', to_char(e.end_time, 'HH24:MI'),
        'location', e.location,
        'participants', coalesce((
          select jsonb_agg(m.display_name order by m.display_name)
          from public.members m where m.id = any(e.participant_ids)
        ), '[]'::jsonb),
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
