import XCTest
@testable import WellnessCore

final class TrainingInsightsTests: XCTestCase {
    func testRecoveryFromLatestSession() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let h = { (hours: Double) in now.addingTimeInterval(-hours * 3600) }
        let result = TrainingInsights.recovery([
            .init(muscle: "chest", end: h(24), sets: 12),      // 84 h needed -> 24/84
            .init(muscle: "chest", end: h(100), sets: 3),
            .init(muscle: "biceps", end: h(30), sets: 3),      // 24 h -> ready
            .init(muscle: "back", end: h(12), sets: 3), .init(muscle: "back", end: h(12), sets: 3), // same session: 6 sets -> 60 h
        ], now: now)
        XCTAssertEqual(result.map(\.muscle), ["back", "chest", "biceps"])
        XCTAssertEqual(result[0].ready, 12.0 / 60, accuracy: 0.0001)
        XCTAssertEqual(result[1].ready, 24.0 / 84, accuracy: 0.0001)
        XCTAssertEqual(result[2].ready, 1)
        XCTAssertEqual(result[1].readyAt, h(24).addingTimeInterval(84 * 3600))
    }
    func testMicroTargets() {
        let t = TrainingInsights.microTargets(kcal: 2500)
        XCTAssertEqual(t.fiber, 35); XCTAssertEqual(t.sugarMax, 113); XCTAssertEqual(t.sodiumMax, 2300)
        XCTAssertEqual(TrainingInsights.microTargets(kcal: 1400).fiber, 25)
    }
    func testWarmUp() {
        let sets = TrainingInsights.warmUp(working: 100)
        XCTAssertEqual(sets.map(\.weight), [20, 40, 60, 80]); XCTAssertEqual(sets.map(\.reps), [10, 8, 5, 3])
        XCTAssertEqual(TrainingInsights.warmUp(working: 40).map(\.weight), [20, 25, 32.5])
        XCTAssertTrue(TrainingInsights.warmUp(working: 20).isEmpty)
    }
}
