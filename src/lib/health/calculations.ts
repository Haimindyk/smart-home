import {
  emptyNutrients,
  type Nutrients,
  type MealItem,
  type HealthProfile,
  type Payload,
  type PerformedExercise,
} from "./model";
export function scaleNutrients(n: Nutrients, quantity: number): Nutrients {
  if (!Number.isFinite(quantity) || quantity < 0)
    throw new Error("invalid_quantity");
  return Object.fromEntries(
    Object.entries(n).map(([k, v]) => [
      k,
      v === null ? null : (v * quantity) / 100,
    ]),
  ) as Nutrients;
}
export function sumNutrients(values: Nutrients[]): Nutrients {
  const result = emptyNutrients();
  for (const key of Object.keys(result) as (keyof Nutrients)[]) {
    const entries = values.map((n) => n[key]);
    result[key] = entries.some((v) => v === null)
      ? (null as never)
      : entries.reduce<number>((s, n) => s + (n ?? 0), 0);
  }
  return result;
}
export const mealNutrients = (items: MealItem[]) =>
  sumNutrients(items.map((i) => scaleNutrients(i.food.per100, i.quantity)));
/** Calendar age: birthdays advance in the user's date, without timezone offsets. */
export function ageOnDate(birthDate: string, date: string): number {
  const valid = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v)) && new Date(v).toISOString().slice(0,10) === v;
  if (!valid(birthDate) || !valid(date) || birthDate > date) throw new Error("invalid_birth_date");
  const age = Number(date.slice(0,4)) - Number(birthDate.slice(0,4)) - (date.slice(5) < birthDate.slice(5) ? 1 : 0);
  if(age > 120) throw new Error("invalid_birth_date");
  return age;
}
export function calculateGoal(
  p: HealthProfile,
  date: string,
): Payload<"nutrition_goals"> {
  const age = p.birthDate ? ageOnDate(p.birthDate, date) : p.age;
  if (
    !age ||
    age < 18 ||
    !p.weight ||
    !p.height ||
    !p.physiology ||
    p.weight < 20 ||
    p.weight > 400 ||
    p.height < 80 ||
    p.height > 250
  )
    throw new Error("adult_profile_required");
  const bmr =
    10 * p.weight +
    6.25 * p.height -
    5 * age +
    (p.physiology === "male" ? 5 : -161);
  const activity = {
    sedentary: 1.2,
    light: 1.375,
    moderate: 1.55,
    high: 1.725,
  }[p.activity];
  const rule = objectiveRules[p.objective] ?? objectiveRules.maintain;
  const kcal = Math.round(Math.max(bmr, bmr * activity * rule.kcal));
  // Protein and the fat floor follow lean mass: above a BMI of 30 they use the weight at a BMI of 27.
  const bmi = p.weight / (p.height / 100) ** 2,
    leanWeight = bmi > 30 ? 27 * (p.height / 100) ** 2 : p.weight;
  const protein = Math.round(leanWeight * rule.proteinPerKg),
    fat = Math.max(Math.round((kcal * rule.fatShare) / 9), Math.round(leanWeight * 0.6));
  return {
    date,
    kcal,
    protein,
    fat,
    carbs: Math.max(0, Math.round((kcal - protein * 4 - fat * 9) / 4)),
    method: "calculated",
  };
}
/**
 * What each objective means for the daily targets (same table in the iOS GoalCalculator):
 * - lose: a moderate 15% deficit with high protein (2 g/kg) to keep muscle while losing fat.
 * - maintain: maintenance calories, 1.6 g/kg protein, 30% of energy from fat.
 * - gain: a 10% surplus for building muscle, 1.8 g/kg protein, the extra energy mostly from carbs for training.
 * - recomp (lose fat and build muscle at once): a small 5% deficit with the highest protein (2.2 g/kg); it works with
 *   progressive strength training, which the AI coach plans for this objective.
 */
export const objectiveRules: Record<string, { kcal: number; proteinPerKg: number; fatShare: number }> = {
  lose: { kcal: 0.85, proteinPerKg: 2.0, fatShare: 0.25 },
  maintain: { kcal: 1, proteinPerKg: 1.6, fatShare: 0.3 },
  gain: { kcal: 1.1, proteinPerKg: 1.8, fatShare: 0.25 },
  recomp: { kcal: 0.95, proteinPerKg: 2.2, fatShare: 0.25 },
};
/** Resting energy (Mifflin-St Jeor) for an adult profile on `date`, or null while the profile is incomplete. */
export function restingKcal(p: Partial<HealthProfile> | null | undefined, date: string) {
  if (!p) return null;
  const age = p.birthDate ? ageOnDate(p.birthDate, date) : p.age;
  if (!age || age < 18 || !p.weight || !p.height || !p.physiology || p.weight < 20 || p.weight > 400 || p.height < 80 || p.height > 250)
    return null;
  return 10 * p.weight + 6.25 * p.height - 5 * age + (p.physiology === "male" ? 5 : -161);
}
/**
 * Food that the day's measured activity earns on top of the daily target. The target already counts a usual day's
 * movement through the activity level (bmr x factor), so only active energy above about bmr x (factor - 1.1) is added:
 * the factor minus resting energy and the roughly 10% spent digesting food. Of the extra, 75% is credited (watch
 * estimates run high, and eating all of it back stalls weight loss), at most 1000 kcal. Without a complete profile a
 * light day (350 kcal active) is assumed. Same rule as GoalCalculator.activityCredit on iOS.
 */
export function activityCredit(activeKcal: number | null | undefined, p: Partial<HealthProfile> | null | undefined, date: string) {
  if (activeKcal == null || !Number.isFinite(activeKcal) || activeKcal <= 0) return 0;
  const factor = { sedentary: 1.2, light: 1.375, moderate: 1.55, high: 1.725 }[p?.activity ?? "light"] ?? 1.375;
  const resting = restingKcal(p, date);
  const usual = resting == null ? 350 : resting * (factor - 1.1);
  return Math.round(Math.min(1000, Math.max(0, activeKcal - usual) * 0.75));
}
export function goalForDate(goals: Payload<"nutrition_goals">[], date: string) {
  return (
    goals
      .filter((g) => g.date <= date)
      .sort((a, b) => b.date.localeCompare(a.date))[0] ?? null
  );
}
export function localDate(timezone: string, now = new Date()) {
  const parts = new Intl.DateTimeFormat("en", {
    timeZone: timezone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);
  const get = (type: string) => parts.find((p) => p.type === type)?.value;
  return `${get("year")}-${get("month")}-${get("day")}`;
}
export function workoutVolume(exercises: PerformedExercise[]) {
  return exercises
    .filter((e) => e.kind === "strength" && !e.skipped && !e.holdSeconds)
    .reduce(
      (total, e) =>
        total +
        e.performed
          .filter((s) => s.done)
          .reduce((sum, s) => sum + s.reps * s.weight, 0),
      0,
    );
}
export function dateRange(end: string, days: number) {
  return Array.from({ length: days }, (_, i) => {
    const d = new Date(`${end}T12:00:00Z`);
    d.setUTCDate(d.getUTCDate() - days + i + 1);
    return d.toISOString().slice(0, 10);
  });
}
export function csvEscape(value: unknown) {
  return `"${String(value ?? "")
    .replace(/^[=+@\-\t\r]/, "'$&")
    .replaceAll('"', '""')}"`;
}
