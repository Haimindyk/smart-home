import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, board, boardSection, db, householdSection, memberA, memberB, setupHousehold, stranger, userA, userB } from "./schema";

const memberC = "c0000000-0000-4000-8000-000000000003";
const taskId = async (title: string) => (await db.query<{ id: string }>("select id from public.tasks where title = $1", [title])).rows[0].id;
const pushes = async () =>
  (await db.query<{ body: { kind: string; recipient_ids: string[]; body: string; task_title: string } }>("select body from net.requests where body->>'kind' = 'comment' order by id")).rows.map((r) => r.body);

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202130000_task_comments.sql",
  ]);
  await db.query("insert into public.members(id, email, display_name) values ($1, 'c@kh.family', 'C')", [memberC]);
  await db.query(
    "insert into public.tasks(section_id, title, created_by, assignee_member_ids) values ($1, 'מרכך', $2, array[$3]::uuid[]), ($4, 'board secret', $2, array[$3, $5]::uuid[])",
    [householdSection, memberA, memberB, boardSection, memberC],
  );
  void board;
});

afterAll(async () => {
  await db.close();
});

describe("task chat", () => {
  it("sends a question to the assignee and the answer back to the asker", async () => {
    const softener = await taskId("מרכך");
    await as("authenticated", userA, "insert into public.task_comments(task_id, author_id, body) values ($1, $2, 'איזה מרכך?')", [softener, memberA]);
    await as("authenticated", userB, "insert into public.task_comments(task_id, author_id, body) values ($1, $2, 'הכחול')", [softener, memberB]);
    const sent = await pushes();
    expect(sent.map((p) => [p.body, p.recipient_ids])).toEqual([
      ["איזה מרכך?", [memberB]],
      ["הכחול", [memberA]],
    ]);
    expect(sent[0].task_title).toBe("מרכך");
    const thread = await as<{ body: string }>("authenticated", userB, "select body from public.task_comments where task_id = $1 order by created_at", [softener]);
    expect(thread.map((c) => c.body)).toEqual(["איזה מרכך?", "הכחול"]);
  });

  it("does not let anyone write as someone else, outsiders read, or non-members of a private board hear", async () => {
    const softener = await taskId("מרכך");
    await expect(
      as("authenticated", userA, "insert into public.task_comments(task_id, author_id, body) values ($1, $2, 'fake')", [softener, memberB]),
    ).rejects.toThrow(/row-level security/);
    expect(await as("authenticated", stranger, "select * from public.task_comments")).toHaveLength(0);
    await expect(as("anon", null, "select * from public.task_comments")).rejects.toThrow(/permission denied/);

    const secret = await taskId("board secret");
    const before = (await pushes()).length;
    await as("authenticated", userA, "insert into public.task_comments(task_id, author_id, body) values ($1, $2, 'שאלה')", [secret, memberA]);
    // B and C are assigned but not on the private board: nobody else may hear, so nothing is sent.
    expect((await pushes()).length).toBe(before);
    await expect(
      as("authenticated", userB, "insert into public.task_comments(task_id, author_id, body) values ($1, $2, 'x')", [secret, memberB]),
    ).rejects.toThrow(/row-level security/);
  });
});
