import { describe, expect, it } from "vitest";
import { boughtStaples, isStaple, STAPLE_TAG, withStaple } from "@/lib/shopping/staples";
import type { Task } from "@/types/domain";

const task = (over: Partial<Task>) =>
  ({ id: "t", section_id: "s", tags: [], is_completed: false, deleted_at: null, parent_task_id: null, ...over }) as Task;

describe("shopping staples", () => {
  it("finds only bought, live, top-level regulars of the section", () => {
    const tasks = [
      task({ id: "a", tags: [STAPLE_TAG], is_completed: true }),
      task({ id: "b", tags: [STAPLE_TAG], is_completed: false }),
      task({ id: "c", is_completed: true }),
      task({ id: "d", tags: [STAPLE_TAG], is_completed: true, section_id: "other" }),
      task({ id: "e", tags: [STAPLE_TAG], is_completed: true, deleted_at: "2026-01-01" }),
      task({ id: "f", tags: [STAPLE_TAG], is_completed: true, parent_task_id: "a" }),
    ];
    expect(boughtStaples(tasks, "s").map((t) => t.id)).toEqual(["a"]);
  });
  it("toggles the tag without touching other tags", () => {
    expect(withStaple(["x"], true)).toEqual(["x", STAPLE_TAG]);
    expect(withStaple(["x", STAPLE_TAG], false)).toEqual(["x"]);
    expect(withStaple([STAPLE_TAG], true)).toEqual([STAPLE_TAG]);
    expect(isStaple(task({ tags: [STAPLE_TAG] }))).toBe(true);
  });
});
