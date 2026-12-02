"use client";
import { Footprints, Flame, HeartPulse, Moon, Timer } from "lucide-react";
import { useHealthText } from "@/lib/health/i18n";
import { minutesAsHours, useDailyMetrics } from "@/lib/health/daily-metrics";
import { Panel } from "./shared";

/** The selected day's Apple Health summary (synced from the iPhone app), next to the food diary. */
export function ActivityToday({ date }: { date: string }) {
  const h = useHealthText();
  const day = useDailyMetrics(date, date)[date];
  if (!day) return null;
  const tiles: { icon: React.ReactNode; label: string; value: string | null }[] = [
    { icon: <Footprints size={18} />, label: h("צעדים", "Steps"), value: day.steps != null ? Math.round(day.steps).toLocaleString() : null },
    { icon: <Flame size={18} />, label: h("קלוריות פעילות", "Active kcal"), value: day.activeKcal != null ? String(Math.round(day.activeKcal)) : null },
    { icon: <Timer size={18} />, label: h("דקות אימון", "Exercise min"), value: day.exerciseMinutes != null ? String(Math.round(day.exerciseMinutes)) : null },
    { icon: <Moon size={18} />, label: h("שינה", "Sleep"), value: minutesAsHours(day.sleepMinutes) },
    { icon: <HeartPulse size={18} />, label: h("דופק במנוחה", "Resting HR"), value: day.restingHeartRate != null ? String(Math.round(day.restingHeartRate)) : null },
  ].filter((t) => t.value != null);
  if (!tiles.length) return null;
  return (
    <Panel title={h("פעילות מ־Apple Health", "Activity from Apple Health")}>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-5">
        {tiles.map((t) => (
          <div key={t.label} className="rounded-xl border p-3">
            <div className="flex items-center gap-1.5 text-xs text-muted-foreground">
              {t.icon}
              {t.label}
            </div>
            <p className="mt-1 text-xl font-bold tabular-nums" dir="ltr">
              {t.value}
            </p>
          </div>
        ))}
      </div>
    </Panel>
  );
}
