"use client";

import { useMemo, useRef, useState } from "react";
import { Camera, Loader2, RotateCw } from "lucide-react";
import { toast } from "sonner";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import { useReminders } from "@/lib/reminders/store";
import { daysUntil, nextRenewal, RENEWAL_PERIODS, renewalPeriodLabel, yearlyCost } from "@/lib/renewals/next";
import { scanPhoto } from "@/lib/assistant/scan";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { TaskEditorSheet } from "@/components/tasks/task-editor-sheet";
import { cn } from "@/lib/utils";
import type { Section, Task } from "@/types/domain";

/** Reminders a renewal gets by default: a month, a week and a day before (at 09:00, see task_reminder_base). */
const DEFAULT_REMINDERS = [43_200, 10_080, 1_440];

const money = (n: number) => `₪${Math.round(n).toLocaleString("he-IL")}`;

/** The "renewals" category: what renews next first, how long is left, the yearly cost, and "renewed" in one tap. */
export function RenewalsList({ section }: { section: Section }) {
  const t = useT();
  const tasksById = useAppStore((s) => s.tasks);
  const createTask = useAppStore((s) => s.createTask);
  const updateTask = useAppStore((s) => s.updateTask);
  const toggle = useAppStore((s) => s.toggleTaskCompleted);
  const me = useIdentity((s) => s.actingMemberId);
  const addReminder = useReminders((s) => s.add);
  const [editing, setEditing] = useState<string | null>(null);
  const [title, setTitle] = useState("");
  const [date, setDate] = useState("");
  const [amount, setAmount] = useState("");
  const [provider, setProvider] = useState("");
  const [months, setMonths] = useState<number | null>(12);
  const [scanning, setScanning] = useState(false);
  const [showHandled, setShowHandled] = useState(false);
  const fileRef = useRef<HTMLInputElement>(null);

  const { open, handled } = useMemo(() => {
    const all = Object.values(tasksById).filter((x) => x.section_id === section.id && !x.deleted_at && !x.parent_task_id);
    const byDue = (a: Task, b: Task) => (a.due_at ?? "9999").localeCompare(b.due_at ?? "9999");
    return { open: all.filter((x) => !x.is_completed).sort(byDue), handled: all.filter((x) => x.is_completed).sort(byDue) };
  }, [tasksById, section.id]);
  const yearly = open.reduce((sum, x) => sum + yearlyCost(x.price, x.repeat_months), 0);

  async function add() {
    const name = title.trim();
    if (!name) return;
    const due = date ? new Date(`${date}T00:00:00`) : null;
    const id = await createTask({
      sectionId: section.id,
      title: name,
      createdBy: me,
      extra: {
        due_at: due?.toISOString() ?? null,
        price: amount ? Number(amount) : null,
        currency: amount ? "ILS" : null,
        provider: provider.trim() || null,
        repeat_months: months,
      },
    });
    setTitle(""); setDate(""); setAmount(""); setProvider(""); setMonths(12);
    if (due && me) {
      // The row has to reach the server before its reminders can point at it.
      for (const minutes of DEFAULT_REMINDERS) {
        for (let attempt = 0; attempt < 3; attempt++) {
          if (await addReminder(me, id, { kind: "beforeDue", minutes })) break;
          await new Promise((r) => setTimeout(r, 1500));
        }
      }
    }
  }

  async function scan(file: File) {
    setScanning(true);
    const result = await scanPhoto("renewal", file);
    setScanning(false);
    if ("error" in result) { toast.error(t("renewalScanFailed")); return; }
    if (result.title) setTitle(result.title);
    if (/^\d{4}-\d{2}-\d{2}$/.test(result.dueDate)) setDate(result.dueDate);
    if (result.amount > 0) setAmount(String(Math.round(result.amount * 100) / 100));
    if (result.provider) setProvider(result.provider);
    setMonths(RENEWAL_PERIODS.includes(result.repeatMonths as never) ? result.repeatMonths || null : result.repeatMonths > 0 ? 12 : null);
  }

  function renew(task: Task) {
    if (!task.repeat_months || !task.due_at) { void toggle(task.id, me); return; }
    void updateTask(task.id, { due_at: nextRenewal(new Date(task.due_at), task.repeat_months).toISOString() });
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="grid gap-2 rounded-2xl bg-muted/50 p-3">
        <div className="flex gap-2">
          <Input dir="auto" value={title} onChange={(e) => setTitle(e.target.value)} placeholder={t("renewalTitlePlaceholder")}
            onKeyDown={(e) => { if (e.key === "Enter") void add(); }} />
          <Button variant="outline" size="icon" aria-label={t("renewalScan")} title={t("renewalScan")} disabled={scanning}
            onClick={() => fileRef.current?.click()}>
            {scanning ? <Loader2 className="size-4 animate-spin" /> : <Camera className="size-4" />}
          </Button>
          <input ref={fileRef} type="file" accept="image/*" capture="environment" hidden
            onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ""; if (f) void scan(f); }} />
        </div>
        {scanning && <p className="text-xs text-muted-foreground">{t("renewalScanning")}</p>}
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          <Input type="date" value={date} onChange={(e) => setDate(e.target.value)} aria-label="date" />
          <Input type="number" inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} placeholder={t("renewalAmount")} />
          <Input dir="auto" value={provider} onChange={(e) => setProvider(e.target.value)} placeholder={t("renewalProvider")} />
          <select className="h-9 rounded-md border bg-background px-2 text-sm" value={months ?? ""} aria-label={t("renewalRepeat")}
            onChange={(e) => setMonths(e.target.value === "" ? null : Number(e.target.value))}>
            {RENEWAL_PERIODS.map((m) => <option key={m ?? "once"} value={m ?? ""}>{renewalPeriodLabel(m, t)}</option>)}
          </select>
        </div>
        <Button onClick={() => void add()} disabled={!title.trim()}>{t("renewalAdd")}</Button>
      </div>

      {yearly > 0 && <p className="text-sm text-muted-foreground">{money(yearly)} {t("renewalYearlyCost")}</p>}
      {open.length === 0 && <p className="py-6 text-center text-sm text-muted-foreground">{t("renewalEmpty")}</p>}

      {open.map((task) => <RenewalRow key={task.id} task={task} onOpen={() => setEditing(task.id)} onRenew={() => renew(task)} />)}

      {handled.length > 0 && (
        <button className="text-start text-sm text-muted-foreground" onClick={() => setShowHandled((v) => !v)}>
          {t("renewalHandled")} ({handled.length})
        </button>
      )}
      {showHandled && handled.map((task) => <RenewalRow key={task.id} task={task} onOpen={() => setEditing(task.id)} />)}

      <TaskEditorSheet taskId={editing} sectionKind="renewals" onOpenChange={(o) => !o && setEditing(null)} />
    </div>
  );
}

function RenewalRow({ task, onOpen, onRenew }: { task: Task; onOpen: () => void; onRenew?: () => void }) {
  const t = useT();
  const days = task.due_at ? daysUntil(new Date(task.due_at)) : null;
  const left = days === null ? null : days === 0 ? t("renewalToday") : days > 0 ? t("renewalDaysLeft").replace("{n}", String(days)) : t("renewalLate").replace("{n}", String(-days));
  const tone = days === null ? "bg-muted text-muted-foreground" : days < 0 ? "bg-red-500/15 text-red-600" : days <= 30 ? "bg-amber-500/15 text-amber-700 dark:text-amber-400" : "bg-teal-500/15 text-teal-700 dark:text-teal-400";
  return (
    <div className={cn("flex items-center gap-3 rounded-2xl border p-3", task.is_completed && "opacity-60")}>
      <button className="min-w-0 flex-1 text-start" onClick={onOpen}>
        <p dir="auto" className="truncate font-medium">{task.emoji ? `${task.emoji} ` : ""}{task.title}</p>
        <p className="truncate text-xs text-muted-foreground">
          {[task.provider, task.due_at && new Date(task.due_at).toLocaleDateString("he-IL"), task.price ? money(task.price) : null,
            task.repeat_months ? renewalPeriodLabel(task.repeat_months, t) : null].filter(Boolean).join(" · ")}
        </p>
      </button>
      {left && <span className={cn("shrink-0 rounded-full px-2 py-0.5 text-xs font-medium tabular-nums", tone)}>{left}</span>}
      {onRenew && (
        <Button size="sm" variant="secondary" onClick={onRenew} className="shrink-0">
          <RotateCw className="size-3.5" /> {t("renewalDone")}
        </Button>
      )}
    </div>
  );
}
