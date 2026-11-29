"use client";

import { create } from "zustand";
import { createClient } from "@/lib/supabase/client";

/** The signed-in member's own "remind me" times, by task id (pending ones only). */
export type Reminder = { id: string; task_id: string; remind_at: string; sent_at: string | null };

type ReminderState = {
  byTask: Record<string, Reminder>;
  loadedFor: string | null;
  load: (memberId: string) => Promise<void>;
  /** Sets (or moves) the member's reminder for a task. Returns false when it could not be saved. */
  set: (memberId: string, taskId: string, at: Date) => Promise<boolean>;
  clear: (taskId: string) => Promise<boolean>;
};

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
      const { data, error } = await table().select("id, task_id, remind_at, sent_at").is("sent_at", null);
      if (!error) {
        const byTask: Record<string, Reminder> = {};
        for (const row of (data ?? []) as unknown as Reminder[]) byTask[row.task_id] = row;
        set({ byTask, loadedFor: memberId });
      }
    })().finally(() => {
      loading = null;
    });
    await loading;
  },
  set: async (memberId, taskId, at) => {
    const { data, error } = await table()
      .upsert({ task_id: taskId, member_id: memberId, remind_at: at.toISOString() } as never, { onConflict: "task_id,member_id" })
      .select("id, task_id, remind_at, sent_at")
      .single();
    if (error || !data) return false;
    set((s) => ({ byTask: { ...s.byTask, [taskId]: data as unknown as Reminder } }));
    return true;
  },
  clear: async (taskId) => {
    const existing = get().byTask[taskId];
    if (!existing) return true;
    const { error } = await table().delete().eq("id", existing.id);
    if (error) return false;
    set((s) => {
      const next = { ...s.byTask };
      delete next[taskId];
      return { byTask: next };
    });
    return true;
  },
}));
