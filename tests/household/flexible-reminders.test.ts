import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, householdSection, memberA, setupHousehold, userA } from "./schema";

const taskId = async (title: string) =>
  (await db.query<{ id: string }>("select id from public.tasks where title = $1", [title])).rows[0].id;
const reminders = async (task: string) =>
  (await db.query<{ remind_at: string; sent_at: string | null; repeat: string }>(
    "select remind_at::text, sent_at::text, repeat from public.task_reminders where task_id = $1 order by remind_at", [task])).rows;

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202120000_flexible_reminders.sql",
  ]);
  await db.query(
    "insert into public.tasks(section_id, title, due_at) values ($1, 'water plants', null), ($1, 'dentist', '2027-01-10 09:00+00')",
    [householdSection],
  );
});

afterAll(async () => {
  await db.close();
});

describe("flexible reminders", () => {
  it("allows several reminders on one task and moves a daily one to its next day after sending", async () => {
    const plants = await taskId("water plants");
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, repeat) values ($1, $2, now() - interval '25 hours', 'daily'), ($1, $2, now() + interval '3 days', 'weekly')",
      [plants, memberA]);
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(n).toBe(1);
    const rows = await reminders(plants);
    expect(rows).toHaveLength(2);
    expect(rows.every((r) => r.sent_at === null)).toBe(true);
    const [{ next }] = (await db.query<{ next: boolean }>(
      "select bool_and(remind_at > now() and remind_at < now() + interval '1 day') next from public.task_reminders where task_id = $1 and repeat = 'daily'", [plants])).rows;
    expect(next).toBe(true);
    const [{ again }] = (await db.query<{ again: number }>("select public.send_due_reminders() again")).rows;
    expect(again).toBe(0);
  });

  it("stops a repeating reminder once the task is done", async () => {
    const plants = await taskId("water plants");
    await db.query("update public.task_reminders set remind_at = now() - interval '1 minute' where task_id = $1 and repeat = 'daily'", [plants]);
    await db.query("update public.tasks set is_completed = true where id = $1", [plants]);
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(n).toBe(0);
  });

  it("keeps a before-due reminder tied to the due date", async () => {
    const dentist = await taskId("dentist");
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, before_due_minutes) values ($1, $2, now(), 1440)", [dentist, memberA]);
    expect((await reminders(dentist))[0].remind_at).toBe("2027-01-09 09:00:00+00");
    await db.query("update public.tasks set due_at = '2027-02-01 12:00+00' where id = $1", [dentist]);
    expect((await reminders(dentist))[0].remind_at).toBe("2027-01-31 12:00:00+00");
    await db.query("update public.tasks set due_at = null where id = $1", [dentist]);
    expect(await reminders(dentist)).toHaveLength(0);
    await expect(
      as("authenticated", userA, "insert into public.task_reminders(task_id, member_id, remind_at, before_due_minutes) values ($1, $2, now(), 60)", [dentist, memberA]),
    ).rejects.toThrow(/task_has_no_due_date/);
  });
});
