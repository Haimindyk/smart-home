-- Crashes in the web app used to vanish in the user's browser. Signed-in
-- members' browsers now report them here (message, trimmed stack, page, app
-- release), rate-limited per user and kept for 30 days. Nothing reads them
-- from the client; inspect them with SQL (see docs/client-errors.md).
create table if not exists private.client_errors (
  id bigserial primary key,
  user_id uuid not null,
  member_id uuid,
  message text not null,
  stack text,
  url text,
  release text,
  user_agent text,
  created_at timestamptz not null default now()
);
create index if not exists client_errors_created_at_idx on private.client_errors(created_at);
create index if not exists client_errors_user_idx on private.client_errors(user_id, created_at);
revoke all on private.client_errors from public, anon, authenticated;

create or replace function public.report_client_error(
  p_message text,
  p_stack text default null,
  p_url text default null,
  p_release text default null,
  p_user_agent text default null
)
returns boolean
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null or coalesce(trim(p_message), '') = '' then
    return false;
  end if;
  -- At most 30 reports per user per hour: a render loop must not flood the table.
  if (select count(*) from private.client_errors
      where user_id = v_user and created_at > now() - interval '1 hour') >= 30 then
    return false;
  end if;
  insert into private.client_errors (user_id, member_id, message, stack, url, release, user_agent)
  values (v_user, public.current_member_id(), left(p_message, 1000), left(p_stack, 4000),
          left(p_url, 500), left(p_release, 100), left(p_user_agent, 300));
  delete from private.client_errors where created_at < now() - interval '30 days';
  return true;
end;
$$;
revoke execute on function public.report_client_error(text, text, text, text, text) from public, anon;
grant execute on function public.report_client_error(text, text, text, text, text) to authenticated;
