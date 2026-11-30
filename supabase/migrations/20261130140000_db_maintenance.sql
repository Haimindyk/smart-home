-- Database advisor findings that are safe to fix in place.

-- 1. Functions without a fixed search_path resolve names through the
--    caller's search_path. Pin them to public.
do $$
declare
  f text;
begin
  foreach f in array array[
    'public.complete_chore(uuid, uuid)', 'public.extract_links()',
    'public.family_event_next_occurrence(date, text, date)', 'public.log_activity()',
    'public.log_chore_completion()', 'public.reset_due_notified()',
    'public.restore_task(uuid)', 'public.restore_task(uuid, uuid)',
    'public.search_barcode_products(text, integer)', 'public.set_updated_at()',
    'public.soft_delete_task(uuid)', 'public.soft_delete_task(uuid, uuid)'
  ] loop
    if to_regprocedure(f) is not null then
      execute format('alter function %s set search_path = public', f);
    end if;
  end loop;
end;
$$;

-- 2. Indexes for foreign keys that had none: deleting a member, section or
--    board otherwise scans every referencing table, and RLS lookups by member
--    (board_members, push devices) use them.
do $$
declare
  spec text[];
begin
  foreach spec slice 1 in array array[
    ['private', 'health_ai_usage', 'owner_user_id'],
    ['private', 'wellness_ai_daily_usage', 'owner_user_id'],
    ['public', 'activity_log', 'actor_id'],
    ['public', 'activity_log_reactions', 'member_id'],
    ['public', 'apns_devices', 'member_id'],
    ['public', 'attachments', 'created_by'],
    ['public', 'barcode_products', 'created_by'],
    ['public', 'board_members', 'member_id'],
    ['public', 'boards', 'created_by'],
    ['public', 'chore_completions', 'completed_by'],
    ['public', 'chores', 'assignee_member_id'],
    ['public', 'chores', 'section_id'],
    ['public', 'chores', 'created_by'],
    ['public', 'chores', 'updated_by'],
    ['public', 'family_events', 'created_by'],
    ['public', 'family_events', 'updated_by'],
    ['public', 'push_subscriptions', 'member_id'],
    ['public', 'sections', 'created_by'],
    ['public', 'sections', 'updated_by'],
    ['public', 'tasks', 'assignee_member_id'],
    ['public', 'tasks', 'completed_by'],
    ['public', 'tasks', 'created_by'],
    ['public', 'tasks', 'updated_by'],
    ['public', 'wellness_plan_versions', 'job_id'],
    ['public', 'wellness_plan_versions', 'owner_user_id']
  ] loop
    if exists (
      select 1 from information_schema.columns
      where table_schema = spec[1] and table_name = spec[2] and column_name = spec[3]
    ) then
      execute format('create index if not exists %I on %I.%I (%I)',
        left(spec[2] || '_' || spec[3] || '_idx', 63), spec[1], spec[2], spec[3]);
    end if;
  end loop;
end;
$$;
