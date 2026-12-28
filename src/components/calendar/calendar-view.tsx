"use client";

import { useEffect, useMemo, useState } from "react";
import { useIdentity } from "@/lib/identity";
import { CalendarPlus, Gift, Plus } from "lucide-react";
import { useAppStore } from "@/lib/store/app-store";
import { useHealthText } from "@/lib/health/i18n";
import { useT, useLocaleStore } from "@/lib/i18n/store";
import { Button } from "@/components/ui/button";
import { Calendar } from "@/components/ui/calendar";
import { EventDialog } from "@/components/calendar/event-dialog";
import { GiftsDialog } from "@/components/gifts/gifts-dialog";
import { useEventReminders } from "@/lib/reminders/event-store";
import { SubscribeCalendarDialog } from "@/components/calendar/subscribe-calendar-dialog";
import { nextOccurrence, dateKey, spanDays } from "@/lib/calendar/occurrences";
import { downloadEventIcs } from "@/lib/calendar/ics-event";
import { addDays, eachDayOfInterval } from "date-fns";
import type { FamilyEvent } from "@/types/domain";
import { he as heLocale, enUS } from "react-day-picker/locale";

type CalendarItem = {
  id: string;
  date: Date;
  title: string;
  emoji: string | null;
  kind: "event" | "task" | "chore";
  event?: FamilyEvent;
  /** "18:30" or "18:30–20:00"; null for an all-day item. */
  time: string | null;
};

/** A task's due time, when it has one (a due date at local midnight is all-day). */
function taskTime(iso: string): string | null {
  const d = new Date(iso);
  if (d.getHours() === 0 && d.getMinutes() === 0) return null;
  return `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
}
function eventTime(event: FamilyEvent): string | null {
  if (!event.start_time) return null;
  return event.start_time.slice(0, 5) + (event.end_time ? `–${event.end_time.slice(0, 5)}` : "");
}
/** All-day items first, then by time. */
const byTime = (a: CalendarItem, b: CalendarItem) => (a.time ?? "").localeCompare(b.time ?? "");

export function CalendarView() {
  const familyEvents = useAppStore((s) => s.familyEvents);
  const tasks = useAppStore((s) => s.tasks);
  const members = useAppStore((s) => s.members);
  const eventReminders = useEventReminders((s) => s.byEvent);
  const loadEventReminders = useEventReminders((s) => s.load);
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  useEffect(() => {
    if (actingMemberId) void loadEventReminders(actingMemberId);
  }, [actingMemberId, loadEventReminders]);
  const chores = useAppStore((s) => s.chores);
  const [giftsOpen, setGiftsOpen] = useState(false);
  const locale = useLocaleStore((s) => s.locale);
  const t = useT();
  const h = useHealthText();

  const [month, setMonth] = useState<Date>(() => new Date());
  const [selectedDate, setSelectedDate] = useState<Date>(() => new Date());
  const [dialogOpen, setDialogOpen] = useState(false);
  const [editingEvent, setEditingEvent] = useState<FamilyEvent | null>(null);
  const [subscribeDialogOpen, setSubscribeDialogOpen] = useState(false);

  const itemsByDate = useMemo(() => {
    const map = new Map<string, CalendarItem[]>();
    const add = (item: CalendarItem) => {
      const key = dateKey(item.date);
      const list = map.get(key) ?? [];
      list.push(item);
      map.set(key, list);
    };

    const isInMonth = (date: Date) => date.getFullYear() === month.getFullYear() && date.getMonth() === month.getMonth();

    for (const event of Object.values(familyEvents)) {
      if (event.deleted_at) continue;
      const start = nextOccurrence(event.event_date, event.recurrence, new Date(month.getFullYear(), month.getMonth(), 1));
      const end = addDays(start, spanDays(event.event_date, event.end_date));
      // Only place days that actually fall in the displayed month — a
      // yearly event whose anchor month differs from the one shown (or a
      // multi-day event that only partly overlaps it) has no occurrence
      // days in this month at all, or just some of them.
      for (const day of eachDayOfInterval({ start, end })) {
        if (isInMonth(day)) {
          add({ id: event.id, date: day, title: event.title, emoji: event.emoji, kind: "event", event, time: eventTime(event) });
        }
      }
    }

    for (const task of Object.values(tasks)) {
      if (task.deleted_at || task.is_note || !task.due_at) continue;
      const start = new Date(task.due_at);
      const end = task.due_end_at ? new Date(task.due_end_at) : start;
      for (const day of eachDayOfInterval({ start, end })) {
        if (isInMonth(day)) {
          add({ id: task.id, date: day, title: task.title, emoji: task.emoji, kind: "task", time: taskTime(task.due_at) });
        }
      }
    }

    // A chore is a repeating rule; its next due day is the dated thing to show.
    for (const chore of Object.values(chores)) {
      if (chore.deleted_at || !chore.next_due_at) continue;
      const due = new Date(chore.next_due_at);
      if (isInMonth(due)) add({ id: chore.id, date: due, title: chore.title, emoji: chore.emoji, kind: "chore", time: null });
    }

    return map;
  }, [familyEvents, tasks, chores, month]);

  // Scoped to the currently displayed month, same as the grid's dots — keeps
  // this list and the calendar above it in sync as the user navigates months.
  // A multi-day item has one CalendarItem per day it spans (so the grid's
  // dots show up on every one of those days) — grouped back into a single
  // row here spanning its start to end date, instead of repeating the same
  // event once per day it covers.
  const upcoming = useMemo(() => {
    const grouped = new Map<string, { item: CalendarItem; start: Date; end: Date }>();
    for (const item of Array.from(itemsByDate.values()).flat()) {
      const key = `${item.kind}-${item.id}`;
      const existing = grouped.get(key);
      if (!existing) {
        grouped.set(key, { item, start: item.date, end: item.date });
      } else {
        if (item.date < existing.start) existing.start = item.date;
        if (item.date > existing.end) existing.end = item.date;
      }
    }
    return Array.from(grouped.values()).sort((a, b) => dateKey(a.start).localeCompare(dateKey(b.start)) || byTime(a.item, b.item));
  }, [itemsByDate]);

  const selectedItems = [...(itemsByDate.get(dateKey(selectedDate)) ?? [])].sort(byTime);

  // Marks each day with an item as the start/middle/end of a contiguous run
  // (or a standalone single day) purely from day-to-day adjacency, so a
  // multi-day span reads as one connected bar instead of a separate dot on
  // every day it covers. A run that crosses a week row just shows its own
  // partial segment on each row, same as most calendar UIs.
  const hasItemOn = (date: Date) => itemsByDate.has(dateKey(date));
  const runModifiers = {
    itemSingle: (date: Date) => hasItemOn(date) && !hasItemOn(addDays(date, -1)) && !hasItemOn(addDays(date, 1)),
    itemRunStart: (date: Date) => hasItemOn(date) && !hasItemOn(addDays(date, -1)) && hasItemOn(addDays(date, 1)),
    itemRunMiddle: (date: Date) => hasItemOn(date) && hasItemOn(addDays(date, -1)) && hasItemOn(addDays(date, 1)),
    itemRunEnd: (date: Date) => hasItemOn(date) && hasItemOn(addDays(date, -1)) && !hasItemOn(addDays(date, 1)),
  };

  return (
    <div className="flex flex-col gap-5">
      <div className="mb-2"><p className="eyebrow">K&H · CALENDAR</p><h1 className="mt-2 text-3xl font-bold tracking-tight">{h("מפנים מקום למה שחשוב", "Make time for what matters")}</h1><p className="mt-3 text-sm text-muted-foreground">{h("התכניות, האירועים והרגעים של הבית במקום אחד.", "Your household plans, events and moments in one place.")}</p></div>
      <div className="glass surface-shadow flex flex-col items-center gap-3 rounded-3xl p-4 ring-1 ring-border/40 sm:p-5">
        <Calendar
          mode="single"
          month={month}
          onMonthChange={setMonth}
          selected={selectedDate}
          onSelect={(d) => d && setSelectedDate(d)}
          locale={locale === "he" ? heLocale : enUS}
          className="w-full [--cell-size:--spacing(9)]"
          classNames={{ root: "w-full", month: "w-full" }}
          modifiers={runModifiers}
          modifiersClassNames={{
            itemSingle:
              "after:absolute after:bottom-1 after:start-1/2 after:size-1 after:-translate-x-1/2 after:rounded-full after:bg-primary",
            itemRunStart: "after:absolute after:bottom-1 after:start-1/2 after:end-0 after:h-1 after:rounded-s-full after:bg-primary",
            itemRunMiddle: "after:absolute after:bottom-1 after:inset-x-0 after:h-1 after:bg-primary",
            itemRunEnd: "after:absolute after:bottom-1 after:start-0 after:end-1/2 after:h-1 after:rounded-e-full after:bg-primary",
          }}
        />

        <div className="flex w-full flex-col gap-2">
          <h3 className="text-xs font-medium text-muted-foreground">
            {selectedDate.toLocaleDateString(locale === "he" ? "he-IL" : "en-US", {
              weekday: "long",
              day: "numeric",
              month: "long",
            })}
          </h3>
          {selectedItems.length === 0 ? (
            <p className="py-2 text-center text-sm text-muted-foreground">{t("noEventsYet")}</p>
          ) : (
            selectedItems.map((item) =>
              item.kind !== "event" ? (
                <div
                  key={`${item.kind}-${item.id}`}
                  className="flex items-center gap-2 rounded-xl bg-muted/50 px-3 py-2 text-sm"
                >
                  <span>{item.emoji ?? (item.kind === "chore" ? "🧹" : "✅")}</span>
                  <span dir="auto" className="flex-1">{item.title}</span>
                  {item.time && <span className="shrink-0 text-xs font-semibold tabular-nums">🕒 {item.time}</span>}
                  <span className="shrink-0 text-xs text-muted-foreground">{t(item.kind === "chore" ? "fromChores" : "fromTasks")}</span>
                </div>
              ) : (
                <button
                  key={`${item.kind}-${item.id}`}
                  onClick={() => {
                    if (item.event) {
                      setEditingEvent(item.event);
                      setDialogOpen(true);
                    }
                  }}
                  className="flex items-center gap-2 rounded-xl bg-muted/50 px-3 py-2 text-start text-sm transition-colors hover:bg-accent/60"
                >
                  <span>{item.emoji ?? "📌"}</span>
                  <span className="flex flex-1 flex-col">
                    <span dir="auto">
                      {item.title}
                      {item.event && eventReminders[item.event.id] !== undefined && <span aria-hidden className="ms-1 text-xs">🔔</span>}
                    </span>
                    {item.event && (item.event.start_time || item.event.location || item.event.participant_ids.length > 0) && (
                      <span dir="auto" className="text-xs text-muted-foreground">
                        {[
                          item.time ? `🕒 ${item.time}` : null,
                          item.event.location,
                          item.event.participant_ids.map((id) => members[id]?.display_name).filter(Boolean).join(", ") || null,
                        ].filter(Boolean).join(" · ")}
                      </span>
                    )}
                  </span>
                </button>
              )
            )
          )}
        </div>

        <div className="flex w-full gap-2">
          <Button
            className="flex-1 gap-2"
            onClick={() => {
              setEditingEvent(null);
              setDialogOpen(true);
            }}
          >
            <Plus className="size-4" />
            {t("addEvent")}
          </Button>
          <Button variant="outline" size="icon" aria-label={t("gifts")} title={t("gifts")} onClick={() => setGiftsOpen(true)}>
            <Gift className="size-4" />
          </Button>
          <Button variant="outline" className="gap-2" onClick={() => setSubscribeDialogOpen(true)}>
            <CalendarPlus className="size-4" />
            {t("subscribeCalendar")}
          </Button>
        </div>
      </div>

      <div className="glass surface-shadow flex flex-col gap-2 rounded-3xl p-4 ring-1 ring-border/40 sm:p-5">
        <h2 className="eyebrow mb-1">{t("upcomingEvents")}</h2>
        {upcoming.length === 0 ? (
          <p className="py-4 text-center text-sm text-muted-foreground">{t("noEventsYet")}</p>
        ) : (
          upcoming.map(({ item, start, end }) => {
            const fmt = (d: Date) => d.toLocaleDateString(locale === "he" ? "he-IL" : "en-US", { day: "numeric", month: "short" });
            return (
              <div key={`${item.kind}-${item.id}`} className="flex items-center gap-1 rounded-xl hover:bg-accent/40">
                <button
                  type="button"
                  disabled={item.kind !== "event"}
                  onClick={() => {
                    if (item.kind === "event" && item.event) {
                      setEditingEvent(item.event);
                      setDialogOpen(true);
                    }
                  }}
                  className="flex flex-1 items-center gap-2.5 px-2.5 py-2 text-start text-sm disabled:cursor-default"
                >
                  <span>{item.emoji ?? (item.kind === "task" ? "✅" : item.kind === "chore" ? "🧹" : "📌")}</span>
                  <span dir="auto" className="flex-1">{item.title}</span>
                  <span className="shrink-0 text-xs text-muted-foreground">
                    {(dateKey(start) === dateKey(end) ? fmt(start) : `${fmt(start)} – ${fmt(end)}`) + (item.time ? ` · ${item.time}` : "")}
                  </span>
                </button>
                <Button
                  variant="ghost"
                  size="icon-sm"
                  className="me-1.5 shrink-0"
                  onClick={() =>
                    downloadEventIcs({
                      title: item.title,
                      emoji: item.emoji,
                      start,
                      end,
                      notes: item.event?.notes ?? null,
                    })
                  }
                  aria-label={t("addEventToCalendar")}
                  title={t("addEventToCalendar")}
                >
                  <CalendarPlus className="size-3.5" />
                </Button>
              </div>
            );
          })
        )}
      </div>

      <EventDialog open={dialogOpen} onOpenChange={setDialogOpen} event={editingEvent} defaultDate={selectedDate} />
      <SubscribeCalendarDialog open={subscribeDialogOpen} onOpenChange={setSubscribeDialogOpen} />
      <GiftsDialog open={giftsOpen} onOpenChange={setGiftsOpen} />
    </div>
  );
}
