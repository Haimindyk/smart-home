import XCTest
@testable import WellnessCore

/// Same cases as tests/wellness/strength.test.ts ("next-time suggestion").
final class ProgressionTests: XCTestCase {
    private let plan: JSONValue = .object(["kind": .string("strength"), "reps": .number(8), "repMax": .number(12), "weight": .number(40)])
    private func last(_ sets: [(Double, Double, Bool)], skipped: Bool = false) -> JSONValue {
        .object(["skipped": .bool(skipped), "performed": .array(sets.map { .object(["weight": .number($0.0), "reps": .number($0.1), "done": .bool($0.2)]) })])
    }
    func testAddsWeightAtTopOfRange() {
        XCTAssertEqual(Progression.suggestNext(plan: plan, last: last([(40, 12, true), (40, 12, true), (40, 13, true)])), .init(weight: 42.5, reps: 8, reason: .addWeight))
        XCTAssertEqual(Progression.suggestNext(plan: plan, last: last([(10, 12, true), (10, 12, true)])), .init(weight: 11, reps: 8, reason: .addWeight))
    }
    func testAddsRepRepeatsAndHoldsOnPain() {
        XCTAssertEqual(Progression.suggestNext(plan: plan, last: last([(40, 10, true), (40, 9, true)])), .init(weight: 40, reps: 10, reason: .addRep))
        XCTAssertEqual(Progression.suggestNext(plan: plan, last: last([(40, 8, true), (40, 6, true)])), .init(weight: 40, reps: 8, reason: .repeatTarget))
        XCTAssertEqual(Progression.suggestNext(plan: plan, last: last([(40, 12, true), (40, 12, true)]), pain: true), .init(weight: 40, reps: 12, reason: .holdPain))
    }
    func testNothingWithoutWeightedHistory() {
        XCTAssertNil(Progression.suggestNext(plan: plan, last: nil))
        XCTAssertNil(Progression.suggestNext(plan: plan, last: last([(40, 12, true)], skipped: true)))
        XCTAssertNil(Progression.suggestNext(plan: plan, last: last([(0, 12, true)])))
        XCTAssertNil(Progression.suggestNext(plan: plan, last: last([(40, 12, false)])))
    }
    func testFindsTheNewestFinishedSessionByCatalogId() {
        func session(_ id: String, _ started: String, _ status: String, weight: Double, pain: Bool = false) -> HealthRow {
            HealthRow(id: id, owner_user_id: "o", data: .object(["status": .string(status), "startedAt": .string(started), "feedback": .object(["pain": .bool(pain)]),
                "exercises": .array([.object(["catalogId": .string("Bench"), "name": .string("לחיצת חזה"), "performed": .array([.object(["weight": .number(weight), "reps": .number(8), "done": .bool(true)])])])])]), version: 1)
        }
        let rows = [session("a", "2026-11-01T10:00:00Z", "completed", weight: 50), session("b", "2026-11-08T10:00:00Z", "partial", weight: 55, pain: true),
                    session("c", "2026-11-09T10:00:00Z", "active", weight: 99), session("d", "2026-11-10T10:00:00Z", "cancelled", weight: 99)]
        let found = Progression.lastPerformance(of: .object(["catalogId": .string("Bench")]), in: rows)
        XCTAssertEqual(found?.exercise["performed"].arrayValue.first?["weight"].doubleValue, 55); XCTAssertEqual(found?.pain, true)
        XCTAssertNil(Progression.lastPerformance(of: .object(["catalogId": .string("Squat")]), in: rows))
    }
}
