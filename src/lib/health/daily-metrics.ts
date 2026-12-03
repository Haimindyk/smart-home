"use client";

import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";

/** Apple Health daily summaries synced from the member's iPhone ("yyyy-mm-dd" → metric → value), owner-only. */
export type DailyMetrics = Record<string, Record<string, number>>;

export function useDailyMetrics(from: string, to: string): DailyMetrics {
  const [metrics, setMetrics] = useState<DailyMetrics>({});
  useEffect(() => {
    let cancelled = false;
    // Optional data: a missing table, an offline device or an unexpected client must never break the screen.
    let query: PromiseLike<{ data: unknown }>;
    try {
      query = (createClient().from("health_daily_metrics" as never) as unknown as ReturnType<ReturnType<typeof createClient>["from"]>)
        .select("date, data")
        .gte("date", from)
        .lte("date", to);
    } catch {
      return;
    }
    void Promise.resolve(query)
      .catch(() => ({ data: null }))
      .then(({ data }: { data: unknown }) => {
        if (cancelled || !Array.isArray(data)) return;
        const out: DailyMetrics = {};
        for (const row of data as { date: string; data: Record<string, unknown> }[]) {
          out[row.date] = Object.fromEntries(Object.entries(row.data ?? {}).filter(([, v]) => typeof v === "number")) as Record<string, number>;
        }
        setMetrics(out);
      });
    return () => {
      cancelled = true;
    };
  }, [from, to]);
  return metrics;
}

export function minutesAsHours(minutes: number | undefined): string | null {
  if (!minutes || minutes <= 0) return null;
  return `${Math.floor(minutes / 60)}:${String(Math.round(minutes % 60)).padStart(2, "0")}`;
}
