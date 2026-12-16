import Foundation

/// Daily nutrition targets (port of the web app's calculations.ts): adult Mifflin–St Jeor estimate, editable by the user.
public enum GoalCalculator {
    public struct Profile: Equatable, Sendable {
        public var birthDate: String?, height: Double?, weight: Double?, physiology: String?, activity: String, objective: String
        public init(birthDate: String? = nil, height: Double? = nil, weight: Double? = nil, physiology: String? = nil, activity: String = "light", objective: String = "maintain") {
            self.birthDate = birthDate; self.height = height; self.weight = weight; self.physiology = physiology; self.activity = activity; self.objective = objective
        }
    }
    public struct Goal: Equatable, Sendable { public let date: String, kcal: Int, protein: Int, carbs: Int, fat: Int, method: String }
    public enum Failure: Error, Equatable { case invalidBirthDate, adultProfileRequired }

    private static func valid(_ s: String) -> Bool {
        guard s.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else { return false }
        let p = s.split(separator: "-").compactMap { Int($0) }
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        guard let d = c.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return false }
        return c.component(.day, from: d) == p[2] && c.component(.month, from: d) == p[1]
    }
    /// Calendar age on `date` (both `yyyy-MM-dd`), without time zones.
    public static func calendarAge(birthDate: String, on date: String) throws -> Int {
        guard valid(birthDate), valid(date), birthDate <= date else { throw Failure.invalidBirthDate }
        let age = Int(date.prefix(4))! - Int(birthDate.prefix(4))! - (String(date.dropFirst(5)) < String(birthDate.dropFirst(5)) ? 1 : 0)
        guard age <= 120 else { throw Failure.invalidBirthDate }
        return age
    }
    /// Resting energy (Mifflin-St Jeor) for an adult profile on `date`, or nil while the profile is incomplete.
    public static func restingKcal(_ p: Profile, on date: String) -> Double? {
        guard let birth = p.birthDate, let age = try? calendarAge(birthDate: birth, on: date), age >= 18,
              let weight = p.weight, let height = p.height, let physiology = p.physiology,
              (20...400).contains(weight), (80...250).contains(height) else { return nil }
        return 10 * weight + 6.25 * height - 5 * Double(age) + (physiology == "male" ? 5 : -161)
    }
    /// Food that the day's measured activity earns on top of the daily target.
    ///
    /// The target already counts a usual day's movement through the chosen activity level (bmr x factor), so only the
    /// active energy above that usual amount is added: about bmr x (factor - 1.1), the factor minus resting energy and the
    /// roughly 10% spent digesting food. Of the extra, 75% is credited, since watch estimates of active energy run high
    /// and eating all of it back stalls weight loss; at most 1000 kcal a day. Without a complete profile a light day
    /// (350 kcal active) is assumed.
    public static func activityCredit(activeKcal: Double?, profile p: Profile, on date: String) -> Int {
        guard let active = activeKcal, active.isFinite, active > 0 else { return 0 }
        let factors: [String: Double] = ["sedentary": 1.2, "light": 1.375, "moderate": 1.55, "high": 1.725]
        let usual = restingKcal(p, on: date).map { $0 * ((factors[p.activity] ?? 1.375) - 1.1) } ?? 350
        return Int(Swift.min(1000, Swift.max(0, active - usual) * 0.75).rounded())
    }
    /// What each objective means for the daily targets (same table as the web app's calculations.ts): lose = 15% deficit
    /// and 2 g/kg protein; maintain = 1.6 g/kg; gain = 10% surplus and 1.8 g/kg; recomp (lose fat and build muscle) =
    /// a small 5% deficit with 2.2 g/kg protein.
    public static let objectiveRules: [String: (kcal: Double, proteinPerKg: Double, fatShare: Double)] = [
        "lose": (0.85, 2.0, 0.25), "maintain": (1.0, 1.6, 0.30), "gain": (1.1, 1.8, 0.25), "recomp": (0.95, 2.2, 0.25),
    ]
    public static func calculate(_ p: Profile, on date: String) throws -> Goal {
        guard let birth = p.birthDate else { throw Failure.adultProfileRequired }
        let age = try calendarAge(birthDate: birth, on: date)
        guard age >= 18, let weight = p.weight, let height = p.height, let physiology = p.physiology,
              (20...400).contains(weight), (80...250).contains(height) else { throw Failure.adultProfileRequired }
        let sexTerm: Double = physiology == "male" ? 5 : -161
        let bmr: Double = 10 * weight + 6.25 * height - 5 * Double(age) + sexTerm
        let factors: [String: Double] = ["sedentary": 1.2, "light": 1.375, "moderate": 1.55, "high": 1.725]
        let rule = objectiveRules[p.objective] ?? objectiveRules["maintain"]!
        let factor: Double = factors[p.activity] ?? 1.375
        let raw: Double = Swift.max(bmr, bmr * factor * rule.kcal)
        let kcal: Int = Int(raw.rounded())
        // Protein and the fat floor follow lean mass: above a BMI of 30 they use the weight at a BMI of 27.
        let meters = height / 100, bmi = weight / (meters * meters)
        let leanWeight = bmi > 30 ? 27 * meters * meters : weight
        let protein = Int((leanWeight * rule.proteinPerKg).rounded())
        let fat = Swift.max(Int((Double(kcal) * rule.fatShare / 9).rounded()), Int((leanWeight * 0.6).rounded()))
        let carbsRaw: Double = Double(kcal - protein * 4 - fat * 9) / 4
        return Goal(date: date, kcal: kcal, protein: protein, carbs: Swift.max(0, Int(carbsRaw.rounded())), fat: fat, method: "calculated")
    }
}
