"use client";

import { create } from "zustand";
import { createClient } from "@/lib/supabase/client";

export type ReminderRepeat = "none" | "daily" | "weekly";

/** One of the signed-in member's own reminders (pending ones only). */
export type Reminder = {
  id: string;
  task_id: string;
  remind_at: string;
  sent_at: string | null;
  repeat: ReminderRepeat;
  before_due_minutes: number | null;
};

export type NewReminder =
  | { kind: "at"; at: Date; repeat: ReminderRepeat }
  | { kind: "beforeDue"; minutes: number };

type ReminderState = {
  byTask: Record<string, Reminder[]>;
  loadedFor: string | null;
  load: (memberId: string) => Promise<void>;
  /** Adds a reminder for a task. Returns false when it could not be saved. */
  add: (memberId: string, taskId: string, reminder: NewReminder) => Promise<boolean>;
  remove: (taskId: string, reminderId: string) => Promise<boolean>;
};

const COLUMNS = "id, task_id, remind_at, sent_at, repeat, before_due_minutes";
// task_reminders is newer than the generated Database types.
const table = () => createClient().from("task_reminders" as never) as unknown as ReturnType<ReturnType<typeof createClient>["from"]>;

let loading: Promise<void> | null = null;

export const useReminders = create<ReminderState>()((set, get) => ({
  byTask: {},
  loadedFor: null,
  load: async (memberId) => {
    if (get().loadedFor === memberId) return;
    // Every task list asks on mount; one request serves them all.
    loading ??= (async () => {
      const { data, error } = await table().select(COLUMNS).is("sent_at", null).order("remind_at");
      if (!error) {
        const byTask: Record<string, Reminder[]> = {};
        for (const row of (data ?? []) as unknown as Reminder[]) (byTask[row.task_id] ??= []).push(row);
        set({ byTask, loadedFor: memberId });
      }
    })().finally(() => {
      loading = null;
    });
    await loading;
  },
  add: async (memberId, taskId, reminder) => {
    const row =
      reminder.kind === "at"
        ? { task_id: taskId, member_id: memberId, remind_at: reminder.at.toISOString(), repeat: reminder.repeat }
        : // The server sets remind_at from the task's due date.
          { task_id: taskId, member_id: memberId, remind_at: new Date().toISOString(), before_due_minutes: reminder.minutes };
    const { data, error } = await table().insert(row as never).select(COLUMNS).single();
    if (error || !data) return false;
    const saved = data as unknown as Reminder;
    set((s) => ({
      byTask: {
        ...s.byTask,
        [taskId]: [...(s.byTask[taskId] ?? []), saved].sort((a, b) => a.remind_at.localeCompare(b.remind_at)),
      },
    }));
    return true;
  },
  remove: async (taskId, reminderId) => {
    const { error } = await table().delete().eq("id", reminderId);
    if (error) return false;
    set((s) => ({ byTask: { ...s.byTask, [taskId]: (s.byTask[taskId] ?? []).filter((r) => r.id !== reminderId) } }));
    return true;
  },
}));
