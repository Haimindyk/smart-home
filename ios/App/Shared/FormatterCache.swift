import Foundation

/// Fixed-format (POSIX) date formatters, made once per format and time zone. Creating a DateFormatter is slow, and
/// calendar grids and lists asked for one per cell. DateFormatter is safe to share across threads.
enum FormatterCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [String: DateFormatter] = [:]
    static func posix(_ format: String, zone: TimeZone = .current) -> DateFormatter {
        let key = format + "|" + zone.identifier
        lock.lock(); defer { lock.unlock() }
        if let f = made[key] { return f }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.timeZone = zone; f.dateFormat = format
        made[key] = f
        return f
    }
}
