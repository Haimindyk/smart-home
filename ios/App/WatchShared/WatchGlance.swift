import Foundation
import Security
#if canImport(WidgetKit)
import WidgetKit
#endif

/// What the watch face complications show, written by the watch app after each load and read by its widget
/// extension. Kept in a Keychain access group both watch targets hold (team-prefixed, no portal registration).
/// No sign-in is ever written here.
struct WatchGlance: Codable, Equatable {
    var signedIn: Bool
    var date: String
    var kcalConsumed: Double
    var kcalTarget: Double?
    var waterML: Double
    var waterTarget: Double
    var shoppingCount: Int
    var tasksToday: Int
    var updatedAt: Date

    static let kind = "KHWatchGlance"
    static let signedOut = WatchGlance(signedIn: false, date: "", kcalConsumed: 0, kcalTarget: nil, waterML: 0, waterTarget: 0, shoppingCount: 0, tasksToday: 0, updatedAt: .distantPast)
    static let preview = WatchGlance(signedIn: true, date: "", kcalConsumed: 1240, kcalTarget: 1800, waterML: 750, waterTarget: 2000, shoppingCount: 6, tasksToday: 2, updatedAt: Date())

    var kcalRemaining: Double? { kcalTarget.map { $0 - kcalConsumed } }
    var kcalProgress: Double { guard let t = kcalTarget, t > 0 else { return 0 }; return min(1, max(0, kcalConsumed / t)) }

    /// After midnight, until the app loads the new day, a new day starts empty with the same targets.
    func current(now: Date = Date(), calendar: Calendar = .current) -> WatchGlance {
        let d = calendar.dateComponents([.year, .month, .day], from: now)
        let today = String(format: "%04d-%02d-%02d", d.year ?? 1970, d.month ?? 1, d.day ?? 1)
        guard signedIn, !date.isEmpty, date < today else { return self }
        var g = self; g.date = today; g.kcalConsumed = 0; g.waterML = 0; g.tasksToday = 0; return g
    }

    func sameContent(as other: WatchGlance) -> Bool {
        var a = self, b = other; a.updatedAt = .distantPast; b.updatedAt = .distantPast; return a == b
    }
}

enum WatchGlanceStore {
    private static let service = "com.haimindyk.smarthome.wellness.watchglance"
    private static let account = "glance"
    /// "<TEAM>.com.haimindyk.smarthome.wellness.watchshared", from the KHWatchKeychainGroup Info.plist key.
    private static var group: String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "KHWatchKeychainGroup") as? String, !g.isEmpty, !g.hasPrefix("$(") else { return nil }
        return g
    }
    private static func query() -> [String: Any]? {
        guard let group else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: account, kSecAttrAccessGroup as String: group]
    }

    static func load() -> WatchGlance? {
        guard var q = query() else { return nil }
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(WatchGlance.self, from: data)
    }

    /// Writes the glance and reloads the complications, only when something they show changed.
    static func save(_ glance: WatchGlance) {
        guard let q = query() else { return }
        if let old = load(), old.sameContent(as: glance) { return }
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(glance) else { return }
        let changes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(q as CFDictionary, changes as CFDictionary) == errSecItemNotFound {
            var add = q; changes.forEach { add[$0.key] = $0.value }
            SecItemAdd(add as CFDictionary, nil)
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: WatchGlance.kind)
        #endif
    }
}
