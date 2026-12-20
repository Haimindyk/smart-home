import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { as, db, householdSection, memberA, memberB, setupHousehold, userA, userB } from "./schema";

// memberA is the household admin here; memberB is not.
const kinds = async () => (await db.query<{ k: string; to: string }>("select body->>'kind' k, body->>'to_member_id' \"to\" from net.requests order by id")).rows;
let task = "";

beforeAll(async () => {
  await setupHousehold([
    "20261130090000_household_member_auth.sql",
    "20261130100000_task_reminders.sql",
    "20261202120000_flexible_reminders.sql",
    "20261202140000_reminder_proposals.sql",
  ]);
  await db.exec(`
    create function private.app_admin_ids() returns uuid[] language sql stable security definer set search_path = '' as $$
      select array['${memberA}'::uuid]; $$;
    create or replace function public.is_app_admin() returns boolean language sql stable security definer set search_path = '' as $$
      select coalesce(public.current_member_id() = any(private.app_admin_ids()), false); $$;
  `);
  await db.exec(readFileSync("supabase/migrations/20261222090000_admin_sets_reminders.sql", "utf8"));
  task = (await db.query<{ id: string }>("insert into public.tasks(section_id, title) values ($1, 'call the plumber') returning id", [householdSection])).rows[0].id;
});

afterAll(async () => {
  await db.close();
});

describe("the admin sets reminders for others", () => {
  it("lets the admin set an active reminder for another member, notifies them, and sends it when due", async () => {
    await as("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now() - interval '1 minute', 'active', $3)",
      [task, memberB, memberA]);
    expect((await kinds()).at(-1)).toEqual({ k: "reminder_set", to: memberB });
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_reminders() n")).rows;
    expect(n).toBe(1);
  });

  it("does not let a member who is not the admin set one for someone else", async () => {
    await expect(
      as("authenticated", userB,
        "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now(), 'active', $3)",
        [task, memberA, memberB]),
    ).rejects.toThrow(/row-level security/);
    // Suggesting still works.
    expect(await as("authenticated", userB,
      "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now() + interval '1 day', 'proposed', $3) returning id",
      [task, memberA, memberB])).toHaveLength(1);
  });

  it("keeps a reminder the admin set: the member cannot change or remove it, the admin can", async () => {
    const [{ id }] = await as<{ id: string }>("authenticated", userA,
      "insert into public.task_reminders(task_id, member_id, remind_at, status, proposed_by) values ($1, $2, now() + interval '2 days', 'active', $3) returning id",
      [task, memberB, memberA]);
    expect(await as("authenticated", userB, "select id from public.task_reminders where id = $1", [id])).toHaveLength(1);
    expect(await as("authenticated", userB, "delete from public.task_reminders where id = $1 returning id", [id])).toHaveLength(0);
    expect(await as("authenticated", userB, "update public.task_reminders set remind_at = now() + interval '9 days' where id = $1 returning id", [id])).toHaveLength(0);
    expect(await as("authenticated", userA, "update public.task_reminders set remind_at = now() + interval '3 days' where id = $1 returning id", [id])).toHaveLength(1);
    expect(await as("authenticated", userA, "delete from public.task_reminders where id = $1 returning id", [id])).toHaveLength(1);
  });

  it("still lets members manage their own reminders", async () => {
    const [{ id }] = await as<{ id: string }>("authenticated", userB,
      "insert into public.task_reminders(task_id, member_id, remind_at) values ($1, $2, now() + interval '1 day') returning id", [task, memberB]);
    expect(await as("authenticated", userB, "delete from public.task_reminders where id = $1 returning id", [id])).toHaveLength(1);
  });
});
