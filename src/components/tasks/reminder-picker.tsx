"use client";

import { useEffect, useState } from "react";
import { format } from "date-fns";
import { Bell, BellOff, Loader2 } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import { reminderPresets, toLocalInputValue } from "@/lib/reminders/presets";
import { useReminders } from "@/lib/reminders/store";

const isFuture = (at: Date) => at.getTime() > Date.now();

/** "Remind me": a notification to me only, at a time I choose, about this task. */
export function ReminderPicker({ taskId }: { taskId: string }) {
  const t = useT();
  const memberId = useIdentity((s) => s.actingMemberId);
  const reminder = useReminders((s) => s.byTask[taskId]);
  const load = useReminders((s) => s.load);
  const save = useReminders((s) => s.set);
  const clear = useReminders((s) => s.clear);
  const [busy, setBusy] = useState(false);
  const [custom, setCustom] = useState("");
  const [now] = useState(() => new Date());
  const notificationsOff = typeof Notification !== "undefined" && Notification.permission !== "granted";

  useEffect(() => {
    if (memberId) void load(memberId);
  }, [memberId, load]);

  if (!memberId) return null;

  async function remindAt(at: Date) {
    if (!memberId) return;
    if (!isFuture(at)) {
      toast.error(t("reminderInPast"));
      return;
    }
    setBusy(true);
    const ok = await save(memberId, taskId, at);
    setBusy(false);
    if (ok) toast.success(`${t("reminderSet")} ${format(at, "d/M HH:mm")}`);
    else toast.error(t("reminderFailed"));
  }

  async function remove() {
    setBusy(true);
    const ok = await clear(taskId);
    setBusy(false);
    if (!ok) toast.error(t("reminderFailed"));
  }

  return (
    <div className="grid gap-2">
      <Label className="flex items-center gap-1.5">
        <Bell className="size-3.5" /> {t("remindMe")}
      </Label>
      {reminder ? (
        <div className="flex items-center justify-between gap-2 rounded-lg border px-3 py-2 text-sm">
          <span>
            {t("reminderAt")} <span dir="ltr">{format(new Date(reminder.remind_at), "d/M HH:mm")}</span>
          </span>
          <Button variant="ghost" size="sm" className="gap-1" disabled={busy} onClick={() => void remove()}>
            {busy ? <Loader2 className="size-3.5 animate-spin" /> : <BellOff className="size-3.5" />}
            {t("reminderCancel")}
          </Button>
        </div>
      ) : (
        <div className="flex flex-wrap gap-2">
          {reminderPresets(now).map((preset) => (
            <Button key={preset.key} variant="outline" size="sm" disabled={busy} onClick={() => void remindAt(preset.at)}>
              {t(preset.key === "inOneHour" ? "reminderInOneHour" : preset.key === "tonight" ? "reminderTonight" : "reminderTomorrowMorning")}
            </Button>
          ))}
        </div>
      )}
      <div className="flex items-center gap-2">
        <Input
          type="datetime-local"
          dir="ltr"
          aria-label={t("reminderCustom")}
          min={toLocalInputValue(now)}
          value={custom}
          onChange={(e) => setCustom(e.target.value)}
          className="h-8 flex-1"
        />
        <Button size="sm" variant="secondary" disabled={!custom || busy} onClick={() => void remindAt(new Date(custom))}>
          {reminder ? t("reminderMove") : t("reminderSetButton")}
        </Button>
      </div>
      {notificationsOff && <p className="text-xs text-muted-foreground">{t("reminderNeedsNotifications")}</p>}
    </div>
  );
}
