import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, boardSection, db, householdSection, memberA, memberB, setupHousehold, stranger, userA, userB } from "./schema";

const memberC = "c0000000-0000-4000-8000-000000000003";
const pushes = async () =>
  (await db.query<{ body: { recipient_ids: string[]; body: string; task_title: string; task_id: string | null; section_id: string | null } }>(
    "select body from net.requests where body->>'kind' = 'comment' order by id",
  )).rows.map((r) => r.body);

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202130000_task_comments.sql",
    "20261204100000_chat_recipients.sql",
  ]);
  await db.query("insert into public.members(id, email, display_name) values ($1, 'c@kh.family', 'C')", [memberC]);
  await db.exec("alter table public.sections add column if not exists emoji text");   // present in production, not in the stand-in schema
  await db.query("insert into public.tasks(section_id, title, created_by) values ($1, 'חשבון חשמל', $2)", [householdSection, memberA]);
});

afterAll(async () => {
  await db.close();
});

describe("conversations started from the + menu", () => {
  it("sends a category message to the picked members, and the answer back to the writer", async () => {
    await as("authenticated", userA, "insert into public.task_comments(section_id, author_id, body, mentions) values ($1, $2, 'מי קונה השבוע?', array[$3]::uuid[])", [householdSection, memberA, memberB]);
    await as("authenticated", userB, "insert into public.task_comments(section_id, author_id, body) values ($1, $2, 'אני')", [householdSection, memberB]);
    const sent = await pushes();
    expect(sent.map((p) => [p.body, p.recipient_ids, p.section_id, p.task_id])).toEqual([
      ["מי קונה השבוע?", [memberB], householdSection, null],
      ["אני", [memberA], householdSection, null],
    ]);
    const thread = await as<{ body: string }>("authenticated", userB, "select body from public.task_comments where section_id = $1 order by created_at", [householdSection]);
    expect(thread.map((c) => c.body)).toEqual(["מי קונה השבוע?", "אני"]);
  });

  it("adds the picked members to a task's own people", async () => {
    const before = (await pushes()).length;
    const task = (await db.query<{ id: string }>("select id from public.tasks where title = 'חשבון חשמל'")).rows[0].id;
    await as("authenticated", userB, "insert into public.task_comments(task_id, author_id, body, mentions) values ($1, $2, 'שולם?', array[$3]::uuid[])", [task, memberB, memberC]);
    const sent = (await pushes()).slice(before);
    expect(sent).toHaveLength(1);
    expect([...sent[0].recipient_ids].sort()).toEqual([memberA, memberC].sort());   // the creator, and C who was picked
    expect(sent[0].task_title).toBe("חשבון חשמל");
  });

  it("keeps one subject per message and private boards private", async () => {
    // Refused for members by the policy; even the database owner cannot store a message without exactly one subject.
    await expect(
      as("authenticated", userA, "insert into public.task_comments(author_id, body) values ($1, 'x')", [memberA]),
    ).rejects.toThrow(/row-level security/);
    await expect(db.query("insert into public.task_comments(author_id, body) values ($1, 'x')", [memberA])).rejects.toThrow(/task_comments_one_subject/);
    expect(await as("authenticated", stranger, "select * from public.task_comments")).toHaveLength(0);
    await expect(
      as("authenticated", userB, "insert into public.task_comments(section_id, author_id, body) values ($1, $2, 'x')", [boardSection, memberB]),
    ).rejects.toThrow(/row-level security/);
  });
});
