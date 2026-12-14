"use client";
import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import { useHealthStore } from "@/lib/health/store";
import { wellnessRequest } from "@/lib/health/wellness-api";
import { adult } from "../../../supabase/functions/_shared/wellness-core";
import { localDate } from "@/lib/health/calculations";
import { useHealthText } from "@/lib/health/i18n";
import { Disclosure, ErrorText } from "./shared";
const capabilities = new Map<
  string,
  {
    until: number;
    promise: Promise<{ available: boolean; serviceReady: boolean }>;
  }
>();
function capability(owner: string) {
  const cached = capabilities.get(owner);
  if (cached && cached.until > Date.now()) return cached.promise;
  const promise = wellnessRequest<{
    available: boolean;
    serviceReady: boolean;
  }>({ action: "capabilities" });
  capabilities.set(owner, { until: Date.now() + 30000, promise });
  promise.catch(() => capabilities.delete(owner));
  return promise;
}
export function useWellnessAvailability() {
  const owner = useHealthStore((s) => s.owner),
    profile = useHealthStore((s) => s.data.health_profiles[0]?.data),
    pending = useHealthStore((s) => s.pending);
  const [retry, setRetry] = useState(0);
  const [state, setState] = useState<{
    owner: string | null;
    available: boolean;
    serviceReady: boolean;
    checked: boolean;
  }>({ owner: null, available: false, serviceReady: false, checked: false });
  useEffect(() => {
    let cancelled = false;
    const recheck = () => setRetry((n) => n + 1);
    window.addEventListener("wellness:availability", recheck);
    window.addEventListener("online", recheck);
    window.addEventListener("focus", recheck);
    if (owner)
      void capability(owner)
        .then((r) => {
          if (!cancelled)
            setState({
              owner,
              available: r.available,
              serviceReady: r.serviceReady,
              checked: true,
            });
        })
        .catch(() => {
          if (!cancelled)
            setState({
              owner,
              available: false,
              serviceReady: false,
              checked: true,
            });
        });
    return () => {
      cancelled = true;
      window.removeEventListener("wellness:availability", recheck);
      window.removeEventListener("online", recheck);
      window.removeEventListener("focus", recheck);
    };
  }, [owner, retry, pending]);
  const eligible = !!profile && adult(profile, localDate(profile.timezone));
  return {
    retry: () => {
      if (owner) capabilities.delete(owner);
      window.dispatchEvent(new Event("wellness:availability"));
    },
    pending,
    manageReady: state.owner === owner && state.serviceReady && pending === 0,
    available: state.owner === owner && state.available,
    checked: state.owner === owner && state.checked,
    eligible,
    consented: !!profile?.aiProviderConsent,
    ready:
      state.owner === owner &&
      state.available &&
      eligible &&
      !!profile?.aiProviderConsent &&
      pending === 0,
  };
}
export function AiConsent() {
  const h = useHealthText(),
    profile = useHealthStore((s) => s.data.health_profiles[0]),
    save = useHealthStore((s) => s.save),
    state = useWellnessAvailability();
  const [error, setError] = useState<string | null>(null),
    [busy, setBusy] = useState(false);
  if (!state.checked)
    return (
      <p role="status" className="text-sm text-muted-foreground">
        {h("בודק זמינות המאמן…", "Checking AI availability…")}
      </p>
    );
  if (!state.available)
    return (
      <div className="rounded-xl bg-muted p-3 text-sm">
        <p>
          {h(
            "ה־AI עדיין לא זמין. אפשר להמשיך ידנית.",
            "AI is not available yet. Manual logging is ready.",
          )}
        </p>
        <Button variant="outline" className="mt-2" onClick={state.retry}>
          {h("בדיקה מחדש", "Check again")}
        </Button>
      </div>
    );
  if (state.pending > 0)
    return (
      <div role="status" className="text-sm">
        <p>
          {h(
            "ממתין לסנכרון היומן לפני שימוש ב־AI.",
            "Sync your diary before using AI.",
          )}
        </p>
        <Button
          variant="outline"
          onClick={() => void useHealthStore.getState().flush()}
        >
          {h("סנכרון מחדש", "Retry sync")}
        </Button>
      </div>
    );
  if (!state.eligible)
    return (
      <p className="text-sm text-muted-foreground">
        {h(
          "המלצות AI זמינות מגיל 18, לאחר השלמת תאריך לידה בהגדרות.",
          "AI recommendations are for adults 18+. Complete your birth date in Settings.",
        )}
      </p>
    );
  if (state.consented) return null;
  return (
    <div className="rounded-xl border bg-muted/30 p-4 text-sm">
      <p>
        {h(
          "התכונה הזאת שולחת מידע לשירות AI חיצוני: Cloudflare, Inc. (שירות Cloudflare Workers AI). נשלח רק מה שנדרש לבקשה: תמונה או תיאור של ארוחה, ההודעות שלך למאמן, ולשאלות המאמן והתוכנית גם נתוני היומן הרלוונטיים (ארוחות, יעדים, אימונים, משקל, גיל ונתוני פעילות כמו צעדים, דופק ושינה). תמונת הארוחה או התיאור שלה בלבד נשלחים גם ל־Google LLC (שירות Gemini API), שמנתחת אותה קודם, ו־Cloudflare משמשת כגיבוי; Google מעבדת אותם לפי תנאי Gemini API, ובשירות החינמי עשויה להשתמש בהם גם לשיפור המוצרים שלה. שום דבר לא נשלח לפני שתאשר.",
          "This feature sends data to an outside AI service: Cloudflare, Inc. (Cloudflare Workers AI). Only what the request needs is sent: a meal photo or description, your messages to the coach, and for coach and plan requests the relevant diary data (meals, goals, workouts, weight, age and activity such as steps, heart rate and sleep). A meal's photo or description, and nothing else, is also sent to Google LLC (Gemini API), which analyses it first, with Cloudflare as the backup; Google processes it under the Gemini API terms and, on the free tier, may use it to improve its products. Nothing is sent until you agree.",
        )}
      </p>
      <Disclosure
        className="health-help"
        title={h("פרטיות ואופן השימוש", "Privacy and use")}
      >
        <p>
          {h(
            "לא נשלחים שם, קוד PIN, סיסמאות או פרטי חשבון. המידע משמש רק כדי לענות לך ואינו משמש לפרסום. אפשר לבטל בכל עת בהגדרות, ואז שום דבר לא יישלח.",
            "Your name, PIN, passwords and account details are never sent. The data is used only to answer you and never for ads. You can withdraw at any time in Settings, and then nothing is sent.",
          )}
        </p>
      </Disclosure>
      <ErrorText error={error} />
      <Button
        className="mt-3"
        disabled={busy || !profile}
        onClick={async () => {
          if (!profile) return;
          setBusy(true);
          setError(null);
          try {
            await save(
              "health_profiles",
              { ...profile.data, aiProviderConsent: true, aiGoogleMealConsent: true },
              profile,
            );
          } catch (e) {
            setError(e instanceof Error ? e.message : "failed");
          } finally {
            setBusy(false);
          }
        }}
      >
        {h("מאשר/ת שליחה ל־Cloudflare ול־Google", "Allow sending to Cloudflare and Google")}
      </Button>
    </div>
  );
}
