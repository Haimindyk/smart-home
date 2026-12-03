import AppIntents
import Foundation

/// The app registers this at launch to send a completion right away. In a process where it is not set,
/// the tick waits in the App Group inbox and the app sends it the next time it runs.
enum TaskCompletionRelay {
    static var handler: ((String) async -> Void)?
}

/// The tick button on the tasks widget. A LiveActivityIntent runs in the app's own process (started in the
/// background if needed), so the completion can reach the server without opening the app.
struct CompleteTaskIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "סימון משימה כבוצעה"
    static var isDiscoverable = false
    static var openAppWhenRun = false

    @Parameter(title: "משימה") var taskID: String

    init() {}
    init(taskID: String) { self.taskID = taskID }

    func perform() async throws -> some IntentResult {
        WidgetStore.markDone(taskID)
        if let handler = TaskCompletionRelay.handler { await handler(taskID) }
        return .result()
    }
}
