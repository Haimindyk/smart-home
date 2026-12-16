import { describe, expect, it } from "vitest";
import { makeProgram, parsePreferences, swapProposalExercise } from "../../supabase/functions/_shared/wellness-core";

// AB where the trainee keeps chest and back apart: A = chest, shoulders, triceps; B = back, biceps, legs.
const base = {
  goal: "muscle",
  experience: "intermediate",
  days: [0, 2, 4, 5],
  minutes: 60,
  split: "ab",
  focus: [],
  equipment: ["dumbbell", "cable", "machine", "barbell", "bodyweight"],
  avoid: [],
  notes: "לא חזה וגב באותו יום",
};
const prefs = parsePreferences({ ...base, dayMuscles: [["chest", "shoulders", "triceps"], ["back", "biceps", "legs"]] });
const ex = (catalogId: string) => ({ catalogId, sets: 3, reps: 10, rest: 75 });
const dayA = { name: "A · חזה, כתפיים, יד אחורית", exercises: ["Dumbbell_Bench_Press", "Dumbbell_Shoulder_Press", "Cable_Crossover", "Triceps_Pushdown"].map(ex) };
const dayB = { name: "B · גב, יד קדמית, רגליים", exercises: ["Wide-Grip_Lat_Pulldown", "Seated_Cable_Rows", "Leg_Press", "Hammer_Curls"].map(ex) };

describe("trainee-designed split", () => {
  it("accepts a program that follows the trainee's muscles per day", () => {
    const p = makeProgram({ message: "", reasons: ["חזה וגב בימים נפרדים"], plans: [dayA, dayB] }, prefs, "2026-12-16");
    expect(p.changes).toHaveLength(2);
    expect(p.reasons).toEqual(["חזה וגב בימים נפרדים"]);
  });
  it("rejects a day that mixes in a muscle the trainee put on another day", () => {
    const mixed = { ...dayA, exercises: [...dayA.exercises, ex("Seated_Cable_Rows")] };
    expect(() => makeProgram({ plans: [mixed, dayB] }, prefs, "2026-12-16")).toThrow("wrong_day_muscles");
  });
  it("rejects a day that leaves out one of its muscles", () => {
    const noTriceps = { ...dayA, exercises: dayA.exercises.slice(0, 3) };
    expect(() => makeProgram({ plans: [noTriceps, dayB] }, prefs, "2026-12-16")).toThrow("wrong_day_muscles");
  });
  it("leaves out a day split that no longer matches the split, so the coach decides", () => {
    expect(parsePreferences({ ...base, dayMuscles: [["chest"]] }).dayMuscles).toBeUndefined();
    expect(parsePreferences({ ...base, split: "auto", dayMuscles: [["chest"], ["back"]] }).dayMuscles).toBeUndefined();
    expect(() => parsePreferences({ ...base, dayMuscles: [["arms"], ["back"]] })).toThrow("invalid_input");
  });
  it("keeps exercises the trainee asked for", () => {
    const withDeadlift = parsePreferences({ ...base, split: "full_body", include: ["Barbell_Deadlift"] });
    const plan = { name: "A", exercises: ["Goblet_Squat", "Dumbbell_Bench_Press", "Dumbbell_Row", "Plank", "Romanian_Deadlift"].map(ex) };
    expect(() => makeProgram({ plans: [plan] }, withDeadlift, "2026-12-16")).toThrow("missing_requested_exercise");
    expect(parsePreferences({ ...base, include: ["Plank"], avoid: ["Plank"] }).include).toBeUndefined();
  });
  it("rebuilds an existing program in place and archives templates it no longer needs", () => {
    const old = (id: string, cycleIndex: number) => ({ id, version: 3, data: { name: "old", exercises: [], days: [0, 2, 4, 5], archived: false, notes: "", programId: "11111111-1111-4111-8111-111111111111", cycleIndex, startDate: "2026-11-01" } });
    const p = makeProgram({ plans: [dayA, dayB] }, prefs, "2026-12-16", [old("a", 0), old("b", 1), old("c", 2)]);
    expect(p.changes.map((c) => [c.id, c.expectedVersion, c.data.archived])).toEqual([["a", 3, false], ["b", 3, false], ["c", 3, true]]);
    expect(p.changes[0].data.programId).toBe("11111111-1111-4111-8111-111111111111");
    // Two templates instead of three: the rotation changed, so every template counts from the new start.
    expect(p.changes.filter((c) => !c.data.archived).map((c) => c.data.startDate)).toEqual(["2026-12-16", "2026-12-16"]);
  });
  it("keeps one shared start when the rotation is unchanged", () => {
    const old = (id: string, cycleIndex: number) => ({ id, version: 3, data: { name: "old", exercises: [], days: prefs.days, trainingDays: prefs.days, archived: false, notes: "", programId: "11111111-1111-4111-8111-111111111111", cycleIndex, startDate: "2026-11-01" } });
    const p = makeProgram({ plans: [dayA, dayB] }, prefs, "2026-12-16", [old("a", 0), old("b", 1)]);
    expect(p.changes.map((c) => c.data.startDate)).toEqual(["2026-11-01", "2026-11-01"]);
  });
});

describe("exercises the trainee does not like", () => {
  const full = parsePreferences({ ...base, split: "full_body", avoid: ["Triceps_Pushdown"] });
  const plan = (ids: string[]) => ({ name: "A", exercises: ids.map(ex) });
  it("requires another exercise for the same muscle when a disliked one is replaced", () => {
    const withoutTriceps = plan(["Goblet_Squat", "Dumbbell_Bench_Press", "Dumbbell_Row", "Plank", "Romanian_Deadlift"]);
    expect(() => makeProgram({ plans: [withoutTriceps] }, full, "2026-12-16", [], ["triceps"])).toThrow("missing_alternative");
    const withAlternative = plan(["Goblet_Squat", "Dumbbell_Bench_Press", "Dumbbell_Row", "Plank", "Romanian_Deadlift", "Triceps_Pushdown_-_Rope_Attachment"]);
    expect(makeProgram({ plans: [withAlternative] }, full, "2026-12-16", [], ["triceps"]).changes[0].data.exercises.some((e) => e.muscle === "triceps")).toBe(true);
  });
  it("keeps where the trainee trains", () => {
    expect(parsePreferences({ ...base, location: "home" }).location).toBe("home");
    expect(() => parsePreferences({ ...base, location: "park" })).toThrow("invalid_input");
  });
});

describe("swapping an exercise in a proposal", () => {
  const proposal = () => makeProgram({ plans: [dayA, dayB] }, prefs, "2026-12-16");
  it("replaces the exercise and keeps its sets, reps and rest", () => {
    const p = proposal(), change = p.changes[0], old = change.data.exercises[0];
    const swapped = swapProposalExercise(p, change.id, old.id, "Barbell_Bench_Press_-_Medium_Grip");
    const next = swapped.changes[0].data.exercises[0];
    expect([next.catalogId, next.sets, next.reps, next.rest, next.weight, next.loadUnknown]).toEqual(["Barbell_Bench_Press_-_Medium_Grip", old.sets, old.reps, old.rest, 0, true]);
    expect(swapped.changes[1]).toEqual(p.changes[1]);
  });
  it("turns a held exercise into seconds and refuses duplicates or unknown ids", () => {
    const p = proposal(), change = p.changes[1];
    expect(swapProposalExercise(p, change.id, change.data.exercises[3].id, "Side_Bridge").changes[1].data.exercises[3].holdSeconds).toBe(30);
    expect(() => swapProposalExercise(p, change.id, change.data.exercises[0].id, "Seated_Cable_Rows")).toThrow("invalid_input");
    expect(() => swapProposalExercise(p, change.id, change.data.exercises[0].id, "invented")).toThrow("invalid_input");
  });
});
