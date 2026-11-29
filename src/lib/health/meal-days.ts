import type { HealthRow } from "./model";

/** "YYYY-MM-DD" of the day before `date` (calendar arithmetic, no time zone involved). */
export function previousDay(date: string) {
  const [y, m, d] = date.split("-").map(Number);
  const prev = new Date(Date.UTC(y, m - 1, d - 1));
  return prev.toISOString().slice(0, 10);
}

/** The signed-in owner's meals on `date`, in the order they were logged. */
export function mealsOnDay(meals: HealthRow<"meals">[], owner: string | null, date: string) {
  return meals
    .filter((m) => m.owner_user_id === owner && !m.deleted_at && m.data.date === date)
    .toSorted((a, b) => (a.created_at ?? "").localeCompare(b.created_at ?? "") || a.id.localeCompare(b.id));
}
