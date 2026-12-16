-- Body measurements (chest, waist, hips...) next to the weight log.
create or replace function public.body_measurement_valid(d jsonb) returns boolean language plpgsql immutable set search_path = '' as $$
declare k text; n int := 0;
begin
  if jsonb_typeof(d) is distinct from 'object' or jsonb_typeof(d->'date') is distinct from 'string' or (d->>'date') !~ '^\d{4}-\d{2}-\d{2}$' then return false; end if;
  for k in select jsonb_object_keys(d) loop
    if k = 'date' then continue; end if;
    if k not in ('chest','waist','hips','neck','arm','thigh','bodyFat') or jsonb_typeof(d->k) <> 'number' then return false; end if;
    if k = 'bodyFat' then
      if (d->>k)::numeric not between 2 and 70 then return false; end if;
    elsif (d->>k)::numeric not between 10 and 300 then return false; end if;
    n := n + 1;
  end loop;
  return n > 0;
exception when others then return false;
end $$;

create table public.body_measurements (
 id uuid primary key default gen_random_uuid(), owner_user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
 data jsonb not null check (public.body_measurement_valid(data)), version integer not null default 1 check(version>0), last_mutation_id uuid not null default gen_random_uuid(),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(), deleted_at timestamptz,
 unique(id,owner_user_id)
);
alter table public.body_measurements enable row level security;
create policy owner_access on public.body_measurements for all to authenticated
 using(owner_user_id=(select auth.uid()) and exists(select 1 from public.members m where m.user_id=(select auth.uid())) and exists(select 1 from public.health_release_state where personal_access_ready))
 with check(owner_user_id=(select auth.uid()) and exists(select 1 from public.members m where m.user_id=(select auth.uid())) and exists(select 1 from public.health_release_state where personal_access_ready));
revoke all on public.body_measurements from anon;
grant select,insert,update,delete on public.body_measurements to authenticated;
create index body_measurements_owner_updated on public.body_measurements(owner_user_id,updated_at);
create unique index body_measurements_owner_day_unique on public.body_measurements(owner_user_id,(data->>'date')) where deleted_at is null;
create trigger health_version before update on public.body_measurements for each row execute function public.health_version_guard();

-- "Delete my nutrition data" and "delete all my health data" also remove body measurements (they sit next to the
-- weight log). Same body as before plus that delete; create or replace keeps the service-role-only grant.
create or replace function public.health_delete_module(p_owner uuid, p_module text)
returns void
language plpgsql
set search_path to ''
as $$
begin
  perform public.wellness_chat_clear(p_owner);
  perform public.health_delete_module_pre_chat(p_owner, p_module);
  if p_module in ('all', 'nutrition') then
    delete from public.body_measurements where owner_user_id = p_owner;
  end if;
  if p_module = 'all' then
    delete from public.wellness_chat_threads where owner_user_id = p_owner;
    delete from public.health_daily_metrics where owner_user_id = p_owner;
  end if;
end;
$$;
