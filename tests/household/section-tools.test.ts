import { describe, expect, it } from "vitest";
import { defaultTools, sectionTools } from "@/lib/sections/tools";

describe("category tools", () => {
  it("keeps the old shopping defaults when nothing was chosen", () => {
    expect([...sectionTools({ kind: "shopping", name: "סופר", tools: null })].sort()).toEqual(["prices", "scan", "share"].sort().filter((t) => defaultTools("shopping", "סופר").includes(t as never)));
    expect(sectionTools({ kind: "tasks", name: "משימות", tools: null }).size).toBe(0);
  });
  it("uses the household's choice, for task lists too, and ignores unknown values", () => {
    expect([...sectionTools({ kind: "tasks", name: "בית", tools: ["share", "bogus"] })]).toEqual(["share"]);
    expect(sectionTools({ kind: "shopping", name: "סופר", tools: [] }).size).toBe(0);
    expect(sectionTools({ kind: "info", name: "מידע", tools: ["scan"] }).size).toBe(0);
  });
});
