import Foundation

/// One workout shared by the iPhone logger, the watch and Apple Health.
///
/// - The iPhone and the watch start the same `workout_sessions` row shape from a plan (`startPayload`).
/// - Both edit that row; when two saves cross, `merge` keeps every set ticked on either device.
/// - The watch records an Apple Watch workout (heart rate, active energy) tagged with the row id, and an Apple Health
///   workout from another app (the Workout app) that overlaps a logged session is attached to it (`matchSession`)
///   instead of being imported as a second workout.
public enum LiveWorkout {
    /// HKWorkout metadata key that links a saved Apple Watch workout to its `workout_sessions` row.
    public static let sessionMetadataKey = "KHWorkoutSessionID"
    /// HKWorkoutActivityType.traditionalStrengthTraining.
    public static let strengthActivityType: UInt = 50

    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    public static func timestamp(_ date: Date) -> String { iso.string(from: date) }
    public static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    /// An active session from a plan: one unchecked set per planned set, starting at the double-progression target.
    public static func startPayload(plan: HealthRow, history: [HealthRow], date: String, startedAt: Date) -> JSONValue? {
        let exercises = plan.data["exercises"].arrayValue.map { exercise -> JSONValue in
            guard case .object(var fields) = exercise else { return exercise }
            var reps = fields["reps"]?.doubleValue ?? 10, weight = fields["weight"]?.doubleValue ?? 0
            let sets = max(1, min(50, Int(fields["sets"]?.doubleValue ?? 3)))
            if let last = Progression.lastPerformance(of: exercise, in: history), let next = Progression.suggestNext(plan: exercise, last: last.exercise, pain: last.pain) {
                weight = next.weight; reps = Double(next.reps)
            }
            fields["performed"] = .array((0..<sets).map { _ in .object(["id": .string(UUID().uuidString.lowercased()), "reps": .number(reps), "weight": .number(weight), "done": .bool(false), "duration": .number(0), "distance": .number(0)]) })
            fields["skipped"] = .bool(false)
            return .object(fields)
        }
        guard !exercises.isEmpty else { return nil }
        return .object(["date": .string(date), "planId": .string(plan.id), "name": plan.data["name"].stringValue.map { .string($0) } ?? .string("אימון"),
                        "status": .string("active"), "quick": .bool(false), "startedAt": .string(timestamp(startedAt)), "endedAt": .null,
                        "exercises": .array(exercises), "notes": .string("")])
    }

    /// Combines two versions of the same session that were saved at the same time (watch and iPhone). The server copy
    /// is the base; a set ticked on either side stays ticked, the local reps and weight win for sets both have, sets
    /// added locally are kept, a finished status beats "active", and Apple Health details are never dropped.
    public static func merge(local: JSONValue, server: JSONValue) -> JSONValue {
        guard case .object(var result) = server, case .object(let mine) = local else { return local }
        let serverExercises = server["exercises"].arrayValue, localExercises = local["exercises"].arrayValue
        var exercises: [JSONValue] = []
        for index in 0..<max(serverExercises.count, localExercises.count) {
            guard index < serverExercises.count else { exercises.append(localExercises[index]); continue }
            guard index < localExercises.count, case .object(var exercise) = serverExercises[index] else { exercises.append(serverExercises[index]); continue }
            let theirs = serverExercises[index]["performed"].arrayValue, ours = localExercises[index]["performed"].arrayValue
            var sets: [JSONValue] = []
            for j in 0..<max(theirs.count, ours.count) {
                if j >= ours.count { sets.append(theirs[j]); continue }
                guard j < theirs.count, case .object(var set) = ours[j] else { sets.append(ours[j]); continue }
                if theirs[j]["done"].boolValue == true { set["done"] = .bool(true) }
                sets.append(.object(set))
            }
            exercise["performed"] = .array(sets)
            if localExercises[index]["skipped"].boolValue == true { exercise["skipped"] = .bool(true) }
            exercises.append(.object(exercise))
        }
        result["exercises"] = .array(exercises)
        if server["status"].stringValue == "active", let status = mine["status"], status.stringValue != "active" {
            result["status"] = status; result["endedAt"] = mine["endedAt"] ?? .null
        }
        if server["appleHealth"] == .null, let health = mine["appleHealth"], health != .null { result["appleHealth"] = health }
        if let feedback = mine["feedback"], server["feedback"] == .null { result["feedback"] = feedback }
        return .object(result)
    }

    /// The logged session an Apple Health workout belongs to: the one it names in its metadata, else the plan
    /// session it overlaps most (at least half of the shorter of the two). Quick/imported sessions and ones that
    /// already carry Apple Health details are never matched.
    public static func matchSession(start: Date, end: Date, linkedID: String?, sessions: [HealthRow], now: Date = Date()) -> HealthRow? {
        let candidates = sessions.filter {
            $0.deleted_at == nil && $0.data["appleHealth"] == .null && $0.data["quick"].boolValue != true
                && $0.data["status"].stringValue != "cancelled" && !$0.data["exercises"].arrayValue.isEmpty
        }
        if let linkedID, let linked = candidates.first(where: { $0.id.lowercased() == linkedID.lowercased() }) { return linked }
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return nil }
        var best: (row: HealthRow, overlap: Double)?
        for row in candidates {
            guard let s = parse(row.data["startedAt"].stringValue) else { continue }
            let e = parse(row.data["endedAt"].stringValue) ?? (row.data["status"].stringValue == "active" ? now : s.addingTimeInterval(2 * 3600))
            let overlap = min(e, end).timeIntervalSince(max(s, start))
            let shorter = min(length, e.timeIntervalSince(s))
            guard shorter > 0, overlap >= shorter * 0.5 else { continue }
            if overlap > (best?.overlap ?? 0) { best = (row, overlap) }
        }
        return best?.row
    }

    /// The `appleHealth` details for a session, from a saved Apple Health workout.
    public static func appleHealth(uuid: UUID, sourceName: String, activityType: UInt, duration: Double, energyKcal: Double?, distanceMeters: Double?) -> JSONValue {
        .object(["uuid": .string(uuid.uuidString.lowercased()), "sourceName": .string(String(sourceName.prefix(200))), "activityType": .number(Double(activityType)),
                 "durationSeconds": .number(max(1, min(604_800, duration))), "energyKcal": energyKcal.map { .number(max(0, min(100_000, $0))) } ?? .null,
                 "distanceMeters": distanceMeters.map { .number(max(0, min(10_000_000, $0))) } ?? .null])
    }

    /// Sets a set's reps/weight/done in a session payload; nil when the indexes do not exist.
    public static func updatingSet(_ data: JSONValue, exercise: Int, set: Int, reps: Double? = nil, weight: Double? = nil, done: Bool? = nil) -> JSONValue? {
        guard case .object(var payload) = data, var list = payload["exercises"]?.arrayValue, list.indices.contains(exercise),
              case .object(var ex) = list[exercise], var sets = ex["performed"]?.arrayValue, sets.indices.contains(set),
              case .object(var s) = sets[set] else { return nil }
        if let reps { s["reps"] = .number(max(0, min(1000, reps))) }
        if let weight { s["weight"] = .number(max(0, min(1000, weight))) }
        if let done { s["done"] = .bool(done) }
        sets[set] = .object(s); ex["performed"] = .array(sets); list[exercise] = .object(ex); payload["exercises"] = .array(list)
        return .object(payload)
    }
    /// Marks the session finished (completed when every set is done, else partial).
    public static func finishing(_ data: JSONValue, at date: Date, appleHealth: JSONValue? = nil) -> JSONValue {
        guard case .object(var payload) = data else { return data }
        let sets = data["exercises"].arrayValue.flatMap { $0["performed"].arrayValue }
        payload["status"] = .string(!sets.isEmpty && sets.allSatisfy { $0["done"].boolValue == true } ? "completed" : "partial")
        payload["endedAt"] = .string(timestamp(date))
        if let appleHealth { payload["appleHealth"] = appleHealth }
        return .object(payload)
    }
}
