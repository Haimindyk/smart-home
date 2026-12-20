import Foundation

/// Matches the lines of a scanned receipt to items on a shopping list, so their prices can be updated. A list item
/// matches a line when every word of the item starts a word of the line ("חלב" ⇢ "חלב תנובה 3% 1 ליטר"); the line
/// with the fewest extra words wins. Same rules as the web app (src/lib/shopping/receipt.ts).
public enum ReceiptMatch {
    public struct Line: Equatable, Sendable { public let name: String; public let unitPrice: Double
        public init(name: String, unitPrice: Double) { self.name = name; self.unitPrice = unitPrice } }

    public static func words(_ text: String) -> [String] {
        let cleaned = text.lowercased().unicodeScalars.map { s -> Character in
            if (0x0591...0x05C7).contains(s.value) { return "\u{0}" }
            return CharacterSet.letters.contains(s) || CharacterSet.decimalDigits.contains(s) ? Character(s) : " "
        }.filter { $0 != "\u{0}" }
        return String(cleaned).split(separator: " ").map(String.init).map { w in
            w.count > 3 && (w.hasPrefix("ה") || w.hasPrefix("ו")) ? String(w.dropFirst()) : w
        }
    }

    /// For each item (id, title) that is on the receipt: its unit price, rounded to agorot.
    public static func match(items: [(id: String, title: String)], lines: [Line]) -> [String: Double] {
        let prepared = lines.filter { $0.unitPrice > 0 }.map { ($0, words($0.name)) }
        var out: [String: Double] = [:]
        for item in items {
            let wanted = words(item.title).filter { Int($0) == nil }
            guard !wanted.isEmpty else { continue }
            let hits = prepared.filter { _, lineWords in
                wanted.allSatisfy { w in lineWords.contains { lw in lw == w || (w.count >= 2 && lw.hasPrefix(w)) || (lw.count >= 3 && w.hasPrefix(lw)) } }
            }
            guard let best = hits.min(by: { $0.1.count < $1.1.count }) else { continue }
            out[item.id] = (best.0.unitPrice * 100).rounded() / 100
        }
        return out
    }
}
