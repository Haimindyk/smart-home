import { objectiveRules } from "./calculations";

/** Same algorithm as the iOS WellnessCore `Expenditure` (adaptive expenditure, trend weight, streak). */
export type ExpenditureDay = { date: string; intake: number | null; weight: number | null; credit?: number };
export type ExpenditureResult =
  | { status: "ready"; tdee: number; observed: number; weeklyChange: number; averageIntake: number; loggedDays: number; weighIns: number; confidence: number; suggestedKcal: number }
  | { status: "collecting"; loggedDays: number; weighIns: number; neededDays: number; neededWeighIns: number };
export const KCAL_PER_KG = 7700, MINIMUM_DAYS = 10, MINIMUM_WEIGH_INS = 4;
const dayNumber = (s: string) => /^\d{4}-\d{2}-\d{2}$/.test(s) ? Math.round(Date.parse(`${s}T00:00:00Z`) / 86_400_000) : null;

export function trendWeights(weights: { date: string; kg: number }[], alpha = 0.1) {
  const out: { date: string; kg: number }[] = [];
  let last = null as { day: number; kg: number } | null;
  for (const p of [...weights].sort((a, b) => a.date.localeCompare(b.date))) {
    const day = dayNumber(p.date);
    if (day === null || !Number.isFinite(p.kg)) continue;
    if (last) { const a: number = 1 - Math.pow(1 - alpha, Math.max(1, day - last.day)); last = { day, kg: last.kg + a * (p.kg - last.kg) }; }
    else last = { day, kg: p.kg };
    out.push({ date: p.date, kg: last.kg });
  }
  return out;
}

export function estimateExpenditure(days: ExpenditureDay[], prior: number | null, objective: string): ExpenditureResult {
  const sorted = [...days].sort((a, b) => a.date.localeCompare(b.date));
  const floor = Math.max(800, (prior ?? 0) * 0.4);
  const logged = sorted.filter((d) => (d.intake ?? 0) >= floor);
  const weighIns = sorted.flatMap((d) => { const n = dayNumber(d.date); return d.weight != null && Number.isFinite(d.weight) && d.weight >= 20 && d.weight <= 400 && n !== null ? [{ x: n, kg: d.weight }] : []; });
  const span = weighIns.length ? weighIns[weighIns.length - 1].x - weighIns[0].x : 0;
  if (logged.length < MINIMUM_DAYS || weighIns.length < MINIMUM_WEIGH_INS || span < MINIMUM_DAYS - 1)
    return { status: "collecting", loggedDays: logged.length, weighIns: weighIns.length, neededDays: MINIMUM_DAYS, neededWeighIns: MINIMUM_WEIGH_INS };
  const mx = weighIns.reduce((s, p) => s + p.x, 0) / weighIns.length, my = weighIns.reduce((s, p) => s + p.kg, 0) / weighIns.length;
  const sxx = weighIns.reduce((s, p) => s + (p.x - mx) ** 2, 0);
  const slope = sxx > 0 ? weighIns.reduce((s, p) => s + (p.x - mx) * (p.kg - my), 0) / sxx : 0;
  const intake = logged.reduce((s, d) => s + (d.intake ?? 0), 0) / logged.length;
  const observed = Math.min(6000, Math.max(1000, intake - slope * KCAL_PER_KG));
  const confidence = Math.min(1, logged.length / 21) * Math.min(1, weighIns.length / 8);
  const tdee = Math.min(6000, Math.max(1000, prior == null ? observed : prior + confidence * (observed - prior)));
  const credit = logged.reduce((s, d) => s + (d.credit ?? 0), 0) / logged.length;
  const rule = objectiveRules[objective as keyof typeof objectiveRules] ?? objectiveRules.maintain;
  const suggested = Math.max(1200, (tdee - credit) * rule.kcal);
  return { status: "ready", tdee: Math.round(tdee), observed: Math.round(observed), weeklyChange: slope * 7, averageIntake: Math.round(intake), loggedDays: logged.length, weighIns: weighIns.length, confidence, suggestedKcal: Math.round(suggested / 10) * 10 };
}

/** Weekly check-in (same as iOS): one change per 7 days, at most max(100, 7%) kcal toward the measured target. */
export function checkIn(current: number, suggested: number, lastChange: string | null, today: string): number | null {
  if (current <= 0 || Math.abs(suggested - current) < 50) return null;
  const a = lastChange ? dayNumber(lastChange) : null, b = dayNumber(today);
  if (a !== null && b !== null && b - a < 7) return null;
  const step = Math.max(100, Math.round(current * 0.07));
  return Math.round((current + Math.min(step, Math.max(-step, suggested - current))) / 10) * 10;
}

export function loggingStreak(loggedDates: Set<string>, today: string) {
  const end = dayNumber(today);
  if (end === null) return 0;
  const numbers = new Set([...loggedDates].map(dayNumber).filter((n): n is number => n !== null));
  let day = numbers.has(end) ? end : end - 1, count = 0;
  while (numbers.has(day)) { count++; day--; }
  return count;
}
