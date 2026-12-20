/**
 * When a recurring renewal comes back: `months` later on the same day of the month, in local time. A date on the
 * last day of its month stays on the last day (31 Jan → 28 Feb → 31 Mar). A date long past moves on until it is
 * today or later. Same rules as the iOS app (WellnessCore `Renewal.next`).
 */
export function nextRenewal(due: Date, months: number, now: Date = new Date()): Date {
  if (!(months > 0)) return due;
  const day = due.getDate();
  const monthEnd = new Date(due.getFullYear(), due.getMonth() + 1, 0).getDate() === day;
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  let step = 1;
  let next = due;
  do {
    const first = new Date(due.getFullYear(), due.getMonth() + months * step, 1, due.getHours(), due.getMinutes(), due.getSeconds());
    const days = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate();
    next = new Date(first.getFullYear(), first.getMonth(), monthEnd ? days : Math.min(day, days), due.getHours(), due.getMinutes(), due.getSeconds());
    step += 1;
  } while (next < today && step < 1000);
  return next;
}

/** Whole days from today until the date (negative = passed). */
export function daysUntil(date: Date, now: Date = new Date()): number {
  const a = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const b = new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
  return Math.round((b - a) / 86_400_000);
}

export const RENEWAL_PERIODS = [null, 1, 2, 3, 6, 12, 24, 60, 120] as const;

/** The cost of one year at this price and period (one-time items count once). */
export function yearlyCost(price: number | null, months: number | null): number {
  if (!price) return 0;
  return months ? (price * 12) / months : 0;
}

type Translate = (key: "renewalOnce" | "renewalMonthly" | "renewalMonths" | "renewalYearly" | "renewalYears") => string;

/** "חד פעמי", "חודש", "3 חודשים", "שנה", "10 שנים". */
export function renewalPeriodLabel(months: number | null, t: Translate): string {
  if (!months) return t("renewalOnce");
  if (months === 1) return t("renewalMonthly");
  if (months === 12) return t("renewalYearly");
  if (months % 12 === 0) return `${months / 12} ${t("renewalYears")}`;
  return `${months} ${t("renewalMonths")}`;
}
