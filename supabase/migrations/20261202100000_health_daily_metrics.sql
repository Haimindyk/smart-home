-- Daily Apple Health summaries (steps, energy, heart rate, HRV, sleep, ...)
-- read on the member's iPhone, so the activity screen and the coach can use
-- them. Personal data: only its owner can read or write it, under the same
-- release gate as the other health tables, and it is removed with "delete all".
create table if not exists public.health_daily_metrics (
  owner_user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  date date not null,
  data jsonb not null default '{}'::jsonb check (jsonb_typeof(data) = 'object'),
  updated_at timestamptz not null default now(),
  primary key (owner_user_id, date)
);
alter table public.health_daily_metrics enable row level security;
revoke all on public.health_daily_metrics from anon;
grant select, delete on public.health_daily_metrics to authenticated;
grant all on public.health_daily_metrics to service_role;

create policy owner_access on public.health_daily_metrics for all to authenticated
  using (
    owner_user_id = (select auth.uid())
    and exists (select 1 from public.members m where m.user_id = (select auth.uid()))
    and exists (select 1 from public.health_release_state where personal_access_ready)
  )
  with check (owner_user_id = (select auth.uid()));

-- Upserts up to 62 days at once from the phone. Only known keys with numbers
-- in plausible ranges are kept; anything else is dropped, never stored.
create or replace function public.upsert_health_daily_metrics(p_days jsonb)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_day jsonb;
  v_date date;
  v_clean jsonb;
  v_count integer := 0;
  v_limits constant jsonb := '{
    "steps": [0, 200000], "activeKcal": [0, 20000], "basalKcal": [0, 10000], "exerciseMinutes": [0, 1440],
    "standHours": [0, 24], "distanceKm": [0, 500], "flightsClimbed": [0, 2000],
    "restingHeartRate": [20, 250], "avgHeartRate": [20, 250], "minHeartRate": [20, 250], "maxHeartRate": [20, 250],
    "walkingHeartRate": [20, 250], "hrvMs": [1, 500], "respiratoryRate": [3, 80], "oxygenSaturation": [50, 100],
    "vo2Max": [5, 100], "sleepMinutes": [0, 1440], "inBedMinutes": [0, 1440], "deepSleepMinutes": [0, 1440],
    "remSleepMinutes": [0, 1440], "coreSleepMinutes": [0, 1440], "awakeMinutes": [0, 1440], "mindfulMinutes": [0, 1440]
  }'::jsonb;
  k text;
  v numeric;
begin
  if v_owner is null or not exists (select 1 from public.members where user_id = v_owner) then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  if not exists (select 1 from public.health_release_state where personal_access_ready) then
    raise exception 'release_pending';
  end if;
  if jsonb_typeof(p_days) <> 'array' or jsonb_array_length(p_days) > 62 then
    raise exception 'invalid_input';
  end if;
  for v_day in select * from jsonb_array_elements(p_days) loop
    begin
      v_date := (v_day->>'date')::date;
    exception when others then
      continue;
    end;
    if v_date is null or v_date > current_date + 1 or v_date < current_date - 400 then
      continue;
    end if;
    v_clean := '{}'::jsonb;
    for k in select jsonb_object_keys(v_limits) loop
      if jsonb_typeof(v_day->'metrics'->k) = 'number' then
        v := (v_day->'metrics'->>k)::numeric;
        if v >= (v_limits->k->>0)::numeric and v <= (v_limits->k->>1)::numeric then
          v_clean := v_clean || jsonb_build_object(k, round(v, 2));
        end if;
      end if;
    end loop;
    if v_clean = '{}'::jsonb then
      continue;
    end if;
    insert into public.health_daily_metrics (owner_user_id, date, data, updated_at)
    values (v_owner, v_date, v_clean, now())
    on conflict (owner_user_id, date) do update set data = excluded.data, updated_at = now();
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke execute on function public.upsert_health_daily_metrics(jsonb) from public, anon;
grant execute on function public.upsert_health_daily_metrics(jsonb) to authenticated;

-- "Delete all my health data" also removes these summaries.
create or replace function public.health_delete_module(p_owner uuid, p_module text)
returns void
language plpgsql
set search_path to ''
as $$
begin
  perform public.wellness_chat_clear(p_owner);
  perform public.health_delete_module_pre_chat(p_owner, p_module);
  if p_module = 'all' then
    delete from public.wellness_chat_threads where owner_user_id = p_owner;
    delete from public.health_daily_metrics where owner_user_id = p_owner;
  end if;
end;
$$;
