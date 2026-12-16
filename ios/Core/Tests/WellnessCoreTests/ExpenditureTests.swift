import XCTest
@testable import WellnessCore

/// Same cases as tests/wellness/expenditure.test.ts, so iOS and web agree.
final class ExpenditureTests: XCTestCase {
    private func date(_ i: Int) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let d = c.date(byAdding: .day, value: i, to: c.date(from: DateComponents(year: 2026, month: 11, day: 1))!)!
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = c.timeZone; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    private var losing: [Expenditure.Day] {
        (0..<28).map { i in .init(date: date(i), intake: 2200, weight: i % 2 == 0 ? 90 - (0.5 / 7) * Double(i) : nil) }
    }
    func testMeasuresExpenditureFromIntakeAndTrend() {
        guard case .ready(let r) = Expenditure.estimate(days: losing, prior: nil, objective: "maintain") else { return XCTFail("expected ready") }
        XCTAssertEqual(r.observed, 2750); XCTAssertEqual(r.tdee, 2750); XCTAssertEqual(r.suggestedKcal, 2750)
        XCTAssertEqual(r.weeklyChange, -0.5, accuracy: 0.00001); XCTAssertEqual(r.confidence, 1)
    }
    func testBlendsWithFormulaAndAppliesObjectiveAndCredits() {
        let short = losing.prefix(14).map { Expenditure.Day(date: $0.date, intake: $0.intake, weight: $0.weight, credit: 100) }
        guard case .ready(let r) = Expenditure.estimate(days: short, prior: 2400, objective: "lose") else { return XCTFail("expected ready") }
        XCTAssertEqual(r.confidence, 0.5833, accuracy: 0.001); XCTAssertEqual(r.tdee, 2604); XCTAssertEqual(r.suggestedKcal, 2130)
    }
    func testWaitsForDataAndIgnoresPartialDays() {
        XCTAssertEqual(Expenditure.estimate(days: Array(losing.prefix(8)), prior: nil, objective: "maintain"),
                       .collecting(loggedDays: 8, weighIns: 4, neededDays: 10, neededWeighIns: 4))
        let partial = losing.enumerated().map { i, d in i % 3 == 0 ? Expenditure.Day(date: d.date, intake: 400, weight: d.weight) : d }
        guard case .ready(let r) = Expenditure.estimate(days: partial, prior: nil, objective: "maintain") else { return XCTFail("expected ready") }
        XCTAssertEqual(r.averageIntake, 2200); XCTAssertEqual(r.loggedDays, 18)
    }
    func testTrendAndStreak() {
        let t = Expenditure.trend([("2026-11-01", 80), ("2026-11-02", 82), ("2026-11-04", 80)])
        XCTAssertEqual(t[1].kg, 80.2, accuracy: 0.00001); XCTAssertEqual(t[2].kg, 80.162, accuracy: 0.00001)
        XCTAssertEqual(Expenditure.streak(loggedDates: ["2026-11-28", "2026-11-29", "2026-11-30"], today: "2026-11-30"), 3)
        XCTAssertEqual(Expenditure.streak(loggedDates: ["2026-11-28", "2026-11-29"], today: "2026-11-30"), 2)
        XCTAssertEqual(Expenditure.streak(loggedDates: ["2026-11-27", "2026-11-29"], today: "2026-11-30"), 1)
        XCTAssertEqual(Expenditure.streak(loggedDates: ["2026-11-30", "2026-12-01"], today: "2026-12-01"), 2)
        XCTAssertEqual(Expenditure.streak(loggedDates: [], today: "2026-12-01"), 0)
    }
    func testMacrosForAChosenTarget() {
        let p = GoalCalculator.Profile(birthDate: "1990-06-15", height: 180, weight: 80, physiology: "male", activity: "light", objective: "maintain")
        let m = GoalCalculator.macros(kcal: 2406, profile: p, current: nil)
        XCTAssertEqual(m.protein, 128); XCTAssertEqual(m.fat, 80); XCTAssertEqual(m.carbs, 294)
        let scaled = GoalCalculator.macros(kcal: 2000, profile: .init(), current: (100, 250, 60))
        // 100*4 + 250*4 + 60*9 = 1940 kcal -> x 1.0309
        XCTAssertEqual(scaled.protein, 103); XCTAssertEqual(scaled.carbs, 258); XCTAssertEqual(scaled.fat, 62)
    }
    func testWeeklyCheckInMovesPartWayOncePerWeek() {
        XCTAssertEqual(Expenditure.checkIn(current: 2000, suggested: 2400, lastChange: "2026-11-01", today: "2026-11-10"), 2140)
        XCTAssertEqual(Expenditure.checkIn(current: 2000, suggested: 1950, lastChange: nil, today: "2026-11-10"), 1950)
        XCTAssertEqual(Expenditure.checkIn(current: 1300, suggested: 1000, lastChange: nil, today: "2026-11-10"), 1200)
        XCTAssertNil(Expenditure.checkIn(current: 2000, suggested: 2030, lastChange: nil, today: "2026-11-10"))
        XCTAssertNil(Expenditure.checkIn(current: 2000, suggested: 2400, lastChange: "2026-11-05", today: "2026-11-10"))
        XCTAssertEqual(Expenditure.daysBetween("2026-11-28", "2026-12-02"), 4); XCTAssertNil(Expenditure.daysBetween("", "2026-12-02"))
    }
}
