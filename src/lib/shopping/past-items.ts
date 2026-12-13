import type { Task } from "@/types/domain";

/** Shopping items compare without case, accents, niqqud or surrounding spaces ("Milk" and "milk " are the same item). */
export function sameItemKey(title: string): string {
  return title
    .trim()
    .normalize("NFKD")
    .replace(/[̀-֑ͯ-ׇ]/g, "")
    .toLocaleLowerCase();
}

/** Distinct titles, the most used first (ties: the one listed first), each in the spelling listed first. */
export function rankByUse(titles: string[]): string[] {
  const seen = new Map<string, { title: string; count: number; first: number }>();
  titles.forEach((raw, i) => {
    const key = sameItemKey(raw);
    if (!key) return;
    const s = seen.get(key);
    if (s) s.count += 1;
    else seen.set(key, { title: raw.trim(), count: 1, first: i });
  });
  return [...seen.values()].sort((a, b) => b.count - a.count || a.first - b.first).map((s) => s.title);
}

/**
 * What to offer while typing on a shopping list: items bought on this list before (still shown as bought, or
 * cleared away) whose name, or a word in it, starts with what was typed. Items still to buy aren't offered, nor
 * the exact text already typed.
 */
export function pastItemSuggestions(tasks: Task[], sectionId: string, typed: string, limit = 4): string[] {
  const query = sameItemKey(typed);
  if (!query) return [];
  const mine = tasks.filter((t) => t.section_id === sectionId && !t.parent_task_id && !t.is_note);
  const open = new Set(mine.filter((t) => !t.deleted_at && !t.is_completed).map((t) => sameItemKey(t.title)));
  const recency = (t: Task) => t.deleted_at ?? t.completed_at ?? t.updated_at ?? "";
  const past = mine.filter((t) => t.deleted_at || t.is_completed).sort((a, b) => recency(b).localeCompare(recency(a)));
  const out: string[] = [];
  for (const title of rankByUse(past.map((t) => t.title))) {
    const key = sameItemKey(title);
    if (open.has(key) || key === query) continue;
    if (!key.startsWith(query) && !key.split(/\s+/).some((w) => w.startsWith(query))) continue;
    out.push(title);
    if (out.length === limit) break;
  }
  return out;
}
