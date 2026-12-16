import Foundation

/// Adaptive energy expenditure, trend weight and logging streak.
///
/// Formula targets (Mifflin-St Jeor x activity) are often 10-20% off for a given person. Like adaptive apps, the real
/// expenditure is measured from what was eaten and how the weight trend moved: expenditure = average intake minus
/// the energy stored or lost (about 7700 kcal per kg of trend change). The result is blended with the formula until
/// enough data has been collected, so one noisy week does not swing the target.
public enum Expenditure {
    public struct Day: Equatable, Sendable {
        public let date: String
        /// Calories logged that day; nil (or a clearly partial day) is not counted.
        public let intake: Double?
        public let weight: Double?
        /// Calories added to the target that day for measured activity (GoalCalculator.activityCredit).
        public let credit: Double
        public init(date: String, intake: Double?, weight: Double?, credit: Double = 0) {
            self.date = date; self.intake = intake; self.weight = weight; self.credit = credit
        }
    }
    public struct Estimate: Equatable, Sendable {
        /// Blended daily expenditure (kcal), including usual activity.
        public let tdee: Int
        /// Expenditure from intake and the weight trend alone.
        public let observed: Int
        /// Trend change in kg per week (negative = losing).
        public let weeklyChange: Double
        public let averageIntake: Int
        public let loggedDays: Int
        public let weighIns: Int
        /// 0...1: how much of the estimate comes from the person's own data rather than the formula.
        public let confidence: Double
        /// Daily target (before activity credits) for the objective.
        public let suggestedKcal: Int
    }
    public enum Result: Equatable, Sendable {
        case ready(Estimate)
        /// Not enough data yet: how many logged days and weigh-ins there are, and how many are needed.
        case collecting(loggedDays: Int, weighIns: Int, neededDays: Int, neededWeighIns: Int)
    }
    public static let kcalPerKg = 7700.0
    public static let minimumDays = 10, minimumWeighIns = 4

    private static func dayNumber(_ s: String) -> Int? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        guard let d = c.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return nil }
        return Int((d.timeIntervalSince1970 / 86_400).rounded())
    }

    /// Smoothed weight: an exponential moving average that treats a gap of n days like n steps, so a single heavy
    /// (salty dinner) or light (dehydrated) morning moves the trend by about a tenth of the difference.
    public static func trend(_ weights: [(date: String, kg: Double)], alpha: Double = 0.1) -> [(date: String, kg: Double)] {
        var result: [(date: String, kg: Double)] = []
        var last: (day: Int, kg: Double)?
        for point in weights.sorted(by: { $0.date < $1.date }) {
            guard let day = dayNumber(point.date), point.kg.isFinite else { continue }
            if let previous = last {
                let gap = Double(max(1, day - previous.day))
                let a = 1 - pow(1 - alpha, gap)
                let kg = previous.kg + a * (point.kg - previous.kg)
                last = (day, kg)
            } else { last = (day, point.kg) }
            result.append((point.date, last!.kg))
        }
        return result
    }

    /// - Parameters:
    ///   - days: the window (normally the last 28 days, oldest first or in any order).
    ///   - prior: the formula expenditure (resting x activity), if known.
    ///   - objective: lose / maintain / gain / recomp (GoalCalculator.objectiveRules).
    public static func estimate(days: [Day], prior: Double?, objective: String) -> Result {
        let sorted = days.sorted { $0.date < $1.date }
        // A day far below the usual intake is usually a day only partly logged: it would make expenditure look low.
        let floor = Swift.max(800, (prior ?? 0) * 0.4)
        let logged = sorted.filter { ($0.intake ?? 0) >= floor }
        let weighIns = sorted.compactMap { d -> (x: Double, kg: Double)? in
            guard let kg = d.weight, kg.isFinite, (20...400).contains(kg), let n = dayNumber(d.date) else { return nil }
            return (Double(n), kg)
        }
        let span = (weighIns.last?.x ?? 0) - (weighIns.first?.x ?? 0)
        guard logged.count >= minimumDays, weighIns.count >= minimumWeighIns, span >= Double(minimumDays - 1) else {
            return .collecting(loggedDays: logged.count, weighIns: weighIns.count, neededDays: minimumDays, neededWeighIns: minimumWeighIns)
        }
        // Least-squares slope of the weigh-ins (kg a day): steadier than comparing first and last morning.
        let mx = weighIns.map(\.x).reduce(0, +) / Double(weighIns.count), my = weighIns.map(\.kg).reduce(0, +) / Double(weighIns.count)
        let sxx = weighIns.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) }
        let slope = sxx > 0 ? weighIns.reduce(0) { $0 + ($1.x - mx) * ($1.kg - my) } / sxx : 0
        let intake = logged.compactMap(\.intake).reduce(0, +) / Double(logged.count)
        let observed = Swift.min(6000, Swift.max(1000, intake - slope * kcalPerKg))
        let confidence = Swift.min(1, Double(logged.count) / 21) * Swift.min(1, Double(weighIns.count) / 8)
        let blended = prior.map { $0 + confidence * (observed - $0) } ?? observed
        let tdee = Swift.min(6000, Swift.max(1000, blended))
        // Activity credits are added on top of the target each day, so they are taken out of the base here.
        let credit = logged.map(\.credit).reduce(0, +) / Double(logged.count)
        let rule = GoalCalculator.objectiveRules[objective] ?? GoalCalculator.objectiveRules["maintain"]!
        let suggested = Swift.max(1200, (tdee - credit) * rule.kcal)
        return .ready(Estimate(tdee: Int(tdee.rounded()), observed: Int(observed.rounded()), weeklyChange: slope * 7,
                               averageIntake: Int(intake.rounded()), loggedDays: logged.count, weighIns: weighIns.count,
                               confidence: confidence, suggestedKcal: Int((suggested / 10).rounded()) * 10))
    }

    /// Whole days from `a` to `b` (both yyyy-MM-dd).
    public static func daysBetween(_ a: String, _ b: String) -> Int? {
        guard let x = dayNumber(a), let y = dayNumber(b) else { return nil }
        return y - x
    }
    /// Weekly check-in: at most one change every 7 days, and only part of the way toward the measured target (at most
    /// 7% of the current target, at least 100 kcal), so one noisy week never swings the plan. Nil when no change is due:
    /// the gap is under 50 kcal, or the target changed less than a week ago.
    public static func checkIn(current: Int, suggested: Int, lastChange: String?, today: String) -> Int? {
        guard current > 0, abs(suggested - current) >= 50 else { return nil }
        if let lastChange, let a = dayNumber(lastChange), let b = dayNumber(today), b - a < 7 { return nil }
        let step = Swift.max(100, Int((Double(current) * 0.07).rounded()))
        let next = current + Swift.min(step, Swift.max(-step, suggested - current))
        return Int((Double(next) / 10).rounded()) * 10
    }

    /// Days in a row with something logged, ending today (or yesterday, while today is still empty).
    public static func streak(loggedDates: Set<String>, today: String) -> Int {
        guard let end = dayNumber(today) else { return 0 }
        let numbers = Set(loggedDates.compactMap(dayNumber))
        var day = numbers.contains(end) ? end : end - 1, count = 0
        while numbers.contains(day) { count += 1; day -= 1 }
        return count
    }
}

extension GoalCalculator {
    /// Macros for a chosen daily calorie target, with the same objective rules as `calculate`. Without weight and
    /// height the current goal's split is kept and scaled.
    public static func macros(kcal: Int, profile p: Profile, current: (protein: Int, carbs: Int, fat: Int)?) -> (protein: Int, carbs: Int, fat: Int) {
        let rule = objectiveRules[p.objective] ?? objectiveRules["maintain"]!
        if let weight = p.weight, let height = p.height, (20...400).contains(weight), (80...250).contains(height) {
            let meters = height / 100, bmi = weight / (meters * meters)
            let lean = bmi > 30 ? 27 * meters * meters : weight
            let protein = Int((lean * rule.proteinPerKg).rounded())
            let fat = Swift.max(Int((Double(kcal) * rule.fatShare / 9).rounded()), Int((lean * 0.6).rounded()))
            return (protein, Swift.max(0, Int((Double(kcal - protein * 4 - fat * 9) / 4).rounded())), fat)
        }
        guard let c = current else {
            let fat = Int((Double(kcal) * rule.fatShare / 9).rounded()), protein = Int((Double(kcal) * 0.25 / 4).rounded())
            return (protein, Swift.max(0, Int((Double(kcal - protein * 4 - fat * 9) / 4).rounded())), fat)
        }
        let old = Double(c.protein * 4 + c.carbs * 4 + c.fat * 9), scale = old > 0 ? Double(kcal) / old : 1
        return (Int((Double(c.protein) * scale).rounded()), Int((Double(c.carbs) * scale).rounded()), Int((Double(c.fat) * scale).rounded()))
    }
    /// Maintenance (resting x activity) from the profile, if it is complete.
    public static func maintenanceKcal(_ p: Profile, on date: String) -> Double? {
        let factors: [String: Double] = ["sedentary": 1.2, "light": 1.375, "moderate": 1.55, "high": 1.725]
        return restingKcal(p, on: date).map { $0 * (factors[p.activity] ?? 1.375) }
    }
}
