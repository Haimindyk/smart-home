import type { Chore, Section, Task } from "@/types/domain";

/** Whether a category has nothing to look at: no open items (lists), no notes (info), no chores (chores). */
export function isEmptySection(section: Pick<Section, "id" | "kind">, tasks: Pick<Task, "section_id" | "deleted_at" | "is_completed" | "is_note">[], chores: Pick<Chore, "section_id" | "deleted_at">[]): boolean {
  if (section.kind === "chores") return !chores.some((c) => c.section_id === section.id && !c.deleted_at);
  if (section.kind === "info") return !tasks.some((t) => t.section_id === section.id && !t.deleted_at);
  return !tasks.some((t) => t.section_id === section.id && !t.deleted_at && !t.is_completed);
}

/** Categories in their own order, with the empty ones moved to the end (keeping their order among themselves). */
export function emptyLast<S extends Pick<Section, "id" | "kind">>(ordered: S[], tasks: Parameters<typeof isEmptySection>[1], chores: Parameters<typeof isEmptySection>[2]): S[] {
  const full: S[] = [];
  const empty: S[] = [];
  for (const section of ordered) (isEmptySection(section, tasks, chores) ? empty : full).push(section);
  return [...full, ...empty];
}
