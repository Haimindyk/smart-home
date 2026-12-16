import XCTest
@testable import WellnessCore

final class LiveWorkoutTests: XCTestCase {
    private func set(_ reps: Double, _ weight: Double, _ done: Bool) -> JSONValue { .object(["reps": .number(reps), "weight": .number(weight), "done": .bool(done)]) }
    private func session(_ sets: [JSONValue], status: String = "active", extra: [String: JSONValue] = [:]) -> JSONValue {
        var f: [String: JSONValue] = ["name": .string("A"), "status": .string(status), "exercises": .array([.object(["name": .string("Bench"), "performed": .array(sets)])])]
        for (k, v) in extra { f[k] = v }
        return .object(f)
    }

    func testStartPayloadUsesProgressionAndPlanSets() throws {
        let plan = HealthRow(id: "p1", owner_user_id: "o", data: .object(["name": .string("A"), "exercises": .array([
            .object(["catalogId": .string("Bench"), "name": .string("לחיצה"), "sets": .number(3), "reps": .number(8), "repMax": .number(10), "weight": .number(40)])])]), version: 1)
        let past = HealthRow(id: "s0", owner_user_id: "o", data: .object(["status": .string("completed"), "startedAt": .string("2026-11-01T10:00:00Z"),
            "exercises": .array([.object(["catalogId": .string("Bench"), "performed": .array([set(10, 40, true), set(10, 40, true)])])])]), version: 1)
        let payload = try XCTUnwrap(LiveWorkout.startPayload(plan: plan, history: [past], date: "2026-11-08", startedAt: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(payload["status"].stringValue, "active"); XCTAssertEqual(payload["planId"].stringValue, "p1")
        let sets = payload["exercises"].arrayValue[0]["performed"].arrayValue
        XCTAssertEqual(sets.count, 3)
        XCTAssertEqual(sets[0]["weight"].doubleValue, 42.5); XCTAssertEqual(sets[0]["reps"].doubleValue, 8)
        XCTAssertNil(LiveWorkout.startPayload(plan: HealthRow(id: "p2", owner_user_id: "o", data: .object(["exercises": .array([])]), version: 1), history: [], date: "2026-11-08", startedAt: Date()))
    }

    func testMergeKeepsTicksFromBothDevices() {
        let server = session([set(8, 40, true), set(8, 40, false), set(8, 40, false)])
        let local = session([set(8, 40, false), set(9, 42.5, true), set(8, 40, false), set(8, 40, true)])
        let merged = LiveWorkout.merge(local: local, server: server)
        let sets = merged["exercises"].arrayValue[0]["performed"].arrayValue
        XCTAssertEqual(sets.map { $0["done"].boolValue }, [true, true, false, true])
        XCTAssertEqual(sets[1]["weight"].doubleValue, 42.5); XCTAssertEqual(sets[1]["reps"].doubleValue, 9)
    }

    func testMergeKeepsLocalEditsAndTakesOnlyServerTicks() {
        func idSet(_ id: String, _ done: Bool) -> JSONValue { .object(["id": .string(id), "reps": .number(8), "weight": .number(40), "done": .bool(done)]) }
        // Both started from: two sets, the first ticked.
        let base = session([idSet("a", true), idSet("b", false), idSet("c", false)])
        // The watch ticked "b"; the iPhone swapped the exercise, un-ticked "a" and removed "c".
        let server = session([idSet("a", true), idSet("b", true), idSet("c", false)])
        guard case .object(var local) = session([idSet("a", false), idSet("b", false)]), case .object(var ex) = local["exercises"]!.arrayValue[0] else { return XCTFail() }
        ex["name"] = .string("Dumbbell press"); ex["supersetNext"] = .bool(true); local["exercises"] = .array([.object(ex)])
        let merged = LiveWorkout.merge(local: .object(local), server: server, base: base)
        let e = merged["exercises"].arrayValue[0]
        XCTAssertEqual(e["name"].stringValue, "Dumbbell press"); XCTAssertEqual(e["supersetNext"].boolValue, true)
        XCTAssertEqual(e["performed"].arrayValue.map { $0["done"].boolValue }, [false, true])
    }

    func testMergeKeepsFinishAndAppleHealth() {
        let health = LiveWorkout.appleHealth(uuid: UUID(), sourceName: "Apple Watch", activityType: 50, duration: 3000, energyKcal: 310, distanceMeters: nil)
        let server = session([set(8, 40, true)], status: "active")
        let local = session([set(8, 40, true)], status: "completed", extra: ["endedAt": .string("2026-11-08T11:00:00.000Z"), "appleHealth": health])
        let merged = LiveWorkout.merge(local: local, server: server)
        XCTAssertEqual(merged["status"].stringValue, "completed"); XCTAssertEqual(merged["endedAt"].stringValue, "2026-11-08T11:00:00.000Z")
        XCTAssertEqual(merged["appleHealth"]["energyKcal"].doubleValue, 310)
        // A finished server copy is not reopened by a stale local "active".
        XCTAssertEqual(LiveWorkout.merge(local: server, server: local)["status"].stringValue, "completed")
    }

    func testMatchesAppleWorkoutToOverlappingSession() {
        func row(_ id: String, _ start: String, _ end: String?, quick: Bool = false, health: Bool = false, status: String = "completed") -> HealthRow {
            var f: [String: JSONValue] = ["status": .string(status), "quick": .bool(quick), "startedAt": .string(start), "endedAt": end.map { .string($0) } ?? .null,
                                          "exercises": .array([.object(["name": .string("x"), "performed": .array([])])])]
            if health { f["appleHealth"] = .object(["uuid": .string("u")]) }
            return HealthRow(id: id, owner_user_id: "o", data: .object(f), version: 1)
        }
        let d = { (s: String) in LiveWorkout.parse(s)! }
        let rows = [row("a", "2026-11-08T10:00:00Z", "2026-11-08T11:00:00Z"), row("b", "2026-11-08T18:00:00Z", "2026-11-08T19:00:00Z"),
                    row("q", "2026-11-08T10:00:00Z", "2026-11-08T11:00:00Z", quick: true), row("h", "2026-11-08T18:00:00Z", "2026-11-08T19:00:00Z", health: true)]
        XCTAssertEqual(LiveWorkout.matchSession(start: d("2026-11-08T10:05:00Z"), end: d("2026-11-08T11:10:00Z"), linkedID: nil, sessions: rows)?.id, "a")
        XCTAssertEqual(LiveWorkout.matchSession(start: d("2026-11-08T13:00:00Z"), end: d("2026-11-08T13:30:00Z"), linkedID: "B", sessions: rows)?.id, "b")
        XCTAssertNil(LiveWorkout.matchSession(start: d("2026-11-08T10:50:00Z"), end: d("2026-11-08T12:00:00Z"), linkedID: nil, sessions: rows), "10 of 60 minutes overlap")
        XCTAssertNil(LiveWorkout.matchSession(start: d("2026-11-08T13:00:00Z"), end: d("2026-11-08T14:00:00Z"), linkedID: nil, sessions: rows))
        let active = [row("x", "2026-11-08T10:00:00Z", nil, status: "active")]
        XCTAssertEqual(LiveWorkout.matchSession(start: d("2026-11-08T10:01:00Z"), end: d("2026-11-08T10:40:00Z"), linkedID: nil, sessions: active, now: d("2026-11-08T10:45:00Z"))?.id, "x")
    }

    func testUpdatingAndFinishing() throws {
        let data = session([set(8, 40, false), set(8, 40, false)])
        let ticked = try XCTUnwrap(LiveWorkout.updatingSet(data, exercise: 0, set: 1, weight: 45, done: true))
        XCTAssertEqual(ticked["exercises"].arrayValue[0]["performed"].arrayValue[1]["weight"].doubleValue, 45)
        XCTAssertNil(LiveWorkout.updatingSet(data, exercise: 1, set: 0, done: true))
        XCTAssertEqual(LiveWorkout.finishing(ticked, at: Date())["status"].stringValue, "partial")
        let all = try XCTUnwrap(LiveWorkout.updatingSet(ticked, exercise: 0, set: 0, done: true))
        XCTAssertEqual(LiveWorkout.finishing(all, at: Date())["status"].stringValue, "completed")
    }
}
