-- Sign-in by 4-digit code: stop online guessing.
-- Before: one shared limit of 30 attempts a minute, so a script could try every code in about 5.5 hours.
-- Now, on top of that limit:
--   * per client (a SHA-256 of its IP address, never the address itself): 5 wrong codes are free (typos), then each
--     further wrong code locks that client for 1, 2, 4, 8 ... minutes, at most 24 hours. A right code clears it.
--   * across all clients: after 20 wrong codes in one hour, new sign-ins wait for the next hour. People already signed
--     in stay signed in (their sessions refresh without a code), so this only slows a spread-out attack.
-- Only the pin-login Edge Function (service role) can call these.

create table if not exists private.pin_login_clients (
  client_hash text primary key check (client_hash ~ '^[0-9a-f]{64}$'),
  failures integer not null default 0,
  locked_until timestamptz,
  updated_at timestamptz not null default now()
);
create table if not exists private.pin_login_failures_hourly (
  hour_start timestamptz primary key,
  failures integer not null default 0
);
revoke all on private.pin_login_clients, private.pin_login_failures_hourly from public, anon, authenticated;

-- Seconds this client must still wait before trying a code (0 = go ahead).
create or replace function public.pin_login_wait(p_client text)
returns integer language plpgsql security invoker set search_path = '' as $$
declare
  client_wait integer := 0;
  global_failures integer;
begin
  if p_client !~ '^[0-9a-f]{64}$' then raise exception 'invalid_client'; end if;
  select greatest(0, ceil(extract(epoch from (locked_until - now()))))::integer into client_wait
    from private.pin_login_clients where client_hash = p_client;
  select failures into global_failures from private.pin_login_failures_hourly where hour_start = date_trunc('hour', now());
  if coalesce(global_failures, 0) >= 20 then
    return greatest(coalesce(client_wait, 0), ceil(extract(epoch from (date_trunc('hour', now()) + interval '1 hour' - now())))::integer);
  end if;
  return coalesce(client_wait, 0);
end;
$$;

-- Records the outcome of one attempt and returns the wait (seconds) now imposed on the client.
create or replace function public.pin_login_record(p_client text, p_success boolean)
returns integer language plpgsql security invoker set search_path = '' as $$
declare
  n integer;
  wait_seconds integer := 0;
begin
  if p_client !~ '^[0-9a-f]{64}$' then raise exception 'invalid_client'; end if;
  delete from private.pin_login_clients where updated_at < now() - interval '7 days';
  delete from private.pin_login_failures_hourly where hour_start < now() - interval '2 days';
  if p_success then
    delete from private.pin_login_clients where client_hash = p_client;
    return 0;
  end if;
  insert into private.pin_login_failures_hourly as h values (date_trunc('hour', now()), 1)
    on conflict (hour_start) do update set failures = h.failures + 1;
  insert into private.pin_login_clients as c (client_hash, failures, updated_at) values (p_client, 1, now())
    on conflict (client_hash) do update set failures = c.failures + 1, updated_at = now()
    returning failures into n;
  if n >= 5 then
    wait_seconds := least(86400, 60 * power(2, least(n - 5, 20)))::integer;
    update private.pin_login_clients set locked_until = now() + make_interval(secs => wait_seconds) where client_hash = p_client;
  end if;
  return wait_seconds;
end;
$$;

revoke all on function public.pin_login_wait(text) from public, anon, authenticated;
revoke all on function public.pin_login_record(text, boolean) from public, anon, authenticated;
grant execute on function public.pin_login_wait(text) to service_role;
grant execute on function public.pin_login_record(text, boolean) to service_role;
grant select, insert, update, delete on private.pin_login_clients, private.pin_login_failures_hourly to service_role;
