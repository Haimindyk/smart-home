import Foundation

/// One household write, described as data so it can wait on disk while the phone is offline and be sent later.
public enum HouseholdWrite: Codable, Equatable, Sendable {
    case insert(table: String, fields: [String: JSONValue])
    case update(table: String, id: String, fields: [String: JSONValue])
    case rpc(name: String, args: [String: JSONValue])
}

public struct QueuedHouseholdWrite: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    /// The signed-in user the write belongs to; another user's queue is never sent.
    public let owner: String
    public let write: HouseholdWrite
    public var attempts: Int
    public let createdAt: Date
    /// Why the server refused it (refused list only).
    public var failure: String?
    public init(id: UUID = UUID(), owner: String, write: HouseholdWrite, attempts: Int = 0, createdAt: Date = Date(), failure: String? = nil) {
        self.id = id; self.owner = owner; self.write = write; self.attempts = attempts; self.createdAt = createdAt; self.failure = failure
    }
}

/// How a write attempt ended.
public enum HouseholdWriteOutcome: Equatable, Sendable {
    /// Done, or its effect is already there (an insert sent twice, an update to a row deleted meanwhile).
    case done
    /// No connection, the session is being restored, or the server is busy: try again later.
    case retry
    /// The server refused the write itself; sending it again will not help.
    case refused
}

public enum HouseholdQueue {
    /// After this many temporary failures in a row a write is treated as refused, so it cannot block the queue forever.
    public static let maxAttempts = 8

    public static func classify(_ error: Error?) -> HouseholdWriteOutcome {
        guard let error else { return .done }
        if error is CancellationError { return .retry }
        guard let backend = error as? BackendError else { return .retry }
        switch backend {
        case .connection, .sessionRequired, .rateLimited: return .retry
        case .conflict: return .done                     // the row the update targeted is gone
        case .server(let status):
            if status == 409 { return .done }            // duplicate insert: it already went through
            if status >= 500 || status == 408 || status == 429 || status == 401 { return .retry }
            return .refused
        case .sessionChanged, .configuration, .invalidPIN, .invalidResponse: return .refused
        }
    }

    /// Sends queued writes in order. A temporary problem stops the run (order is kept); a refused write is set
    /// aside so the writes after it still go out. Returns what is still pending and what was refused.
    public static func flush(
        _ queue: [QueuedHouseholdWrite],
        owner: String,
        send: (HouseholdWrite) async throws -> Void
    ) async -> (pending: [QueuedHouseholdWrite], refused: [QueuedHouseholdWrite]) {
        var pending: [QueuedHouseholdWrite] = []
        var refused: [QueuedHouseholdWrite] = []
        var stopped = false
        for var item in queue {
            if item.owner != owner || stopped { pending.append(item); continue }
            var failure: Error?
            do { try await send(item.write) } catch { failure = error }
            switch classify(failure) {
            case .done: continue
            case .refused:
                item.failure = describe(failure); refused.append(item)
            case .retry:
                item.attempts += 1
                if item.attempts >= maxAttempts { item.failure = describe(failure); refused.append(item) }
                else { pending.append(item); stopped = true }
            }
        }
        return (pending, refused)
    }

    private static func describe(_ error: Error?) -> String {
        guard let error else { return "failed" }
        if let backend = error as? BackendError {
            if case .server(let status) = backend { return "server \(status)" }
            return String(describing: backend)
        }
        return String(describing: error)
    }
}

/// A small JSON file in Application Support, protected while the phone is locked.
public struct HouseholdFile<Value: Codable>: Sendable {
    public let url: URL
    public init(name: String, directory: URL? = nil) {
        let base = directory ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
        url = base.appendingPathComponent(name, isDirectory: false)
    }
    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Value.self, from: data)
    }
    public func save(_ value: Value) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
#if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
#else
        try? data.write(to: url, options: .atomic)
#endif
    }
    public func remove() { try? FileManager.default.removeItem(at: url) }
}

/// The last household rows the server returned, so the app opens with data while offline.
public struct HouseholdSnapshot: Codable, Equatable, Sendable {
    public let owner: String
    public let savedAt: Date
    public let sections: [JSONValue]
    public let tasks: [JSONValue]
    public let chores: [JSONValue]
    public let events: [JSONValue]
    public let members: [JSONValue]
    public init(owner: String, savedAt: Date = Date(), sections: [JSONValue], tasks: [JSONValue], chores: [JSONValue], events: [JSONValue], members: [JSONValue]) {
        self.owner = owner; self.savedAt = savedAt; self.sections = sections; self.tasks = tasks; self.chores = chores; self.events = events; self.members = members
    }
}
