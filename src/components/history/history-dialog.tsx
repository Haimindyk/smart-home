"use client";

import { useMemo, useState } from "react";
import { formatDistanceToNow } from "date-fns";
import { he, enUS } from "date-fns/locale";
import { History as HistoryIcon, RotateCcw, Undo2 } from "lucide-react";
import { useAppStore } from "@/lib/store/app-store";
import { useIdentity } from "@/lib/identity";
import { useLocaleStore, useT } from "@/lib/i18n/store";
import { recentlyDeleted, undoFor, type UndoAction } from "@/lib/history/undo";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { MemberAvatar } from "@/components/identity/member-avatar";
import type { MessageKey } from "@/lib/i18n/messages";
import { cn } from "@/lib/utils";

const ACTION_KEYS: Record<string, MessageKey> = {
  created: "action_created",
  updated: "action_updated",
  renamed: "action_renamed",
  completed: "action_completed",
  uncompleted: "action_uncompleted",
  deleted: "action_deleted",
  restored: "action_restored",
};

type Tab = "activity" | "deleted";

export function HistoryDialog({ open, onOpenChange }: { open: boolean; onOpenChange: (open: boolean) => void }) {
  const activityLog = useAppStore((s) => s.activityLog);
  const members = useAppStore((s) => s.members);
  const tasks = useAppStore((s) => s.tasks);
  const sections = useAppStore((s) => s.sections);
  const softDeleteTask = useAppStore((s) => s.softDeleteTask);
  const restoreTask = useAppStore((s) => s.restoreTask);
  const toggleTaskCompleted = useAppStore((s) => s.toggleTaskCompleted);
  const restoreSection = useAppStore((s) => s.restoreSection);
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  const locale = useLocaleStore((s) => s.locale);
  const t = useT();
  const [tab, setTab] = useState<Tab>("activity");
  const [openedAt] = useState(() => new Date());

  const entries = useMemo(
    () =>
      Object.values(activityLog).sort((a, b) => {
        if (a.seq !== b.seq) return a.seq < b.seq ? 1 : -1;
        return a.created_at < b.created_at ? 1 : -1;
      }),
    [activityLog]
  );
  const deleted = useMemo(() => recentlyDeleted(tasks, openedAt), [tasks, openedAt]);
  const dateLocale = locale === "he" ? he : enUS;

  function run(action: UndoAction) {
    switch (action.kind) {
      case "deleteTask":
        return void softDeleteTask(action.id);
      case "restoreTask":
        return void restoreTask(action.id);
      case "toggleTask":
        return void toggleTaskCompleted(action.id, action.completed ? actingMemberId : null);
      case "restoreSection":
        return void restoreSection(action.id);
    }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="max-h-[80vh] overflow-y-auto sm:max-w-md">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <HistoryIcon className="size-4" /> {t("history")}
          </DialogTitle>
        </DialogHeader>

        <div role="tablist" className="grid grid-cols-2 gap-1 rounded-lg bg-muted p-1 text-sm">
          {(["activity", "deleted"] as const).map((key) => (
            <button
              key={key}
              role="tab"
              aria-selected={tab === key}
              className={cn("rounded-md px-2 py-1.5 font-medium", tab === key ? "bg-background shadow-sm" : "text-muted-foreground")}
              onClick={() => setTab(key)}
            >
              {t(key === "activity" ? "historyActivity" : "historyDeleted")}
              {key === "deleted" && deleted.length > 0 ? ` (${deleted.length})` : ""}
            </button>
          ))}
        </div>

        {tab === "activity" ? (
          entries.length === 0 ? (
            <p className="py-6 text-center text-sm text-muted-foreground">{t("noHistoryYet")}</p>
          ) : (
            <ul className="flex flex-col gap-1">
              {entries.map((entry) => {
                const actor = entry.actor_id ? members[entry.actor_id] : undefined;
                const actionKey = ACTION_KEYS[entry.action] ?? "action_updated";
                const undo = undoFor(entry, tasks, sections);
                return (
                  <li key={entry.id} className="flex items-start gap-2.5 rounded-lg px-2 py-2 hover:bg-accent/50">
                    <MemberAvatar member={actor} className="size-6" emojiClassName="text-lg leading-none" fallbackEmoji="❔" />
                    <div className="flex min-w-0 flex-1 flex-col">
                      <p className="text-sm">
                        <span className="font-medium" style={actor ? { color: actor.color } : undefined}>
                          {actor?.display_name ?? t("guest")}
                        </span>{" "}
                        <span className="text-muted-foreground">{t(actionKey)}</span>{" "}
                        <span dir="auto" className="font-medium">
                          {entry.summary ?? ""}
                        </span>
                      </p>
                      <span className="text-xs text-muted-foreground">
                        {formatDistanceToNow(new Date(entry.created_at), { addSuffix: true, locale: dateLocale })}
                      </span>
                    </div>
                    {undo && (
                      <Button variant="ghost" size="icon-sm" aria-label={t("historyUndo")} title={t("historyUndo")} onClick={() => run(undo)}>
                        <Undo2 className="size-3.5" />
                      </Button>
                    )}
                  </li>
                );
              })}
            </ul>
          )
        ) : deleted.length === 0 ? (
          <p className="py-6 text-center text-sm text-muted-foreground">{t("historyNoDeleted")}</p>
        ) : (
          <ul className="flex flex-col gap-1">
            {deleted.map((task) => (
              <li key={task.id} className="flex items-center gap-2.5 rounded-lg px-2 py-2 hover:bg-accent/50">
                <div className="flex min-w-0 flex-1 flex-col">
                  <span dir="auto" className="truncate text-sm font-medium">
                    {task.emoji ? `${task.emoji} ` : ""}
                    {task.title || "…"}
                  </span>
                  <span className="text-xs text-muted-foreground">
                    {sections[task.section_id]?.name ?? ""}
                    {" · "}
                    {formatDistanceToNow(new Date(task.deleted_at!), { addSuffix: true, locale: dateLocale })}
                  </span>
                </div>
                <Button variant="outline" size="sm" className="gap-1" onClick={() => void restoreTask(task.id)}>
                  <RotateCcw className="size-3.5" /> {t("historyRestore")}
                </Button>
              </li>
            ))}
          </ul>
        )}
        <p className="text-center text-xs text-muted-foreground">{t("historyKeptFor")}</p>
      </DialogContent>
    </Dialog>
  );
}
