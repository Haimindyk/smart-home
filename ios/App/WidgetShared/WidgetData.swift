import Foundation
import WidgetKit

/// Data the app shares with its widgets through the App Group container. No sign-in token is ever written here:
/// the widgets only show what the app last published, and a tick from a widget is handed back to the app.
enum WidgetShared {
    static let appGroup = "group.com.haimindyk.smarthome.wellness"
    static let tasksKind = "KHTasksWidget"
    static let nutritionKind = "KHNutritionWidget"
    static var container: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) }
}

struct WidgetTask: Codable, Hashable, Identifiable {
    let id: String
    var title: String
    var emoji: String?
    var section: String
    var due: Date?
    var display: String { [emoji, title].compactMap { $0 }.joined(separator: " ") }
}

struct WidgetSnapshot: Codable, Equatable {
    var signedIn: Bool
    /// The member's open tasks, the most urgent first (overdue and due today, then the rest).
    var tasks: [WidgetTask]
    var openCount: Int
    /// Today's nutrition (always today, never the date browsed in the app).
    var date: String
    var kcal: Double
    var kcalTarget: Double?
    var protein: Double
    var proteinTarget: Double?
    var updatedAt: Date

    static let signedOut = WidgetSnapshot(signedIn: false, tasks: [], openCount: 0, date: "", kcal: 0, kcalTarget: nil, protein: 0, proteinTarget: nil, updatedAt: .distantPast)
    static let preview = WidgetSnapshot(
        signedIn: true,
        tasks: [WidgetTask(id: "1", title: "להוציא את הכביסה", emoji: "🧺", section: "משימות", due: Date()),
                WidgetTask(id: "2", title: "לקנות מתנה לסבתא", emoji: "🎁", section: "משימות", due: nil),
                WidgetTask(id: "3", title: "לתאם טכנאי למזגן", emoji: nil, section: "בית", due: nil)],
        openCount: 5, date: "", kcal: 1240, kcalTarget: 2100, protein: 82, proteinTarget: 140, updatedAt: Date())

    /// Same content, ignoring when it was written (so publishing unchanged data does not reload the widgets).
    func sameContent(as other: WidgetSnapshot) -> Bool {
        var a = self, b = other; a.updatedAt = .distantPast; b.updatedAt = .distantPast; return a == b
    }
}

enum WidgetStore {
    private static var snapshotURL: URL? { WidgetShared.container?.appendingPathComponent("widget-snapshot.json") }
    private static var inboxURL: URL? { WidgetShared.container?.appendingPathComponent("widget-inbox.json") }
    private static let lock = NSLock()

    static func load() -> WidgetSnapshot? {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }
    /// Writes the snapshot and reloads the widgets, only when something they show changed.
    static func save(_ snapshot: WidgetSnapshot) {
        lock.lock(); defer { lock.unlock() }
        if let old = load(), old.sameContent(as: snapshot) { return }
        write(snapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }
    /// A task ticked outside the app (widget or notification): hide it at once and leave it for the app to send.
    static func markDone(_ taskID: String) {
        lock.lock(); defer { lock.unlock() }
        if var snapshot = load(), snapshot.tasks.contains(where: { $0.id == taskID }) {
            snapshot.tasks.removeAll { $0.id == taskID }
            snapshot.openCount = max(0, snapshot.openCount - 1)
            write(snapshot)
        }
        var inbox = readInbox()
        if !inbox.contains(taskID) { inbox.append(taskID); writeInbox(inbox) }
        WidgetCenter.shared.reloadAllTimelines()
    }
    static func pendingCompletions() -> [String] { lock.lock(); defer { lock.unlock() }; return readInbox() }
    static func completionsSent(_ ids: [String]) {
        lock.lock(); defer { lock.unlock() }
        writeInbox(readInbox().filter { !ids.contains($0) })
    }
    static func clear() {
        lock.lock(); defer { lock.unlock() }
        write(.signedOut); writeInbox([])
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func write(_ snapshot: WidgetSnapshot) {
        guard let url = snapshotURL, let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private static func readInbox() -> [String] {
        guard let url = inboxURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
    private static func writeInbox(_ ids: [String]) {
        guard let url = inboxURL, let data = try? JSONEncoder().encode(ids) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
}
