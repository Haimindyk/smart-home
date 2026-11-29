import Foundation

/// The Supabase Realtime (Phoenix channel) messages this app sends and the events it cares about.
public enum RealtimeProtocol {
    public static let topic = "realtime:kh-ios"

    public static func socketURL(root: URL, publicKey: String) -> URL? {
        guard var parts = URLComponents(url: root, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        parts.path = "/realtime/v1/websocket"
        parts.queryItems = [URLQueryItem(name: "apikey", value: publicKey), URLQueryItem(name: "vsn", value: "1.0.0")]
        parts.fragment = nil
        return parts.url
    }

    public static func join(tables: [String], accessToken: String, ref: Int) -> JSONValue {
        let changes = tables.map { JSONValue.object(["event": .string("*"), "schema": .string("public"), "table": .string($0)]) }
        return .object([
            "topic": .string(topic), "event": .string("phx_join"), "ref": .string(String(ref)), "join_ref": .string(String(ref)),
            "payload": .object([
                "config": .object([
                    "broadcast": .object(["self": .bool(false)]),
                    "presence": .object(["key": .string("")]),
                    "postgres_changes": .array(changes),
                ]),
                "access_token": .string(accessToken),
            ]),
        ])
    }

    public static func heartbeat(ref: Int) -> JSONValue {
        .object(["topic": .string("phoenix"), "event": .string("heartbeat"), "payload": .object([:]), "ref": .string(String(ref))])
    }

    public static func accessToken(_ token: String, ref: Int) -> JSONValue {
        .object(["topic": .string(topic), "event": .string("access_token"), "payload": .object(["access_token": .string(token)]), "ref": .string(String(ref))])
    }

    public enum Incoming: Equatable { case change, joined, rejected, closed, other }

    public static func classify(_ message: JSONValue) -> Incoming {
        let event = message["event"].stringValue ?? ""
        switch event {
        case "postgres_changes": return .change
        case "phx_reply":
            guard message["topic"].stringValue == topic else { return .other }
            return message["payload"]["status"].stringValue == "ok" ? .joined : .rejected
        case "phx_error", "phx_close": return message["topic"].stringValue == topic ? .closed : .other
        case "system":
            return message["payload"]["status"].stringValue == "error" ? .rejected : .other
        default: return .other
        }
    }
}

/// Keeps one realtime channel open and calls `onChange` (debounced) whenever another device changes household data.
/// Reconnects with backoff after drops; the caller refreshes from the server on change, so a missed event only delays.
public final class HouseholdRealtime: @unchecked Sendable {
    private let url: URL
    private let tables: [String]
    private let onChange: @Sendable () -> Void
    private let tokenProvider: @Sendable () async -> String?
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var heartbeat: Task<Void, Never>?
    private var reconnect: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var ref = 0
    private var failures = 0
    private var stopped = true
    private var joined = false
    private let session = URLSession(configuration: .ephemeral)

    /// `token` returns the current session's access token (nil when signed out); it is asked on every (re)connect.
    public init?(root: URL, publicKey: String, tables: [String], token: @escaping @Sendable () async -> String?, onChange: @escaping @Sendable () -> Void) {
        guard let url = RealtimeProtocol.socketURL(root: root, publicKey: publicKey) else { return nil }
        self.url = url; self.tables = tables; self.tokenProvider = token; self.onChange = onChange
    }

    /// True while the channel is joined (the poll fallback can slow down).
    public var isConnected: Bool { lock.lock(); defer { lock.unlock() }; return joined }

    public func start() {
        lock.lock()
        let wasStopped = stopped
        stopped = false
        lock.unlock()
        if wasStopped { connect() }
    }

    /// Hands a refreshed session token to the open channel (RLS decides what the channel may see).
    public func refreshToken() {
        Task { [weak self] in
            guard let self, let token = await self.tokenProvider() else { return }
            let (open, next) = self.currentSocket()
            if let open { self.send(RealtimeProtocol.accessToken(token, ref: next), on: open) }
        }
    }

    public func stop() {
        lock.lock()
        stopped = true; joined = false
        let open = task; task = nil
        heartbeat?.cancel(); heartbeat = nil; reconnect?.cancel(); reconnect = nil; debounce?.cancel(); debounce = nil
        lock.unlock()
        open?.cancel(with: .goingAway, reason: nil)
    }

    /// Call with the lock held.
    private func nextRef() -> Int { ref += 1; return ref }

    /// The open socket (if any) and a fresh message ref, read under the lock from synchronous code.
    private func currentSocket() -> (URLSessionWebSocketTask?, Int) {
        lock.lock(); defer { lock.unlock() }
        return (task, nextRef())
    }

    private func connect() {
        Task { [weak self] in
            guard let self else { return }
            guard let token = await self.tokenProvider() else { self.retryLater(); return }
            self.open(with: token)
        }
    }

    private func open(with token: String) {
        lock.lock()
        guard !stopped, task == nil else { lock.unlock(); return }
        let socket = session.webSocketTask(with: url)
        task = socket; joined = false
        let joinRef = nextRef()
        lock.unlock()
        socket.resume()
        send(RealtimeProtocol.join(tables: tables, accessToken: token, ref: joinRef), on: socket)
        receive(on: socket)
        let beat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let (current, r) = self.currentSocket()
                guard let current, current === socket else { return }
                self.send(RealtimeProtocol.heartbeat(ref: r), on: current)
            }
        }
        lock.lock(); heartbeat?.cancel(); heartbeat = beat; lock.unlock()
    }

    private func send(_ message: JSONValue, on socket: URLSessionWebSocketTask) {
        guard let data = try? JSONEncoder().encode(message), let text = String(data: data, encoding: .utf8) else { return }
        socket.send(.string(text)) { [weak self] error in if error != nil { self?.dropped(socket) } }
    }

    private func receive(on socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure: self.dropped(socket)
            case .success(let message):
                var data: Data?
                switch message {
                case .string(let text): data = text.data(using: .utf8)
                case .data(let raw): data = raw
                @unknown default: data = nil
                }
                if let data, let value = try? JSONDecoder().decode(JSONValue.self, from: data) { self.handle(value, from: socket) }
                self.receive(on: socket)
            }
        }
    }

    private func handle(_ message: JSONValue, from socket: URLSessionWebSocketTask) {
        switch RealtimeProtocol.classify(message) {
        case .joined:
            lock.lock(); joined = true; failures = 0; lock.unlock()
            changed()   // catch up on anything missed while connecting
        case .change: changed()
        case .rejected, .closed: dropped(socket)
        case .other: break
        }
    }

    private func changed() {
        lock.lock()
        debounce?.cancel()
        debounce = Task { [onChange] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { onChange() }
        }
        lock.unlock()
    }

    private func dropped(_ socket: URLSessionWebSocketTask) {
        lock.lock()
        guard task === socket, !stopped else { lock.unlock(); return }
        task = nil; joined = false
        heartbeat?.cancel(); heartbeat = nil
        lock.unlock()
        socket.cancel(with: .abnormalClosure, reason: nil)
        retryLater()
    }

    /// Reconnects after 2, 4, 8 … up to 60 seconds.
    private func retryLater() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        failures += 1
        let delay = min(60.0, pow(2.0, Double(min(failures, 6))))
        reconnect?.cancel()
        reconnect = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if !Task.isCancelled { self?.connect() }
        }
        lock.unlock()
    }
}
