"use client";

import { create } from "zustand";
import { createClient } from "@/lib/supabase/client";

export type ReminderRepeat = "none" | "daily" | "weekly";

/** A pending reminder of the signed-in member, or one they suggested to someone else. */
export type Reminder = {
  id: string;
  task_id: string;
  member_id: string;
  /** "proposed": suggested by `proposed_by`, waiting for `member_id` to approve. */
  status: "active" | "proposed";
  proposed_by: string | null;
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
  /** Loads again (a reminder was added, approved or removed on another device). */
  reload: (memberId: string) => Promise<void>;
  /** Adds a reminder for a task, for me, or as a suggestion to `forMemberId`. Returns false when it could not be saved. */
  /** `direct`: the household admin sets it for someone else at once, without their approval (the server checks). */
  add: (memberId: string, taskId: string, reminder: NewReminder, forMemberId?: string, direct?: boolean) => Promise<boolean>;
  /** Approves a reminder someone suggested to me. */
  approve: (taskId: string, reminderId: string) => Promise<boolean>;
  remove: (taskId: string, reminderId: string) => Promise<boolean>;
};

const COLUMNS = "id, task_id, member_id, status, proposed_by, remind_at, sent_at, repeat, before_due_minutes";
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
  reload: async (memberId) => {
    set({ loadedFor: null });
    await get().load(memberId);
  },
  add: async (memberId, taskId, reminder, forMemberId, direct) => {
    const target = forMemberId ?? memberId;
    const base =
      reminder.kind === "at"
        ? { task_id: taskId, member_id: target, remind_at: reminder.at.toISOString(), repeat: reminder.repeat }
        : // The server sets remind_at from the task's due date.
          { task_id: taskId, member_id: target, remind_at: new Date().toISOString(), before_due_minutes: reminder.minutes };
    // For someone else it is only a suggestion that waits for their approval, unless the admin sets it directly.
    const row = target === memberId ? base : { ...base, status: direct ? "active" : "proposed", proposed_by: memberId };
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
  approve: async (taskId, reminderId) => {
    const { data, error } = await table().update({ status: "active" } as never).eq("id", reminderId).select(COLUMNS).single();
    if (error || !data) return false;
    const saved = data as unknown as Reminder;
    set((s) => ({ byTask: { ...s.byTask, [taskId]: (s.byTask[taskId] ?? []).map((r) => (r.id === reminderId ? saved : r)) } }));
    return true;
  },
  remove: async (taskId, reminderId) => {
    // Row security can refuse a delete silently (a reminder the admin set): only what was really removed goes.
    const { data, error } = await table().delete().eq("id", reminderId).select("id");
    if (error || !data?.length) return false;
    set((s) => ({ byTask: { ...s.byTask, [taskId]: (s.byTask[taskId] ?? []).filter((r) => r.id !== reminderId) } }));
    return true;
  },
}));
