"use client";

import { useState } from "react";
import { BellOff, X } from "lucide-react";
import { useT } from "@/lib/i18n/store";
import { useIdentity } from "@/lib/identity";
import { usePush } from "@/lib/push/use-push";
import { useStandalone } from "@/lib/pwa/use-standalone";
import { Button } from "@/components/ui/button";
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from "@/components/ui/dropdown-menu";
import { toast } from "sonner";

const SNOOZE_KEY = "notificationsBanner.snoozedUntil";
const NEVER_KEY = "notificationsBanner.never";
const SNOOZE_DAYS = 3;

function snoozedUntil(): number {
  try {
    if (window.localStorage.getItem(NEVER_KEY) === "1") return Number.POSITIVE_INFINITY;
    return Number(window.localStorage.getItem(SNOOZE_KEY)) || 0;
  } catch {
    return 0;
  }
}

/** Shown while this browser doesn't get the household's notifications (never turned on, or blocked), with a button
 * that turns them on. "Later" hides it for three days; "Don't remind me" hides it for good and says where to turn
 * notifications on later (the account menu's Notifications). Otherwise it comes back whenever they are off. An iPhone
 * browser tab can't receive notifications at all, so there the install guide is the way in and this stays hidden. */
export function NotificationsOffBanner() {
  const t = useT();
  const memberId = useIdentity((s) => s.actingMemberId);
  const { supported, permission, subscribed, checked, loading, subscribe } = usePush();
  const isStandalone = useStandalone();
  const [hiddenUntil, setHiddenUntil] = useState(() => (typeof window === "undefined" ? 0 : snoozedUntil()));
  const [now] = useState(() => Date.now());

  const isIOS = typeof navigator !== "undefined" && /iphone|ipad|ipod/i.test(navigator.userAgent);
  const off = permission !== "granted" || !subscribed;
  if (!memberId || !supported || !checked || !off || (isIOS && !isStandalone) || now < hiddenUntil) return null;

  const blocked = permission === "denied";

  function later() {
    const until = Date.now() + SNOOZE_DAYS * 86_400_000;
    try {
      window.localStorage.setItem(SNOOZE_KEY, String(until));
    } catch {
      // Private mode or blocked storage: it just hides for this visit.
    }
    setHiddenUntil(until);
  }

  function never() {
    try {
      window.localStorage.setItem(NEVER_KEY, "1");
    } catch {
      // Private mode or blocked storage: it just hides for this visit.
    }
    setHiddenUntil(Number.POSITIVE_INFINITY);
    toast(t("notificationsNeverTitle"), { description: t("notificationsNeverBody"), duration: 8000 });
  }

  async function enable() {
    if (await subscribe()) toast.success(t("notificationsOnNow"));
    else if (Notification.permission === "denied") toast.error(t("notificationsBlocked"));
  }

  return (
    <div className="mx-auto flex w-full max-w-3xl items-center gap-3 px-4 py-2" role="status" data-testid="push-banner">
      <span className="flex size-8 shrink-0 items-center justify-center rounded-xl bg-rose-100 text-rose-700 dark:bg-rose-950 dark:text-rose-300">
        <BellOff className="size-4" />
      </span>
      <div className="min-w-0 flex-1 text-sm">
        <p className="font-medium">{t("notificationsOffTitle")}</p>
        <p className="text-xs text-muted-foreground">{blocked ? t("notificationsBlockedHint") : t("notificationsOffBody")}</p>
      </div>
      {!blocked && (
        <Button size="sm" onClick={() => void enable()} disabled={loading}>
          {t("notificationsTurnOn")}
        </Button>
      )}
      <Button variant="ghost" size="sm" className="hidden text-muted-foreground sm:inline-flex" onClick={never}>
        {t("notificationsNever")}
      </Button>
      <DropdownMenu>
        <DropdownMenuTrigger render={<Button variant="ghost" size="icon-sm" aria-label={t("notificationsHide")} />}>
          <X className="size-4" />
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end">
          <DropdownMenuItem onClick={later}>{t("notificationsLater")}</DropdownMenuItem>
          <DropdownMenuItem onClick={never}>{t("notificationsNever")}</DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>
    </div>
  );
}
