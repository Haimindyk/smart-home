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
