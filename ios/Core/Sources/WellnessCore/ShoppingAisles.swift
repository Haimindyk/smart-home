import Foundation

/// Supermarket mode: a shopping list grouped by department, in the order this household walks the store.
/// The department comes from the item's name (Hebrew and English words), or from the member's own choice;
/// the order is learned from the order items are ticked on past trips.
public enum ShoppingAisles {
    public struct Aisle: Identifiable, Equatable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let emoji: String
    }

    /// The default walk through a typical Israeli supermarket, used until trips teach a better order.
    public static let all: [Aisle] = [
        Aisle(id: "produce", name: "ירקות ופירות", emoji: "🥬"),
        Aisle(id: "bakery", name: "לחם ומאפים", emoji: "🍞"),
        Aisle(id: "dairy", name: "חלב וביצים", emoji: "🥛"),
        Aisle(id: "meat", name: "בשר ודגים", emoji: "🍗"),
        Aisle(id: "pantry", name: "מזווה", emoji: "🥫"),
        Aisle(id: "drinks", name: "שתייה", emoji: "🥤"),
        Aisle(id: "frozen", name: "קפואים", emoji: "🧊"),
        Aisle(id: "cleaning", name: "ניקיון ובית", emoji: "🧽"),
        Aisle(id: "care", name: "טיפוח ופארם", emoji: "🧴"),
        Aisle(id: "other", name: "שונות", emoji: "🛒"),
    ]
    public static let other = all[all.count - 1]
    public static func aisle(id: String) -> Aisle? { all.first { $0.id == id } }

    /// Word stems per department. A stem of 4+ letters also matches longer words ("עגבני" → "עגבניות");
    /// a shorter one only the whole word, with or without a leading ה/ו ("חלב", "החלב", but not "חלבון").
    /// Phrases (with a space) are matched first, anywhere in the name.
    static let phrases: [(String, String)] = [
        ("סבון כלים", "cleaning"), ("נוזל כלים", "cleaning"), ("אבקת כביסה", "cleaning"), ("ג׳ל כביסה", "cleaning"), ("נייר טואלט", "cleaning"),
        ("מגבות נייר", "cleaning"), ("נייר כסף", "cleaning"), ("נייר אפייה", "cleaning"), ("שקיות זבל", "cleaning"), ("נוזל רצפות", "cleaning"),
        ("מרכך שיער", "care"), ("משחת שיניים", "care"), ("מברשת שיניים", "care"), ("צמר גפן", "care"), ("קרם הגנה", "care"),
        ("חמאת בוטנים", "pantry"), ("סודה לשתייה", "pantry"), ("רוטב עגבניות", "pantry"), ("רסק עגבניות", "pantry"), ("שמן זית", "pantry"),
        ("תירס שימורים", "pantry"), ("שיבולת שועל", "pantry"), ("אבקת אפייה", "pantry"), ("פירורי לחם", "pantry"),
        ("ירקות קפואים", "frozen"), ("תפוחי אדמה", "produce"), ("חזה עוף", "meat"), ("בשר טחון", "meat"),
        ("toilet paper", "cleaning"), ("paper towels", "cleaning"), ("dish soap", "cleaning"), ("ice cream", "frozen"),
    ]
    /// Checked in this order, so a more specific department wins ("מיץ תפוזים" is a drink, "שוקולד" is not dairy).
    static let words: [(String, [String])] = [
        ("care", ["שמפו", "סבון", "דאודורנט", "קרם", "תחבושות", "טמפונים", "חיתולים", "מגבונים", "גילוח", "סכיני", "אקמול", "נורופן", "ויטמין", "פלסטר", "מסיר", "בושם", "מטרנה", "סימילאק",
                  "shampoo", "soap", "deodorant", "diapers", "toothpaste", "razor", "vitamins"]),
        ("cleaning", ["אקונומיקה", "מרכך", "ספוג", "ספוגים", "שקיות", "שקית", "אלומיניום", "ניילון", "מטליות", "מטלית", "מטהר", "כביסה", "טבליות", "סנו", "נרות", "סוללות", "מנקה", "אשפה", "מפיות", "צלחות", "כוסות", "חד-פעמי",
                      "bleach", "detergent", "sponge", "trash", "batteries", "napkins", "foil"]),
        ("frozen", ["קפוא", "קפואה", "קפואים", "קפואות", "גלידה", "שלגון", "שלגונים", "בורקס", "מלאווח", "ג׳חנון", "פיצה", "אדממה",
                    "frozen", "popsicle"]),
        ("drinks", ["מים", "סודה", "קולה", "מיץ", "בירה", "יין", "משקה", "משקאות", "תירוש", "ספרייט", "פאנטה", "לימונדה", "פטל", "וודקה", "ערק",
                    "water", "soda", "cola", "juice", "beer", "wine"]),
        ("pantry", ["אורז", "פסטה", "ספגטי", "קמח", "סוכר", "מלח", "שמן", "קטשופ", "מיונז", "חרדל", "חומוס", "טחינה", "שימורים", "טונה", "תירס", "פתיתים", "קוסקוס",
                    "עדשים", "שעועית", "ריבה", "דבש", "ממרח", "שוקולד", "קפה", "תה", "דגני", "קורנפלקס", "גרנולה", "תבלין", "תבלינים", "פפריקה", "כמון", "כורכום", "פלפל שחור",
                    "רוטב", "חומץ", "שמרים", "אגוזים", "אגוזי", "שקדים", "צימוקים", "קרקרים", "ביסלי", "במבה", "חטיף", "חטיפים", "עוגיות", "פריכיות", "ופלים", "בייגלה", "זיתים", "מלפפון חמוץ", "חמוצים", "נס",
                    "rice", "pasta", "flour", "sugar", "salt", "oil", "ketchup", "tuna", "coffee", "tea", "cereal", "chocolate", "snacks", "cookies", "spices", "beans"]),
        ("dairy", ["חלב", "גבינה", "גבינות", "גבינת", "יוגורט", "יוגורטים", "לבן", "שמנת", "חמאה", "ביצים", "ביצה", "קוטג׳", "קוטג", "מעדן", "מעדנים", "לאבנה", "מוצרלה", "בולגרית", "פטה",
                   "צפתית", "שוקו", "אשל", "גיל", "פודינג", "מילקי", "ריקוטה", "פרמזן", "צהובה",
                   "milk", "cheese", "yogurt", "butter", "eggs", "cream"]),
        ("meat", ["עוף", "בשר", "שניצל", "שניצלים", "כרעיים", "פרגית", "פרגיות", "טחון", "סטייק", "נקניק", "נקניקיות", "קבב", "המבורגר", "דג", "דגים", "סלמון", "אמנון", "דניס", "הודו", "כבד", "שוקיים", "כנפיים", "אנטריקוט", "פסטרמה",
                  "chicken", "beef", "meat", "steak", "fish", "salmon", "sausages", "turkey"]),
        ("bakery", ["לחם", "לחמניות", "לחמנייה", "פיתה", "פיתות", "חלה", "חלות", "בגט", "באגט", "טורטיה", "טורטיות", "עוגה", "מאפה", "מאפים", "קרואסון", "קרואסונים", "רוגלך", "בייגל", "לאפה",
                    "bread", "buns", "pita", "bagel", "cake", "croissant"]),
        ("produce", ["עגבניה", "עגבנייה", "עגבניות", "עגבניות שרי", "מלפפון", "מלפפונים", "חסה", "בצל", "שום", "תפוח", "תפוחים", "בננה", "בננות", "אבוקדו", "לימון", "לימונים", "גזר", "פלפל",
                     "פלפלים", "תפוז", "תפוזים", "ענבים", "אבטיח", "מלון", "תות", "תותים", "פטרוזיליה", "כוסברה", "שמיר", "נענע", "קישוא", "קישואים", "חציל", "חצילים", "ברוקולי", "כרובית", "כרוב",
                     "פטריות", "בטטה", "בטטות", "אפרסק", "אפרסקים", "אגס", "אגסים", "מנגו", "קיווי", "רימון", "סלק", "צנון", "ירקות", "פירות", "תמרים", "שזיפים", "קלמנטינות", "אפרסמון", "ג׳ינג׳ר", "בצלים", "סלרי",
                     "tomatoes", "cucumbers", "lettuce", "onions", "garlic", "apples", "bananas", "avocado", "lemons", "carrots", "peppers", "fruit", "vegetables", "potatoes", "herbs"]),
    ]

    /// Lowercased, without niqqud, quotes or punctuation, words split by spaces.
    public static func fold(_ text: String) -> String {
        let base = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let cleaned = base.unicodeScalars.map { scalar -> String in
            if scalar.properties.generalCategory == .nonspacingMark { return "" }
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) { return String(scalar) }
            if "׳'\"״`’".unicodeScalars.contains(scalar) { return "" }
            return " "
        }.joined()
        return cleaned.split(separator: " ").joined(separator: " ")
    }

    /// The department a shopping item belongs in, from its name alone.
    public static func guess(_ title: String) -> Aisle {
        let folded = fold(title)
        guard !folded.isEmpty else { return other }
        let padded = " \(folded) "
        for (phrase, id) in phrases where padded.contains(" \(fold(phrase))") { return aisle(id: id) ?? other }
        for (id, stems) in words {
            for stem in stems.map(fold) where stem.contains(" ") && padded.contains(" \(stem) ") { return aisle(id: id) ?? other }
        }
        let tokens = folded.split(separator: " ").map(String.init)
        // "קפוא" anywhere decides ("שניצל קפוא" is in the freezer); otherwise the first word that names something,
        // which in Hebrew is the noun: "מיץ תפוזים" is a drink, "לחם לבן" bread, "שוקולד חלב" a sweet.
        if tokens.contains(where: { department(of: $0) == "frozen" }) { return aisle(id: "frozen") ?? other }
        for token in tokens { if let id = department(of: token) { return aisle(id: id) ?? other } }
        return other
    }

    static func department(of token: String) -> String? {
        for (id, stems) in words where stems.contains(where: { stem in let f = fold(stem); return !f.contains(" ") && matches(token, f) }) { return id }
        return nil
    }

    static func matches(_ word: String, _ stem: String) -> Bool {
        var candidates = [word]
        if word.count > 3, let first = word.first, first == "ה" || first == "ו" { candidates.append(String(word.dropFirst())) }
        return candidates.contains { $0 == stem || (stem.count >= 4 && $0.hasPrefix(stem)) }
    }

    /// What one phone learned about one shopping list: which department the member moved items to, and where
    /// each department comes in the walk (0 = first, 1 = last), averaged over recent trips.
    public struct Memory: Codable, Equatable, Sendable {
        public var overrides: [String: String] = [:]
        public var ranks: [String: Double] = [:]
        public var trips: [String: Int] = [:]
        public init() {}
        /// Missing parts read as empty (the web app and older rows may leave some out).
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            overrides = (try? c.decodeIfPresent([String: String].self, forKey: .overrides)) ?? [:]
            ranks = (try? c.decodeIfPresent([String: Double].self, forKey: .ranks)) ?? [:]
            trips = (try? c.decodeIfPresent([String: Int].self, forKey: .trips)) ?? [:]
        }
        private enum CodingKeys: String, CodingKey { case overrides, ranks, trips }

        public func aisle(for title: String) -> Aisle {
            if let id = overrides[ShoppingAisles.fold(title)], let chosen = ShoppingAisles.aisle(id: id) { return chosen }
            return ShoppingAisles.guess(title)
        }
        public mutating func assign(_ title: String, to aisle: Aisle) {
            let key = ShoppingAisles.fold(title)
            guard !key.isEmpty else { return }
            if ShoppingAisles.guess(title) == aisle { overrides.removeValue(forKey: key) } else { overrides[key] = aisle.id }
        }

        /// One trip: the departments of the ticked items, in the order they were ticked. Only the first time each
        /// department comes up counts. A trip through fewer than two departments says nothing about the order.
        public mutating func record(trip: [String]) {
            var seen: [String] = []
            for id in trip where !seen.contains(id) && id != ShoppingAisles.other.id { seen.append(id) }
            guard seen.count >= 2 else { return }
            for (index, id) in seen.enumerated() {
                let position = Double(index) / Double(seen.count - 1)
                let count = trips[id] ?? 0
                // A running average that keeps adapting: after five trips each new one weighs a sixth.
                let weight = 1.0 / Double(min(count, 5) + 1)
                ranks[id] = (ranks[id] ?? position) * (1 - weight) + position * weight
                trips[id] = count + 1
            }
        }

        /// Departments in walking order. Ones never seen on a trip keep their default place among the rest;
        /// "שונות" always comes last.
        public func ordered() -> [Aisle] {
            let defaults = ShoppingAisles.all.filter { $0 != ShoppingAisles.other }
            let n = Double(max(defaults.count - 1, 1))
            func rank(_ a: Aisle, _ index: Int) -> Double { ranks[a.id] ?? Double(index) / n }
            let sorted = defaults.enumerated().sorted { lhs, rhs in
                let l = rank(lhs.element, lhs.offset), r = rank(rhs.element, rhs.offset)
                return l == r ? lhs.offset < rhs.offset : l < r
            }.map { $0.element }
            return sorted + [ShoppingAisles.other]
        }

        /// Items grouped by department in walking order, keeping each group in the list's own order.
        public func group<Item>(_ items: [Item], title: (Item) -> String) -> [Group<Item>] {
            var buckets: [String: [Item]] = [:]
            for item in items { buckets[aisle(for: title(item)).id, default: []].append(item) }
            return ordered().compactMap { a in buckets[a.id].map { Group(aisle: a, items: $0) } }
        }
    }

    public struct Group<Item>: Identifiable {
        public let aisle: Aisle
        public let items: [Item]
        public var id: String { aisle.id }
    }
}
