-- "Remind me": a member asks to be reminded about a task at a time they pick.
--
-- This keeps the household rule from 0031 (notifications come only from
-- people): nothing is scheduled by the system or the assistant. The member
-- sets the reminder themselves, and it is delivered only to them, once.

create table if not exists public.task_reminders (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  member_id uuid not null references public.members(id) on delete cascade,
  remind_at timestamptz not null,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  unique (task_id, member_id)
);
create index if not exists task_reminders_due_idx on public.task_reminders(remind_at) where sent_at is null;
create index if not exists task_reminders_member_idx on public.task_reminders(member_id);

alter table public.task_reminders enable row level security;
revoke all on public.task_reminders from anon;
grant select, insert, update, delete on public.task_reminders to authenticated;

-- Whether the signed-in member can see a task. False for an unknown task: a
-- plain subquery would run under the caller's RLS, return no section for a
-- task they cannot see, and can_access_section(null) means "household".
create or replace function public.can_access_task(p_task_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select public.can_access_section(section_id) from public.tasks where id = p_task_id), false);
$$;
revoke execute on function public.can_access_task(uuid) from public, anon;
grant execute on function public.can_access_task(uuid) to authenticated, service_role;

-- Each member manages only their own reminders, on tasks they can see.
create policy "members manage their own reminders" on public.task_reminders
  for all using (member_id = public.current_member_id())
  with check (member_id = public.current_member_id() and public.can_access_task(task_id));

-- Rescheduling a reminder that already fired makes it pending again.
create or replace function public.task_reminders_reset_sent()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.remind_at is distinct from old.remind_at then
    new.sent_at := null;
  end if;
  return new;
end;
$$;
drop trigger if exists task_reminders_reset_sent on public.task_reminders;
create trigger task_reminders_reset_sent before update on public.task_reminders
  for each row execute function public.task_reminders_reset_sent();

-- Runs every minute: hands each due reminder to send-push (same shared
-- secret as notify_push) and marks it sent, so it fires once. Reminders for
-- tasks that were completed or deleted meanwhile are closed without a push.
create or replace function public.send_due_reminders()
returns integer
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret text;
  v_count integer := 0;
  r record;
begin
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_trigger_secret';
  if v_secret is null then
    return 0;
  end if;

  update public.task_reminders tr set sent_at = now()
  from public.tasks t
  where t.id = tr.task_id and tr.sent_at is null and tr.remind_at <= now()
    and (t.deleted_at is not null or t.is_completed);

  for r in
    update public.task_reminders tr set sent_at = now()
    from public.tasks t
    where tr.id in (
      select id from public.task_reminders
      where sent_at is null and remind_at <= now()
      order by remind_at
      limit 100
      for update skip locked
    )
      and t.id = tr.task_id
    returning tr.id, tr.member_id, tr.task_id, t.title, t.emoji
  loop
    perform net.http_post(
      url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
      body := jsonb_build_object(
        'kind', 'reminder', 'reminder_id', r.id, 'member_id', r.member_id,
        'task_id', r.task_id, 'title', r.title, 'emoji', r.emoji)
    );
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke execute on function public.send_due_reminders() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('send-task-reminders', '* * * * *', 'select public.send_due_reminders()');
  end if;
end;
$$;
