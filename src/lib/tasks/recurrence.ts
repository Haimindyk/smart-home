import type { TaskRecurrence } from "@/types/domain";

// The repeats offered for a task. Completing a repeating task with a due date makes the
// database create its next time (supabase/migrations/20261226090000_recurring_tasks.sql).
export const TASK_REPEATS: { key: string; rule: TaskRecurrence | null }[] = [
  { key: "none", rule: null },
  { key: "daily", rule: { freq: "daily" } },
  { key: "weekly", rule: { freq: "weekly" } },
  { key: "biweekly", rule: { freq: "weekly", interval: 2 } },
  { key: "monthly", rule: { freq: "monthly" } },
  { key: "yearly", rule: { freq: "yearly" } },
];

export function repeatKey(rule: TaskRecurrence | null | undefined): string {
  if (!rule?.freq) return "none";
  const every = rule.interval ?? 1;
  const match = TASK_REPEATS.find((r) => r.rule && r.rule.freq === rule.freq && (r.rule.interval ?? 1) === every);
  return match?.key ?? "custom";
}

type RepeatKey =
  | "repeatNone" | "repeatDaily" | "repeatWeekly" | "repeatBiweekly" | "repeatMonthly" | "repeatYearly"
  | "repeatEveryDays" | "repeatEveryWeeks" | "repeatEveryMonths" | "repeatEveryYears";

export function repeatLabel(rule: TaskRecurrence | null | undefined, t: (key: RepeatKey) => string): string {
  switch (repeatKey(rule)) {
    case "none": return t("repeatNone");
    case "daily": return t("repeatDaily");
    case "weekly": return t("repeatWeekly");
    case "biweekly": return t("repeatBiweekly");
    case "monthly": return t("repeatMonthly");
    case "yearly": return t("repeatYearly");
  }
  const unit = { daily: "repeatEveryDays", weekly: "repeatEveryWeeks", monthly: "repeatEveryMonths", yearly: "repeatEveryYears" } as const;
  return t(unit[rule!.freq]).replace("{n}", String(rule!.interval ?? 1));
}
