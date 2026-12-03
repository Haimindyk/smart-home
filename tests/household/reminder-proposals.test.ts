import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, boardSection, db, householdSection, memberA, memberB, setupHousehold, userA, userB } from "./schema";

const taskId = async (title: string) => (await db.query<{ id: string }>("select id from public.tasks where title = $1", [title])).rows[0].id;
const kinds = async () => (await db.query<{ k: string; to: string }>("select body->>'kind' k, body->>'to_member_id' \"to\" from net.requests order by id")).rows;

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202120000_flexible_reminders.sql",
    "20261202140000_reminder_proposals.sql",
  ]);
  await db.query("insert into public.tasks(section_id, title) values ($1, 'take out trash'), ($2, 'board only')", [householdSection, boardSection]);
});

afterAll(async () => {
  await db.close();
});

describe("suggesting a reminder to someone else", () => {
  it("lets A suggest a reminder to B, notifies B, and only B can approve it", async () => {
    const trash = await taskId("take out trash");
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, repeat, status, proposed_by) values ($1, $2, now() - interval '1 minute', 'weekly', 'proposed', $3)",
      [trash, memberB, memberA]);
    expect((await kinds()).at(-1)).toEqual({ k: "reminder_proposal", to: memberB });

    // A suggestion is never sent as a reminder.
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(n).toBe(0);

    // A sees what they suggested but cannot approve it for B.
    expect(await as("authenticated", userA, "select * from public.task_reminders where member_id = $1", [memberB])).toHaveLength(1);
    const updatedByA = await as("authenticated", userA, "update public.task_reminders set status = 'active' where member_id = $1 returning id", [memberB]);
    expect(updatedByA).toHaveLength(0);

    await as("authenticated", userB, "update public.task_reminders set status = 'active' where member_id = $1", [memberB]);
    expect((await kinds()).at(-1)).toEqual({ k: "reminder_accepted", to: memberA });
    const [{ sent }] = (await db.query<{ sent: number }>("select public.send_due_reminders() sent")).rows;
    expect(sent).toBe(1);
  });

  it("does not let anyone create an active reminder for someone else or suggest one on a task they cannot see", async () => {
    const trash = await taskId("take out trash");
    await expect(
      as("authenticated", userA, "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now())", [trash, memberB]),
    ).rejects.toThrow(/row-level security/);
    await expect(
      as("authenticated", userA, "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now(), 'proposed', $3)", [trash, memberB, memberB]),
    ).rejects.toThrow(/row-level security/);
    // B is not on the private board, so A cannot suggest a reminder on its task to B.
    const secret = await taskId("board only");
    await expect(
      as("authenticated", userA, "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now(), 'proposed', $3)", [secret, memberB, memberA]),
    ).rejects.toThrow(/row-level security/);
  });

  it("lets B decline (delete) a suggestion and A withdraw one", async () => {
    const trash = await taskId("take out trash");
    const [{ id }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now() + interval '1 day', 'proposed', $3) returning id",
      [trash, memberB, memberA]);
    expect(await as("authenticated", userA, "delete from public.task_reminders where id = $1 returning id", [id])).toHaveLength(1);
    const [{ id: again }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now() + interval '1 day', 'proposed', $3) returning id",
      [trash, memberB, memberA]);
    expect(await as("authenticated", userB, "delete from public.task_reminders where id = $1 returning id", [again])).toHaveLength(1);
  });
});
