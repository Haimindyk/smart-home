import { describe, expect, it } from "vitest";
import { emptyLast } from "@/lib/sections/order";

const task = (section_id: string, over: Partial<{ deleted_at: string | null; is_completed: boolean; is_note: boolean }> = {}) => ({
  section_id, deleted_at: null, is_completed: false, is_note: false, ...over,
});

describe("empty categories last", () => {
  it("keeps categories with something open in order and moves empty ones to the end", () => {
    const sections = [
      { id: "a", kind: "tasks" }, { id: "b", kind: "shopping" }, { id: "c", kind: "chores" },
      { id: "d", kind: "info" }, { id: "e", kind: "tasks" },
    ] as { id: string; kind: "tasks" | "shopping" | "chores" | "info" }[];
    const tasks = [task("a", { is_completed: true }), task("b"), task("d", { is_note: true }), task("e", { deleted_at: "x" })];
    const chores = [{ section_id: "c", deleted_at: null }];
    expect(emptyLast(sections, tasks, chores).map((s) => s.id)).toEqual(["b", "c", "d", "a", "e"]);
  });
});
