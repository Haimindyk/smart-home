import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import { as, db, memberA, memberB, setupHousehold } from "./schema";

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql"]);
  await db.exec("alter table public.sections add column if not exists kind text not null default 'tasks'");
  await db.exec(readFileSync(new URL("../../supabase/migrations/20261216150000_event_time_location_participants.sql", import.meta.url), "utf8"));
});

afterAll(async () => {
  await db.close();
});

const insert = (fields: string, values: string) =>
  db.query(`insert into public.family_events(title, event_date, ${fields}) values ('x', '2026-12-20', ${values})`);

describe("event time, location and participants", () => {
  it("accepts a timed event with a place and participants", async () => {
    await db.query(
      `insert into public.family_events(id, title, event_date, start_time, end_time, location, participant_ids)
       values ('e0000000-0000-4000-8000-000000000001', 'Dinner', '2026-12-20', '19:30', '21:00', 'Grandma, Haifa', $1)`,
      [[memberA, memberB]],
    );
    const [feed] = await as<{ f: { events: Record<string, unknown>[] } }>("service_role", null, "select public.calendar_feed_items() f");
    const event = feed.f.events.find((e) => e.id === "e0000000-0000-4000-8000-000000000001")!;
    expect(event).toMatchObject({ start_time: "19:30", end_time: "21:00", location: "Grandma, Haifa", participants: ["A", "B"] });
  });

  it("keeps all-day events working and rejects inconsistent times", async () => {
    await expect(insert("location", "null")).resolves.toBeTruthy();
    await expect(insert("end_time", "'10:00'")).rejects.toThrow(/family_events_time_valid/);
    await expect(insert("start_time, end_time", "'10:00', '09:00'")).rejects.toThrow(/family_events_time_valid/);
    await expect(insert("start_time, end_time, end_date", "'22:00', '02:00', '2026-12-21'")).resolves.toBeTruthy();
    await expect(insert("location", "''")).rejects.toThrow(/family_events_location_length/);
  });
});
