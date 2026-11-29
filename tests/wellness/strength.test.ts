import { describe, expect, it } from "vitest";
import { bestBefore, estimatedOneRepMax, exerciseKey, isPersonalRecord, strengthHistory, suggestNext, trackedExercises } from "@/lib/health/strength";
import type { PerformedExercise } from "@/lib/health/model";

let n = 0;
const set = (weight: number, reps: number, done = true) => ({ id: `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`, weight, reps, done, duration: 0, distance: 0 });
const ex = (name: string, sets: ReturnType<typeof set>[], over: Partial<PerformedExercise> = {}) =>
  ({ id: name, name, kind: "strength", reps: 8, repMax: 12, weight: 40, sets: 3, rest: 90, duration: 0, distance: 0, notes: "", muscle: "", equipment: "", skipped: false, performed: sets, ...over }) as PerformedExercise;
const session = (id: string, date: string, exercises: PerformedExercise[], status = "completed") => ({
  id, data: { date, startedAt: `${date}T10:00:00.000Z`, status, exercises },
});

describe("strength estimates", () => {
  it("uses Epley and ignores sets without load", () => {
    expect(estimatedOneRepMax(100, 1)).toBe(100);
    expect(estimatedOneRepMax(60, 10)).toBe(80);
    expect(estimatedOneRepMax(0, 10)).toBeNull();
    expect(estimatedOneRepMax(50, 0)).toBeNull();
  });

  it("matches exercises by catalog id, else by name", () => {
    expect(exerciseKey({ catalogId: "Bench", name: "x" })).toBe("catalog:Bench");
    expect(exerciseKey({ name: "  Squat " })).toBe("name:squat");
  });

  it("builds a per-session best history and finds personal records", () => {
    const sessions = [
      session("s2", "2026-11-10", [ex("Squat", [set(60, 8), set(62.5, 6)])]),
      session("s1", "2026-11-03", [ex("Squat", [set(60, 6), set(60, 5, false)])]),
      session("s3", "2026-11-17", [ex("Squat", [set(100, 10)])], "cancelled"),
      session("s4", "2026-11-17", [ex("Row", [set(30, 10)])]),
    ];
    const history = strengthHistory(sessions, "name:squat");
    expect(history.map((p) => [p.sessionId, Math.round(p.e1rm * 10) / 10])).toEqual([["s1", 72], ["s2", 76]]);
    const best = bestBefore(sessions, "name:squat", "now", "2026-11-20T10:00:00.000Z");
    expect(Math.round(best! * 10) / 10).toBe(76);
    expect(isPersonalRecord(65, 8, best)).toBe(true);
    expect(isPersonalRecord(60, 8, best)).toBe(false);
    expect(isPersonalRecord(65, 8, null)).toBe(false);
    expect(trackedExercises(sessions).map((t) => [t.name, t.sessions])).toEqual([["Squat", 2], ["Row", 1]]);
  });
});

describe("next-time suggestion (double progression)", () => {
  const plan = { kind: "strength" as const, reps: 8, repMax: 12, weight: 40 };
  it("adds weight once every set reached the top of the range", () => {
    expect(suggestNext(plan, { skipped: false, performed: [set(40, 12), set(40, 12), set(40, 13)] })).toEqual({ weight: 42.5, reps: 8, reason: "add_weight" });
    expect(suggestNext(plan, { skipped: false, performed: [set(10, 12), set(10, 12)] })).toEqual({ weight: 11, reps: 8, reason: "add_weight" });
  });
  it("adds a rep inside the range", () => {
    expect(suggestNext(plan, { skipped: false, performed: [set(40, 10), set(40, 9)] })).toEqual({ weight: 40, reps: 10, reason: "add_rep" });
  });
  it("repeats after missed reps and never adds load after pain", () => {
    expect(suggestNext(plan, { skipped: false, performed: [set(40, 8), set(40, 6)] })).toEqual({ weight: 40, reps: 8, reason: "repeat" });
    expect(suggestNext(plan, { skipped: false, performed: [set(40, 12), set(40, 12)] }, { pain: true })).toEqual({ weight: 40, reps: 12, reason: "hold_pain" });
  });
  it("has nothing to say without weighted history", () => {
    expect(suggestNext(plan, undefined)).toBeNull();
    expect(suggestNext(plan, { skipped: true, performed: [set(40, 12)] })).toBeNull();
    expect(suggestNext(plan, { skipped: false, performed: [set(0, 12)] })).toBeNull();
    expect(suggestNext({ ...plan, kind: "cardio" }, { skipped: false, performed: [set(40, 12)] })).toBeNull();
  });
});
