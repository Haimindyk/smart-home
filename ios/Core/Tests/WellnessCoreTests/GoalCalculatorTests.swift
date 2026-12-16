import XCTest
@testable import WellnessCore

final class GoalCalculatorTests: XCTestCase {
    func testAgeCountsBirthdaysWithoutTimeZones() throws {
        XCTAssertEqual(try GoalCalculator.calendarAge(birthDate: "1990-06-15", on: "2026-06-14"), 35)
        XCTAssertEqual(try GoalCalculator.calendarAge(birthDate: "1990-06-15", on: "2026-06-15"), 36)
        XCTAssertThrowsError(try GoalCalculator.calendarAge(birthDate: "2030-01-01", on: "2026-06-15"))
        XCTAssertThrowsError(try GoalCalculator.calendarAge(birthDate: "1990-02-31", on: "2026-06-15"))
        XCTAssertThrowsError(try GoalCalculator.calendarAge(birthDate: "1800-01-01", on: "2026-06-15"), "older than 120")
    }
    func testMifflinStJeorTargetsMatchTheWebFormula() throws {
        // BMR = 10*80 + 6.25*180 - 5*36 + 5 = 1750; light x1.375 = 2406.25 -> 2406 kcal; protein 1.6 x 80 = 128; fat 30% = 80; carbs round((2406-512-720)/4)=294
        let goal = try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: 180, weight: 80, physiology: "male", activity: "light", objective: "maintain"), on: "2026-06-15")
        XCTAssertEqual(goal, .init(date: "2026-06-15", kcal: 2406, protein: 128, carbs: 294, fat: 80, method: "calculated"))
        let loss = try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: 165, weight: 60, physiology: "female", activity: "sedentary", objective: "lose"), on: "2026-06-15")
        // BMR = 600 + 1031.25 - 180 - 161 = 1290.25; sedentary x1.2 x0.85 = 1316.06; protein 2 g/kg = 120
        XCTAssertEqual(loss.kcal, 1316); XCTAssertEqual(loss.protein, 120)
        let tiny = try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: 150, weight: 45, physiology: "female", activity: "sedentary", objective: "lose"), on: "2026-06-15")
        XCTAssertGreaterThanOrEqual(tiny.kcal, 1000, "a deficit never goes below the BMR")
    }
    func testRecompositionKeepsASmallDeficitWithTheMostProtein() throws {
        // 2406 x 0.95 = 2285.69 -> 2286 kcal; protein 2.2 x 80 = 176; fat 25% = 64 (above the 48 g floor); carbs round((2286-704-576)/4)=252 (251.5)
        let recomp = try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: 180, weight: 80, physiology: "male", activity: "light", objective: "recomp"), on: "2026-06-15")
        XCTAssertEqual(recomp, .init(date: "2026-06-15", kcal: 2286, protein: 176, carbs: 252, fat: 64, method: "calculated"))
        // Above a BMI of 30 protein follows the weight at a BMI of 27 (27 x 1.8^2 = 87.48 kg), not the full 130 kg.
        let heavy = try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: 180, weight: 130, physiology: "male", activity: "light", objective: "lose"), on: "2026-06-15")
        XCTAssertEqual(heavy.protein, 175)
    }
    func testMinorsAndIncompleteProfilesNeedManualTargets() {
        XCTAssertThrowsError(try GoalCalculator.calculate(.init(birthDate: "2015-01-01", height: 150, weight: 40, physiology: "male"), on: "2026-06-15")) { XCTAssertEqual($0 as? GoalCalculator.Failure, .adultProfileRequired) }
        XCTAssertThrowsError(try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: nil, weight: 80, physiology: "male"), on: "2026-06-15"))
        XCTAssertThrowsError(try GoalCalculator.calculate(.init(), on: "2026-06-15"))
    }
    func testImplausibleMeasurementsNeedManualTargets() {
        for (h, w) in [(-170.0, 70.0), (170, 0), (170, -5), (30, 70), (170, 900)] {
            XCTAssertThrowsError(try GoalCalculator.calculate(.init(birthDate: "1990-06-15", height: h, weight: w, physiology: "male"), on: "2026-06-15")) { XCTAssertEqual($0 as? GoalCalculator.Failure, .adultProfileRequired) }
        }
    }
    func testActivityCreditAddsOnlyActivityBeyondTheUsualDay() {
        // 80 kg, 180 cm, 36, male: resting 1750; "light" already counts 1750 x 0.275 = 481.25 kcal of activity.
        let p = GoalCalculator.Profile(birthDate: "1990-01-01", height: 180, weight: 80, physiology: "male", activity: "light", objective: "lose")
        XCTAssertEqual(GoalCalculator.activityCredit(activeKcal: 400, profile: p, on: "2026-12-16"), 0)
        XCTAssertEqual(GoalCalculator.activityCredit(activeKcal: 881.25, profile: p, on: "2026-12-16"), 300)
        XCTAssertEqual(GoalCalculator.activityCredit(activeKcal: 5000, profile: p, on: "2026-12-16"), 1000)
        XCTAssertEqual(GoalCalculator.activityCredit(activeKcal: nil, profile: p, on: "2026-12-16"), 0)
        // Without a complete profile a light day of 350 kcal is assumed.
        XCTAssertEqual(GoalCalculator.activityCredit(activeKcal: 750, profile: .init(), on: "2026-12-16"), 300)
    }
}
