"use client";

import { create } from "zustand";
import { createClient } from "@/lib/supabase/client";

/**
 * The signed-in member's calendar event reminders: minutes before the start, by event id.
 * 0 = at the start; an all-day event counts from 09:00. The server works out when to send it
 * (event_reminders, 20261218090000_event_reminders.sql) and follows the event if it moves.
 */
type EventReminderState = {
  byEvent: Record<string, number>;
  loadedFor: string | null;
  load: (memberId: string) => Promise<void>;
  /** Sets or (null) removes my reminder for an event. Returns false when it could not be saved. */
  set: (memberId: string, eventId: string, minutesBefore: number | null) => Promise<boolean>;
};

// event_reminders is newer than the generated Database types.
const table = () => createClient().from("event_reminders" as never) as unknown as ReturnType<ReturnType<typeof createClient>["from"]>;

export const useEventReminders = create<EventReminderState>()((set, get) => ({
  byEvent: {},
  loadedFor: null,
  load: async (memberId) => {
    if (get().loadedFor === memberId) return;
    const { data, error } = await table().select("event_id, minutes_before");
    if (error) return;
    const byEvent: Record<string, number> = {};
    for (const row of (data ?? []) as unknown as { event_id: string; minutes_before: number }[]) byEvent[row.event_id] = row.minutes_before;
    set({ byEvent, loadedFor: memberId });
  },
  set: async (memberId, eventId, minutesBefore) => {
    if ((get().byEvent[eventId] ?? null) === minutesBefore) return true;
    const removed = await table().delete().eq("event_id", eventId).eq("member_id", memberId);
    if (removed.error) return false;
    if (minutesBefore !== null) {
      const { error } = await table().insert({ event_id: eventId, member_id: memberId, minutes_before: minutesBefore } as never);
      if (error) {
        set((s) => {
          const byEvent = { ...s.byEvent };
          delete byEvent[eventId];
          return { byEvent };
        });
        return false;
      }
    }
    set((s) => {
      const byEvent = { ...s.byEvent };
      if (minutesBefore === null) delete byEvent[eventId];
      else byEvent[eventId] = minutesBefore;
      return { byEvent };
    });
    return true;
  },
}));

/** The choices offered in the event dialog: a timed event counts from its start, an all-day one from 09:00. */
export const EVENT_REMINDER_OPTIONS = {
  timed: [0, 15, 60, 1440],
  allDay: [0, 1440, 10080],
} as const;
