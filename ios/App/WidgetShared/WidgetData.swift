import Foundation
import Security
import WidgetKit

/// Data the app shares with its widgets, kept in a Keychain access group both targets hold (a team-prefixed group
/// needs no portal registration, unlike an App Group). No sign-in is ever written here: the widgets only show what
/// the app last published, and a tick from a widget is handed back to the app.
enum WidgetShared {
    static let tasksKind = "KHTasksWidget"
    static let nutritionKind = "KHNutritionWidget"
    static let shoppingKind = "KHShoppingWidget"
    /// "<TEAM>.com.haimindyk.smarthome.wellness.shared", from the KHSharedKeychainGroup Info.plist key.
    static var keychainGroup: String? { Bundle.main.object(forInfoDictionaryKey: "KHSharedKeychainGroup") as? String }
}

struct WidgetTask: Codable, Hashable, Identifiable {
    let id: String
    var title: String
    var emoji: String?
    var section: String
    var due: Date?
    /// A shopping item's amount ("×2 ק״ג").
    var detail: String? = nil
    var display: String { [emoji, title].compactMap { $0 }.joined(separator: " ") }
}

/// One shopping list as the widget shows it (the widget can be set to any of them).
struct WidgetShoppingList: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    var items: [WidgetTask]
    var count: Int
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
    /// The shopping list the widget shows (the first one with something to buy): its items and how many are open.
    /// Optional, so a snapshot written by an older version still reads.
    var shoppingList: String? = nil
    var shoppingListID: String? = nil
    var shopping: [WidgetTask]? = nil
    var shoppingCount: Int? = nil
    /// Every shopping list, in the home screen's order (for a widget set to a particular list).
    var shoppingLists: [WidgetShoppingList]? = nil

    /// The list a shopping widget shows: the one it was set to, or the first with something to buy.
    func shoppingList(id: String?) -> WidgetShoppingList? {
        if let id, let chosen = shoppingLists?.first(where: { $0.id == id }) { return chosen }
        if let first = shoppingListID, let list = shoppingLists?.first(where: { $0.id == first }) { return list }
        return shoppingList.map { WidgetShoppingList(id: shoppingListID ?? "", name: $0, items: shopping ?? [], count: shoppingCount ?? 0) }
    }

    static let signedOut = WidgetSnapshot(signedIn: false, tasks: [], openCount: 0, date: "", kcal: 0, kcalTarget: nil, protein: 0, proteinTarget: nil, updatedAt: .distantPast)
    static let preview = WidgetSnapshot(
        signedIn: true,
        tasks: [WidgetTask(id: "1", title: "להוציא את הכביסה", emoji: "🧺", section: "משימות", due: Date()),
                WidgetTask(id: "2", title: "לקנות מתנה לסבתא", emoji: "🎁", section: "משימות", due: nil),
                WidgetTask(id: "3", title: "לתאם טכנאי למזגן", emoji: nil, section: "בית", due: nil)],
        openCount: 5, date: "", kcal: 1240, kcalTarget: 2100, protein: 82, proteinTarget: 140, updatedAt: Date(),
        shoppingList: "קניות", shoppingListID: nil,
        shopping: [WidgetTask(id: "s1", title: "חלב", emoji: "🥛", section: "קניות", due: nil), WidgetTask(id: "s2", title: "עגבניות", emoji: nil, section: "קניות", due: nil),
                   WidgetTask(id: "s3", title: "לחם", emoji: nil, section: "קניות", due: nil), WidgetTask(id: "s4", title: "ביצים", emoji: nil, section: "קניות", due: nil)],
        shoppingCount: 7)

    /// Same content, ignoring when it was written (so publishing unchanged data does not reload the widgets).
    func sameContent(as other: WidgetSnapshot) -> Bool {
        var a = self, b = other; a.updatedAt = .distantPast; b.updatedAt = .distantPast; return a == b
    }
}

enum WidgetStore {
    private static let lock = NSLock()

    static func load() -> WidgetSnapshot? {
        guard let data = SharedKeychain.read("widget-snapshot") else { return nil }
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
        if var snapshot = load() {
            var changed = false
            if snapshot.tasks.contains(where: { $0.id == taskID }) {
                snapshot.tasks.removeAll { $0.id == taskID }
                snapshot.openCount = max(0, snapshot.openCount - 1); changed = true
            }
            if let items = snapshot.shopping, items.contains(where: { $0.id == taskID }) {
                snapshot.shopping = items.filter { $0.id != taskID }
                snapshot.shoppingCount = max(0, (snapshot.shoppingCount ?? items.count) - 1); changed = true
            }
            if let lists = snapshot.shoppingLists, lists.contains(where: { $0.items.contains { $0.id == taskID } }) {
                snapshot.shoppingLists = lists.map { list in
                    guard list.items.contains(where: { $0.id == taskID }) else { return list }
                    var l = list; l.items.removeAll { $0.id == taskID }; l.count = max(0, l.count - 1); return l
                }
                changed = true
            }
            if changed { write(snapshot) }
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
        if let data = try? encoder.encode(snapshot) { SharedKeychain.write("widget-snapshot", data) }
    }
    private static func readInbox() -> [String] {
        guard let data = SharedKeychain.read("widget-inbox") else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }
    private static func writeInbox(_ ids: [String]) {
        if let data = try? JSONEncoder().encode(ids) { SharedKeychain.write("widget-inbox", data) }
    }
    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }
}

/// Small items in the shared Keychain group, readable after the first unlock (widgets refresh while the phone is locked).
enum SharedKeychain {
    private static let service = "com.haimindyk.smarthome.wellness.widgets"
    private static func query(_ account: String) -> [String: Any]? {
        guard let group = WidgetShared.keychainGroup, !group.isEmpty, !group.hasPrefix("$(") else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account, kSecAttrAccessGroup as String: group]
    }
    static func read(_ account: String) -> Data? {
        guard var q = query(account) else { return nil }
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    static func write(_ account: String, _ data: Data) {
        guard let q = query(account) else { return }
        let changes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(q as CFDictionary, changes as CFDictionary) == errSecItemNotFound {
            var add = q; changes.forEach { add[$0.key] = $0.value }
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
