"use client";

import { useEffect, useState } from "react";
import { CalendarPlus, Check, Copy, RefreshCw } from "lucide-react";
import { useT } from "@/lib/i18n/store";
import { calendarFeedUrl, calendarWebcalUrl } from "@/lib/calendar/feed-url";
import { createClient } from "@/lib/supabase/client";
import { useIdentity } from "@/lib/identity";
import { useAppStore } from "@/lib/store/app-store";
import { BROADCAST_SENDER_EMAIL } from "@/components/push/broadcast-message-dialog";
import { Button, buttonVariants } from "@/components/ui/button";
import { Dialog, DialogContent, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { cn } from "@/lib/utils";
import { toast } from "sonner";

/** Explains what to actually do with the calendar subscription link — a
 * bare "copy link" button (the original implementation) left people with a
 * URL on their clipboard and no idea what came next. */
export function SubscribeCalendarDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const t = useT();
  const [copied, setCopied] = useState(false);
  // The link carries the household's feed key, which only signed-in members can read.
  const [feedKey, setFeedKey] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  const isAdmin = useAppStore((s) => !!actingMemberId && s.members[actingMemberId]?.email === BROADCAST_SENDER_EMAIL);

  useEffect(() => {
    if (!open) return;
    let cancelled = false;
    createClient()
      .rpc("calendar_feed_key")
      .then(({ data, error }) => {
        if (cancelled) return;
        if (error || typeof data !== "string" || !data) setFailed(true);
        else {
          setFailed(false);
          setFeedKey(data);
        }
      });
    return () => {
      cancelled = true;
    };
  }, [open]);

  async function newLink() {
    if (!window.confirm(t("calendarNewLinkConfirm"))) return;
    const { data, error } = await createClient().rpc("rotate_calendar_feed_key");
    if (error || typeof data !== "string" || !data) {
      toast.error(t("calendarNewLinkFailed"));
      return;
    }
    setFeedKey(data);
    toast.success(t("calendarNewLinkDone"));
  }

  async function copyLink() {
    if (!feedKey) return;
    await navigator.clipboard.writeText(calendarFeedUrl(feedKey));
    setCopied(true);
    toast.success(t("calendarLinkCopied"));
    setTimeout(() => setCopied(false), 2000);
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
          {!feedKey ? (
            <p className="text-muted-foreground">{failed ? t("calendarLinkUnavailable") : t("calendarLinkLoading")}</p>
          ) : (
            <>
              <div className="flex flex-col gap-1.5">
                {/* webcal:// (rather than https://) is what makes iOS/macOS
                    Calendar and many Android calendar apps recognize this as a
                    subscription and open their own add-calendar screen directly. */}
                <a href={calendarWebcalUrl(feedKey)} className={cn(buttonVariants({ variant: "default" }), "w-full gap-2")}>
                  <CalendarPlus className="size-4" />
                  {t("openInCalendarApp")}
                </a>
                <p className="text-xs text-muted-foreground">{t("openInCalendarAppHint")}</p>
              </div>

              <div className="flex min-w-0 items-center gap-2 rounded-lg border p-2">
                <code dir="ltr" className="min-w-0 flex-1 truncate text-xs text-muted-foreground">
                  {calendarFeedUrl(feedKey)}
                </code>
                <Button variant="outline" size="icon-sm" onClick={() => void copyLink()} aria-label={t("copyCalendarLink")}>
                  {copied ? <Check className="size-3.5" /> : <Copy className="size-3.5" />}
                </Button>
              </div>
              <p className="text-xs text-muted-foreground">{t("calendarLinkPrivate")}</p>
              {isAdmin && (
                <Button variant="outline" size="sm" className="gap-2 self-start" onClick={() => void newLink()}>
                  <RefreshCw className="size-3.5" /> {t("calendarNewLink")}
                </Button>
              )}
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
        </div>
      </DialogContent>
    </Dialog>
  );
}
