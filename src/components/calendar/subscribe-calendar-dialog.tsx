"use client";

import { useEffect, useState } from "react";
import { CalendarPlus, Check, Copy, Loader2, RefreshCw } from "lucide-react";
import { useT } from "@/lib/i18n/store";
import { calendarFeedUrl, calendarWebcalUrl } from "@/lib/calendar/feed-url";
import { createClient } from "@/lib/supabase/client";
import { Button, buttonVariants } from "@/components/ui/button";
import { Dialog, DialogContent, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { cn } from "@/lib/utils";
import { toast } from "sonner";

async function fetchFeedToken(rotate: boolean): Promise<string | null> {
  const { data, error } = await createClient().rpc("my_calendar_feed_token" as never, { p_rotate: rotate } as never);
  if (error || typeof data !== "string") return null;
  return data;
}

/** Explains what to actually do with the calendar subscription link — a
 * bare "copy link" button (the original implementation) left people with a
 * URL on their clipboard and no idea what came next. The link is personal:
 * it carries the member's secret feed token. */
export function SubscribeCalendarDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const t = useT();
  const [copied, setCopied] = useState(false);
  const [token, setToken] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const [rotating, setRotating] = useState(false);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    if (!open || token) return;
    let cancelled = false;
    void fetchFeedToken(false).then((value) => {
      if (cancelled) return;
      setToken(value);
      setFailed(value === null);
    });
    return () => {
      cancelled = true;
    };
  }, [open, token, attempt]);

  async function copyLink() {
    if (!token) return;
    await navigator.clipboard.writeText(calendarFeedUrl(token));
    setCopied(true);
    toast.success(t("calendarLinkCopied"));
    setTimeout(() => setCopied(false), 2000);
  }

  async function rotate() {
    setRotating(true);
    const value = await fetchFeedToken(true);
    setRotating(false);
    if (!value) {
      toast.error(t("calendarLinkFailed"));
      return;
    }
    setToken(value);
    toast.success(t("calendarLinkResetDone"));
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="sm:max-w-md">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <CalendarPlus className="size-4" /> {t("subscribeCalendar")}
          </DialogTitle>
        </DialogHeader>

        <div className="flex min-w-0 flex-col gap-4 text-sm">
          {!token ? (
            <div className="flex items-center gap-2 text-muted-foreground" role="status">
              {failed ? (
                <>
                  <span>{t("calendarLinkFailed")}</span>
                  <Button variant="outline" size="sm" onClick={() => {
                      setFailed(false);
                      setAttempt((n) => n + 1);
                    }}
                  >
                    <RefreshCw className="size-3.5" />
                  </Button>
                </>
              ) : (
                <>
                  <Loader2 className="size-4 animate-spin" /> {t("calendarLinkLoading")}
                </>
              )}
            </div>
          ) : (
            <>
              <div className="flex flex-col gap-1.5">
                {/* webcal:// (rather than https://) is what makes iOS/macOS
                    Calendar and many Android calendar apps recognize this as a
                    subscription and open their own add-calendar screen directly. */}
                <a href={calendarWebcalUrl(token)} className={cn(buttonVariants({ variant: "default" }), "w-full gap-2")}>
                  <CalendarPlus className="size-4" />
                  {t("openInCalendarApp")}
                </a>
                <p className="text-xs text-muted-foreground">{t("openInCalendarAppHint")}</p>
              </div>

              <div className="flex min-w-0 items-center gap-2 rounded-lg border p-2">
                <code dir="ltr" className="min-w-0 flex-1 truncate text-xs text-muted-foreground">
                  {calendarFeedUrl(token)}
                </code>
                <Button variant="outline" size="icon-sm" onClick={() => void copyLink()} aria-label={t("copyCalendarLink")}>
                  {copied ? <Check className="size-3.5" /> : <Copy className="size-3.5" />}
                </Button>
              </div>
              <p className="text-xs text-muted-foreground">{t("calendarLinkPrivate")}</p>
            </>
          )}

          <div className="flex flex-col gap-2 rounded-lg bg-muted/40 p-3">
            <div>
              <p className="font-medium">{t("calendarInstructionsGoogleTitle")}</p>
              <p dir="auto" className="text-muted-foreground">
                {t("calendarInstructionsGoogleBody")}
              </p>
            </div>
            <div>
              <p className="font-medium">{t("calendarInstructionsAppleTitle")}</p>
              <p dir="auto" className="text-muted-foreground">
                {t("calendarInstructionsAppleBody")}
              </p>
            </div>
          </div>

          {token && (
            <Button variant="ghost" size="sm" className="self-start gap-1.5 text-muted-foreground" disabled={rotating} onClick={() => void rotate()}>
              {rotating ? <Loader2 className="size-3.5 animate-spin" /> : <RefreshCw className="size-3.5" />}
              {t("calendarLinkReset")}
            </Button>
          )}
        </div>
      </DialogContent>
    </Dialog>
  );
}
