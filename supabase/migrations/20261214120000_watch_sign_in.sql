-- The Apple Watch app signs in by itself with the member's code (it no longer goes through the iPhone), so it gets
-- its own sign-in slot next to the iPhone app and the website: one watch per code, under the same rules.

alter table private.member_sign_ins drop constraint if exists member_sign_ins_platform_check;
alter table private.member_sign_ins add constraint member_sign_ins_platform_check check (platform in ('ios', 'web', 'watch'));

create or replace function public.pin_login_claim(p_member uuid, p_platform text, p_session uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid;
  v_previous uuid;
begin
  if p_platform not in ('ios', 'web', 'watch') then raise exception 'invalid_platform'; end if;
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
