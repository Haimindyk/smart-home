import SwiftUI
import Charts
import HealthKit
import WellnessCore

// MARK: - Data for the insights

@MainActor
extension AppStore {
    var insightCalendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; return c }
    /// Everything the app knows, shaped for the insight rules: Apple Health days, workouts, meals, water and weight.
    func insightInput(now: Date = Date()) -> InsightInput {
        var intake: [String: DayIntake] = [:]
        for (day, rows) in Dictionary(grouping: meals, by: { $0.data["date"].stringValue ?? "" }) where !day.isEmpty {
            intake[day] = DayIntake(kcal: nutrientTotal(meals: rows, nutrient: "kcal"), protein: nutrientTotal(meals: rows, nutrient: "protein"))
        }
        var water: [String: Double] = [:]
        for row in waterLogs { if let day = row.data["date"].stringValue { water[day, default: 0] += row.data["amount"].doubleValue ?? 0 } }
        var weights: [String: Double] = [:]
        for row in weightLogs { if let day = row.data["date"].stringValue, let kg = row.data["weight"].doubleValue { weights[day] = kg } }
        var metrics = dailyMetrics
        // Today's live reading (the synced summary can be a few minutes old).
        let today = HealthDaily.dayKey(now, calendar: insightCalendar)
        if let steps { metrics[today, default: [:]]["steps"] = max(steps, metrics[today]?["steps"] ?? 0) }
        if let burnedKcal { metrics[today, default: [:]]["activeKcal"] = max(burnedKcal, metrics[today]?["activeKcal"] ?? 0) }
        return InsightInput(today: now, calendar: insightCalendar, metrics: metrics, intake: intake,
                            kcalTarget: goal["kcal"].doubleValue, proteinTarget: goal["protein"].doubleValue,
                            workouts: insightWorkouts, weights: weights, water: water, waterTarget: waterTarget)
    }
    var insightWorkouts: [InsightWorkout] {
        workouts.filter { $0.data["status"].stringValue != "active" && $0.data["status"].stringValue != "cancelled" }.compactMap { row in
            guard let day = row.data["date"].stringValue else { return nil }
            return InsightWorkout(day: day, minutes: Double(WorkoutSummary(row).minutes ?? 0), kcal: row.data["appleHealth"]["energyKcal"].doubleValue)
        }
    }
    var insights: [HealthInsight] { HealthInsights.build(insightInput()) }
    /// Value of one Apple Health metric for each of the last `days` days, oldest first (missing days are left out).
    func metricSeries(_ key: String, days: Int) -> [(date: Date, value: Double)] {
        let calendar = insightCalendar, start = calendar.startOfDay(for: Date())
        return (0..<days).reversed().compactMap { offset -> (date: Date, value: Double)? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: start) else { return nil }
            var value = dailyMetrics[HealthDaily.dayKey(date, calendar: calendar)]?[key]
            if offset == 0, key == "steps", let steps { value = max(steps, value ?? 0) }
            return value.map { (date: date, value: $0) }
        }
    }
    /// Workout minutes per 7-day block, oldest first; the last block ends today.
    func weeklyWorkoutMinutes(weeks: Int) -> [(start: Date, minutes: Double, count: Int)] {
        let calendar = insightCalendar, today = calendar.startOfDay(for: Date())
        let list = insightWorkouts
        return (0..<weeks).reversed().compactMap { week -> (start: Date, minutes: Double, count: Int)? in
            guard let end = calendar.date(byAdding: .day, value: -week * 7, to: today), let start = calendar.date(byAdding: .day, value: -6, to: end) else { return nil }
            let keys = Set((0...6).compactMap { calendar.date(byAdding: .day, value: $0, to: start).map { HealthDaily.dayKey($0, calendar: calendar) } })
            let inWeek = list.filter { keys.contains($0.day) }
            return (start: start, minutes: inWeek.reduce(0) { $0 + $1.minutes }, count: inWeek.count)
        }
    }
}

// MARK: - Screen

struct InsightsScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var coach = false
    var body: some View {
        let insights = store.insights
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("תובנות").font(.hb(.title, .bold)).accessibilityIdentifier("insights-title")
                        Text("מכל הנתונים שלך: שינה, דופק, צעדים, אימונים, תזונה, מים ומשקל.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                    }
                    WeekStrip()
                    if insights.isEmpty {
                        ContentUnavailableView {
                            Label("עוד אין מספיק נתונים", systemImage: "sparkles")
                        } description: {
                            Text("חבר את Apple Health, תעד ארוחות ואימונים, ותוך כמה ימים יופיעו כאן תובנות אישיות.")
                        }.wellnessCard()
                    } else {
                        ForEach(insights) { InsightCard(insight: $0) }
                    }
                    InsightCharts()
                    if store.aiEligible {
                        Button { coach = true } label: { Label("לשאול את המאמן על הנתונים", systemImage: "bubble.left.and.text.bubble.right") }
                            .buttonStyle(PrimaryButton()).accessibilityIdentifier("insights-coach")
                    }
                    Text("התובנות מחושבות במכשיר מהנתונים שלך, לפי כללים פשוטים. הן לא אבחון רפואי ולא תחליף לייעוץ של רופא.")
                        .font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                }.padding(16).padding(.bottom, 110)  // clear of the floating tab bar and add button
            }.wellnessScreen().safeAreaInset(edge: .top, spacing: 0) { HealthTabBar() }.toolbar(.hidden, for: .navigationBar)
                .refreshable { await Task { await store.refresh(); await store.syncDailyMetrics(force: true) }.value }
                .task { await store.syncDailyMetrics() }
                .sheet(isPresented: $coach) { CoachChatView().environmentObject(store) }
        }
    }
}

/// Seven-day averages at a glance.
private struct WeekStrip: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        let sleep = store.metricSeries("sleepMinutes", days: 7).map(\.value)
        let steps = store.metricSeries("steps", days: 7).map(\.value)
        let week = store.weeklyWorkoutMinutes(weeks: 1).first
        let rhr = store.metricSeries("restingHeartRate", days: 7).map(\.value)
        HStack(spacing: 10) {
            tile("שינה", sleep.isEmpty ? "—" : hours(sleep.reduce(0, +) / Double(sleep.count)), "ממוצע", .indigo)
            tile("צעדים", steps.isEmpty ? "—" : (steps.reduce(0, +) / Double(steps.count)).formatted(.number.precision(.fractionLength(0))), "ממוצע", .orange)
            tile("אימונים", "\(week?.count ?? 0)", "\(Int(week?.minutes ?? 0)) דק׳", Color.kindShopping)
            tile("דופק מנוחה", rhr.isEmpty ? "—" : "\(Int((rhr.reduce(0, +) / Double(rhr.count)).rounded()))", "פעימות", .pink)
        }
    }
    private func hours(_ minutes: Double) -> String { "\(Int(minutes) / 60):\(String(format: "%02d", Int(minutes) % 60))" }
    private func tile(_ title: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.hb(.headline, .heavy)).monospacedDigit().foregroundStyle(color).minimumScaleFactor(0.6).lineLimit(1)
            Text(unit).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary).lineLimit(1)
            Text(title).font(.hb(.caption2, .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 2)
            .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.wellnessHairline))
            .accessibilityElement(children: .combine)
    }
}

struct InsightCard: View {
    let insight: HealthInsight
    private var icon: String {
        switch insight.area {
        case .recovery: "battery.75percent"
        case .sleep: "bed.double.fill"
        case .heart: "heart.fill"
        case .activity: "figure.walk"
        case .training: "figure.strengthtraining.traditional"
        case .nutrition: "fork.knife"
        case .water: "drop.fill"
        case .body: "scalemass.fill"
        }
    }
    private var tint: Color {
        switch insight.tone { case .attention: Color.fatCoral; case .positive: Color.kindShopping; case .neutral: Color.proteinBlue }
    }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint).frame(width: 38, height: 38)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(insight.title).font(.hb(.headline, .semibold))
                    if insight.tone == .attention { Image(systemName: "exclamationmark.circle.fill").font(.hb(.caption)).foregroundStyle(tint).accessibilityLabel("דורש תשומת לב") }
                }
                Text(insight.detail).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.wellnessCard().accessibilityElement(children: .combine).accessibilityIdentifier("insight-\(insight.id)")
    }
}

/// Two weeks of steps and sleep, and eight weeks of workout minutes.
private struct InsightCharts: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        let steps = store.metricSeries("steps", days: 14)
        let sleep = store.metricSeries("sleepMinutes", days: 14)
        let weeks = store.weeklyWorkoutMinutes(weeks: 8)
        if !steps.isEmpty {
            card("צעדים, שבועיים אחרונים") {
                Chart {
                    ForEach(steps, id: \.date) { BarMark(x: .value("יום", $0.date, unit: .day), y: .value("צעדים", $0.value)).foregroundStyle($0.value >= 10_000 ? Color.kindShopping : Color.orange).cornerRadius(4) }
                    RuleMark(y: .value("יעד", 10_000)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.wellnessSecondary)
                }.chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.day()) } }.frame(height: 150)
            }
        }
        if !sleep.isEmpty {
            card("שינה בלילה (שעות)") {
                Chart {
                    ForEach(sleep, id: \.date) { BarMark(x: .value("יום", $0.date, unit: .day), y: .value("שעות", $0.value / 60)).foregroundStyle($0.value >= 420 ? Color.indigo : Color.indigo.opacity(0.45)).cornerRadius(4) }
                    RuleMark(y: .value("7 שעות", 7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.wellnessSecondary)
                }.chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.day()) } }.frame(height: 150)
            }
        }
        if weeks.contains(where: { $0.minutes > 0 }) {
            card("דקות אימון בשבוע") {
                Chart {
                    ForEach(weeks, id: \.start) { BarMark(x: .value("שבוע", $0.start, unit: .weekOfYear), y: .value("דקות", $0.minutes)).foregroundStyle($0.minutes >= 150 ? Color.kindShopping : Color.proteinBlue).cornerRadius(4) }
                    RuleMark(y: .value("המלצה", 150)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Color.wellnessSecondary)
                }.chartXAxis { AxisMarks(values: weeks.map(\.start)) { _ in AxisValueLabel(format: .dateTime.day().month(.defaultDigits)) } }.frame(height: 150)
            }
        }
    }
    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.hb(.headline, .semibold))
            content().environment(\.layoutDirection, .leftToRight)
        }.frame(maxWidth: .infinity, alignment: .leading).wellnessCard()
    }
}

// MARK: - Workout types

enum WorkoutKind {
    /// SF Symbol and tint for an Apple Health activity type (or a plan workout when nil).
    static func style(_ rawType: Double?) -> (symbol: String, tint: Color) {
        guard let rawType, let type = HKWorkoutActivityType(rawValue: UInt(rawType)) else { return ("dumbbell.fill", Color.brandViolet) }
        switch type {
        case .walking: return ("figure.walk", .orange)
        case .running: return ("figure.run", Color.fatCoral)
        case .cycling: return ("figure.outdoor.cycle", Color.kindShopping)
        case .swimming: return ("figure.pool.swim", Color.kindInfo)
        case .traditionalStrengthTraining, .functionalStrengthTraining: return ("figure.strengthtraining.traditional", Color.brandViolet)
        case .highIntensityIntervalTraining: return ("figure.highintensity.intervaltraining", Color.fatCoral)
        case .yoga: return ("figure.yoga", .teal)
        case .pilates: return ("figure.pilates", .teal)
        case .hiking: return ("figure.hiking", Color.kindShopping)
        case .dance, .socialDance, .cardioDance: return ("figure.dance", .pink)
        case .elliptical: return ("figure.elliptical", .orange)
        case .rowing: return ("figure.rower", Color.kindInfo)
        case .soccer: return ("figure.soccer", Color.kindShopping)
        case .basketball: return ("figure.basketball", .orange)
        case .tennis: return ("figure.tennis", Color.carbsGold)
        case .stairClimbing, .stairs: return ("figure.stairs", .orange)
        default: return ("figure.mixed.cardio", Color.proteinBlue)
        }
    }
}
