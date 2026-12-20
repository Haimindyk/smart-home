/**
 * Matches the lines of a scanned receipt to items on a shopping list, so their prices can be updated. A list item
 * matches a receipt line when every word of the item starts a word of the line ("חלב" ⇢ "חלב תנובה 3% 1 ליטר").
 * Same rules as the iOS app (WellnessCore `ReceiptMatch`).
 */
export function receiptWords(text: string): string[] {
  return text
    .toLowerCase()
    .replace(/[\u0591-\u05C7]/g, "")
    .replace(/[^\p{L}\p{N}\s]/gu, " ")
    .split(/\s+/)
    .filter(Boolean)
    .map((w) => (w.length > 3 && (w.startsWith("ה") || w.startsWith("ו")) ? w.slice(1) : w));
}

export function matchReceipt<T extends { id: string; title: string }>(
  items: T[],
  lines: { name: string; unitPrice: number }[],
): { item: T; price: number; line: string }[] {
  const prepared = lines
    .filter((l) => l.unitPrice > 0)
    .map((l) => ({ ...l, words: receiptWords(l.name) }));
  const out: { item: T; price: number; line: string }[] = [];
  for (const item of items) {
    const words = receiptWords(item.title).filter((w) => !/^\d+$/.test(w));
    if (words.length === 0) continue;
    const candidates = prepared.filter((l) =>
      words.every((w) => l.words.some((lw) => lw === w || (w.length >= 2 && lw.startsWith(w)) || (lw.length >= 3 && w.startsWith(lw)))),
    );
    if (candidates.length === 0) continue;
    // The closest line: fewest extra words.
    const best = candidates.sort((a, b) => a.words.length - b.words.length)[0];
    out.push({ item, price: Math.round(best.unitPrice * 100) / 100, line: best.name });
  }
  return out;
}
