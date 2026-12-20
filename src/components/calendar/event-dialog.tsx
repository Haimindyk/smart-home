"use client";

import { useEffect, useState } from "react";
import { toast } from "sonner";
import { format, parseISO } from "date-fns";
import { Bell, CalendarIcon, Clock, Gift, MapPin, Trash2 } from "lucide-react";
import { MemberAvatar } from "@/components/identity/member-avatar";
import { useAppStore } from "@/lib/store/app-store";
import { GiftsDialog } from "@/components/gifts/gifts-dialog";
import { PlaceLinks } from "@/components/common/place-links";
import { useIdentity } from "@/lib/identity";
import { useT } from "@/lib/i18n/store";
import { EVENT_REMINDER_OPTIONS, useEventReminders } from "@/lib/reminders/event-store";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Label } from "@/components/ui/label";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/switch";
import { Calendar } from "@/components/ui/calendar";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import type { EventKind, FamilyEvent } from "@/types/domain";

const KIND_EMOJI: Record<EventKind, string> = {
  birthday: "🎂",
  medical: "🏥",
  other: "📌",
};

export function EventDialog({
  open,
  onOpenChange,
  event,
  defaultDate,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  event: FamilyEvent | null;
  defaultDate?: Date;
}) {
  const createFamilyEvent = useAppStore((s) => s.createFamilyEvent);
  const updateFamilyEvent = useAppStore((s) => s.updateFamilyEvent);
  const deleteFamilyEvent = useAppStore((s) => s.deleteFamilyEvent);
  const actingMemberId = useIdentity((s) => s.actingMemberId);
  const members = useAppStore((s) => s.members);
  const t = useT();
  const reminders = useEventReminders((s) => s.byEvent);
  const loadReminders = useEventReminders((s) => s.load);
  const setEventReminder = useEventReminders((s) => s.set);
  useEffect(() => {
    if (actingMemberId) void loadReminders(actingMemberId);
  }, [actingMemberId, loadReminders]);

  const [title, setTitle] = useState(event?.title ?? "");
  const [kind, setKind] = useState<EventKind>(event?.kind ?? "other");
  const [giftsOpen, setGiftsOpen] = useState(false);
  const [date, setDate] = useState<Date>(() => {
    if (event) return parseISO(event.event_date);
    return defaultDate ?? new Date();
  });
  const [endDate, setEndDate] = useState<Date | null>(() => (event?.end_date ? parseISO(event.end_date) : null));
  // A new event's `date` defaults to today/defaultDate for convenience before
  // the user has touched the calendar at all — that default shouldn't count
  // as a real "first click" for range purposes, or the user's actual first
  // click gets misread as completing a range against it. Only an event being
  // edited has a date the user genuinely already chose.
  const [pickedDate, setPickedDate] = useState(!!event);
  const [recurrence, setRecurrence] = useState<boolean>(event?.recurrence === "yearly");
  const [notes, setNotes] = useState(event?.notes ?? "");
  const [startTime, setStartTime] = useState(event?.start_time?.slice(0, 5) ?? "");
  const [endTime, setEndTime] = useState(event?.end_time?.slice(0, 5) ?? "");
  const [location, setLocation] = useState(event?.location ?? "");
  const [participants, setParticipants] = useState<string[]>(event?.participant_ids ?? []);
  const [dateOpen, setDateOpen] = useState(false);
  // Minutes before the start, "none" for no reminder; undefined = what is saved for this event.
  const [reminderChoice, setReminderChoice] = useState<string | undefined>(undefined);

  const [syncedEvent, setSyncedEvent] = useState(event);
  if (event !== syncedEvent) {
    setSyncedEvent(event);
    setTitle(event?.title ?? "");
    setKind(event?.kind ?? "other");
    setDate(event ? parseISO(event.event_date) : (defaultDate ?? new Date()));
    setEndDate(event?.end_date ? parseISO(event.end_date) : null);
    setPickedDate(!!event);
    setRecurrence(event?.recurrence === "yearly");
    setNotes(event?.notes ?? "");
    setStartTime(event?.start_time?.slice(0, 5) ?? "");
    setEndTime(event?.end_time?.slice(0, 5) ?? "");
    setLocation(event?.location ?? "");
    setParticipants(event?.participant_ids ?? []);
    setDateOpen(false);
    setReminderChoice(undefined);
  }
  const savedReminder = event ? reminders[event.id] : undefined;
  const reminderMode = startTime ? "timed" : "allDay";
  const reminderOptions: readonly number[] = EVENT_REMINDER_OPTIONS[reminderMode];
  const reminderValue = (() => {
    const raw = reminderChoice ?? (savedReminder === undefined ? "none" : String(savedReminder));
    if (raw === "none" || reminderOptions.includes(Number(raw))) return raw;
    // Switching between all-day and timed: keep a "day or more" reminder, otherwise remind on the day.
    return Number(raw) >= 1440 ? "1440" : "0";
  })();
  const reminderLabel = (v: string) => (v === "none" ? t("eventReminderNone") : t(`eventReminder_${reminderMode}_${v}` as never));

  async function saveReminder(eventId: string) {
    if (!actingMemberId) return;
    const minutes = reminderValue === "none" ? null : Number(reminderValue);
    if (minutes === (savedReminder ?? null)) return;
    if (!(await setEventReminder(actingMemberId, eventId, minutes))) toast.error(t("eventReminderFailed"));
  }

  function submit() {
    if (!title.trim()) return;
    const eventDate = format(date, "yyyy-MM-dd");
    const eventEndDate = endDate ? format(endDate, "yyyy-MM-dd") : null;
    const start = startTime || null;
    // An end time before the start on a one-day event is dropped rather than refused.
    const end = start && endTime && (eventEndDate || endTime >= start) ? endTime : null;
    const place = location.trim().slice(0, 300) || null;
    if (event) {
      void updateFamilyEvent(event.id, {
        title: title.trim(),
        kind,
        event_date: eventDate,
        end_date: eventEndDate,
        recurrence: recurrence ? "yearly" : "none",
        notes: notes.trim() || null,
        emoji: KIND_EMOJI[kind],
        start_time: start,
        end_time: end,
        location: place,
        participant_ids: participants,
      }).then(() => saveReminder(event.id));
    } else {
      void createFamilyEvent({
        title: title.trim(),
        kind,
        eventDate,
        endDate: eventEndDate,
        recurrence: recurrence ? "yearly" : "none",
        notes: notes.trim() || null,
        emoji: KIND_EMOJI[kind],
        startTime: start,
        endTime: end,
        location: place,
        participantIds: participants,
        createdBy: actingMemberId,
      }).then((id) => (reminderValue === "none" ? undefined : saveReminder(id)));
    }
    onOpenChange(false);
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{event ? t("editEvent") : t("addEvent")}</DialogTitle>
        </DialogHeader>
        <div className="flex flex-col gap-4 py-2">
          <div className="grid gap-2">
            <Label>{t("eventTitle")}</Label>
            <Input dir="auto" autoFocus value={title} onChange={(e) => setTitle(e.target.value)} />
          </div>

          <div className="grid grid-cols-2 gap-4">
            <div className="grid gap-2">
              <Label>{t("eventKind")}</Label>
              <Select value={kind} onValueChange={(v) => v && setKind(v as EventKind)}>
                <SelectTrigger>
                  <SelectValue>
                    {(v: EventKind) => `${KIND_EMOJI[v]} ${t(`kind_${v}` as const)}`}
                  </SelectValue>
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="birthday">{KIND_EMOJI.birthday} {t("kind_birthday")}</SelectItem>
                  <SelectItem value="medical">{KIND_EMOJI.medical} {t("kind_medical")}</SelectItem>
                  <SelectItem value="other">{KIND_EMOJI.other} {t("kind_other")}</SelectItem>
                </SelectContent>
              </Select>
            </div>

            <div className="grid gap-2">
              <Label>{t("eventDate")}</Label>
              <Button
                type="button"
                variant="outline"
                className="justify-start gap-2 font-normal"
                onClick={() => setDateOpen((v) => !v)}
              >
                <CalendarIcon className="size-4" />
                {endDate && endDate.toDateString() !== date.toDateString()
                  ? `${format(date, "d/M")} – ${format(endDate, "d/M/yyyy")}`
                  : format(date, "d/M/yyyy")}
              </Button>
            </div>
          </div>

          {dateOpen && (
            // Rendered inline rather than in a Popover: a Popover's portal
            // stacks against this Dialog's own backdrop, and the backdrop
            // wins the hit-test — clicking a day was silently closing the
            // whole dialog instead of picking a date (verified via
            // elementFromPoint at the click coordinates). Inline has no
            // competing portal, so it's just reliable.
            <div className="flex justify-center rounded-lg border p-1">
              {/* range mode: one click sets the date (same as before), a
                  second click sets an end date — no separate toggle or
                  second calendar needed. */}
              <Calendar
                mode="range"
                selected={pickedDate ? { from: date, to: endDate ?? undefined } : undefined}
                onSelect={(range) => {
                  if (!range?.from) return;
                  setPickedDate(true);
                  setDate(range.from);
                  setEndDate(range.to && range.to.getTime() !== range.from.getTime() ? range.to : null);
                }}
                className="w-full [--cell-size:--spacing(9)]"
                classNames={{ root: "w-full", month: "w-full" }}
              />
            </div>
          )}

          <div className="grid grid-cols-2 gap-4">
            <div className="grid gap-2">
              <Label className="gap-1"><Clock className="size-3.5" />{t("eventStartTime")}</Label>
              <Input type="time" value={startTime} onChange={(e) => setStartTime(e.target.value)} />
            </div>
            <div className="grid gap-2">
              <Label>{t("eventEndTime")}</Label>
              <Input type="time" value={endTime} disabled={!startTime} onChange={(e) => setEndTime(e.target.value)} />
            </div>
          </div>

          <div className="grid gap-2">
            <Label className="gap-1"><Bell className="size-3.5" />{t("eventReminder")}</Label>
            <Select value={reminderValue} onValueChange={(v) => v && setReminderChoice(v)}>
              <SelectTrigger>
                <SelectValue>{(v: string) => reminderLabel(v)}</SelectValue>
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="none">{reminderLabel("none")}</SelectItem>
                {reminderOptions.map((m) => (
                  <SelectItem key={m} value={String(m)}>{reminderLabel(String(m))}</SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>

          <div className="grid gap-2">
            <Label className="gap-1"><MapPin className="size-3.5" />{t("eventLocation")}</Label>
            <Input dir="auto" value={location} maxLength={300} onChange={(e) => setLocation(e.target.value)} />
            <PlaceLinks place={location} />
          </div>

          <div className="grid gap-2">
            <Label>{t("eventParticipants")}</Label>
            <div className="flex flex-wrap gap-2">
              {Object.values(members).map((m) => {
                const on = participants.includes(m.id);
                return (
                  <button
                    key={m.id}
                    type="button"
                    aria-pressed={on}
                    onClick={() => setParticipants((p) => (on ? p.filter((x) => x !== m.id) : [...p, m.id]))}
                    className={`flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-sm transition ${on ? "border-primary bg-primary/10 font-semibold" : "opacity-70"}`}
                  >
                    <MemberAvatar member={m} className="size-5" />
                    {m.display_name}
                  </button>
                );
              })}
            </div>
          </div>

          <div className="flex items-center justify-between gap-3 rounded-lg border p-3">
            <Label className="font-normal">{t("repeatsYearly")}</Label>
            <Switch checked={recurrence} onCheckedChange={setRecurrence} />
          </div>

          <div className="grid gap-2">
            <Label>{t("eventNotes")}</Label>
            <Textarea dir="auto" value={notes} onChange={(e) => setNotes(e.target.value)} rows={2} />
          </div>
        </div>
        <DialogFooter className="flex-row items-center justify-between">
          {event ? (
            <Button
              variant="destructive"
              size="sm"
              className="gap-2"
              onClick={() => {
                void deleteFamilyEvent(event.id);
                onOpenChange(false);
              }}
            >
              <Trash2 className="size-4" />
              {t("delete")}
            </Button>
          ) : (
            <span />
          )}
          {event && kind === "birthday" && (
            <Button variant="outline" size="sm" className="gap-2" onClick={() => setGiftsOpen(true)}>
              <Gift className="size-4" />
              {t("gifts")}
            </Button>
          )}
          <Button onClick={submit} disabled={!title.trim()}>
            {event ? t("save") : t("addEvent")}
          </Button>
        </DialogFooter>
      </DialogContent>
      {event && <GiftsDialog open={giftsOpen} onOpenChange={setGiftsOpen} event={event} />}
    </Dialog>
  );
}
