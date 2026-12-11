import Foundation

/// One short observation built from everything the app knows: Apple Health summaries, workouts, meals, water and weight.
/// Plain rules over the person's own numbers (no AI and nothing leaves the phone). Not medical advice.
public struct HealthInsight: Identifiable, Equatable, Sendable {
    public enum Tone: Int, Comparable, Sendable {
        case attention = 0, positive = 1, neutral = 2
        public static func < (a: Tone, b: Tone) -> Bool { a.rawValue < b.rawValue }
    }
    public enum Area: String, Sendable { case recovery, sleep, heart, activity, training, nutrition, water, body }
    public let id: String
    public let area: Area
    public let tone: Tone
    public let title: String
    public let detail: String
    public init(id: String, area: Area, tone: Tone, title: String, detail: String) {
        self.id = id; self.area = area; self.tone = tone; self.title = title; self.detail = detail
    }
}

public struct InsightWorkout: Sendable, Equatable {
    public let day: String          // "yyyy-MM-dd"
    public let minutes: Double
    public let kcal: Double?
    public init(day: String, minutes: Double, kcal: Double?) { self.day = day; self.minutes = minutes; self.kcal = kcal }
}

public struct DayIntake: Sendable, Equatable {
    public let kcal: Double
    public let protein: Double
    public init(kcal: Double, protein: Double) { self.kcal = kcal; self.protein = protein }
}

public struct InsightInput: Sendable {
    public var today: Date
    public var calendar: Calendar
    /// Daily Apple Health summaries keyed by day ("steps", "sleepMinutes", "restingHeartRate", "hrvMs", "exerciseMinutes", "vo2Max", ...).
    public var metrics: [String: [String: Double]]
    /// Logged food per day: kcal and protein in grams. Days without a logged meal are absent.
    public var intake: [String: DayIntake]
    public var kcalTarget: Double?
    public var proteinTarget: Double?
    public var workouts: [InsightWorkout]
    /// Weigh-ins keyed by day, in kg.
    public var weights: [String: Double]
    /// Water per day in ml. Days without a log are absent.
    public var water: [String: Double]
    public var waterTarget: Double?
    public init(today: Date, calendar: Calendar, metrics: [String: [String: Double]] = [:], intake: [String: DayIntake] = [:],
                kcalTarget: Double? = nil, proteinTarget: Double? = nil, workouts: [InsightWorkout] = [], weights: [String: Double] = [:],
                water: [String: Double] = [:], waterTarget: Double? = nil) {
        self.today = today; self.calendar = calendar; self.metrics = metrics; self.intake = intake; self.kcalTarget = kcalTarget
        self.proteinTarget = proteinTarget; self.workouts = workouts; self.weights = weights; self.water = water; self.waterTarget = waterTarget
    }
}

public enum HealthInsights {
    /// All insights that have enough data behind them, things that need attention first.
    public static func build(_ input: InsightInput) -> [HealthInsight] {
        let ctx = Context(input)
        let rules: [(Context) -> HealthInsight?] = [recovery, sleepTrend, restingHeart, steps, training, trainingGap, sleepAfterTraining, nutrition, protein, water, weight, fitness]
        return rules.compactMap { $0(ctx) }.enumerated().sorted { a, b in a.element.tone == b.element.tone ? a.offset < b.offset : a.element.tone < b.element.tone }.map(\.element)
    }

    // MARK: - Rules

    static func recovery(_ c: Context) -> HealthInsight? {
        guard let hrv = c.metric("hrvMs", 0), let base = c.average("hrvMs", 1...28, min: 7), base > 0 else { return nil }
        let sleep = c.metric("sleepMinutes", 0)
        let change = (hrv - base) / base
        if change <= -0.15 || (change <= -0.08 && (sleep ?? 999) < 360) {
            let night = sleep.map { "שינה של \(duration($0)) ו־" } ?? ""
            return .init(id: "recovery", area: .recovery, tone: .attention, title: "הגוף עוד מתאושש",
                         detail: "\(night)HRV נמוך ב־\(percent(-change)) מהרגיל שלך. היום מתאים לאימון קל, הליכה או מתיחות.")
        }
        if change >= 0.05, (sleep ?? 0) >= 420 {
            return .init(id: "recovery", area: .recovery, tone: .positive, title: "מוכן לאימון",
                         detail: "ישנת \(duration(sleep ?? 0)) וה־HRV גבוה ב־\(percent(change)) מהרגיל שלך. יום טוב לאימון עצים.")
        }
        return nil
    }

    static func sleepTrend(_ c: Context) -> HealthInsight? {
        guard let week = c.average("sleepMinutes", 0...6, min: 4) else { return nil }
        let before = c.average("sleepMinutes", 7...13, min: 4)
        let short = c.values("sleepMinutes", 0...6).filter { $0 < 360 }.count
        var detail = "ממוצע של \(duration(week)) בלילה בשבוע האחרון"
        if let before, abs(week - before) >= 15 { detail += week > before ? ", \(duration(week - before)) יותר מהשבוע הקודם" : ", \(duration(before - week)) פחות מהשבוע הקודם" }
        detail += "."
        if week < 390 {
            if short >= 2 { detail += " \(short) לילות היו קצרים מ־6 שעות." }
            return .init(id: "sleep", area: .sleep, tone: .attention, title: "חסרה שינה", detail: detail + " מבוגרים צריכים בדרך כלל 7 שעות ומעלה.")
        }
        if week >= 420 { return .init(id: "sleep", area: .sleep, tone: .positive, title: "שינה טובה", detail: detail) }
        return .init(id: "sleep", area: .sleep, tone: .neutral, title: "שינה קרובה ליעד", detail: detail + " עוד חצי שעה בלילה תביא אותך ל־7 שעות.")
    }

    static func restingHeart(_ c: Context) -> HealthInsight? {
        guard let week = c.average("restingHeartRate", 0...6, min: 3), let base = c.average("restingHeartRate", 7...34, min: 7) else { return nil }
        let diff = week - base
        if diff >= 3 {
            return .init(id: "rhr", area: .heart, tone: .attention, title: "דופק המנוחה עלה",
                         detail: "\(Int(week.rounded())) פעימות בממוצע השבוע, \(Int(diff.rounded())) יותר מהרגיל שלך. זה קורה בעומס, חוסר שינה, מחלה או לחץ. כדאי לשים לב להתאוששות.")
        }
        if diff <= -2 {
            return .init(id: "rhr", area: .heart, tone: .positive, title: "דופק המנוחה ירד",
                         detail: "\(Int(week.rounded())) פעימות בממוצע השבוע, \(Int((-diff).rounded())) פחות מהרגיל שלך. סימן טוב לכושר ולהתאוששות.")
        }
        return nil
    }

    static func steps(_ c: Context) -> HealthInsight? {
        guard let week = c.average("steps", 0...6, min: 4) else { return nil }
        let before = c.average("steps", 7...13, min: 4)
        var detail = "\(number(week)) צעדים ביום בממוצע בשבוע האחרון"
        if let before, before > 0, abs(week - before) / before >= 0.1 { detail += week > before ? " (עלייה של \(percent((week - before) / before)))" : " (ירידה של \(percent((before - week) / before)))" }
        detail += "."
        if let best = c.best("steps", 0...6), best.value >= week * 1.3 { detail += " השיא: \(number(best.value)) ביום \(c.weekday(best.offset))." }
        if week >= 8000 { return .init(id: "steps", area: .activity, tone: .positive, title: "פעיל לאורך היום", detail: detail) }
        if week < 5000 { return .init(id: "steps", area: .activity, tone: .attention, title: "מעט תנועה ביומיום", detail: detail + " הליכה של 15 דקות אחרי ארוחה מוסיפה כ־1,500 צעדים.") }
        return .init(id: "steps", area: .activity, tone: .neutral, title: "צעדים", detail: detail)
    }

    static func training(_ c: Context) -> HealthInsight? {
        let week = c.workouts(0...6), before = c.workouts(7...13)
        let fromHealth = c.sum("exerciseMinutes", 0...6, min: 4)
        let minutes = max(week.reduce(0) { $0 + $1.minutes }, fromHealth ?? 0)
        guard !week.isEmpty || (fromHealth ?? 0) > 0 || !before.isEmpty else { return nil }
        var detail = "\(week.count) אימונים ו־\(Int(minutes.rounded())) דקות פעילות בשבוע האחרון"
        if week.count != before.count { detail += week.count > before.count ? ", יותר מהשבוע הקודם (\(before.count))" : ", פחות מהשבוע הקודם (\(before.count))" }
        detail += "."
        let streak = c.activeWeeks()
        if streak >= 3 { detail += " \(streak) שבועות ברצף עם לפחות 2 אימונים." }
        if minutes >= 150 { return .init(id: "training", area: .training, tone: .positive, title: "עמדת בהמלצה השבועית", detail: detail + " ההמלצה היא 150 דקות פעילות בשבוע.") }
        return .init(id: "training", area: .training, tone: .neutral, title: "אימונים השבוע", detail: detail + " עוד \(Int((150 - minutes).rounded())) דקות להמלצה של 150 בשבוע.")
    }

    static func trainingGap(_ c: Context) -> HealthInsight? {
        // Only for someone who trains: a last workout from more than five weeks ago is not a "gap" any more.
        guard let last = c.input.workouts.compactMap({ c.offset(of: $0.day) }).min(), (5...35).contains(last) else { return nil }
        return .init(id: "gap", area: .training, tone: .attention, title: "\(last) ימים בלי אימון",
                     detail: "האימון האחרון ביומן היה לפני \(last) ימים. גם אימון קצר של 20 דקות שומר על הרצף.")
    }

    static func sleepAfterTraining(_ c: Context) -> HealthInsight? {
        let trainingDays = Set(c.input.workouts.compactMap { c.offset(of: $0.day) }.filter { (1...28).contains($0) })
        var after: [Double] = [], rest: [Double] = []
        for offset in 0...27 {
            guard let night = c.metric("sleepMinutes", offset) else { continue }
            if trainingDays.contains(offset + 1) { after.append(night) } else { rest.append(night) }
        }
        guard after.count >= 3, rest.count >= 3 else { return nil }
        let diff = mean(after) - mean(rest)
        guard abs(diff) >= 20 else { return nil }
        return .init(id: "sleep-training", area: .sleep, tone: .neutral, title: diff > 0 ? "ישן טוב יותר אחרי אימון" : "שינה קצרה יותר אחרי אימון",
                     detail: diff > 0 ? "בלילות שאחרי יום אימון ישנת בממוצע \(duration(diff)) יותר (4 השבועות האחרונים)."
                                      : "בלילות שאחרי יום אימון ישנת בממוצע \(duration(-diff)) פחות. אימון מאוחר בערב עשוי להשפיע על השינה.")
    }

    static func nutrition(_ c: Context) -> HealthInsight? {
        let days = (0...6).compactMap { c.intake($0) }.filter { $0.kcal > 0 }
        guard !days.isEmpty else { return nil }
        let average = mean(days.map(\.kcal))
        guard days.count >= 3 else {
            return .init(id: "nutrition", area: .nutrition, tone: .neutral, title: "תיעוד חלקי",
                         detail: "תועדו ארוחות ב־\(days.count) מתוך 7 הימים האחרונים. עם תיעוד של רוב הימים התובנות על תזונה יהיו מדויקות יותר.")
        }
        guard let target = c.input.kcalTarget, target > 0 else {
            return .init(id: "nutrition", area: .nutrition, tone: .neutral, title: "קלוריות", detail: "\(number(average)) קק״ל ביום בממוצע ב־\(days.count) ימים עם תיעוד.")
        }
        let ratio = (average - target) / target
        let base = "\(number(average)) קק״ל ביום בממוצע מול יעד של \(number(target))"
        if abs(ratio) <= 0.1 { return .init(id: "nutrition", area: .nutrition, tone: .positive, title: "קרוב ליעד הקלורי", detail: base + ".") }
        if ratio > 0.1 { return .init(id: "nutrition", area: .nutrition, tone: .attention, title: "מעל היעד הקלורי", detail: base + " (\(percent(ratio)) מעל).") }
        if ratio < -0.25 { return .init(id: "nutrition", area: .nutrition, tone: .attention, title: "אכילה מתחת ליעד", detail: base + " (\(percent(-ratio)) מתחת). ייתכן שלא כל הארוחות תועדו, ואם כן, כדאי לוודא שאתה אוכל מספיק.") }
        return .init(id: "nutrition", area: .nutrition, tone: .neutral, title: "מתחת ליעד הקלורי", detail: base + ".")
    }

    static func protein(_ c: Context) -> HealthInsight? {
        guard let target = c.input.proteinTarget, target > 0 else { return nil }
        let days = (0...6).compactMap { c.intake($0) }.filter { $0.kcal > 0 }
        guard days.count >= 3 else { return nil }
        let hit = days.filter { $0.protein >= target * 0.9 }.count
        let average = mean(days.map(\.protein))
        let detail = "הגעת ליעד החלבון ב־\(hit) מתוך \(days.count) ימים, \(Int(average.rounded())) גרם בממוצע מול \(Int(target.rounded()))."
        if hit * 2 >= days.count { return .init(id: "protein", area: .nutrition, tone: .positive, title: "חלבון ביעד", detail: detail) }
        return .init(id: "protein", area: .nutrition, tone: .attention, title: "חסר חלבון", detail: detail + " מנת חלבון בכל ארוחה (ביצים, יוגורט, עוף, קטניות) עוזרת להגיע ליעד.")
    }

    static func water(_ c: Context) -> HealthInsight? {
        guard let target = c.input.waterTarget, target > 0 else { return nil }
        let days = (0...6).compactMap { c.input.water[c.key($0)] }.filter { $0 > 0 }
        guard days.count >= 3 else { return nil }
        let average = mean(days)
        let detail = "\(number(average)) מ״ל ביום בממוצע מול יעד של \(number(target)) (\(days.count) ימים עם תיעוד)."
        if average >= target * 0.9 { return .init(id: "water", area: .water, tone: .positive, title: "שתייה טובה", detail: detail) }
        if average < target * 0.7 { return .init(id: "water", area: .water, tone: .attention, title: "שותה מעט", detail: detail + " בקבוק ליד המיטה או השולחן עוזר.") }
        return nil
    }

    static func weight(_ c: Context) -> HealthInsight? {
        let points = c.input.weights.compactMap { day, kg -> (offset: Int, kg: Double)? in
            guard let offset = c.offset(of: day), (0...42).contains(offset), kg > 0 else { return nil }
            return (offset: offset, kg: kg)
        }.sorted { $0.offset > $1.offset }
        guard let first = points.first, let last = points.last, first.offset - last.offset >= 7 else { return nil }
        let weeks = Double(first.offset - last.offset) / 7
        let perWeek = (last.kg - first.kg) / weeks
        let change = last.kg - first.kg
        let detail = String(format: "%+.1f ק״ג ב־%d הימים האחרונים (%+.2f ק״ג בשבוע).", change, first.offset - last.offset, perWeek)
        if perWeek <= -1.0 { return .init(id: "weight", area: .body, tone: .attention, title: "ירידה מהירה במשקל", detail: detail + " קצב של יותר מקילו בשבוע עלול לפגוע במסת השריר.") }
        if abs(perWeek) < 0.1 { return .init(id: "weight", area: .body, tone: .neutral, title: "משקל יציב", detail: detail) }
        return .init(id: "weight", area: .body, tone: .neutral, title: perWeek < 0 ? "המשקל יורד" : "המשקל עולה", detail: detail)
    }

    static func fitness(_ c: Context) -> HealthInsight? {
        let recent = (0...13).compactMap { c.metric("vo2Max", $0) }.first
        let older = (21...42).compactMap { c.metric("vo2Max", $0) }.first
        guard let recent, let older, abs(recent - older) >= 1 else { return nil }
        return recent > older
            ? .init(id: "vo2", area: .heart, tone: .positive, title: "הכושר האירובי השתפר", detail: String(format: "VO₂max עלה מ־%.1f ל־%.1f בשבועות האחרונים.", older, recent))
            : .init(id: "vo2", area: .heart, tone: .attention, title: "הכושר האירובי ירד", detail: String(format: "VO₂max ירד מ־%.1f ל־%.1f. אימוני הליכה מהירה או ריצה קלה מחזירים אותו.", older, recent))
    }

    // MARK: - Helpers

    struct Context {
        let input: InsightInput
        let keys: [String]          // offset -> day key, 0 = today
        let index: [String: Int]
        init(_ input: InsightInput) {
            self.input = input
            let start = input.calendar.startOfDay(for: input.today)
            keys = (0...56).map { HealthDaily.dayKey(input.calendar.date(byAdding: .day, value: -$0, to: start) ?? start, calendar: input.calendar) }
            index = Dictionary(keys.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        }
        func key(_ offset: Int) -> String { keys[offset] }
        func offset(of day: String) -> Int? { index[day] }
        func metric(_ name: String, _ offset: Int) -> Double? { input.metrics[keys[offset]]?[name] }
        func values(_ name: String, _ range: ClosedRange<Int>) -> [Double] { range.compactMap { metric(name, $0) } }
        func average(_ name: String, _ range: ClosedRange<Int>, min: Int) -> Double? {
            let list = values(name, range); return list.count >= min ? mean(list) : nil
        }
        func sum(_ name: String, _ range: ClosedRange<Int>, min: Int) -> Double? {
            let list = values(name, range); return list.count >= min ? list.reduce(0, +) : nil
        }
        func best(_ name: String, _ range: ClosedRange<Int>) -> (offset: Int, value: Double)? {
            range.compactMap { offset -> (offset: Int, value: Double)? in metric(name, offset).map { (offset: offset, value: $0) } }.max { $0.value < $1.value }
        }
        func intake(_ offset: Int) -> DayIntake? { input.intake[keys[offset]] }
        func workouts(_ range: ClosedRange<Int>) -> [InsightWorkout] {
            input.workouts.filter { offset(of: $0.day).map(range.contains) ?? false }
        }
        /// Consecutive 7-day blocks, newest first, with at least two workouts.
        func activeWeeks() -> Int {
            var count = 0
            for week in 0..<8 where workouts((week * 7)...(week * 7 + 6)).count >= 2 { if week == count { count += 1 } }
            return count
        }
        func weekday(_ offset: Int) -> String {
            let start = input.calendar.startOfDay(for: input.today)
            guard offset > 0, let date = input.calendar.date(byAdding: .day, value: -offset, to: start) else { return "היום" }
            if offset == 1 { return "אתמול" }
            let names = ["ראשון", "שני", "שלישי", "רביעי", "חמישי", "שישי", "שבת"]
            return names[(input.calendar.component(.weekday, from: date) - 1) % 7]
        }
    }

    static func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
    static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded()))%" }
    static func number(_ value: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0; f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded()))
    }
    /// "7 ש׳ 15 דק׳", "45 דק׳".
    static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded()), h = total / 60, m = total % 60
        if h == 0 { return "\(m) דק׳" }
        return m == 0 ? "\(h) ש׳" : "\(h) ש׳ \(m) דק׳"
    }
}
