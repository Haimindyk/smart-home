-- Personal categories: a section only its owner sees. Sections already
-- support private boards (sections.board_id + board_members + RLS through
-- can_access_board); each member now gets one personal board, created on
-- first use, that holds their personal sections. Activity in boards is not
-- logged or pushed (log_activity skips board sections) and the public
-- calendar feed leaves boards out, so personal items stay personal.
alter table public.boards add column if not exists personal_member_id uuid unique references public.members(id) on delete cascade;

create or replace function public.my_personal_board()
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member uuid := public.current_member_id();
  v_board uuid;
begin
  if v_member is null then
    raise exception 'unauthorized' using errcode = '42501';
  end if;
  select id into v_board from public.boards where personal_member_id = v_member;
  if v_board is null then
    insert into public.boards (name, emoji, created_by, personal_member_id)
    values ('אישי', '🔒', v_member, v_member)
    on conflict (personal_member_id) do nothing
    returning id into v_board;
    if v_board is null then
      select id into v_board from public.boards where personal_member_id = v_member;
    end if;
    insert into public.board_members (board_id, member_id) values (v_board, v_member) on conflict do nothing;
  end if;
  return v_board;
end;
$$;
revoke execute on function public.my_personal_board() from public, anon;
grant execute on function public.my_personal_board() to authenticated, service_role;
