"use client";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { useHealthText } from "@/lib/health/i18n";
import { Empty } from "./shared";
import { percent, seconds } from "@/lib/health/ai-quality-format";

export type AiQuality = {
  days: number;
  analyses: number;
  completed: number;
  failed: number;
  medianMs: number | null;
  p95Ms: number | null;
  topError: string | null;
  mealsFromAi: number;
  mealsCorrected: number;
};

/** The signed-in user's own AI meal-estimate track record (wellness_ai_quality). */
export function AiQualityPanel() {
  const h = useHealthText();
  const [quality, setQuality] = useState<AiQuality | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let cancelled = false;
    void createClient()
      .rpc("wellness_ai_quality" as never, { p_days: 30 } as never)
      .then(({ data, error }) => {
        if (cancelled) return;
        if (error || !data) setFailed(true);
        else setQuality(data as AiQuality);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  if (failed) return <Empty>{h("לא הצלחנו לטעון את הנתונים כרגע", "Couldn't load this right now")}</Empty>;
  if (!quality) return <p className="text-sm text-muted-foreground" role="status">{h("טוען...", "Loading...")}</p>;
  if (quality.analyses === 0 && quality.mealsFromAi === 0)
    return <Empty>{h("עוד לא היו הערכות AI ב־30 הימים האחרונים", "No AI estimates in the last 30 days")}</Empty>;

  const success = percent(quality.completed, quality.analyses);
  const corrected = percent(quality.mealsCorrected, quality.mealsFromAi);
  const median = seconds(quality.medianMs);
  const p95 = seconds(quality.p95Ms);
  const rows: [string, string][] = [
    [h("הערכות ב־30 יום", "Estimates in 30 days"), String(quality.analyses)],
    [h("הצליחו", "Succeeded"), success == null ? "—" : `${success}%`],
    [h("זמן טיפוסי", "Typical time"), median == null ? "—" : `${median} ${h("שנ׳", "s")}`],
    [h("זמן איטי (95%)", "Slow case (95%)"), p95 == null ? "—" : `${p95} ${h("שנ׳", "s")}`],
    [h("ארוחות שתוקנו אחרי ההערכה", "Meals corrected after the estimate"), corrected == null ? "—" : `${corrected}% (${quality.mealsCorrected}/${quality.mealsFromAi})`],
  ];
  return (
    <div className="grid gap-2 text-sm">
      <dl className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1.5">
        {rows.map(([label, value]) => (
          <div key={label} className="contents">
            <dt className="text-muted-foreground">{label}</dt>
            <dd className="font-medium tabular-nums" dir="ltr">{value}</dd>
          </div>
        ))}
      </dl>
      {quality.topError && quality.failed > 0 && (
        <p className="text-xs text-muted-foreground">
          {h("השגיאה הנפוצה", "Most common error")}: <code dir="ltr">{quality.topError}</code>
        </p>
      )}
      <p className="text-xs text-muted-foreground">
        {h("נספר רק מהנתונים שלך. תיקון גבוה אומר שכדאי לבדוק את ההערכות לפני השמירה.", "Counted from your own data only. A high correction share means estimates deserve a check before saving.")}
      </p>
    </div>
  );
}
