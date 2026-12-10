import XCTest
@testable import WellnessCore

final class HealthInsightsTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!; return c }
    private var today: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))! }
    private func day(_ offset: Int) -> String { HealthDaily.dayKey(calendar.date(byAdding: .day, value: -offset, to: today)!, calendar: calendar) }
    private func input(_ metrics: [Int: [String: Double]] = [:]) -> InsightInput {
        InsightInput(today: today, calendar: calendar, metrics: Dictionary(uniqueKeysWithValues: metrics.map { (day($0.key), $0.value) }))
    }
    private func find(_ id: String, _ insights: [HealthInsight]) -> HealthInsight? { insights.first { $0.id == id } }

    func testNoDataMeansNoInsights() {
        XCTAssertEqual(HealthInsights.build(input()), [])
    }

    func testLowHRVAfterAShortNightAsksForAnEasyDayAndComesFirst() {
        var metrics: [Int: [String: Double]] = [:]
        for offset in 1...20 { metrics[offset] = ["hrvMs": 60, "sleepMinutes": 450, "steps": 9000] }
        metrics[0] = ["hrvMs": 48, "sleepMinutes": 330, "steps": 9000]
        let insights = HealthInsights.build(input(metrics))
        XCTAssertEqual(insights.first?.id, "recovery")
        XCTAssertEqual(insights.first?.tone, .attention)
        XCTAssertEqual(find("steps", insights)?.tone, .positive)
    }

    func testShortSleepWeekIsFlaggedWithTheChangeFromTheWeekBefore() {
        var metrics: [Int: [String: Double]] = [:]
        for offset in 0...6 { metrics[offset] = ["sleepMinutes": 340] }
        for offset in 7...13 { metrics[offset] = ["sleepMinutes": 430] }
        let sleep = find("sleep", HealthInsights.build(input(metrics)))
        XCTAssertEqual(sleep?.tone, .attention)
        XCTAssertTrue(sleep?.detail.contains("5 ש׳ 40 דק׳") == true, sleep?.detail ?? "")
        XCTAssertTrue(sleep?.detail.contains("1 ש׳ 30 דק׳ פחות") == true, sleep?.detail ?? "")
    }

    func testRisingRestingHeartRateIsFlagged() {
        var metrics: [Int: [String: Double]] = [:]
        for offset in 0...6 { metrics[offset] = ["restingHeartRate": 64] }
        for offset in 7...30 { metrics[offset] = ["restingHeartRate": 58] }
        XCTAssertEqual(find("rhr", HealthInsights.build(input(metrics)))?.tone, .attention)
    }

    func testWeeklyTrainingCountsWorkoutsAndHealthMinutes() {
        var data = input()
        data.workouts = [InsightWorkout(day: day(1), minutes: 60, kcal: 400), InsightWorkout(day: day(3), minutes: 50, kcal: nil), InsightWorkout(day: day(5), minutes: 45, kcal: nil),
                         InsightWorkout(day: day(9), minutes: 40, kcal: nil)]
        let training = find("training", HealthInsights.build(data))
        XCTAssertEqual(training?.tone, .positive)
        XCTAssertTrue(training?.detail.contains("3 אימונים") == true, training?.detail ?? "")
        XCTAssertNil(find("gap", HealthInsights.build(data)))
    }

    func testAGapAfterRegularTrainingIsFlagged() {
        var data = input()
        data.workouts = [InsightWorkout(day: day(6), minutes: 40, kcal: nil), InsightWorkout(day: day(9), minutes: 40, kcal: nil)]
        XCTAssertEqual(find("gap", HealthInsights.build(data))?.title, "6 ימים בלי אימון")
        data.workouts = [InsightWorkout(day: day(50), minutes: 40, kcal: nil)]
        XCTAssertNil(find("gap", HealthInsights.build(data)))
    }

    func testNutritionComparesLoggedDaysWithTheTargets() {
        var data = input()
        data.kcalTarget = 2000; data.proteinTarget = 120
        data.intake = [day(0): DayIntake(kcal: 2500, protein: 80), day(1): DayIntake(kcal: 2400, protein: 90), day(2): DayIntake(kcal: 2600, protein: 130)]
        let insights = HealthInsights.build(data)
        XCTAssertEqual(find("nutrition", insights)?.title, "מעל היעד הקלורי")
        XCTAssertEqual(find("protein", insights)?.tone, .attention)
        data.intake = [day(0): DayIntake(kcal: 1900, protein: 80)]
        XCTAssertEqual(find("nutrition", HealthInsights.build(data))?.title, "תיעוד חלקי")
    }

    func testWeightTrendPerWeek() {
        var data = input()
        data.weights = [day(14): 82, day(7): 81.4, day(0): 80.8]
        let weight = find("weight", HealthInsights.build(data))
        XCTAssertEqual(weight?.title, "המשקל יורד")
        XCTAssertTrue(weight?.detail.contains("-0.60 ק״ג בשבוע") == true, weight?.detail ?? "")
    }

    func testSleepAfterTrainingNeedsEnoughNightsOfEachKind() {
        var data = input()
        var metrics: [String: [String: Double]] = [:]
        for offset in 0...20 { metrics[day(offset)] = ["sleepMinutes": 400] }
        for offset in [2, 5, 8, 11] { metrics[day(offset - 1)] = ["sleepMinutes": 460] }
        data.metrics = metrics
        data.workouts = [2, 5, 8, 11].map { InsightWorkout(day: day($0), minutes: 40, kcal: nil) }
        XCTAssertEqual(find("sleep-training", HealthInsights.build(data))?.title, "ישן טוב יותר אחרי אימון")
        data.workouts = [2].map { InsightWorkout(day: day($0), minutes: 40, kcal: nil) }
        XCTAssertNil(find("sleep-training", HealthInsights.build(data)))
    }
}
