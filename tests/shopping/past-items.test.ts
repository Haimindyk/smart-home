import { describe, expect, it } from "vitest";
import { pastItemSuggestions, rankByUse, sameItemKey } from "@/lib/shopping/past-items";
import type { Task } from "@/types/domain";

const task = (over: Partial<Task>) =>
  ({
    id: Math.random().toString(),
    section_id: "s",
    title: "",
    tags: [],
    is_completed: false,
    is_note: false,
    completed_at: null,
    updated_at: "2026-01-01",
    deleted_at: null,
    parent_task_id: null,
    ...over,
  }) as Task;

describe("past shopping items", () => {
  it("compares names without case, accents or niqqud", () => {
    expect(sameItemKey(" Milk ")).toBe(sameItemKey("milk"));
    expect(sameItemKey("חָלָב")).toBe(sameItemKey("חלב"));
  });
  it("ranks by how often an item was bought, most recent first on a tie", () => {
    expect(rankByUse(["לחם", "חלב", "לחם", "ביצים", "חלב", "לחם"])).toEqual(["לחם", "חלב", "ביצים"]);
  });
  it("offers bought and cleared items matching the start of the name or of a word", () => {
    const tasks = [
      task({ title: "ביצים", is_completed: true, completed_at: "2026-02-01" }),
      task({ title: "גבינה בולגרית", deleted_at: "2026-01-20" }),
      task({ title: "במבה", deleted_at: "2026-01-10" }),
      task({ title: "במבה", deleted_at: "2026-01-05" }),
      task({ title: "בננה" }), // still to buy
      task({ title: "בננה", deleted_at: "2026-01-01" }),
      task({ title: "ברוקולי", deleted_at: "2026-01-01", section_id: "other" }),
      task({ title: "בזיליקום", deleted_at: "2026-01-01", is_note: true }),
      task({ title: "בצל", deleted_at: "2026-01-01", parent_task_id: "x" }),
    ];
    expect(pastItemSuggestions(tasks, "s", "ב")).toEqual(["במבה", "ביצים", "גבינה בולגרית"]);
    expect(pastItemSuggestions(tasks, "s", "בול")).toEqual(["גבינה בולגרית"]);
    expect(pastItemSuggestions(tasks, "s", "ביצים")).toEqual([]);
    expect(pastItemSuggestions(tasks, "s", "")).toEqual([]);
    expect(pastItemSuggestions(tasks, "s", "ב", 1)).toEqual(["במבה"]);
  });
});
