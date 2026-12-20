import { describe, expect, it } from "vitest";
import { groupByAisle, guessAisle, orderedAisles } from "@/lib/shopping/aisles";

const id = (t: string) => guessAisle(t).id;

describe("guessAisle (same results as the iPhone)", () => {
  it("guesses common items", () => {
    expect([id("חלב"), id("החלב 3%"), id("קוטג׳")]).toEqual(["dairy", "dairy", "dairy"]);
    expect([id("עגבניות שרי"), id("תפוחי אדמה"), id("בננות")]).toEqual(["produce", "produce", "produce"]);
    expect([id("חזה עוף"), id("נייר טואלט"), id("מרכך כביסה")]).toEqual(["meat", "cleaning", "cleaning"]);
    expect([id("מרכך שיער"), id("סבון ידיים"), id("במבה")]).toEqual(["care", "care", "pantry"]);
    expect([id("Milk"), id("משהו לא מוכר"), id("")]).toEqual(["dairy", "other", "other"]);
  });
  it("lets the first word decide, and frozen wins", () => {
    expect([id("לחם לבן"), id("מיץ תפוזים"), id("שוקולד חלב"), id("פלפל שחור"), id("פלפל אדום"), id("שניצל קפוא")])
      .toEqual(["bakery", "drinks", "pantry", "pantry", "produce", "frozen"]);
  });
  it("needs the whole word for short stems", () => {
    expect([id("חלבון"), id("שמנת"), id("שמן קנולה")]).toEqual(["other", "dairy", "pantry"]);
  });
  it("groups in the learned walking order with overrides", () => {
    const memory = { overrides: { "חלבון": "dairy" }, ranks: { dairy: 0, produce: 1 } };
    expect(orderedAisles(memory)[0].id).toBe("dairy");
    const groups = groupByAisle([{ title: "בננות" }, { title: "חלבון" }, { title: "חלב" }], memory);
    expect(groups.map((g) => [g.aisle.id, g.items.map((i) => i.title)])).toEqual([["dairy", ["חלבון", "חלב"]], ["produce", ["בננות"]]]);
  });
});
