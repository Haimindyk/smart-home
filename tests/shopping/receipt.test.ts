import { describe, expect, it } from "vitest";
import { matchReceipt, receiptWords } from "@/lib/shopping/receipt";

describe("matchReceipt", () => {
  const lines = [
    { name: "חלב תנובה 3% 1 ליטר", unitPrice: 6.9 },
    { name: "לחם אחיד פרוס", unitPrice: 8.5 },
    { name: "עגבניות שרי", unitPrice: 12.904 },
    { name: "פיקדון", unitPrice: 0 },
  ];
  it("matches list words to receipt lines", () => {
    const items = [
      { id: "1", title: "חלב" },
      { id: "2", title: "לחם" },
      { id: "3", title: "עגבניות" },
      { id: "4", title: "גבינה צהובה" },
    ];
    const out = matchReceipt(items, lines);
    expect(out.map((m) => [m.item.id, m.price])).toEqual([["1", 6.9], ["2", 8.5], ["3", 12.9]]);
  });
  it("ignores punctuation and the leading ה", () => {
    expect(receiptWords("הקפה, נמס!")).toEqual(["קפה", "נמס"]);
  });
});
