import ActivityKit
import Foundation

/// The workout on the Lock Screen and in the Dynamic Island while it is running.
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var doneSets: Int
        var totalSets: Int
        /// The next exercise with a set still to do.
        var exercise: String
        /// "סט 2 מתוך 4" for that exercise.
        var setText: String
        /// When the current rest ends; nil when not resting.
        var restEnd: Date?
        var progress: Double { totalSets > 0 ? min(1, Double(doneSets) / Double(totalSets)) : 0 }
    }
    var workoutID: String
    var name: String
    var startedAt: Date
}
