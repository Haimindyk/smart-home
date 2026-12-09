"use client";

import { useEffect, useState } from "react";
import { format } from "date-fns";
import { BellPlus } from "lucide-react";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import { useReminders } from "@/lib/reminders/store";
import { createClient } from "@/lib/supabase/client";

/** Reminders other members suggested to me, waiting for my approval (shown on the home screen). */
export function ReminderProposals() {
  const t = useT();
  const memberId = useIdentity((s) => s.actingMemberId);
  const byTask = useReminders((s) => s.byTask);
  const load = useReminders((s) => s.load);
  const approve = useReminders((s) => s.approve);
  const remove = useReminders((s) => s.remove);
  const tasks = useAppStore((s) => s.tasks);
  const members = useAppStore((s) => s.members);
  const [busy, setBusy] = useState(false);

  const reload = useReminders((s) => s.reload);
  useEffect(() => {
    if (memberId && navigator.onLine) void load(memberId);
  }, [memberId, load]);
  // A suggestion (or its approval) made on another device arrives straight away.
  useEffect(() => {
    if (!memberId) return;
    const supabase = createClient();
    const channel = supabase
      .channel(`my-reminders:${crypto.randomUUID()}`)
      .on("postgres_changes" as never, { event: "*", schema: "public", table: "task_reminders" }, () => void reload(memberId))
      .subscribe();
    return () => {
      void supabase.removeChannel(channel);
    };
  }, [memberId, reload]);

  const incoming = Object.values(byTask)
    .flat()
    .filter((r) => r.member_id === memberId && r.status === "proposed" && tasks[r.task_id] && !tasks[r.task_id].deleted_at);
  if (!memberId || incoming.length === 0) return null;

  async function act(run: () => Promise<boolean>) {
    setBusy(true);
    const ok = await run();
    setBusy(false);
    if (!ok) toast.error(t("reminderFailed"));
  }

  return (
    <section className="mb-4 rounded-2xl border border-primary/30 bg-primary/5 p-3">
      <h2 className="mb-2 flex items-center gap-1.5 text-sm font-semibold">
        <BellPlus className="size-4" /> {t("reminderProposalsTitle")}
      </h2>
      <ul className="grid gap-2">
        {incoming.map((r) => {
          const task = tasks[r.task_id];
          const when =
            r.before_due_minutes != null
              ? t("reminderBeforeDue")
              : r.repeat === "daily"
                ? `${t("reminderEveryDay")} ${format(new Date(r.remind_at), "HH:mm")}`
                : r.repeat === "weekly"
                  ? `${t("reminderWeekly")} ${format(new Date(r.remind_at), "HH:mm")}`
                  : format(new Date(r.remind_at), "d/M HH:mm");
          return (
            <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 text-sm">
              <span dir="auto">
                <strong>{members[r.proposed_by ?? ""]?.display_name ?? ""}</strong> · {task.emoji ? `${task.emoji} ` : ""}
                {task.title} · {when}
              </span>
              <span className="flex gap-1">
                <Button size="sm" disabled={busy} onClick={() => void act(() => approve(r.task_id, r.id))}>
                  {t("reminderApprove")}
                </Button>
                <Button size="sm" variant="ghost" disabled={busy} onClick={() => void act(() => remove(r.task_id, r.id))}>
                  {t("reminderDecline")}
                </Button>
              </span>
            </li>
          );
        })}
      </ul>
    </section>
  );
}
