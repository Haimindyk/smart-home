/** Quick choices for "remind me", relative to `now` in the device's local time. */
export type ReminderPreset = { key: "inOneHour" | "tonight" | "tomorrowMorning"; at: Date };

export function reminderPresets(now: Date): ReminderPreset[] {
  const presets: ReminderPreset[] = [];
  const inOneHour = new Date(now.getTime() + 60 * 60 * 1000);
  inOneHour.setSeconds(0, 0);
  presets.push({ key: "inOneHour", at: inOneHour });
  // "Tonight" only while there is still an evening left to remind in.
  const tonight = new Date(now);
  tonight.setHours(20, 0, 0, 0);
  if (tonight.getTime() - now.getTime() > 60 * 60 * 1000) presets.push({ key: "tonight", at: tonight });
  const tomorrow = new Date(now);
  tomorrow.setDate(tomorrow.getDate() + 1);
  tomorrow.setHours(9, 0, 0, 0);
  presets.push({ key: "tomorrowMorning", at: tomorrow });
  return presets;
}

/** Value for an <input type="datetime-local"> in local time ("2026-12-01T09:30"). */
export function toLocalInputValue(date: Date): string {
  const pad = (n: number) => String(n).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

/** What "before the due date" counts from: the due time, or 09:00 on the day for an all-day date (as the server does). */
export function reminderBase(due: Date): Date {
  if (due.getHours() !== 0 || due.getMinutes() !== 0) return due;
  const base = new Date(due);
  base.setHours(9, 0, 0, 0);
  return base;
}

/** Choices for "before the due date", in minutes. */
export const BEFORE_DUE_OPTIONS = [
  { minutes: 0, key: "reminderAtDue" },
  { minutes: 60, key: "reminderHourBefore" },
  { minutes: 24 * 60, key: "reminderDayBefore" },
  { minutes: 2 * 24 * 60, key: "reminderTwoDaysBefore" },
  { minutes: 7 * 24 * 60, key: "reminderWeekBefore" },
] as const;

/** The first time on or after `now` at `time` ("HH:MM"), on `weekday` (0 = Sunday) for a weekly reminder. */
export function firstOccurrence(now: Date, time: string, weekday?: number): Date {
  const [h, m] = time.split(":").map(Number);
  const at = new Date(now);
  at.setHours(h || 0, m || 0, 0, 0);
  if (weekday === undefined) {
    if (at <= now) at.setDate(at.getDate() + 1);
    return at;
  }
  let add = (weekday - at.getDay() + 7) % 7;
  if (add === 0 && at <= now) add = 7;
  at.setDate(at.getDate() + add);
  return at;
}
