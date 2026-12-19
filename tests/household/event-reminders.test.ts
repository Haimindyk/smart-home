import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { as, db, memberA, memberB, setupHousehold, userA, userB } from "./schema";

const migration = (name: string) => readFileSync(new URL(`../../supabase/migrations/${name}`, import.meta.url), "utf8");
const event = "e1000000-0000-4000-8000-000000000001";
const birthday = "e1000000-0000-4000-8000-000000000002";

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql"]);
  await db.exec("alter table public.sections add column if not exists kind text not null default 'tasks'");
  await db.exec(migration("20261216150000_event_time_location_participants.sql"));
  await db.exec(migration("20261218090000_event_reminders.sql"));
  // Tomorrow at 19:30 Israel time, and a yearly birthday whose date this year already passed.
  await db.exec(`
    insert into public.family_events(id, title, event_date, start_time) values
      ('${event}', 'Dinner', (now() at time zone 'Asia/Jerusalem')::date + 1, '19:30');
    insert into public.family_events(id, title, event_date, recurrence) values
      ('${birthday}', 'Birthday', (now() at time zone 'Asia/Jerusalem')::date - 400, 'yearly');`);
});

afterAll(async () => {
  await db.close();
});

const remindAt = async (id: string) =>
  (await db.query<{ at: Date | null }>(`select remind_at at from public.event_reminders where event_id = $1 and member_id = $2`, [id, memberA])).rows[0]?.at;

describe("event reminders", () => {
  it("computes the time from the event and follows it when the event moves", async () => {
    await as("authenticated", userA, `insert into public.event_reminders(event_id, member_id, minutes_before) values ($1, $2, 60)`, [event, memberA]);
    const [{ expected }] = (await db.query<{ expected: Date }>(
      `select (((now() at time zone 'Asia/Jerusalem')::date + 1 + time '19:30') at time zone 'Asia/Jerusalem') - interval '60 minutes' expected`)).rows;
    expect((await remindAt(event))?.toISOString()).toBe(expected.toISOString());
    await db.exec(`update public.family_events set start_time = '20:30' where id = '${event}'`);
    expect((await remindAt(event))!.getTime() - expected.getTime()).toBe(3600_000);
  });

  it("reminds a yearly event on its next occurrence", async () => {
    await as("authenticated", userA, `insert into public.event_reminders(event_id, member_id, minutes_before) values ($1, $2, 1440)`, [birthday, memberA]);
    const at = await remindAt(birthday);
    expect(at!.getTime()).toBeGreaterThan(Date.now());
    expect(at!.getTime() - Date.now()).toBeLessThan(366 * 86_400_000);
    // When it is sent, the push names this year's day, not the first year's.
    await db.exec(`update public.event_reminders set remind_at = now() - interval '1 minute' where event_id = '${birthday}'`);
    await db.query("select public.send_due_event_reminders()");
    const sent = (await db.query<{ body: { event_date: string } }>("select body from net.requests order by id desc limit 1")).rows[0].body;
    const [{ today }] = (await db.query<{ today: string }>("select ((now() at time zone 'Asia/Jerusalem') + interval '1 day')::date::text today")).rows;
    expect(sent.event_date).toBe(today);
    expect((await remindAt(birthday))!.getTime()).toBeGreaterThan(Date.now());
  });

  it("keeps each member's reminders to themselves and sends due ones once", async () => {
    await expect(as("authenticated", userB, `insert into public.event_reminders(event_id, member_id) values ($1, $2)`, [event, memberA])).rejects.toThrow(/row-level security/);
    expect(await as("authenticated", userB, "select * from public.event_reminders")).toHaveLength(0);
    await as("authenticated", userB, `insert into public.event_reminders(event_id, member_id, minutes_before) values ($1, $2, 0)`, [event, memberB]);
    await db.exec(`update public.event_reminders set remind_at = now() - interval '1 minute' where member_id = '${memberB}'`);
    const [{ n }] = (await db.query<{ n: number }>("select public.send_due_event_reminders() n")).rows;
    expect(n).toBe(1);
    const sent = (await db.query<{ body: { kind: string; member_id: string; title: string } }>("select body from net.requests order by id desc limit 1")).rows[0].body;
    expect(sent).toMatchObject({ kind: "event_reminder", member_id: memberB, title: "Dinner" });
    expect((await db.query<{ n: number }>("select public.send_due_event_reminders() n")).rows[0].n).toBe(0);
  });
});
