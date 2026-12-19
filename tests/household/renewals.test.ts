import { readFileSync } from "node:fs";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, householdSection, memberA, setupHousehold, userA } from "./schema";

const renewalsSection = "50000000-0000-4000-8000-0000000000aa";

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202120000_flexible_reminders.sql",
    "20261219120000_task_reminders_all_day.sql",
  ]);
  // The harness's sections table has no kind; give it the one the real schema has, then apply the migration.
  await db.exec("alter table public.sections add column kind text not null default 'tasks'");
  await db.exec(readFileSync(new URL("../../supabase/migrations/20261220090000_renewals.sql", import.meta.url), "utf8"));
  await db.query("insert into public.sections(id, name, kind) values ($1, 'חידושים', 'renewals')", [renewalsSection]);
});

afterAll(async () => {
  await db.close();
});

describe("renewals", () => {
  it("accepts the renewals kind and rejects unknown kinds", async () => {
    expect((await db.query("select kind from public.sections where id = $1", [renewalsSection])).rows).toEqual([{ kind: "renewals" }]);
    await expect(db.query("insert into public.sections(id, name, kind) values (gen_random_uuid(), 'x', 'bogus')")).rejects.toThrow(/sections_kind_check/);
  });

  it("keeps repeat_months within 1..120", async () => {
    await db.query("insert into public.tasks(section_id, title, due_at, repeat_months) values ($1, 'ביטוח רכב', '2027-03-14 22:00+00', 12)", [renewalsSection]);
    await expect(db.query("insert into public.tasks(section_id, title, repeat_months) values ($1, 'bad', 0)", [renewalsSection])).rejects.toThrow(/tasks_repeat_months_range/);
    await expect(db.query("insert into public.tasks(section_id, title, repeat_months) values ($1, 'bad', 121)", [renewalsSection])).rejects.toThrow(/tasks_repeat_months_range/);
  });

  it("renewing moves the reminders a month and a week before to the next period, ready to fire again", async () => {
    const task = (await db.query<{ id: string }>("select id from public.tasks where title = 'ביטוח רכב'")).rows[0].id;
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, before_due_minutes) values ($1, $2, now(), 43200), ($1, $2, now(), 10080)", [task, memberA]);
    await db.query("update public.task_reminders set sent_at = now() where task_id = $1", [task]);
    // "חידשתי" in the app: the same local day, a year later (the app adds the months in the local calendar).
    await db.query("update public.tasks set due_at = due_at + make_interval(months => repeat_months) where id = $1", [task]);
    const rows = (await db.query<{ at: string; sent: string | null }>(
      "select remind_at::text at, sent_at::text sent from public.task_reminders where task_id = $1 order by remind_at", [task])).rows;
    // 09:00 Israel on 14/2/2028 and 8/3/2028 (30 and 7 days before 15/3/2028).
    expect(rows).toEqual([{ at: "2028-02-14 07:00:00+00", sent: null }, { at: "2028-03-08 07:00:00+00", sent: null }]);
  });
});
