import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { as, db, setupHousehold, stranger, userA, userB } from "./schema";

beforeAll(async () => {
  await setupHousehold(["20261130090000_household_member_auth.sql"]);
  await db.exec(`
    create table public.health_release_state(id boolean primary key default true, personal_access_ready boolean);
    insert into public.health_release_state values (true, true);
    grant select on public.health_release_state to authenticated;
  `);
  const { readFileSync } = await import("node:fs");
  await db.exec(readFileSync(new URL("../../supabase/migrations/20261202100000_health_daily_metrics.sql", import.meta.url), "utf8"));
});

afterAll(async () => {
  await db.close();
});

const today = new Date().toISOString().slice(0, 10);

describe("daily health metrics", () => {
  it("stores only known, plausible numbers for the signed-in member", async () => {
    const days = JSON.stringify([
      { date: today, metrics: { steps: 8123, restingHeartRate: 58, hrvMs: 41.234, sleepMinutes: 412, maxHeartRate: 999, note: "x", injected: { a: 1 } } },
      { date: "not-a-date", metrics: { steps: 1 } },
      { date: today.replace(/^\d{4}/, "1990"), metrics: { steps: 1 } },
      { date: today, metrics: {} },
    ]);
    const [{ n }] = await as<{ n: number }>("authenticated", userA, "select public.upsert_health_daily_metrics($1::jsonb) n", [days]);
    expect(n).toBe(1);
    const [{ data }] = await as<{ data: Record<string, number> }>("authenticated", userA, "select data from public.health_daily_metrics");
    expect(data).toEqual({ steps: 8123, restingHeartRate: 58, hrvMs: 41.23, sleepMinutes: 412 });
  });

  it("updates a day in place and keeps each member's data private", async () => {
    await as("authenticated", userA, "select public.upsert_health_daily_metrics($1::jsonb)", [JSON.stringify([{ date: today, metrics: { steps: 9000 } }])]);
    const rows = await as<{ data: Record<string, number> }>("authenticated", userA, "select data from public.health_daily_metrics");
    expect(rows).toEqual([{ data: { steps: 9000 } }]);
    expect(await as("authenticated", userB, "select * from public.health_daily_metrics")).toHaveLength(0);
    await expect(as("authenticated", stranger, "select public.upsert_health_daily_metrics('[]'::jsonb)")).rejects.toThrow(/unauthorized/);
    await expect(as("anon", null, "select * from public.health_daily_metrics")).rejects.toThrow(/permission denied/);
    await expect(
      as("authenticated", userB, "insert into public.health_daily_metrics(owner_user_id, date, data) values ($1, $2, '{}')", [userA, today]),
    ).rejects.toThrow(/permission denied|row-level security/);
  });

  it("refuses oversized batches", async () => {
    const big = JSON.stringify(Array.from({ length: 63 }, () => ({ date: today, metrics: { steps: 1 } })));
    await expect(as("authenticated", userA, "select public.upsert_health_daily_metrics($1::jsonb)", [big])).rejects.toThrow(/invalid_input/);
  });
});
