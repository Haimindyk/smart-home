import type { PerformedExercise } from "./model";

/** Estimated one-rep max (Epley). Null for sets that say nothing about strength. */
export function estimatedOneRepMax(weight: number, reps: number): number | null {
  if (!(weight > 0) || !(reps >= 1) || reps > 30) return null;
  return reps === 1 ? weight : weight * (1 + reps / 30);
}

/** Exercises are matched across sessions by catalog id when there is one, else by name. */
export function exerciseKey(e: Pick<PerformedExercise, "catalogId" | "name">): string {
  return e.catalogId ? `catalog:${e.catalogId}` : `name:${e.name.trim().toLocaleLowerCase()}`;
}

type SessionLike = {
  id: string;
  data: { date: string; startedAt: string; status: string; exercises: PerformedExercise[] };
};

export type StrengthPoint = { sessionId: string; date: string; e1rm: number; weight: number; reps: number };

/** Best estimated 1RM per session for one exercise, oldest first. Only weighted strength sets that were done count. */
export function strengthHistory(sessions: SessionLike[], key: string): StrengthPoint[] {
  const points: StrengthPoint[] = [];
  for (const s of sessions) {
    if (s.data.status === "cancelled") continue;
    let best: StrengthPoint | null = null;
    for (const e of s.data.exercises) {
      if (e.skipped || e.kind !== "strength" || e.holdSeconds || exerciseKey(e) !== key) continue;
      for (const set of e.performed) {
        if (!set.done) continue;
        const e1rm = estimatedOneRepMax(set.weight, set.reps);
        if (e1rm !== null && (!best || e1rm > best.e1rm))
          best = { sessionId: s.id, date: s.data.date, e1rm, weight: set.weight, reps: set.reps };
      }
    }
    if (best) points.push(best);
  }
  return points.sort((a, b) => a.date.localeCompare(b.date) || a.sessionId.localeCompare(b.sessionId));
}

/** Strength exercises the user has weighted history for, most-logged first (for the progress picker). */
export function trackedExercises(sessions: SessionLike[]): { key: string; name: string; sessions: number }[] {
  const seen = new Map<string, { key: string; name: string; sessions: Set<string> }>();
  for (const s of sessions) {
    if (s.data.status === "cancelled") continue;
    for (const e of s.data.exercises) {
      if (e.skipped || e.kind !== "strength" || e.holdSeconds) continue;
      if (!e.performed.some((set) => set.done && estimatedOneRepMax(set.weight, set.reps) !== null)) continue;
      const key = exerciseKey(e);
      const entry = seen.get(key) ?? { key, name: e.name, sessions: new Set<string>() };
      entry.sessions.add(s.id);
      seen.set(key, entry);
    }
  }
  return [...seen.values()]
    .map((v) => ({ key: v.key, name: v.name, sessions: v.sessions.size }))
    .sort((a, b) => b.sessions - a.sessions || a.name.localeCompare(b.name));
}

/** Best estimated 1RM before this session (null when there is no earlier weighted set). */
export function bestBefore(sessions: SessionLike[], key: string, currentSessionId: string, currentStartedAt: string): number | null {
  const earlier = sessions.filter((s) => s.id !== currentSessionId && s.data.startedAt < currentStartedAt);
  const history = strengthHistory(earlier, key);
  return history.length ? Math.max(...history.map((p) => p.e1rm)) : null;
}

/** A done set that beats every earlier session's best is a personal record. */
export function isPersonalRecord(weight: number, reps: number, previousBest: number | null): boolean {
  const e1rm = estimatedOneRepMax(weight, reps);
  return e1rm !== null && previousBest !== null && e1rm > previousBest + 1e-9;
}

export type Suggestion = { weight: number; reps: number; reason: "add_weight" | "add_rep" | "repeat" | "hold_pain" };

/** Smallest sensible load step: 1 kg for light loads (dumbbells, cables), 2.5 kg otherwise. */
export function loadStep(weight: number): number {
  return weight < 20 ? 1 : 2.5;
}

/**
 * Double progression from the last time this exercise was done: work up to the
 * top of the rep range at a weight, then add weight and start again at the
 * bottom of the range. Missed reps repeat the same target; reported pain never
 * increases the load. Null when there is nothing weighted to build on.
 */
export function suggestNext(
  plan: Pick<PerformedExercise, "reps" | "repMax" | "weight" | "kind" | "holdSeconds">,
  last: Pick<PerformedExercise, "performed" | "skipped"> | undefined,
  lastFeedback?: { pain: boolean } | null,
): Suggestion | null {
  if (plan.kind !== "strength" || plan.holdSeconds || !last || last.skipped) return null;
  const done = last.performed.filter((s) => s.done && s.weight > 0);
  if (!done.length) return null;
  const weight = Math.max(...done.map((s) => s.weight));
  const atWeight = done.filter((s) => s.weight === weight);
  const low = plan.reps;
  const high = Math.max(plan.repMax ?? plan.reps, low);
  const minReps = Math.min(...atWeight.map((s) => s.reps));
  if (lastFeedback?.pain) return { weight, reps: Math.min(minReps, high), reason: "hold_pain" };
  if (minReps < low) return { weight, reps: low, reason: "repeat" };
  if (minReps >= high) return { weight: round(weight + loadStep(weight)), reps: low, reason: "add_weight" };
  return { weight, reps: minReps + 1, reason: "add_rep" };
}

function round(n: number) {
  return Math.round(n * 100) / 100;
}
