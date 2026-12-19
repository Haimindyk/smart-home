import Foundation

/// Muscle recovery (like Fitbod's recovery view) and the daily fiber/sugar/sodium highlights (like Cronometer's).
public enum TrainingInsights {
    /// One trained muscle in one session: when it ended and how many sets were done.
    public struct Trained: Equatable, Sendable {
        public let muscle: String, end: Date, sets: Int
        public init(muscle: String, end: Date, sets: Int) { self.muscle = muscle; self.end = end; self.sets = sets }
    }
    public struct Recovery: Equatable, Sendable {
        public let muscle: String
        /// 0...1: 1 means ready to train hard again.
        public let ready: Double
        public let readyAt: Date
    }
    static let large: Set<String> = ["legs", "back", "glutes", "hamstrings", "chest"]

    /// Hours a muscle needs after a session: about a day after a few sets, two days after a normal session and
    /// three after a hard one (10+ sets); large muscles get 12 hours more after 5+ sets.
    public static func recoveryHours(muscle: String, sets: Int) -> Double {
        let base: Double = sets >= 10 ? 72 : sets >= 5 ? 48 : 24
        return base + (large.contains(muscle) && sets >= 5 ? 12 : 0)
    }
    /// Recovery of each muscle from its most recent session, least recovered first.
    public static func recovery(_ trained: [Trained], now: Date = Date()) -> [Recovery] {
        var latest: [String: Trained] = [:]
        for t in trained where t.sets > 0 && t.end <= now {
            if let current = latest[t.muscle], current.end > t.end { continue }
            if let current = latest[t.muscle], current.end == t.end { latest[t.muscle] = Trained(muscle: t.muscle, end: t.end, sets: current.sets + t.sets); continue }
            latest[t.muscle] = t
        }
        return latest.values.map { t in
            let hours = recoveryHours(muscle: t.muscle, sets: t.sets)
            let ready = min(1, now.timeIntervalSince(t.end) / (hours * 3600))
            return Recovery(muscle: t.muscle, ready: ready, readyAt: t.end.addingTimeInterval(hours * 3600))
        }.sorted { $0.ready == $1.ready ? $0.muscle < $1.muscle : $0.ready < $1.ready }
    }

    /// Daily highlights for a calorie target: fiber goal (14 g per 1000 kcal, at least 25 g), a total sugars limit
    /// (18% of calories, the 90 g per 2000 kcal reference: the logged value is total sugars, fruit and milk included,
    /// not only added sugar) and sodium limit (2300 mg).
    public static func microTargets(kcal: Double?) -> (fiber: Double, sugarMax: Double, sodiumMax: Double) {
        let k = (kcal ?? 2000).isFinite ? (kcal ?? 2000) : 2000
        return (max(25, (14 * k / 1000).rounded()), (k * 0.18 / 4).rounded(), 2300)
    }

    /// Warm-up sets before a working weight (bar first, then about 40%, 60% and 80%), rounded to 2.5 kg.
    /// Empty for light loads, where a warm-up set at the working weight is enough.
    public static func warmUp(working: Double, bar: Double = 20) -> [(weight: Double, reps: Int)] {
        guard working >= 30 else { return [] }
        let round: (Double) -> Double = { max(bar, (($0 / 2.5).rounded()) * 2.5) }
        var sets: [(weight: Double, reps: Int)] = [(bar, 10)]
        for (share, reps) in [(0.4, 8), (0.6, 5), (0.8, 3)] {
            let w = round(working * share)
            if w > (sets.last?.weight ?? 0), w < working { sets.append((w, reps)) }
        }
        return sets
    }
}
