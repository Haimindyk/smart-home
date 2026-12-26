"use client";

import { useEffect, useState } from "react";
import { format } from "date-fns";
import { Bell, Loader2, Repeat, X } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import type { MessageKey } from "@/lib/i18n/messages";
import { BEFORE_DUE_OPTIONS, firstOccurrence, reminderBase, reminderPresets, toLocalInputValue } from "@/lib/reminders/presets";
import { useReminders, type NewReminder, type Reminder } from "@/lib/reminders/store";
import { useAppStore } from "@/lib/store/app-store";
import { BROADCAST_SENDER_EMAIL } from "@/components/push/broadcast-message-dialog";
import { MemberAvatar } from "@/components/identity/member-avatar";

const isFuture = (at: Date) => at.getTime() > Date.now();
const WEEKDAYS: MessageKey[] = ["day_sun", "day_mon", "day_tue", "day_wed", "day_thu", "day_fri", "day_sat"];
const NO_REMINDERS: Reminder[] = [];

type Mode = "once" | "daily" | "weekly" | "beforeDue";

/** "Remind me": notifications to me only, about this task — once, every day, every week, or before its due date. */
export function ReminderPicker({ taskId, dueAt }: { taskId: string; dueAt: string | null }) {
  const t = useT();
  const memberId = useIdentity((s) => s.actingMemberId);
  const reminders = useReminders((s) => s.byTask[taskId] ?? NO_REMINDERS);
  const load = useReminders((s) => s.load);
  const add = useReminders((s) => s.add);
  const remove = useReminders((s) => s.remove);
  const approve = useReminders((s) => s.approve);
  const members = useAppStore((s) => s.members);
  const [forMember, setForMember] = useState<string | null>(null);
  // The household admin sets reminders for others directly; everyone else suggests them.
  const isAdmin = !!memberId && members[memberId]?.email === BROADCAST_SENDER_EMAIL;
  const [busy, setBusy] = useState(false);
  // A task dated more than two days ahead opens on "before the due date": "in an hour" makes no sense for it.
  const [mode, setMode] = useState<Mode>(() => (dueAt && new Date(dueAt).getTime() - Date.now() > 2 * 86_400_000 ? "beforeDue" : "once"));
  const [custom, setCustom] = useState("");
  const [time, setTime] = useState("09:00");
  const [weekday, setWeekday] = useState(() => new Date().getDay());
  const [now] = useState(() => new Date());
  const notificationsOff = typeof Notification !== "undefined" && Notification.permission !== "granted";

  useEffect(() => {
    if (memberId) void load(memberId);
  }, [memberId, load]);

  if (!memberId) return null;

  async function save(reminder: NewReminder) {
    if (!memberId) return;
    if (reminder.kind === "at" && reminder.repeat === "none" && !isFuture(reminder.at)) {
      toast.error(t("reminderInPast"));
      return;
    }
    setBusy(true);
    const target = forMember && forMember !== memberId ? forMember : undefined;
    const ok = await add(memberId, taskId, reminder, target, isAdmin);
    setBusy(false);
    if (ok) toast.success(t(target ? (isAdmin ? "reminderSetForOther" : "reminderSuggested") : "reminderSaved"));
    else toast.error(t("reminderFailed"));
  }

  function describe(r: Reminder): string {
    const at = new Date(r.remind_at);
    if (r.before_due_minutes != null) {
      const option = BEFORE_DUE_OPTIONS.find((o) => o.minutes === r.before_due_minutes);
      return `${option ? t(option.key) : `${r.before_due_minutes} min`} · ${format(at, "d/M HH:mm")}`;
    }
    if (r.repeat === "daily") return `${t("reminderEveryDay")} ${format(at, "HH:mm")}`;
    if (r.repeat === "weekly") return `${t("reminderEveryWeek")} ${t(WEEKDAYS[at.getDay()])} ${format(at, "HH:mm")}`;
    return format(at, "d/M HH:mm");
  }

  const mine = reminders.filter((r) => r.member_id === memberId && r.status === "active");
  const incoming = reminders.filter((r) => r.member_id === memberId && r.status === "proposed");
  const outgoing = reminders.filter((r) => r.proposed_by === memberId && r.status === "proposed" && r.member_id !== memberId);
  const setForOthers = reminders.filter((r) => r.proposed_by === memberId && r.status === "active" && r.member_id !== memberId);
  const others = Object.values(members).filter((m) => m.id !== memberId && m.email !== "assistant@kh.family");
  async function act(run: () => Promise<boolean>) {
    setBusy(true);
    const ok = await run();
    setBusy(false);
    if (!ok) toast.error(t("reminderFailed"));
  }

  const modes: { key: Mode; label: MessageKey }[] = [
    { key: "once", label: "reminderOnce" },
    { key: "daily", label: "reminderDaily" },
    { key: "weekly", label: "reminderWeekly" },
    ...(dueAt ? [{ key: "beforeDue" as const, label: "reminderBeforeDue" as MessageKey }] : []),
  ];

  return (
    <div className="grid gap-2">
      <Label className="flex items-center gap-1.5">
        <Bell className="size-3.5" /> {t("remindMe")}
      </Label>

      {incoming.length > 0 && (
        <ul className="grid gap-1">
          {incoming.map((r) => (
            <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-primary/40 bg-primary/5 px-3 py-1.5 text-sm">
              <span dir="auto">
                {t("reminderSuggestedBy")} {members[r.proposed_by ?? ""]?.display_name ?? ""}: {describe(r)}
              </span>
              <span className="flex gap-1">
                <Button size="sm" disabled={busy} onClick={() => void act(() => approve(taskId, r.id))}>
                  {t("reminderApprove")}
                </Button>
                <Button size="sm" variant="ghost" disabled={busy} onClick={() => void act(() => remove(taskId, r.id))}>
                  {t("reminderDecline")}
                </Button>
              </span>
            </li>
          ))}
        </ul>
      )}
      {outgoing.length > 0 && (
        <ul className="grid gap-1">
          {outgoing.map((r) => (
            <li key={r.id} className="flex items-center justify-between gap-2 rounded-lg border border-dashed px-3 py-1.5 text-sm text-muted-foreground">
              <span dir="auto">
                {t("reminderWaitingFor")} {members[r.member_id]?.display_name ?? ""}: {describe(r)}
              </span>
              <Button variant="ghost" size="icon-sm" aria-label={t("reminderCancel")} disabled={busy} onClick={() => void act(() => remove(taskId, r.id))}>
                <X className="size-3.5" />
              </Button>
            </li>
          ))}
        </ul>
      )}
      {setForOthers.length > 0 && (
        <ul className="grid gap-1">
          {setForOthers.map((r) => (
            <li key={r.id} className="flex items-center justify-between gap-2 rounded-lg border px-3 py-1.5 text-sm">
              <span dir="auto">
                {t("reminderSetFor")} {members[r.member_id]?.display_name ?? ""}: {describe(r)}
              </span>
              <Button variant="ghost" size="icon-sm" aria-label={t("reminderCancel")} disabled={busy} onClick={() => void act(() => remove(taskId, r.id))}>
                <X className="size-3.5" />
              </Button>
            </li>
          ))}
        </ul>
      )}
      {mine.length > 0 && (
        <ul className="grid gap-1">
          {mine.map((r) => (
            <li key={r.id} className="flex items-center justify-between gap-2 rounded-lg border px-3 py-1.5 text-sm">
              <span className="flex items-center gap-1.5">
                {r.repeat !== "none" ? <Repeat className="size-3.5 text-primary" /> : <Bell className="size-3.5 text-primary" />}
                <span dir="auto">
                  {describe(r)}
                  {r.proposed_by && r.proposed_by !== memberId && (
                    <span className="text-muted-foreground"> · {t("reminderSetBy")} {members[r.proposed_by]?.display_name ?? ""}</span>
                  )}
                </span>
              </span>
              {/* A reminder the admin set stays until the admin removes it. */}
              {!(r.proposed_by && r.proposed_by !== memberId) && (
                <Button
                  variant="ghost"
                  size="icon-sm"
                  aria-label={t("reminderCancel")}
                  disabled={busy}
                  onClick={() => {
                    setBusy(true);
                    void remove(taskId, r.id).then((ok) => {
                      setBusy(false);
                      if (!ok) toast.error(t("reminderFailed"));
                    });
                  }}
                >
                  <X className="size-3.5" />
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}

      {others.length > 0 && (
        <div className="grid gap-1.5">
          <span className="text-xs text-muted-foreground">{t("reminderFor")}</span>
          <div role="radiogroup" aria-label={t("reminderFor")} className="flex flex-wrap gap-3">
            {[{ id: memberId, name: t("reminderForMe") }, ...others.map((m) => ({ id: m.id, name: m.display_name }))].map((p) => {
              const on = (forMember ?? memberId) === p.id;
              return (
                <button
                  key={p.id ?? "me"}
                  type="button"
                  role="radio"
                  aria-checked={on}
                  onClick={() => setForMember(p.id)}
                  className={`flex w-14 flex-col items-center gap-1 text-xs transition-opacity ${on ? "font-semibold" : "text-muted-foreground opacity-60 hover:opacity-100"}`}
                >
                  <MemberAvatar member={p.id ? members[p.id] : undefined} className={`size-9 ${on ? "ring-2 ring-primary ring-offset-2 ring-offset-background" : ""}`} />
                  <span className="max-w-full truncate">{p.name}</span>
                </button>
              );
            })}
          </div>
          {forMember && forMember !== memberId && (
            <p className="text-xs text-muted-foreground">{isAdmin ? t("reminderAdminSetsNow") : t("reminderNeedsApproval")}</p>
          )}
        </div>
      )}
      <div role="tablist" className="flex flex-wrap gap-1">
        {modes.map((m) => (
          <Button key={m.key} role="tab" aria-selected={mode === m.key} size="sm" variant={mode === m.key ? "secondary" : "ghost"} onClick={() => setMode(m.key)}>
            {t(m.label)}
          </Button>
        ))}
      </div>

      {mode === "once" && (
        <>
          <div className="flex flex-wrap gap-2">
            {reminderPresets(now).map((preset) => (
              <Button key={preset.key} variant="outline" size="sm" disabled={busy} onClick={() => void save({ kind: "at", at: preset.at, repeat: "none" })}>
                {t(preset.key === "inOneHour" ? "reminderInOneHour" : preset.key === "tonight" ? "reminderTonight" : "reminderTomorrowMorning")}
              </Button>
            ))}
          </div>
          <div className="flex items-center gap-2">
            <Input type="datetime-local" dir="ltr" aria-label={t("reminderCustom")} min={toLocalInputValue(now)} value={custom} onChange={(e) => setCustom(e.target.value)} className="h-8 flex-1" />
            <Button size="sm" variant="secondary" disabled={!custom || busy} onClick={() => void save({ kind: "at", at: new Date(custom), repeat: "none" })}>
              {t("reminderSetButton")}
            </Button>
          </div>
        </>
      )}

      {(mode === "daily" || mode === "weekly") && (
        <div className="flex flex-wrap items-center gap-2">
          {mode === "weekly" && (
            <select aria-label={t("reminderWeekday")} className="h-8 rounded-md border bg-transparent px-2 text-sm" value={weekday} onChange={(e) => setWeekday(Number(e.target.value))}>
              {WEEKDAYS.map((key, i) => (
                <option key={key} value={i}>
                  {t(key)}
                </option>
              ))}
            </select>
          )}
          <Input type="time" dir="ltr" aria-label={t("reminderTime")} value={time} onChange={(e) => setTime(e.target.value)} className="h-8 w-28" />
          <Button
            size="sm"
            variant="secondary"
            disabled={!time || busy}
            onClick={() => void save({ kind: "at", at: firstOccurrence(new Date(), time, mode === "weekly" ? weekday : undefined), repeat: mode })}
          >
            {busy ? <Loader2 className="size-3.5 animate-spin" /> : t("reminderSetButton")}
          </Button>
        </div>
      )}

      {mode === "beforeDue" && dueAt && (
        <div className="flex flex-wrap gap-2">
          {BEFORE_DUE_OPTIONS.filter((o) => reminderBase(new Date(dueAt)).getTime() - o.minutes * 60_000 > now.getTime()).map((o) => (
            <Button key={o.minutes} variant="outline" size="sm" disabled={busy} onClick={() => void save({ kind: "beforeDue", minutes: o.minutes })}>
              {t(o.key)}
            </Button>
          ))}
        </div>
      )}

      {notificationsOff && <p className="text-xs text-muted-foreground">{t("reminderNeedsNotifications")}</p>}
    </div>
  );
}
