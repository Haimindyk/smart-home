import Foundation

/// Compact daily summary the iPhone pushes to the watch (and the watch's water request back).
struct WatchSummary: Codable, Equatable {
    var date: String
    var kcalConsumed: Double
    var kcalTarget: Double?
    var waterML: Double
    var waterTarget: Double
    var steps: Double?
    var updatedAt: Date

    var kcalRemaining: Double? { kcalTarget.map { $0 - kcalConsumed } }
    var kcalProgress: Double { guard let target = kcalTarget, target > 0 else { return 0 }; return min(1, max(0, kcalConsumed / target)) }
    var waterProgress: Double { waterTarget > 0 ? min(1, max(0, waterML / waterTarget)) : 0 }

    /// After midnight, until the phone sends the new day, yesterday's numbers would read as today's: a new day
    /// starts empty, with the same targets.
    func current(now: Date = Date(), calendar: Calendar = .current) -> WatchSummary {
        let d = calendar.dateComponents([.year, .month, .day], from: now)
        let today = String(format: "%04d-%02d-%02d", d.year ?? 1970, d.month ?? 1, d.day ?? 1)
        guard date < today else { return self }
        return WatchSummary(date: today, kcalConsumed: 0, kcalTarget: kcalTarget, waterML: 0, waterTarget: waterTarget, steps: nil, updatedAt: updatedAt)
    }

    static let contextKey = "summary"
    func encoded() -> [String: Any]? { (try? JSONEncoder().encode(self)).map { [Self.contextKey: $0] } }
    static func decode(_ context: [String: Any]) -> WatchSummary? {
        guard let data = context[contextKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSummary.self, from: data)
    }
    /// Message keys for a water request from the watch (validated again on the phone).
    static let waterAction = "addWater"
    static func validWater(_ ml: Any?) -> Int? { guard let ml = ml as? Int, (50...1000).contains(ml) else { return nil }; return ml }
}

/// What the watch shows besides the daily numbers: open items by category (to view, tick and add), today's meals
/// and recent workouts. Sent by the iPhone in the same application context as WatchSummary, under its own key.
struct WatchHousehold: Codable, Equatable {
    struct Section: Codable, Equatable, Identifiable { var id: String; var name: String; var emoji: String?; var kind: String }
    struct Item: Codable, Equatable, Identifiable {
        var id: String; var sectionID: String; var title: String; var emoji: String?
        var due: Date?; var quantity: String?; var mine: Bool
    }
    struct Meal: Codable, Equatable, Identifiable { var id: String; var name: String; var kind: String; var kcal: Double; var protein: Double? }
    struct Workout: Codable, Equatable, Identifiable { var id: String; var name: String; var date: String; var minutes: Int?; var sets: Int; var active: Bool }
    var sections: [Section]
    var items: [Item]
    var meals: [Meal]
    var protein: Double?
    var proteinTarget: Double?
    var workouts: [Workout]
    var updatedAt: Date
    /// Per shopping list: items bought before and not on the list now, most recent first (one tap adds them back).
    var suggestions: [String: [String]]? = nil

    static let contextKey = "household"
    func encoded() -> Data? { try? JSONEncoder().encode(self) }
    static func decode(_ context: [String: Any]) -> WatchHousehold? {
        guard let data = context[contextKey] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchHousehold.self, from: data)
    }

    // Requests from the watch (validated again on the phone).
    static let toggleAction = "toggleTask"
    /// The watch asks the iPhone for a sign-in of its own ("התחברות דרך האייפון"). The reply holds the tokens, or an "error".
    static let signInAction = "watchSignIn"
    static let addAction = "addTask"
    static func validID(_ value: Any?) -> String? { (value as? String).flatMap { UUID(uuidString: $0) != nil ? $0.lowercased() : nil } }
    static func validTitle(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), (1...200).contains(text.count) else { return nil }
        return text
    }
}
