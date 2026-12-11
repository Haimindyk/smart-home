"use client";

import { useCallback, useEffect, useState, useSyncExternalStore } from "react";
import { Download, RefreshCw, Smartphone } from "lucide-react";
import { buttonVariants, Button } from "@/components/ui/button";
import { healthFunction } from "@/lib/health/api";
import { cn } from "@/lib/utils";

type TestBuild = {
  id: string;
  version: string;
  build: string;
  pr: number | null;
  branch: string | null;
  sha: string;
  title: string | null;
  created_at: string;
  installUrl: string;
};

type State =
  | { kind: "loading" }
  | { kind: "ready"; builds: TestBuild[] }
  | { kind: "error"; message: string };

const MESSAGES: Record<string, string> = {
  admin_only: "הדף הזה זמין רק למנהל הבית.",
  session_required: "צריך להתחבר עם הקוד המשפחתי ואז לפתוח את הדף שוב.",
  release_pending: "השרת עדיין מתעדכן. נסה שוב בעוד כמה דקות.",
};

const iPhoneSnapshot = () => /iPhone|iPad|iPod/.test(navigator.userAgent);
const noSubscription = () => () => {};

async function fetchBuilds(): Promise<State> {
  try {
    const data = await healthFunction<{ builds: TestBuild[] }>("app-builds", { action: "list" });
    return { kind: "ready", builds: data.builds };
  } catch (e) {
    const code = e instanceof Error ? e.message : "";
    return { kind: "error", message: MESSAGES[code] ?? "לא הצלחנו לטעון את הגרסאות. בדוק את החיבור ונסה שוב." };
  }
}

/** Test builds with an over-the-air install link each. */
export function TestBuilds() {
  const [state, setState] = useState<State>({ kind: "loading" });
  const isIPhone = useSyncExternalStore(noSubscription, iPhoneSnapshot, () => true);

  const load = useCallback(() => {
    setState({ kind: "loading" });
    void fetchBuilds().then(setState);
  }, []);

  useEffect(() => {
    let live = true;
    const refresh = () => void fetchBuilds().then((next) => { if (live) setState(next); });
    refresh();
    // Install links are valid for an hour: keep the list fresh while the page stays open.
    const timer = window.setInterval(refresh, 45 * 60 * 1000);
    return () => { live = false; window.clearInterval(timer); };
  }, []);

  return (
    <div className="mt-6 grid gap-4">
      {!isIPhone && (
        <div className="flex items-start gap-3 rounded-2xl border border-amber-300/60 bg-amber-50 p-4 text-sm text-amber-900 dark:border-amber-500/30 dark:bg-amber-950/40 dark:text-amber-200">
          <Smartphone className="mt-0.5 size-4 shrink-0" />
          <span>ההתקנה עובדת רק מ־Safari באייפון. פתח את הכתובת הזו בטלפון.</span>
        </div>
      )}

      {state.kind === "loading" && <p className="text-sm text-muted-foreground">טוען גרסאות…</p>}

      {state.kind === "error" && (
        <div className="grid gap-3 rounded-2xl border p-4">
          <p className="text-sm">{state.message}</p>
          <Button variant="outline" className="w-fit" onClick={load}>
            <RefreshCw className="size-4" /> נסה שוב
          </Button>
        </div>
      )}

      {state.kind === "ready" && state.builds.length === 0 && (
        <p className="rounded-2xl border p-4 text-sm text-muted-foreground">
          עוד אין גרסאות בדיקה. גרסה חדשה תופיע כאן כמה דקות אחרי שהבדיקות של PR מסתיימות.
        </p>
      )}

      {state.kind === "ready" &&
        state.builds.map((build, index) => (
          <article key={build.id} className="surface-shadow grid gap-3 rounded-3xl border bg-card p-4">
            <div className="flex items-start justify-between gap-3">
              <div className="grid gap-1">
                <div className="flex flex-wrap items-center gap-2">
                  {index === 0 && (
                    <span className="rounded-full bg-emerald-100 px-2 py-0.5 text-xs font-semibold text-emerald-800 dark:bg-emerald-900/50 dark:text-emerald-200">
                      הכי חדשה
                    </span>
                  )}
                  {build.pr && <span className="text-xs font-semibold text-muted-foreground">PR #{build.pr}</span>}
                </div>
                <h2 className="font-semibold leading-snug">{build.title || build.branch || "גרסת בדיקה"}</h2>
                <p className="text-xs text-muted-foreground" dir="auto">
                  {new Date(build.created_at).toLocaleString("he-IL", { dateStyle: "medium", timeStyle: "short" })} · גרסה{" "}
                  {build.version} ({build.build}) · {build.sha.slice(0, 7)}
                </p>
              </div>
            </div>
            <a
              href={build.installUrl}
              className={cn(buttonVariants({ size: "lg" }), "h-11 w-full text-base")}
            >
              <Download className="size-4" /> התקנה
            </a>
          </article>
        ))}

      <section className="grid gap-1 text-xs text-muted-foreground">
        <p>הגרסאות נשמרות באחסון פרטי, וקישורי ההתקנה תקפים לשעה. רק 8 הגרסאות האחרונות נשמרות.</p>
        <p>גרסת בדיקה מותקנת רק על אייפונים שרשומים בחשבון המפתחים של Apple, ומחליפה את הגרסה שמותקנת כרגע.</p>
      </section>
    </div>
  );
}
