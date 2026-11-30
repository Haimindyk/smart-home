import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, boardSection, db, householdSection, memberA, memberB, setupHousehold, stranger, userA, userB } from "./schema";

const taskId = async (title: string) =>
  (await db.query<{ id: string }>("select id from public.tasks where title = $1", [title])).rows[0].id;
const requests = async () =>
  (await db.query<{ body: { kind: string; member_id: string; title: string } }>("select body from net.requests order by id")).rows.map(
    (r) => r.body,
  );

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql", "20261130100000_task_reminders.sql"]);
  await db.query("insert into public.tasks(section_id, title) values ($1, 'call plumber'), ($1, 'done already')", [householdSection]);
});

afterAll(async () => {
  await db.close();
});

describe("remind me", () => {
  it("lets a member set, see and change only their own reminders", async () => {
    const milk = await taskId("milk");
    await as("authenticated", userA, "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now() + interval '1 hour')", [milk, memberA]);
    await expect(
      as("authenticated", userA, "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now())", [milk, memberB]),
    ).rejects.toThrow(/row-level security/);
    expect(await as("authenticated", userB, "select * from public.task_reminders")).toHaveLength(0);
    expect(await as("authenticated", userA, "select * from public.task_reminders")).toHaveLength(1);
    await expect(as("anon", null, "select * from public.task_reminders")).rejects.toThrow(/permission denied/);
    expect(await as("authenticated", stranger, "select * from public.task_reminders")).toHaveLength(0);
  });

  it("does not allow reminders on tasks the member cannot see", async () => {
    const secret = await taskId("secret gift");
    expect(boardSection).toBeTruthy();
    await expect(
      as("authenticated", userB, "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now())", [secret, memberB]),
    ).rejects.toThrow(/row-level security/);
  });

  it("delivers a due reminder once, only to its member, and skips finished tasks", async () => {
    const plumber = await taskId("call plumber");
    const done = await taskId("done already");
    await as("authenticated", userB, "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now() - interval '1 minute')", [plumber, memberB]);
    await as("authenticated", userB, "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now() - interval '1 minute')", [done, memberB]);
    await db.query("update public.tasks set is_completed = true where id = $1", [done]);

    await expect(as("authenticated", userB, "select public.send_due_reminders()")).rejects.toThrow(/permission denied/);
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(n).toBe(1);
    expect(await requests()).toEqual([
      expect.objectContaining({ kind: "reminder", member_id: memberB, title: "call plumber" }),
    ]);
    const [{ n: again }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(again).toBe(0);
    const pending = await db.query("select * from public.task_reminders where sent_at is null and remind_at <= now()");
    expect(pending.rows).toHaveLength(0);
  });

  it("makes a fired reminder pending again when it is rescheduled", async () => {
    const plumber = await taskId("call plumber");
    await as("authenticated", userB, "update public.task_reminders set remind_at = now() - interval '1 second' where task_id = $1", [plumber]);
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(n).toBe(1);
  });
});
