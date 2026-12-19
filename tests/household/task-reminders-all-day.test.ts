import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, householdSection, memberA, setupHousehold, userA } from "./schema";

const remindAt = async (task: string) =>
  (await db.query<{ at: string }>("select remind_at::text at from public.task_reminders where task_id = $1 order by remind_at", [task])).rows.map((r) => r.at);

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202120000_flexible_reminders.sql",
    "20261219120000_task_reminders_all_day.sql",
  ]);
  // Midnight in Israel (22:00 UTC the day before, in winter) is an all-day due date; 12:00 UTC has a time.
  await db.query(
    "insert into public.tasks(section_id, title, due_at) values ($1, 'all day', '2027-01-09 22:00+00'), ($1, 'timed', '2027-01-10 12:00+00')",
    [householdSection],
  );
});

afterAll(async () => {
  await db.close();
});

const id = async (title: string) => (await db.query<{ id: string }>("select id from public.tasks where title = $1", [title])).rows[0].id;

describe("reminders before an all-day due date", () => {
  it("count from 09:00 on the day, not midnight", async () => {
    const task = await id("all day");
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, before_due_minutes) values ($1, $2, now(), 0), ($1, $2, now(), 1440)", [task, memberA]);
    // 09:00 Israel = 07:00 UTC: on the day, and the day before.
    expect(await remindAt(task)).toEqual(["2027-01-09 07:00:00+00", "2027-01-10 07:00:00+00"]);
  });

  it("follow the due date when it moves, and keep a due time when there is one", async () => {
    const task = await id("all day");
    await db.query("update public.tasks set due_at = '2027-02-01 15:30+00' where id = $1", [task]);
    expect(await remindAt(task)).toEqual(["2027-01-31 15:30:00+00", "2027-02-01 15:30:00+00"]);
    const timed = await id("timed");
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, before_due_minutes) values ($1, $2, now(), 60)", [timed, memberA]);
    expect(await remindAt(timed)).toEqual(["2027-01-10 11:00:00+00"]);
  });
});
