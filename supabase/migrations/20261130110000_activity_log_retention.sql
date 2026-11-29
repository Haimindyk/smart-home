-- History keeps 90 days instead of only the last 30 entries (a busy
-- afternoon of shopping used to push yesterday out of History). The newest
-- 200 entries are always kept, so a quiet household still sees something.
-- Deleted tasks themselves are kept as soft-deleted rows regardless; this only
-- trims the log of who did what.
create or replace function public.trim_activity_log()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  delete from public.activity_log
  where created_at < now() - interval '90 days'
    and seq <= coalesce((select seq from public.activity_log order by seq desc offset 200 limit 1), 0);
  return null;
end;
$$;

-- Trimming used to run after every single insert; once per statement is plenty.
drop trigger if exists activity_log_trim on public.activity_log;
create trigger activity_log_trim
  after insert on public.activity_log
  for each statement execute function public.trim_activity_log();

create index if not exists activity_log_created_at_idx on public.activity_log(created_at);
