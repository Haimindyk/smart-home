import { PGlite } from "@electric-sql/pglite";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { mealsOnDay, previousDay } from "@/lib/health/meal-days";
import { percent, seconds } from "@/lib/health/ai-quality-format";
import type { HealthRow } from "@/lib/health/model";

const meal = (id: string, owner: string, date: string, created: string, deleted = false) =>
  ({ id, owner_user_id: owner, created_at: created, deleted_at: deleted ? created : null, data: { date } }) as unknown as HealthRow<"meals">;

describe("same as yesterday", () => {
  it("finds the previous calendar day across month and year ends", () => {
    expect(previousDay("2026-12-01")).toBe("2026-11-30");
    expect(previousDay("2027-01-01")).toBe("2026-12-31");
    expect(previousDay("2028-03-01")).toBe("2028-02-29");
  });

  it("copies only the owner's live meals of that day, in logged order", () => {
    const meals = [
      meal("b", "me", "2026-11-29", "2026-11-29T12:00:00Z"),
      meal("a", "me", "2026-11-29", "2026-11-29T07:00:00Z"),
      meal("x", "me", "2026-11-29", "2026-11-29T08:00:00Z", true),
      meal("o", "other", "2026-11-29", "2026-11-29T09:00:00Z"),
      meal("t", "me", "2026-11-30", "2026-11-30T09:00:00Z"),
    ];
    expect(mealsOnDay(meals, "me", "2026-11-29").map((m) => m.id)).toEqual(["a", "b"]);
  });
});

describe("AI estimate quality", () => {
  it("formats shares and durations without dividing by zero", () => {
    expect(percent(3, 4)).toBe(75);
    expect(percent(0, 0)).toBeNull();
    expect(seconds(4321)).toBe("4.3");
    expect(seconds(23456)).toBe("23");
    expect(seconds(null)).toBeNull();
  });

  it("summarizes only the caller's own jobs and meals", async () => {
    const db = new PGlite();
    const me = "11111111-1111-4111-8111-111111111111", other = "22222222-2222-4222-8222-222222222222";
    await db.exec(`
      create role anon; create role authenticated; create schema auth;
      create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid$$;
      grant usage on schema auth to authenticated; grant execute on function auth.uid() to authenticated;
      create table public.wellness_ai_jobs(id uuid primary key default gen_random_uuid(), owner_user_id uuid, kind text, status text,
        error_code text, result jsonb, created_at timestamptz default now());
      create table public.meals(id uuid primary key default gen_random_uuid(), owner_user_id uuid, data jsonb,
        created_at timestamptz default now(), deleted_at timestamptz);
      alter table public.wellness_ai_jobs enable row level security; alter table public.meals enable row level security;
      create policy own on public.wellness_ai_jobs for select using (owner_user_id = auth.uid());
      create policy own on public.meals for select using (owner_user_id = auth.uid());
      grant select on public.wellness_ai_jobs, public.meals to authenticated;
      insert into public.wellness_ai_jobs(owner_user_id, kind, status, error_code, result) values
        ('${me}', 'nutrition_photo', 'complete', null, '{"photoPerformance":{"totalMs":4000}}'),
        ('${me}', 'nutrition_photo', 'complete', null, '{"photoPerformance":{"totalMs":6000}}'),
        ('${me}', 'nutrition_text', 'failed', 'provider_timeout', null),
        ('${me}', 'workout_plan', 'failed', 'other_kind', null),
        ('${other}', 'nutrition_photo', 'failed', 'not_mine', null);
      insert into public.meals(owner_user_id, data) values
        ('${me}', '{"aiEstimate":{"analysisId":"a"}}'),
        ('${me}', '{"aiEstimate":{"analysisId":"b","lastCorrectionId":"c"}}'),
        ('${me}', '{}'),
        ('${other}', '{"aiEstimate":{"analysisId":"d","lastCorrectionId":"e"}}');
    `);
    await db.exec(readFileSync(new URL("../../supabase/migrations/20261130120000_wellness_ai_quality.sql", import.meta.url), "utf8"));
    await db.exec(`select set_config('request.jwt.claim.sub', '${me}', false); set role authenticated;`);
    const [{ q }] = (await db.query<{ q: Record<string, unknown> }>("select public.wellness_ai_quality(30) q")).rows;
    expect(q).toMatchObject({ analyses: 3, completed: 2, failed: 1, medianMs: 5000, topError: "provider_timeout", mealsFromAi: 2, mealsCorrected: 1 });
    await db.close();
    // Starting an in-memory Postgres alone can take several seconds on a CI runner.
  }, 30000);
});
