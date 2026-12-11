-- The household's admin (Haim), and alerts that only he receives.
--   * private.app_admin_ids(): the admin's member id. Used for these alerts and, in
--     20261209140000_admin_members_storage_limits.sql, for adding household members.
--   * A daily summary of what went wrong in the last 24 hours: errors reported by the web app (private.client_errors),
--     failed AI meal analyses (wellness_ai_jobs) and wrong sign-in codes. Nothing is sent on a quiet day.
--   * An immediate alert when sign-in guessing is blocked (see 20261209120000_pin_login_lockout.sql), at most once an
--     hour per kind, so an attack does not turn into a flood of notifications.
-- Delivery goes through send-push (kind "ops_alert"), addressed by the database to the maintainer's member id.
-- The maintainer is recognised by a SHA-256 of their lower-cased sign-in email, so the address itself is not in this
-- public repository and no setting in the app can add other recipients.

create or replace function private.app_admin_ids()
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(id), '{}') from public.members
  where encode(sha256(convert_to(lower(email), 'UTF8')), 'hex') = '4073c2b51bf8c75daaf7391b20208e3b4cbba9984ac5de5fd95c459ee21462e5';
$$;
revoke all on function private.app_admin_ids() from public, anon, authenticated;

create table if not exists private.ops_alert_log (
  key text primary key,
  sent_at timestamptz not null
);
revoke all on private.ops_alert_log from public, anon, authenticated;

-- Sends one alert unless the same key was sent within p_min_interval. Returns whether it was sent.
create or replace function private.send_ops_alert(p_key text, p_title text, p_body text, p_min_interval interval)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_secret text;
  v_to uuid[] := private.app_admin_ids();
begin
  if cardinality(v_to) = 0 then return false; end if;
  if exists (select 1 from private.ops_alert_log where key = p_key and sent_at > now() - p_min_interval) then
    return false;
  end if;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_trigger_secret';
  if v_secret is null then return false; end if;
  insert into private.ops_alert_log as l values (p_key, now()) on conflict (key) do update set sent_at = now();
  perform net.http_post(
    url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
    body := jsonb_build_object('kind', 'ops_alert', 'to_member_ids', to_jsonb(v_to), 'key', p_key, 'title', left(p_title, 120), 'body', left(p_body, 400))
  );
  return true;
end;
$$;
revoke all on function private.send_ops_alert(text, text, text, interval) from public, anon, authenticated;
grant execute on function private.send_ops_alert(text, text, text, interval) to service_role;

-- Same lockout as before, plus the alerts when a client gets blocked or the hourly cap is reached.
create or replace function public.pin_login_record(p_client text, p_success boolean)
returns integer language plpgsql security invoker set search_path = '' as $$
declare
  n integer;
  global_failures integer;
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
    on conflict (hour_start) do update set failures = h.failures + 1
    returning failures into global_failures;
  insert into private.pin_login_clients as c (client_hash, failures, updated_at) values (p_client, 1, now())
    on conflict (client_hash) do update set failures = c.failures + 1, updated_at = now()
    returning failures into n;
  if n >= 5 then
    wait_seconds := least(86400, 60 * power(2, least(n - 5, 20)))::integer;
    update private.pin_login_clients set locked_until = now() + make_interval(secs => wait_seconds) where client_hash = p_client;
  end if;
  -- An alert that cannot be sent must never break signing in.
  begin
    if n = 5 then
      perform private.send_ops_alert('pin-client', '🔐 ניסיונות כניסה שגויים',
        '5 קודים שגויים ברצף ממכשיר אחד. הכניסה ממנו נחסמה זמנית. אם זה לא אחד מבני הבית, ייתכן שמישהו מנסה לנחש קוד.', interval '1 hour');
    end if;
    if global_failures = 20 then
      perform private.send_ops_alert('pin-global', '🚨 הכניסה לאפליקציה הושהתה',
        '20 קודים שגויים בשעה האחרונה. כניסות חדשות מושהות עד סוף השעה; מי שכבר מחובר לא מושפע.', interval '1 hour');
    end if;
  exception when others then
    null;
  end;
  return wait_seconds;
end;
$$;
revoke all on function public.pin_login_record(text, boolean) from public, anon, authenticated;
grant execute on function public.pin_login_record(text, boolean) to service_role;

-- The daily summary. Returns whether anything was sent.
create or replace function private.send_ops_digest()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  web_errors integer;
  top_error text;
  ai_failed integer;
  pin_failed integer;
  parts text[] := '{}';
begin
  select count(*) into web_errors from private.client_errors where created_at > now() - interval '24 hours';
  select left(message, 80) into top_error from private.client_errors where created_at > now() - interval '24 hours'
    group by message order by count(*) desc limit 1;
  select count(*) into ai_failed from public.wellness_ai_jobs where status = 'failed' and updated_at > now() - interval '24 hours';
  select coalesce(sum(failures), 0) into pin_failed from private.pin_login_failures_hourly where hour_start > now() - interval '24 hours';
  if web_errors > 0 then parts := parts || format('%s שגיאות באתר (הנפוצה: %s)', web_errors, top_error); end if;
  if ai_failed > 0 then parts := parts || format('%s ניתוחי AI נכשלו', ai_failed); end if;
  if pin_failed >= 5 then parts := parts || format('%s קודי כניסה שגויים', pin_failed); end if;
  if cardinality(parts) = 0 then return false; end if;
  return private.send_ops_alert('digest', '🛠️ סיכום תקלות יומי', array_to_string(parts, ' · '), interval '20 hours');
end;
$$;
revoke all on function private.send_ops_digest() from public, anon, authenticated;

-- 07:40 in Israel in winter (05:40 UTC), after the night's activity.
do $$ begin
  if exists (select 1 from cron.job where jobname = 'ops-daily-digest') then perform cron.unschedule('ops-daily-digest'); end if;
  perform cron.schedule('ops-daily-digest', '40 5 * * *', 'select private.send_ops_digest();');
end $$;
