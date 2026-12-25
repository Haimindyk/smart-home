import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { as, db, householdSection, memberA, memberB, setupHousehold, userA } from "./schema";

const israel = (iso: string) => db.query<{ t: string }>("select to_char($1::timestamptz at time zone 'Asia/Jerusalem', 'YYYY-MM-DD HH24:MI') t", [iso]);
const local = async (sql: string, params: unknown[] = []) => (await db.query<{ t: string }>(`select to_char((${sql}) at time zone 'Asia/Jerusalem', 'YYYY-MM-DD HH24:MI') t`, params)).rows[0].t;
const copies = (id: string) => db.query<{ id: string; due: string; title: string; deleted: boolean }>(
  "select id, to_char(due_at at time zone 'Asia/Jerusalem', 'YYYY-MM-DD HH24:MI') due, title, deleted_at is not null deleted from public.tasks where recurred_from = $1", [id]);

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202120000_flexible_reminders.sql",
    "20261202140000_reminder_proposals.sql",
    "20261219120000_task_reminders_all_day.sql",
  ]);
  await db.exec(`
    alter table public.tasks add column parent_task_id uuid, add column position text default 'a', add column priority smallint,
      add column recurrence jsonb, add column tags text[] default '{}', add column assignee_member_id uuid,
      add column assignee_kind text default 'unassigned', add column completed_at timestamptz, add column completed_by uuid,
      add column quantity numeric, add column unit text, add column price numeric, add column currency text, add column brand text,
      add column image_url text, add column provider text, add column location text, add column updated_by uuid,
      add column created_at timestamptz default now();
    create function private.app_admin_ids() returns uuid[] language sql stable security definer set search_path = '' as $$
      select array['${memberA}'::uuid]; $$;
    create or replace function public.is_app_admin() returns boolean language sql stable security definer set search_path = '' as $$
      select coalesce(public.current_member_id() = any(private.app_admin_ids()), false); $$;
  `);
  await db.exec(readFileSync("supabase/migrations/20261222090000_admin_sets_reminders.sql", "utf8"));
  await db.exec(readFileSync("supabase/migrations/20261226090000_recurring_tasks.sql", "utf8"));
});

afterAll(async () => {
  await db.close();
});

describe("next due date", () => {
  it("keeps the time of day and the day of the month, in Israel time", async () => {
    expect(await local("public.task_next_due('2026-12-28 08:30+02', '{\"freq\":\"weekly\"}', '2026-12-28 09:00+02')")).toBe("2027-01-04 08:30");
    expect(await local("public.task_next_due('2027-01-31 00:00+02', '{\"freq\":\"monthly\"}', '2027-01-31 12:00+02')")).toBe("2027-02-28 00:00");
    expect(await local("public.task_next_due('2027-01-31 00:00+02', '{\"freq\":\"monthly\"}', '2027-03-01 00:00+02')")).toBe("2027-03-31 00:00");
    expect(await local("public.task_next_due('2027-03-20 18:00+02', '{\"freq\":\"daily\",\"interval\":7}', '2027-03-21 00:00+02')")).toBe("2027-03-27 18:00");
    // Across the change to summer time the local hour stays 18:00.
    expect(await local("public.task_next_due('2027-03-20 18:00+02', '{\"freq\":\"weekly\"}', '2027-03-21 00:00+02')")).toBe("2027-03-27 18:00");
    expect((await israel("2027-03-27T15:00:00Z")).rows[0].t).toBe("2027-03-27 18:00");
  });

  it("skips to the first time after now when it is late, and refuses unknown rules", async () => {
    expect(await local("public.task_next_due('2026-01-05 10:00+02', '{\"freq\":\"weekly\"}', '2026-01-21 12:00+02')")).toBe("2026-01-26 10:00");
    expect((await db.query("select public.task_next_due(now(), '{\"freq\":\"hourly\"}', now()) t")).rows[0]).toEqual({ t: null });
    await expect(db.query("insert into public.tasks(section_id, title, recurrence) values ($1, 'x', '{\"freq\":\"hourly\"}')", [householdSection])).rejects.toThrow(/tasks_recurrence_shape/);
    await expect(db.query("insert into public.tasks(section_id, title, recurrence) values ($1, 'x', '{\"freq\":\"daily\",\"interval\":0}')", [householdSection])).rejects.toThrow(/tasks_recurrence_shape/);
  });
});

describe("completing a recurring task", () => {
  it("creates the next time once, with its before-due reminders and no reminder push", async () => {
    const due = new Date(Date.now() + 3 * 86400_000).toISOString();
    const [{ id }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.tasks(section_id, title, due_at, recurrence, assignee_member_ids, location) values ($1, 'take out the bins', $2, '{\"freq\":\"weekly\"}', $3, 'הבית') returning id",
      [householdSection, due, [memberB]]);
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, before_due_minutes, status, proposed_by) values ($1, $2, now(), 60, 'active', $3)",
      [id, memberB, memberA]);
    const pushesBefore = (await db.query<{ n: number }>("select count(*)::int n from net.requests")).rows[0].n;

    await as("authenticated", userA, "update public.tasks set is_completed = true, completed_by = $2 where id = $1", [id, memberA]);
    const next = (await copies(id)).rows;
    expect(next).toHaveLength(1);
    expect(next[0].title).toBe("take out the bins");
    expect(next[0].due).toBe(await local("$1::timestamptz + interval '7 days'", [due]));
    const copy = (await db.query<{ m: string[]; loc: string; rule: unknown; done: boolean }>(
      "select assignee_member_ids m, location loc, recurrence rule, is_completed done from public.tasks where id = $1", [next[0].id])).rows[0];
    expect(copy).toEqual({ m: [memberB], loc: "הבית", rule: { freq: "weekly" }, done: false });
    const reminders = (await db.query<{ minutes: number; who: string; at: string }>(
      "select before_due_minutes minutes, member_id who, to_char(remind_at at time zone 'Asia/Jerusalem', 'YYYY-MM-DD HH24:MI') at from public.task_reminders where task_id = $1", [next[0].id])).rows;
    expect(reminders).toEqual([{ minutes: 60, who: memberB, at: await local("$1::timestamptz + interval '7 days' - interval '60 minutes'", [due]) }]);
    expect((await db.query<{ n: number }>("select count(*)::int n from net.requests")).rows[0].n).toBe(pushesBefore);

    // Completing it again (an echo from another device) does not add a second copy.
    await as("authenticated", userA, "update public.tasks set is_completed = false where id = $1", [id]);
    await as("authenticated", userA, "update public.tasks set is_completed = true where id = $1", [id]);
    expect((await copies(id)).rows.filter((c) => !c.deleted)).toHaveLength(1);
  });

  it("removes the untouched next time when the task is unchecked, but keeps one someone edited", async () => {
    const [{ id }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.tasks(section_id, title, due_at, recurrence) values ($1, 'water the plants', now() + interval '1 day', '{\"freq\":\"daily\",\"interval\":2}') returning id",
      [householdSection]);
    await as("authenticated", userA, "update public.tasks set is_completed = true where id = $1", [id]);
    expect((await copies(id)).rows.filter((c) => !c.deleted)).toHaveLength(1);
    await as("authenticated", userA, "update public.tasks set is_completed = false where id = $1", [id]);
    expect((await copies(id)).rows.filter((c) => !c.deleted)).toHaveLength(0);

    await as("authenticated", userA, "update public.tasks set is_completed = true where id = $1", [id]);
    const [copy] = (await copies(id)).rows.filter((c) => !c.deleted);
    await db.query("update public.tasks set title = 'water the plants and herbs', updated_at = now() + interval '1 second' where id = $1", [copy.id]);
    await as("authenticated", userA, "update public.tasks set is_completed = false where id = $1", [id]);
    expect((await copies(id)).rows.filter((c) => !c.deleted).map((c) => c.title)).toEqual(["water the plants and herbs"]);
  });

  it("brings the checklist back unticked, and removes it with the untouched next time", async () => {
    const [{ id }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.tasks(section_id, title, due_at, recurrence) values ($1, 'weekly clean', now() + interval '2 days', '{\"freq\":\"weekly\"}') returning id",
      [householdSection]);
    await db.query("insert into public.tasks(section_id, parent_task_id, title, is_completed, completed_at) values ($1, $2, 'kitchen', true, now()), ($1, $2, 'bathroom', false, null)", [householdSection, id]);
    await as("authenticated", userA, "update public.tasks set is_completed = true where id = $1", [id]);
    const [copy] = (await copies(id)).rows;
    const items = (await db.query<{ title: string; done: boolean }>(
      "select title, is_completed done from public.tasks where parent_task_id = $1 and deleted_at is null order by title", [copy.id])).rows;
    expect(items).toEqual([{ title: "bathroom", done: false }, { title: "kitchen", done: false }]);
    await as("authenticated", userA, "update public.tasks set is_completed = false where id = $1", [id]);
    expect((await db.query("select id from public.tasks where parent_task_id = $1 and deleted_at is null", [copy.id])).rows).toHaveLength(0);
  });

  it("does nothing for tasks without a rule or without a due date", async () => {
    const [{ id: plain }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.tasks(section_id, title, due_at) values ($1, 'once', now()) returning id", [householdSection]);
    const [{ id: undated }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.tasks(section_id, title, recurrence) values ($1, 'someday', '{\"freq\":\"weekly\"}') returning id", [householdSection]);
    await as("authenticated", userA, "update public.tasks set is_completed = true where id = any($1)", [[plain, undated]]);
    expect((await copies(plain)).rows).toHaveLength(0);
    expect((await copies(undated)).rows).toHaveLength(0);
  });
});
