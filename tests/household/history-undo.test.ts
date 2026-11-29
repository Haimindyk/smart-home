import { describe, expect, it } from "vitest";
import { recentlyDeleted, undoFor } from "@/lib/history/undo";

const task = (id: string, over: Partial<{ is_completed: boolean; deleted_at: string | null; parent_task_id: string | null }> = {}) => ({
  id,
  is_completed: false,
  deleted_at: null,
  parent_task_id: null,
  ...over,
});

describe("undo from History", () => {
  it("offers the opposite of each task action while it still applies", () => {
    const tasks = {
      a: task("a"),
      b: task("b", { is_completed: true }),
      c: task("c", { deleted_at: "2026-11-29T10:00:00Z" }),
    };
    expect(undoFor({ entity_type: "task", entity_id: "a", action: "created" }, tasks, {})).toEqual({ kind: "deleteTask", id: "a" });
    expect(undoFor({ entity_type: "task", entity_id: "b", action: "completed" }, tasks, {})).toEqual({ kind: "toggleTask", id: "b", completed: false });
    expect(undoFor({ entity_type: "task", entity_id: "a", action: "uncompleted" }, tasks, {})).toEqual({ kind: "toggleTask", id: "a", completed: true });
    expect(undoFor({ entity_type: "task", entity_id: "c", action: "deleted" }, tasks, {})).toEqual({ kind: "restoreTask", id: "c" });
  });

  it("offers nothing once the item has changed again or is gone", () => {
    const tasks = { a: task("a"), c: task("c", { deleted_at: "2026-11-29T10:00:00Z" }) };
    expect(undoFor({ entity_type: "task", entity_id: "a", action: "completed" }, tasks, {})).toBeNull();
    expect(undoFor({ entity_type: "task", entity_id: "a", action: "deleted" }, tasks, {})).toBeNull();
    expect(undoFor({ entity_type: "task", entity_id: "c", action: "created" }, tasks, {})).toBeNull();
    expect(undoFor({ entity_type: "task", entity_id: "missing", action: "created" }, tasks, {})).toBeNull();
    expect(undoFor({ entity_type: "task", entity_id: "a", action: "renamed" }, tasks, {})).toBeNull();
  });

  it("restores a deleted section", () => {
    const sections = { s: { id: "s", deleted_at: "2026-11-29T10:00:00Z" } };
    expect(undoFor({ entity_type: "section", entity_id: "s", action: "deleted" }, {}, sections)).toEqual({ kind: "restoreSection", id: "s" });
    expect(undoFor({ entity_type: "chore", entity_id: "x", action: "completed" }, {}, sections)).toBeNull();
  });

  it("lists recently deleted top-level items newest first, without subtasks deleted with their parent", () => {
    const at = "2026-11-28T10:00:00Z";
    const tasks = {
      parent: task("parent", { deleted_at: at }),
      child: task("child", { deleted_at: at, parent_task_id: "parent" }),
      newer: task("newer", { deleted_at: "2026-11-29T10:00:00Z" }),
      old: task("old", { deleted_at: "2026-09-01T10:00:00Z" }),
      alive: task("alive"),
    };
    expect(recentlyDeleted(tasks, new Date("2026-11-30T00:00:00Z")).map((t) => t.id)).toEqual(["newer", "parent"]);
  });
});
