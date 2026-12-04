import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, householdSection, memberA, memberB, setupHousehold, userA, userB } from "./schema";

const memberC = "c0000000-0000-4000-8000-000000000003";
const recipientsOf = async (body: string) =>
  (await db.query<{ ids: string[] }>(
    "select body->'recipient_ids' as ids from net.requests where body->>'kind' = 'comment' and body->>'body' = $1",
    [body],
  )).rows[0]?.ids;

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202130000_task_comments.sql",
    "20261204100000_chat_recipients.sql",
  ]);
  await db.exec(`
    alter table public.sections add column if not exists emoji text;
    create table public.chores(id uuid primary key default gen_random_uuid(), title text, assignee_member_ids uuid[] not null default '{}');
  `);
  await db.exec((await import("node:fs")).readFileSync(new URL("../../supabase/migrations/20261204120000_reports_blocks_account_deletion.sql", import.meta.url), "utf8"));
  await db.query("insert into public.members(id, email, display_name) values ($1, 'c@kh.family', 'C')", [memberC]);
});

afterAll(async () => {
  await db.close();
});

describe("blocking a member", () => {
  it("stops notifications from the blocked member, only for the blocker", async () => {
    await as("authenticated", userB, "insert into public.member_blocks(blocker_id, blocked_id) values ($1, $2)", [memberB, memberA]);
    await as("authenticated", userA, "insert into public.task_comments(section_id, author_id, body, mentions) values ($1, $2, 'שלום לכולם', array[$3, $4]::uuid[])", [householdSection, memberA, memberB, memberC]);
    expect(await recipientsOf("שלום לכולם")).toEqual([memberC]);
  });

  it("cannot be created or read on someone else's behalf", async () => {
    await expect(as("authenticated", userA, "insert into public.member_blocks(blocker_id, blocked_id) values ($1, $2)", [memberB, memberC])).rejects.toThrow();
    const seen = await as<{ blocked_id: string }>("authenticated", userA, "select blocked_id from public.member_blocks");
    expect(seen).toEqual([]);
  });

  it("can be lifted by the blocker", async () => {
    await as("authenticated", userB, "delete from public.member_blocks where blocker_id = $1 and blocked_id = $2", [memberB, memberA]);
    await as("authenticated", userA, "insert into public.task_comments(section_id, author_id, body, mentions) values ($1, $2, 'שוב שלום', array[$3]::uuid[])", [householdSection, memberA, memberB]);
    expect(await recipientsOf("שוב שלום")).toContain(memberB);
  });
});

describe("reporting a message", () => {
  it("is filed as yourself and kept private from other members", async () => {
    const [{ id }] = (await db.query<{ id: string }>("select id from public.task_comments where body = 'שלום לכולם'")).rows;
    await as("authenticated", userB, "insert into public.content_reports(reporter_id, comment_id, reported_member_id, body_snapshot) values ($1, $2, $3, 'שלום לכולם')", [memberB, id, memberA]);
    await expect(as("authenticated", userB, "insert into public.content_reports(reporter_id, comment_id) values ($1, $2)", [memberA, id])).rejects.toThrow();
    expect(await as("authenticated", userA, "select id from public.content_reports")).toEqual([]);
    expect((await as("authenticated", userB, "select id from public.content_reports")).length).toBe(1);
  });
});

describe("deleting an account", () => {
  it("removes the member and their messages, and leaves shared tasks unassigned from them", async () => {
    await db.query("insert into public.tasks(section_id, title, assignee_member_ids) values ($1, 'לתקן ברז', array[$2, $3]::uuid[])", [householdSection, memberA, memberC]);
    await db.query("insert into public.task_comments(section_id, author_id, body) values ($1, $2, 'הודעה של C')", [householdSection, memberC]);
    await db.query("insert into public.member_blocks(blocker_id, blocked_id) values ($1, $2)", [memberC, memberA]);
    await db.query("select public.delete_member_account($1)", [memberC]);
    expect((await db.query("select 1 from public.members where id = $1", [memberC])).rows).toEqual([]);
    expect((await db.query("select 1 from public.task_comments where author_id = $1", [memberC])).rows).toEqual([]);
    expect((await db.query("select 1 from public.member_blocks where blocker_id = $1", [memberC])).rows).toEqual([]);
    const [task] = (await db.query<{ assignee_member_ids: string[] }>("select assignee_member_ids from public.tasks where title = 'לתקן ברז'")).rows;
    expect(task.assignee_member_ids).toEqual([memberA]);
  });

  it("is not callable by members", async () => {
    await expect(as("authenticated", userA, "select public.delete_member_account($1)", [memberB])).rejects.toThrow();
  });
});
