import type { Task } from "@/types/domain";

/** The tag that marks a regular shopping item (milk, bread…). Shared with the iOS app (HTask.stapleTag). */
export const STAPLE_TAG = "קבוע";

export const isStaple = (task: Pick<Task, "tags">) => (task.tags ?? []).includes(STAPLE_TAG);

/** Regulars of a section that were bought (completed) and can go back on the list. */
export function boughtStaples(tasks: Task[], sectionId: string): Task[] {
  return tasks.filter(
    (task) =>
      task.section_id === sectionId &&
      !task.deleted_at &&
      !task.parent_task_id &&
      task.is_completed &&
      isStaple(task),
  );
}

export function withStaple(tags: string[], on: boolean): string[] {
  const rest = tags.filter((tag) => tag !== STAPLE_TAG);
  return on ? [...rest, STAPLE_TAG] : rest;
}
