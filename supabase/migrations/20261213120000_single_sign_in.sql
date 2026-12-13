-- One sign-in per personal code: each member may be signed in on one iPhone app and one website at a time.
-- pin-login refuses a code whose slot for that kind of client is held by a live sign-in; only the household
-- admin (private.app_admin_ids()) can free it early, from the members screen. A sign-in unused for 30 days
-- is no longer live, so a lost phone frees its code by itself.
--
-- Liveness comes from auth.sessions: signing out deletes the session, and a session counts as used whenever
-- its tokens are refreshed (refreshed_at / updated_at).

create table if not exists private.member_sign_ins (
  member_id uuid not null references public.members(id) on delete cascade,
  platform text not null check (platform in ('ios', 'web')),
  session_id uuid not null,
  claimed_at timestamptz not null default now(),
  primary key (member_id, platform)
);
revoke all on private.member_sign_ins from public, anon, authenticated;

-- Is this auth session still a live sign-in?
create or replace function private.sign_in_is_live(p_session uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from auth.sessions s
    where s.id = p_session
      and (s.not_after is null or s.not_after > now())
      and greatest(s.created_at, s.updated_at, s.refreshed_at::timestamptz) > now() - interval '30 days'
  );
$$;
revoke all on function private.sign_in_is_live(uuid) from public, anon, authenticated;

-- For pin-login (service role): is this member's slot for this client taken by a live sign-in?
create or replace function public.pin_login_slot_taken(p_member uuid, p_platform text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from private.member_sign_ins m
    where m.member_id = p_member and m.platform = p_platform and private.sign_in_is_live(m.session_id)
  );
$$;
revoke all on function public.pin_login_slot_taken(uuid, text) from public, anon, authenticated;
grant execute on function public.pin_login_slot_taken(uuid, text) to service_role;

-- For pin-login (service role): the new sign-in takes the slot. A previous holder (unused for 30 days) is ended,
-- so a phone found again later is signed out instead of sharing the code.
create or replace function public.pin_login_claim(p_member uuid, p_platform text, p_session uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid;
  v_previous uuid;
begin
  if p_platform not in ('ios', 'web') then raise exception 'invalid_platform'; end if;
  select user_id into v_user from public.members where id = p_member;
  if v_user is null or not exists (select 1 from auth.sessions where id = p_session and user_id = v_user) then
    raise exception 'invalid_session';
  end if;
  select session_id into v_previous from private.member_sign_ins where member_id = p_member and platform = p_platform for update;
  if v_previous is not null and v_previous <> p_session then
    delete from auth.sessions where id = v_previous and user_id = v_user;
  end if;
  insert into private.member_sign_ins (member_id, platform, session_id, claimed_at)
  values (p_member, p_platform, p_session, now())
  on conflict (member_id, platform) do update set session_id = excluded.session_id, claimed_at = excluded.claimed_at;
end;
$$;
revoke all on function public.pin_login_claim(uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.pin_login_claim(uuid, text, uuid) to service_role;

-- For health-account (service role), admin only: who is signed in where, and when it was last used.
create or replace function public.member_sign_in_status(p_actor uuid)
returns table (member_id uuid, platform text, last_used timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (p_actor = any(private.app_admin_ids())) then raise exception 'admin_only'; end if;
  return query
    select m.member_id, m.platform, greatest(s.created_at, s.updated_at, s.refreshed_at::timestamptz)
    from private.member_sign_ins m join auth.sessions s on s.id = m.session_id
    where private.sign_in_is_live(m.session_id);
end;
$$;
revoke all on function public.member_sign_in_status(uuid) from public, anon, authenticated;
grant execute on function public.member_sign_in_status(uuid) to service_role;

-- For health-account (service role), admin only: end every sign-in of a member (all devices), freeing the code.
create or replace function public.admin_disconnect_member(p_actor uuid, p_member uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid;
  v_count integer;
begin
  if not (p_actor = any(private.app_admin_ids())) then raise exception 'admin_only'; end if;
  select user_id into v_user from public.members where id = p_member;
  delete from private.member_sign_ins where member_id = p_member;
  if v_user is null then return 0; end if;
  delete from auth.sessions where user_id = v_user;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.admin_disconnect_member(uuid, uuid) from public, anon, authenticated;
grant execute on function public.admin_disconnect_member(uuid, uuid) to service_role;

-- Existing sign-ins. A session's user agent is the client's once its tokens have been refreshed (pin-login itself
-- creates it from the server). Per member and client, the most recently used live sign-in keeps the slot; other
-- live sign-ins on the same kind of client end, so the rule holds from now on. Sessions never used since pin-login
-- created them more than a day ago end too: their client is unknown, and it signs in again with the code.
with classified as (
  select mb.id as member_id, s.id as session_id, s.user_id,
         case when s.user_agent ilike 'Mozilla%' then 'web'
              when s.user_agent ilike '%CFNetwork%' or s.user_agent ilike '%Darwin%' then 'ios' end as platform,
         greatest(s.created_at, s.updated_at, s.refreshed_at::timestamptz) as last_used,
         s.created_at
  from auth.sessions s join public.members mb on mb.user_id = s.user_id
  where private.sign_in_is_live(s.id)
), ranked as (
  select *, row_number() over (partition by member_id, platform order by last_used desc) as n from classified where platform is not null
)
insert into private.member_sign_ins (member_id, platform, session_id, claimed_at)
select member_id, platform, session_id, now() from ranked where n = 1
on conflict (member_id, platform) do nothing;

delete from auth.sessions s
using public.members mb
where mb.user_id = s.user_id
  and not exists (select 1 from private.member_sign_ins m where m.session_id = s.id)
  and (
    s.user_agent ilike 'Mozilla%' or s.user_agent ilike '%CFNetwork%' or s.user_agent ilike '%Darwin%'
    or s.created_at < now() - interval '1 day'
  );
