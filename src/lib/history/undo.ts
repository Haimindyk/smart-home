import type { ActivityLog, Section, Task } from "@/types/domain";

/** What undoing one History entry would do now, or null when it no longer
 * applies (the item changed again since, or is gone). Checking the item's
 * current state, rather than replaying the log, is what makes undoing several
 * entries in any order safe. */
export type UndoAction =
  | { kind: "deleteTask"; id: string }
  | { kind: "restoreTask"; id: string }
  | { kind: "toggleTask"; id: string; completed: boolean }
  | { kind: "restoreSection"; id: string };

export function undoFor(
  entry: Pick<ActivityLog, "entity_type" | "entity_id" | "action">,
  tasks: Record<string, Pick<Task, "id" | "is_completed" | "deleted_at">>,
  sections: Record<string, Pick<Section, "id" | "deleted_at">>,
): UndoAction | null {
  if (entry.entity_type === "task") {
    const task = tasks[entry.entity_id];
    if (!task) return null;
    switch (entry.action) {
      case "created":
        return task.deleted_at ? null : { kind: "deleteTask", id: task.id };
      case "deleted":
        return task.deleted_at ? { kind: "restoreTask", id: task.id } : null;
      case "completed":
        return !task.deleted_at && task.is_completed ? { kind: "toggleTask", id: task.id, completed: false } : null;
      case "uncompleted":
        return !task.deleted_at && !task.is_completed ? { kind: "toggleTask", id: task.id, completed: true } : null;
      default:
        return null;
    }
  }
  if (entry.entity_type === "section" && entry.action === "deleted") {
    const section = sections[entry.entity_id];
    return section?.deleted_at ? { kind: "restoreSection", id: section.id } : null;
  }
  return null;
}

/** Top-level items deleted in the last `days` days, newest first (a deleted
 * parent restores its subtasks with it, so subtasks are not listed twice). */
export function recentlyDeleted<T extends Pick<Task, "id" | "deleted_at" | "parent_task_id">>(
  tasks: Record<string, T>,
  now: Date,
  days = 30,
): T[] {
  const since = now.getTime() - days * 24 * 60 * 60 * 1000;
  return Object.values(tasks)
    .filter((task) => {
      if (!task.deleted_at || new Date(task.deleted_at).getTime() < since) return false;
      const parent = task.parent_task_id ? tasks[task.parent_task_id] : undefined;
      return !(parent?.deleted_at && parent.deleted_at === task.deleted_at);
    })
    .sort((a, b) => (a.deleted_at! < b.deleted_at! ? 1 : -1));
}
