-- Renewals and recurring payments: car test, insurance, licence, passport, municipal tax, subscriptions.
-- A 'renewals' category holds one task per renewal: due_at is the next renewal date, price the amount, provider the
-- company, and the new repeat_months how often it comes back (1 = monthly, 12 = yearly; null = once). Renewing moves
-- due_at forward by repeat_months, and the reminders before the due date follow it (tasks_due_moves_reminders), so the
-- "a month before" and "a week before" reminders come back every period. Files on the task are the policy or licence.
alter table public.sections drop constraint if exists sections_kind_check;
alter table public.sections add constraint sections_kind_check
  check (kind in ('tasks', 'shopping', 'chores', 'info', 'medical', 'documents', 'renewals'));

alter table public.tasks add column if not exists repeat_months smallint;
alter table public.tasks drop constraint if exists tasks_repeat_months_range;
alter table public.tasks add constraint tasks_repeat_months_range check (repeat_months is null or repeat_months between 1 and 120);
