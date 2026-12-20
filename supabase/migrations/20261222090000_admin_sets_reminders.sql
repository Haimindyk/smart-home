-- The household admin can set a reminder for another member directly: it is active at once (no approval), the member
-- is told who set it, and only the admin can change or remove it. Everyone else still only suggests (status
-- 'proposed', see 20261202140000_reminder_proposals.sql).

-- Whether a member is the household admin (security definer: members cannot read the admin list itself).
create or replace function public.member_is_admin(p_member uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(p_member = any(private.app_admin_ids()), false);
$$;
revoke execute on function public.member_is_admin(uuid) from public, anon;
grant execute on function public.member_is_admin(uuid) to authenticated, service_role;

drop policy if exists "members add their own reminders or suggest one to someone else" on public.task_reminders;
create policy "members add their own reminders or suggest one to someone else" on public.task_reminders
  for insert with check (
    public.can_access_task(task_id)
    and (
      (member_id = public.current_member_id() and status = 'active' and proposed_by is null)
      or (proposed_by = public.current_member_id() and status = 'proposed' and member_id <> proposed_by
          and public.member_can_access_task(member_id, task_id))
      or (proposed_by = public.current_member_id() and status = 'active' and member_id <> proposed_by
          and public.is_app_admin() and public.member_can_access_task(member_id, task_id))
    )
  );

-- A reminder the admin set stays with the admin: the member cannot change or remove it, the admin can.
drop policy if exists "members see their reminders and the ones they suggested" on public.task_reminders;
create policy "members see their reminders and the ones they suggested" on public.task_reminders
  for select using (member_id = public.current_member_id() or proposed_by = public.current_member_id());
drop policy if exists "members change their own reminders" on public.task_reminders;
create policy "members change their own reminders" on public.task_reminders
  for update using (
    (member_id = public.current_member_id()
      and not (status = 'active' and proposed_by is not null and public.member_is_admin(proposed_by)))
    or (proposed_by = public.current_member_id() and status = 'active' and public.is_app_admin())
  )
  with check (
    (member_id = public.current_member_id()
      and not (status = 'active' and proposed_by is not null and public.member_is_admin(proposed_by)))
    or (proposed_by = public.current_member_id() and status = 'active' and public.is_app_admin())
  );
drop policy if exists "members remove their reminders or withdraw a suggestion" on public.task_reminders;
create policy "members remove their reminders or withdraw a suggestion" on public.task_reminders
  for delete using (
    (member_id = public.current_member_id()
      and not (status = 'active' and proposed_by is not null and public.member_is_admin(proposed_by)))
    or (proposed_by = public.current_member_id() and (status = 'proposed' or public.is_app_admin()))
  );

-- Tell the member at once that the admin set them a reminder (as for a suggestion, with its own wording).
create or replace function public.notify_reminder_proposal()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_secret text;
  v_task record;
  v_kind text;
  v_to uuid;
begin
  if tg_op = 'INSERT' and new.status = 'proposed' then
    v_kind := 'reminder_proposal'; v_to := new.member_id;
  elsif tg_op = 'INSERT' and new.status = 'active' and new.proposed_by is not null and new.proposed_by <> new.member_id then
    v_kind := 'reminder_set'; v_to := new.member_id;
  elsif tg_op = 'UPDATE' and old.status = 'proposed' and new.status = 'active' and new.proposed_by is not null then
    v_kind := 'reminder_accepted'; v_to := new.proposed_by;
  else
    return null;
  end if;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'push_trigger_secret';
  if v_secret is null then
    return null;
  end if;
  select title, emoji, due_at into v_task from public.tasks where id = new.task_id;
  perform net.http_post(
    url := 'https://ogoxwhebqxjligxeqnqd.functions.supabase.co/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_secret),
    body := jsonb_build_object(
      'kind', v_kind, 'reminder_id', new.id, 'to_member_id', v_to, 'member_id', new.member_id,
      'proposed_by', new.proposed_by, 'task_id', new.task_id, 'title', v_task.title, 'emoji', v_task.emoji,
      'due_at', v_task.due_at, 'remind_at', new.remind_at, 'repeat', new.repeat, 'before_due_minutes', new.before_due_minutes)
  );
  return null;
end;
$$;
revoke execute on function public.notify_reminder_proposal() from public, anon, authenticated;
