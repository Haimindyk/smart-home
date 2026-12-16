import Foundation

/// Double progression (same rules as the web app's strength.ts `suggestNext`): work up to the top of the rep range at a
/// weight, then add weight and start again at the bottom. Missed reps repeat the target; reported pain never adds load.
public enum Progression {
    public enum Reason: String, Sendable { case addWeight = "add_weight", addRep = "add_rep", repeatTarget = "repeat", holdPain = "hold_pain" }
    public struct Suggestion: Equatable, Sendable { public let weight: Double, reps: Int, reason: Reason }

    /// 1 kg for light loads (dumbbells, cables), 2.5 kg otherwise.
    public static func loadStep(_ weight: Double) -> Double { weight < 20 ? 1 : 2.5 }

    /// - Parameters:
    ///   - plan: the planned exercise (`reps`, optional `repMax`, `kind`, `holdSeconds`).
    ///   - last: the same exercise in the previous session (`performed`, `skipped`), if any.
    public static func suggestNext(plan: JSONValue, last: JSONValue?, pain: Bool = false) -> Suggestion? {
        guard (plan["kind"].stringValue ?? "strength") == "strength", (plan["holdSeconds"].doubleValue ?? 0) == 0,
              let last, last["skipped"].boolValue != true else { return nil }
        let done = last["performed"].arrayValue.compactMap { s -> (weight: Double, reps: Int)? in
            guard s["done"].boolValue == true, let w = s["weight"].doubleValue, w > 0 else { return nil }
            return (w, Int(s["reps"].doubleValue ?? 0))
        }
        guard let weight = done.map(\.weight).max() else { return nil }
        let low = Int(plan["reps"].doubleValue ?? 8)
        let high = max(Int(plan["repMax"].doubleValue ?? Double(low)), low)
        let minReps = done.filter { $0.weight == weight }.map(\.reps).min() ?? 0
        if pain { return .init(weight: weight, reps: min(minReps, high), reason: .holdPain) }
        if minReps < low { return .init(weight: weight, reps: low, reason: .repeatTarget) }
        if minReps >= high { return .init(weight: ((weight + loadStep(weight)) * 100).rounded() / 100, reps: low, reason: .addWeight) }
        return .init(weight: weight, reps: minReps + 1, reason: .addRep)
    }

    /// The newest finished session (not `excluding`) that has this exercise (by catalog id, else by name), with its pain flag.
    public static func lastPerformance(of exercise: JSONValue, in sessions: [HealthRow], excluding id: String? = nil) -> (exercise: JSONValue, pain: Bool)? {
        let catalogId = exercise["catalogId"].stringValue
        let name = exercise["name"].stringValue?.trimmingCharacters(in: .whitespaces).lowercased()
        let finished = sessions.filter { $0.id != id && ["completed", "partial"].contains($0.data["status"].stringValue ?? "") }
            .sorted { ($0.data["startedAt"].stringValue ?? "") > ($1.data["startedAt"].stringValue ?? "") }
        for session in finished {
            if let match = session.data["exercises"].arrayValue.first(where: { e in
                if let catalogId { return e["catalogId"].stringValue == catalogId }
                return e["catalogId"].stringValue == nil && e["name"].stringValue?.trimmingCharacters(in: .whitespaces).lowercased() == name
            }), match["skipped"].boolValue != true {
                return (match, session.data["feedback"]["pain"].boolValue == true)
            }
        }
        return nil
    }
}
