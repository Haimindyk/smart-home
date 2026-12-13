-- Security round 2: close gaps between household members, and stop the calendar feed being public.
--
-- 1. members: a member could change another member's name, emoji, colour or photo (the UPDATE policy only checked
--    that the caller is a member). Now only your own row.
-- 2. apns_devices / push_subscriptions: any member could read every device token and push endpoint, delete them
--    (silencing someone), or attach their own device to someone else's member id and receive that person's private
--    notifications. Now each member sees and manages only their own. A device that changes hands (sign out, another
--    code signs in) is handed over by registering it again: a trigger removes the previous owner's row.
-- 3. notification_prefs: own row only.
-- 4. activity_log: members could forge history entries in anyone's name (each insert also pushes a notification to
--    the whole household) and rewrite or delete history. Members now read the log and post broadcast messages as
--    themselves; the history rows written by triggers are written by the database itself.
--    Household broadcasts ("a message to the whole house") are the admin's, as the app and website already show them.
-- 5. Calendar feed: anyone who knew the project URL (it is in this public repository) could download the household
--    calendar, titles and notes included. The feed now needs a long random key, which only signed-in members can
--    read, and the household admin can replace it (which disconnects every calendar subscribed with the old link).

-- 6. Avatars: any member could overwrite or delete another member's profile photo. Each member now writes only in
--    their own folder (avatars/<member id>/...), which is where the app and the website already upload.

-- Whether the signed-in member is the household admin (for policies, and for the app to show admin-only actions).
create or replace function public.is_app_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_member_id() = any(private.app_admin_ids()), false);
$$;
revoke execute on function public.is_app_admin() from public, anon;
grant execute on function public.is_app_admin() to authenticated;

-- 1. members
drop policy if exists "members can update their own row" on public.members;
create policy "members can update their own row" on public.members
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- 2. push devices
create or replace function private.hand_over_push_device()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_table_name = 'apns_devices' then
    delete from public.apns_devices where token = new.token and member_id is distinct from new.member_id;
  else
    delete from public.push_subscriptions where endpoint = new.endpoint and member_id is distinct from new.member_id;
  end if;
  return new;
end;
$$;
revoke execute on function private.hand_over_push_device() from public, anon, authenticated;

drop trigger if exists apns_devices_hand_over on public.apns_devices;
create trigger apns_devices_hand_over before insert on public.apns_devices
  for each row execute function private.hand_over_push_device();
drop trigger if exists push_subscriptions_hand_over on public.push_subscriptions;
create trigger push_subscriptions_hand_over before insert on public.push_subscriptions
  for each row execute function private.hand_over_push_device();

drop policy if exists "members full access to apns_devices" on public.apns_devices;
create policy "members manage their own devices" on public.apns_devices
  for all to authenticated
  using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id());

drop policy if exists "members full access to push_subscriptions" on public.push_subscriptions;
create policy "members manage their own push subscriptions" on public.push_subscriptions
  for all to authenticated
  using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id());

-- 3. notification preferences
drop policy if exists "members full access to notification_prefs" on public.notification_prefs;
create policy "members manage their own notification preferences" on public.notification_prefs
  for all to authenticated
  using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id());

-- 4. activity log: the logging triggers write as the database, members only read and broadcast as themselves.
alter function public.log_activity() security definer;
alter function public.log_chore_completion() security definer;
alter function public.trim_activity_log() security definer;
revoke execute on function public.log_activity(), public.log_chore_completion(), public.trim_activity_log()
  from public, anon, authenticated;

drop policy if exists "members full access to activity_log" on public.activity_log;
create policy "members read the activity log" on public.activity_log
  for select to authenticated
  using (public.is_member());
create policy "members broadcast as themselves" on public.activity_log
  for insert to authenticated
  with check (
    public.is_member()
    and entity_type = 'broadcast'
    and action = 'message'
    and actor_id = public.current_member_id()
    and length(summary) between 1 and 500
    and public.is_app_admin()
  );
revoke update, delete, truncate on public.activity_log from anon, authenticated;

-- 5. calendar feed key
create table if not exists private.calendar_feed_key (
  singleton boolean primary key default true check (singleton),
  key text not null check (key ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now()
);
revoke all on private.calendar_feed_key from public, anon, authenticated;

create or replace function private.new_calendar_feed_key()
returns text
language sql
volatile
set search_path = ''
as $$
  select replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
$$;
revoke execute on function private.new_calendar_feed_key() from public, anon, authenticated;

insert into private.calendar_feed_key (key) values (private.new_calendar_feed_key()) on conflict do nothing;

-- The subscribe link's key, for signed-in members (the app and the website build the link with it).
create or replace function public.calendar_feed_key()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select k.key from private.calendar_feed_key k where public.is_member();
$$;
revoke execute on function public.calendar_feed_key() from public, anon;
grant execute on function public.calendar_feed_key() to authenticated;

-- A new key for the household (admin only): every calendar subscribed with the old link stops updating.
create or replace function public.rotate_calendar_feed_key()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
begin
  if not public.is_app_admin() then
    raise exception 'admin_only' using errcode = '42501';
  end if;
  update private.calendar_feed_key set key = private.new_calendar_feed_key(), created_at = now()
    returning key into v_key;
  return v_key;
end;
$$;
revoke execute on function public.rotate_calendar_feed_key() from public, anon;
grant execute on function public.rotate_calendar_feed_key() to authenticated;

-- Used by the calendar-feed function (service role) to check the key it was given.
create or replace function public.calendar_feed_key_valid(p_key text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(p_key ~ '^[0-9a-f]{64}$' and exists (select 1 from private.calendar_feed_key k where k.key = p_key), false);
$$;
revoke execute on function public.calendar_feed_key_valid(text) from public, anon, authenticated;
grant execute on function public.calendar_feed_key_valid(text) to service_role;

-- 6. avatars: write only in your own folder; everyone can still see every photo (public bucket).
drop policy if exists "members write avatars bucket" on storage.objects;
drop policy if exists "members update avatars bucket" on storage.objects;
drop policy if exists "members delete avatars bucket" on storage.objects;
create policy "members write their own avatar" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = public.current_member_id()::text);
create policy "members update their own avatar" on storage.objects
  for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = public.current_member_id()::text)
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = public.current_member_id()::text);
create policy "members delete their own avatar" on storage.objects
  for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = public.current_member_id()::text);
