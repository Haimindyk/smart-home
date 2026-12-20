import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Session: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let owner: String
    public let member: String
    public init(accessToken: String, refreshToken: String, owner: String, member: String) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.owner = owner; self.member = member
    }
}

public protocol SessionVault: Sendable {
    func load() throws -> Session?
    func save(_ session: Session) throws
    func clear() throws
}

public enum BackendError: Error, Equatable {
    case configuration, invalidPIN, alreadySignedIn, rateLimited, sessionRequired, sessionChanged, connection, server(Int), invalidResponse, conflict, forbidden
}

public actor Backend {
    private let root: URL
    /// ICS feed of the household calendar (the Edge Function `calendar-feed`), subscribable from Calendar apps.
    /// Calendar apps can't sign in, so the link carries the household's feed key (see `calendarFeedKey`).
    public nonisolated func calendarFeedURL(key: String) -> URL? {
        guard let host = root.host, host.hasSuffix(".supabase.co"), key.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://" + host.replacingOccurrences(of: ".supabase.co", with: ".functions.supabase.co") + "/calendar-feed?key=" + key)
    }
    private let key: String
    private let vault: any SessionVault
    private let network: URLSession
    private var current: Session?
    private var generation = 0
    private var refreshTask: Task<Session, Error>?
    private var refreshAttempt: UUID?
    public init(root: URL, publicKey: String, vault: any SessionVault, network: URLSession? = nil) throws {
        guard root.scheme == "https", root.host != nil, root.user == nil, root.password == nil,
              !publicKey.isEmpty, !publicKey.hasPrefix("sb_secret_"), publicKey != "CONFIGURE_PUBLIC_KEY" else { throw BackendError.configuration }
        if !publicKey.hasPrefix("sb_publishable_") {
            let parts = publicKey.split(separator: ".")
            guard parts.count == 3 else { throw BackendError.configuration }
            var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let data = Data(base64Encoded: encoded),
                  let claims = try? JSONDecoder().decode(JSONValue.self, from: data), claims["role"] == .string("anon") else { throw BackendError.configuration }
        }
        self.root = root; key = publicKey; self.vault = vault
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.network = network ?? URLSession(configuration: config)
    }
    private func raw(_ path: String, method: String = "GET", token: String? = nil, body: JSONValue? = nil, query: [URLQueryItem] = [], binary: (Data, String)? = nil, prefer: String = "return=representation") async throws -> (Data, Int) {
        var parts = URLComponents(url: root, resolvingAgainstBaseURL: false)!
        parts.path = path; parts.queryItems = query.isEmpty ? nil : query; parts.fragment = nil
        guard let url = parts.url else { throw BackendError.configuration }
        var req = URLRequest(url: url); req.httpMethod = method
        // Edge functions that call the AI provider (meal photos, coach, plans) routinely take 30-60 s.
        req.timeoutInterval = path.hasPrefix("/functions/v1/") ? 120 : 20
        req.setValue(key, forHTTPHeaderField: "apikey"); req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(prefer, forHTTPHeaderField: "Prefer")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        else if key.split(separator: ".").count == 3 { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body { req.httpBody = try JSONEncoder().encode(body) }
        if let binary { req.httpBody = binary.0; req.setValue(binary.1, forHTTPHeaderField: "Content-Type"); req.setValue("false", forHTTPHeaderField: "x-upsert") }
        do {
            let (data, response) = try await network.data(for: req)
            guard let response = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
            return (data, response.statusCode)
        } catch is CancellationError { throw CancellationError() }
        // URLSession reports a cancelled request as URLError.cancelled: that is not a lost connection (a pull to refresh can be cancelled by SwiftUI).
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch let e as BackendError { throw e }
        catch { throw BackendError.connection }
    }
    private func json(_ data: Data) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: data) }
    /// `client` is "ios" for the iPhone app and "watch" for the Apple Watch app: each has its own sign-in per code.
    public func login(pin: String, client: String = "ios") async throws -> Session {
        guard pin.count == 4, pin.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw BackendError.invalidPIN }
        generation += 1; let attempt = generation
        refreshTask?.cancel(); refreshTask = nil; refreshAttempt = nil; current = nil
        try vault.clear()
        let (data, status) = try await raw("/functions/v1/pin-login", method: "POST", body: .object(["pin": .string(pin), "client": .string(client == "watch" ? "watch" : "ios")]))
        let result = try json(data)
        if status == 429 || result["error"] == .string("rate_limited") { throw BackendError.rateLimited }
        // The code is already signed in on another iPhone; only the household admin can end that sign-in.
        if result["error"] == .string("already_signed_in") { throw BackendError.alreadySignedIn }
        guard status == 200 else { throw BackendError.server(status) }
        if let error = result["error"].stringValue, error != "invalid_pin" { throw BackendError.invalidResponse }
        guard status == 200, result["error"] == .null,
              let token = result["access_token"].stringValue, let refresh = result["refresh_token"].stringValue,
              let member = result["memberId"].stringValue else { throw BackendError.invalidPIN }
        return try await adopt(token: token, refresh: refresh, member: member, attempt: attempt)
    }

    /// A watch sign-in the paired iPhone handed over (see `watchHandoff()`): checked with the server like a sign-in
    /// with the code, then saved.
    public func adopt(accessToken: String, refreshToken: String, member: String) async throws -> Session {
        guard !accessToken.isEmpty, !refreshToken.isEmpty, UUID(uuidString: member) != nil else { throw BackendError.invalidResponse }
        generation += 1; let attempt = generation
        refreshTask?.cancel(); refreshTask = nil; refreshAttempt = nil; current = nil
        try vault.clear()
        return try await adopt(token: accessToken, refresh: refreshToken, member: member, attempt: attempt)
    }

    /// On the iPhone: a separate sign-in for the paired watch, for the member signed in here. Returns the tokens to
    /// hand to the watch; nothing on this phone changes.
    public func watchHandoff() async throws -> (accessToken: String, refreshToken: String, member: String) {
        guard let session = current else { throw BackendError.sessionRequired }
        let (data, status) = try await authorized("/functions/v1/pin-login", method: "POST", expectedOwner: session.owner,
                                                  body: .object(["handoff": .bool(true), "client": .string("watch")]))
        let result = try json(data)
        if result["error"] == .string("already_signed_in") { throw BackendError.alreadySignedIn }
        if status == 401 { throw BackendError.sessionRequired }
        guard status == 200, result["error"] == .null, let token = result["access_token"].stringValue,
              let refresh = result["refresh_token"].stringValue, let member = result["memberId"].stringValue,
              member == session.member else { throw BackendError.server(status) }
        return (token, refresh, member)
    }

    private func adopt(token: String, refresh: String, member: String, attempt: Int) async throws -> Session {
        let (userData, userStatus) = try await raw("/auth/v1/user", token: token)
        guard userStatus == 200, let owner = try json(userData)["id"].stringValue, UUID(uuidString: owner) != nil else { throw BackendError.sessionRequired }
        let (membersData, membersStatus) = try await raw("/rest/v1/members", token: token, query: [.init(name: "select", value: "id"), .init(name: "user_id", value: "eq.\(owner)")])
        guard membersStatus == 200, try json(membersData).arrayValue.contains(where: { $0["id"].stringValue == member }) else { throw BackendError.sessionChanged }
        guard attempt == generation else { throw BackendError.sessionChanged }
        let session = Session(accessToken: token, refreshToken: refresh, owner: owner, member: member)
        try vault.save(session); current = session; return session
    }
    /// The sign-in saved on this phone, read without the network, so the app can open with its last data at once.
    /// `restore()` then confirms it with the server.
    public func storedSession() -> Session? {
        guard let stored = try? vault.load() else { return nil }
        if current?.owner != stored.owner { current = stored }
        return current
    }
    public func restore() async throws -> Session? {
        guard let stored = try vault.load() else { return nil }
        // A refresh may already have rotated the tokens of this same sign-in (the app opened with `storedSession()`):
        // keep those, the stored copy can hold a refresh token the server has revoked.
        if current?.owner != stored.owner { current = stored }
        let (data, status) = try await authorized("/auth/v1/user", expectedOwner: stored.owner)
        // Only a verified different user means the sign-in changed; a busy or failing server is not a reason to sign out.
        guard status == 200 else { throw Self.isAuthRejection(status) ? BackendError.sessionRequired : BackendError.server(status) }
        guard try json(data)["id"].stringValue == stored.owner, let session = current else { throw BackendError.sessionChanged }
        return session
    }
    private func refreshed(_ old: Session) async throws -> Session {
        guard let active = current, active.owner == old.owner else { throw BackendError.sessionChanged }
        if active.refreshToken != old.refreshToken { return active }
        if let refreshTask { return try await refreshTask.value }
        let attempt = UUID()
        let task = Task { try await self.performRefresh(old) }; refreshTask = task; refreshAttempt = attempt
        defer { if refreshAttempt == attempt { refreshTask = nil; refreshAttempt = nil } }
        return try await task.value
    }
    private func performRefresh(_ old: Session) async throws -> Session {
        let (data, status) = try await raw("/auth/v1/token", method: "POST", body: .object(["refresh_token": .string(old.refreshToken)]), query: [.init(name: "grant_type", value: "refresh_token")])
        // A server hiccup is not a lost sign-in: the caller must not sign the member out because of it.
        if status >= 500 || status == 429 { throw BackendError.server(status) }
        let result = try json(data)
        guard status == 200, let token = result["access_token"].stringValue, let refresh = result["refresh_token"].stringValue else { throw BackendError.sessionRequired }
        let (user, userStatus) = try await raw("/auth/v1/user", token: token)
        guard userStatus == 200 else { throw Self.isAuthRejection(userStatus) ? BackendError.sessionRequired : BackendError.server(userStatus) }
        guard try json(user)["id"].stringValue == old.owner else { throw BackendError.sessionChanged }
        try Task.checkCancellation()
        guard current?.refreshToken == old.refreshToken else { throw BackendError.sessionChanged }
        let session = Session(accessToken: token, refreshToken: refresh, owner: old.owner, member: old.member)
        // The server has already rotated the refresh token: keep the new one in memory even if the Keychain
        // refuses the write right now, otherwise the next request would reuse the revoked token and sign out.
        current = session
        try? vault.save(session)
        return session
    }
    /// 401 from the data API, 403 ("bad_jwt", e.g. an expired token) from the auth API.
    static func isAuthRejection(_ status: Int) -> Bool { status == 401 || status == 403 }
    /// Seconds until the access token expires, from its `exp` claim; nil if it cannot be read.
    static func secondsToExpiry(_ token: String, now: Date = Date()) -> TimeInterval? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded), let claims = try? JSONDecoder().decode(JSONValue.self, from: data),
              let exp = claims["exp"].doubleValue else { return nil }
        return Date(timeIntervalSince1970: exp).timeIntervalSince(now)
    }
    private func authorized(_ path: String, method: String = "GET", expectedOwner: String, body: JSONValue? = nil, query: [URLQueryItem] = [], binary: (Data, String)? = nil, prefer: String = "return=representation") async throws -> (Data, Int) {
        guard var session = current, session.owner == expectedOwner else { throw BackendError.sessionRequired }
        // After hours in the background the access token has long expired: renew it first instead of
        // sending a request that is bound to be rejected.
        if let left = Self.secondsToExpiry(session.accessToken), left < 60 { session = try await refreshed(session) }
        var result = try await raw(path, method: method, token: session.accessToken, body: body, query: query, binary: binary, prefer: prefer)
        if result.1 == 401 || (result.1 == 403 && path.hasPrefix("/auth/v1/")) {
            session = try await refreshed(session)
            result = try await raw(path, method: method, token: session.accessToken, body: body, query: query, binary: binary, prefer: prefer)
        }
        guard current?.owner == expectedOwner else { throw BackendError.sessionChanged }
        return result
    }
    // MARK: - Household tables (shared, not owner-scoped: sections, tasks, chores, events, members)
    public static let householdReadable: Set<String> = ["sections", "tasks", "chores", "chore_completions", "family_events", "members", "activity_log", "barcode_products", "ai_suggestions", "ai_private_messages", "attachments", "boards", "board_members", "shopping_aisles", "gift_ideas", "guest_links"]
    public static let householdWritable: Set<String> = ["sections", "tasks", "chores", "family_events", "ai_suggestions", "ai_private_messages", "attachments", "gift_ideas"]
    private static let householdRPCs: Set<String> = ["complete_chore"]
    private static let readRPCs: Set<String> = ["search_barcode_products"]

    /// Reads a household table, paging up to 10,000 rows. `deleted_at is null` is applied for tables that soft-delete.
    /// Rows of a household table. Soft-deleted rows are left out, or, with `deletedOnly`, are the only ones returned (History's "recently deleted").
    public func householdRows(table: String, owner: String, columns: String = "*", filters: [URLQueryItem] = [], order: String? = nil, limit: Int = 1000, singlePage: Bool = false, deletedOnly: Bool = false) async throws -> [JSONValue] {
        guard Self.householdReadable.contains(table) else { throw BackendError.invalidResponse }
        let softDeletes: Set<String> = ["sections", "tasks", "chores", "family_events"]
        if deletedOnly && !softDeletes.contains(table) { throw BackendError.invalidResponse }
        var rows: [JSONValue] = [], offset = 0
        while true {
            var query: [URLQueryItem] = [.init(name: "select", value: columns), .init(name: "limit", value: String(limit)), .init(name: "offset", value: String(offset))] + filters
            if softDeletes.contains(table) { query.append(.init(name: "deleted_at", value: deletedOnly ? "not.is.null" : "is.null")) }
            if let order { query.append(.init(name: "order", value: order)) }
            let (data, status) = try await authorized("/rest/v1/\(table)", expectedOwner: owner, query: query)
            guard status == 200 else { throw BackendError.server(status) }
            let batch = try json(data).arrayValue
            rows += batch
            if singlePage || batch.count < limit { return rows }
            offset += limit; guard offset < 10_000 else { throw BackendError.invalidResponse }
        }
    }
    public func householdInsert(table: String, owner: String, fields: [String: JSONValue]) async throws -> JSONValue {
        guard Self.householdWritable.contains(table), fields["id"]?.stringValue.flatMap({ UUID(uuidString: $0) }) != nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/\(table)", method: "POST", expectedOwner: owner, body: .object(fields))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        guard let row = try json(data).arrayValue.first else { throw BackendError.invalidResponse }
        return row
    }
    /// Partial update by id. Soft delete is `deleted_at` set to a timestamp.
    public func householdUpdate(table: String, owner: String, id: String, fields: [String: JSONValue]) async throws -> JSONValue {
        guard Self.householdWritable.contains(table), UUID(uuidString: id) != nil, !fields.isEmpty, fields["id"] == nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/\(table)", method: "PATCH", expectedOwner: owner, body: .object(fields), query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        guard let row = try json(data).arrayValue.first else { throw BackendError.conflict }
        return row
    }
    /// Sends one household write described as data (used for writes that waited offline).
    public func perform(_ write: HouseholdWrite, owner: String) async throws {
        switch write {
        case .insert(let table, let fields): _ = try await householdInsert(table: table, owner: owner, fields: fields)
        case .update(let table, let id, let fields): _ = try await householdUpdate(table: table, owner: owner, id: id, fields: fields)
        case .rpc(let name, let args): try await householdRPC(name, owner: owner, args: args)
        }
    }

    // MARK: Realtime (the same household change feed the web app listens to)
    public nonisolated var realtimeRoot: URL { root }
    public nonisolated var realtimePublicKey: String { key }
    /// The signed-in session's access token, for the realtime channel (RLS decides what it may see).
    public func accessToken(owner: String) -> String? { current?.owner == owner ? current?.accessToken : nil }

    /// The Apple Health daily summaries synced to the account (last 62 days), "yyyy-MM-dd" → metric → value.
    public func dailyMetrics(owner: String) async throws -> [String: [String: Double]] {
        let (data, status) = try await authorized("/rest/v1/health_daily_metrics", expectedOwner: owner,
                                                  query: [.init(name: "select", value: "date,data"), .init(name: "order", value: "date.desc"), .init(name: "limit", value: "62")])
        guard status == 200 else { throw BackendError.server(status) }
        var out: [String: [String: Double]] = [:]
        for row in try json(data).arrayValue {
            guard let day = row["date"].stringValue, case .object(let values) = row["data"] else { continue }
            out[day] = values.compactMapValues(\.doubleValue)
        }
        return out
    }
    /// Uploads Apple Health daily summaries (see HealthDaily.payload); the server keeps only known, plausible values.
    @discardableResult
    public func upsertDailyMetrics(_ payload: JSONValue, owner: String) async throws -> Int {
        guard payload.arrayValue.count <= 62 else { throw BackendError.invalidResponse }
        if payload.arrayValue.isEmpty { return 0 }
        let (data, status) = try await authorized("/rest/v1/rpc/upsert_health_daily_metrics", method: "POST", expectedOwner: owner, body: .object(["p_days": payload]))
        guard status == 200 else { throw BackendError.server(status) }
        return Int(try json(data).doubleValue ?? 0)
    }

    /// The signed-in member's personal board (created on first use); a section on it is visible to that member only.
    public func myPersonalBoard(owner: String) async throws -> String {
        let (data, status) = try await authorized("/rest/v1/rpc/my_personal_board", method: "POST", expectedOwner: owner, body: .object([:]))
        guard status == 200 else { throw BackendError.server(status) }
        guard let board = try json(data).stringValue, UUID(uuidString: board) != nil else { throw BackendError.invalidResponse }
        return board
    }

    /// A new board for me and the given members, for a category shared with only some of the household.
    public func createSharedBoard(memberIDs: [String], owner: String) async throws -> String {
        guard memberIDs.count <= 50, memberIDs.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/rpc/create_shared_board", method: "POST", expectedOwner: owner, body: .object(["p_member_ids": .array(memberIDs.map { .string($0) })]))
        guard status == 200 else { throw BackendError.server(status) }
        guard let board = try json(data).stringValue, UUID(uuidString: board) != nil else { throw BackendError.invalidResponse }
        return board
    }
    /// Who is on a shared board (I always stay on it).
    public func setBoardMembers(board: String, memberIDs: [String], owner: String) async throws {
        guard UUID(uuidString: board) != nil, memberIDs.count <= 50, memberIDs.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/rest/v1/rpc/set_board_members", method: "POST", expectedOwner: owner, body: .object(["p_board": .string(board), "p_member_ids": .array(memberIDs.map { .string($0) })]))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }

    // MARK: Conversations (task_comments): about a task, or about a whole category
    public struct TaskComment: Equatable, Sendable, Identifiable {
        public let id: String, taskID: String?, sectionID: String?, authorID: String, body: String, createdAt: Date
        public init(id: String, taskID: String?, sectionID: String?, authorID: String, body: String, createdAt: Date) {
            self.id = id; self.taskID = taskID; self.sectionID = sectionID; self.authorID = authorID; self.body = body; self.createdAt = createdAt
        }
    }
    /// A conversation's subject: exactly one of a task or a category.
    public enum ChatSubject: Equatable, Sendable {
        case task(String), section(String)
        var column: String { if case .task = self { return "task_id" }; return "section_id" }
        public var id: String { switch self { case .task(let id), .section(let id): return id } }
    }
    public func taskComments(taskID: String, owner: String) async throws -> [TaskComment] { try await comments(about: .task(taskID), owner: owner) }
    public func comments(about subject: ChatSubject, owner: String) async throws -> [TaskComment] {
        guard UUID(uuidString: subject.id) != nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/task_comments", expectedOwner: owner,
                                                  query: [.init(name: "select", value: "id,task_id,section_id,author_id,body,created_at"), .init(name: subject.column, value: "eq.\(subject.id)"), .init(name: "order", value: "created_at.asc"), .init(name: "limit", value: "200")])
        guard status == 200 else { throw BackendError.server(status) }
        return try json(data).arrayValue.compactMap { row in
            guard let id = row["id"].stringValue, let author = row["author_id"].stringValue,
                  let body = row["body"].stringValue, let at = Self.parseTimestamp(row["created_at"].stringValue) else { return nil }
            return TaskComment(id: id, taskID: row["task_id"].stringValue, sectionID: row["section_id"].stringValue, authorID: author, body: body, createdAt: at)
        }
    }
    /// The latest messages across every conversation the member can see (for counts, previews and unread marks).
    public func recentComments(owner: String, limit: Int = 300) async throws -> [TaskComment] {
        let (data, status) = try await authorized("/rest/v1/task_comments", expectedOwner: owner,
                                                  query: [.init(name: "select", value: "id,task_id,section_id,author_id,body,created_at"), .init(name: "order", value: "created_at.desc"), .init(name: "limit", value: String(limit))])
        guard status == 200 else { throw BackendError.server(status) }
        return try json(data).arrayValue.compactMap { row in
            guard let id = row["id"].stringValue, let author = row["author_id"].stringValue,
                  let body = row["body"].stringValue, let at = Self.parseTimestamp(row["created_at"].stringValue) else { return nil }
            return TaskComment(id: id, taskID: row["task_id"].stringValue, sectionID: row["section_id"].stringValue, authorID: author, body: body, createdAt: at)
        }
    }
    /// Posts a message on a task as the signed-in member; the server pushes it to the people on the task.
    public func addTaskComment(taskID: String, authorID: String, body: String, owner: String) async throws {
        try await addComment(about: .task(taskID), authorID: authorID, body: body, mentions: [], owner: owner)
    }
    /// Posts a message about a task or a category. `mentions` are the members the writer picked: they get the push
    /// too (with the task's people and the thread's earlier writers).
    public func addComment(about subject: ChatSubject, authorID: String, body: String, mentions: [String], owner: String) async throws {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: subject.id) != nil, UUID(uuidString: authorID) != nil, !text.isEmpty, text.count <= 2000,
              mentions.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw BackendError.invalidResponse }
        var fields: [String: JSONValue] = [subject.column: .string(subject.id), "author_id": .string(authorID), "body": .string(text)]
        if !mentions.isEmpty { fields["mentions"] = .array(mentions.map { .string($0) }) }
        let (_, status) = try await authorized("/rest/v1/task_comments", method: "POST", expectedOwner: owner, body: .object(fields))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// Reports a message to the app's operator. A copy of the text is kept with the report, so it can be reviewed even if deleted.
    public func reportComment(_ comment: TaskComment, reporterID: String, reason: String, owner: String) async throws {
        guard UUID(uuidString: comment.id) != nil, UUID(uuidString: reporterID) != nil else { throw BackendError.invalidResponse }
        let body: JSONValue = .object(["reporter_id": .string(reporterID), "comment_id": .string(comment.id), "reported_member_id": .string(comment.authorID),
                                       "body_snapshot": .string(String(comment.body.prefix(2000))), "reason": .string(String(reason.prefix(500)))])
        let (_, status) = try await authorized("/rest/v1/content_reports", method: "POST", expectedOwner: owner, body: body)
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// The members the signed-in member blocked.
    public func blockedMembers(owner: String) async throws -> [String] {
        let (data, status) = try await authorized("/rest/v1/member_blocks", expectedOwner: owner, query: [.init(name: "select", value: "blocked_id")])
        guard status == 200 else { throw BackendError.server(status) }
        return try json(data).arrayValue.compactMap { $0["blocked_id"].stringValue }
    }
    /// Blocks (or unblocks) a member: their messages are hidden and send no notifications to the blocker.
    public func setBlocked(_ memberID: String, blocked: Bool, blockerID: String, owner: String) async throws {
        guard UUID(uuidString: memberID) != nil, UUID(uuidString: blockerID) != nil else { throw BackendError.invalidResponse }
        let status: Int
        if blocked {
            (_, status) = try await authorized("/rest/v1/member_blocks", method: "POST", expectedOwner: owner,
                                               body: .object(["blocker_id": .string(blockerID), "blocked_id": .string(memberID)]))
            if status == 409 { return }   // already blocked
        } else {
            (_, status) = try await authorized("/rest/v1/member_blocks", method: "DELETE", expectedOwner: owner,
                                               query: [.init(name: "blocker_id", value: "eq.\(blockerID)"), .init(name: "blocked_id", value: "eq.\(memberID)")])
        }
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// Deletes the signed-in member's account and personal data on the server, then forgets the sign-in on this device.
    public func deleteAccount(owner: String) async throws {
        let (_, status) = try await authorized("/functions/v1/health-account", method: "POST", expectedOwner: owner,
                                               body: .object(["action": .string("delete_account"), "confirm": .string("DELETE")]))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        await signOut()
    }
    public func deleteTaskComment(id: String, owner: String) async throws {
        guard UUID(uuidString: id) != nil else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/rest/v1/task_comments", method: "DELETE", expectedOwner: owner, query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }

    // MARK: "Remind me" (task_reminders: the signed-in member's own reminders)
    public struct Reminder: Equatable, Sendable, Identifiable {
        public let id: String, taskID: String, remindAt: Date, repeatRule: String, beforeDueMinutes: Int?
        /// Whose reminder it is, "active" or "proposed" (suggested by `proposedBy`, waiting for `memberID` to approve).
        public let memberID: String, status: String, proposedBy: String?
    }
    /// Pending reminders of the signed-in member, oldest first.
    public func pendingReminders(owner: String) async throws -> [Reminder] {
        let (data, status) = try await authorized("/rest/v1/task_reminders", expectedOwner: owner,
                                                  query: [.init(name: "select", value: "id,task_id,member_id,status,proposed_by,remind_at,repeat,before_due_minutes"), .init(name: "sent_at", value: "is.null"), .init(name: "order", value: "remind_at.asc")])
        guard status == 200 else { throw BackendError.server(status) }
        return try json(data).arrayValue.compactMap { row in
            guard let id = row["id"].stringValue, let task = row["task_id"].stringValue, let at = Self.parseTimestamp(row["remind_at"].stringValue) else { return nil }
            return Reminder(id: id, taskID: task, remindAt: at, repeatRule: row["repeat"].stringValue ?? "none", beforeDueMinutes: row["before_due_minutes"].doubleValue.map { Int($0) },
                            memberID: row["member_id"].stringValue ?? "", status: row["status"].stringValue ?? "active", proposedBy: row["proposed_by"].stringValue)
        }
    }
    /// Adds a reminder: at a time (repeat "none", "daily" or "weekly"), or `beforeDueMinutes` before the task's due date.
    /// `forMemberID`: suggest it to another member instead; it waits for them to approve it. With `direct` (the household
    /// admin only, checked by the server) it is set for them at once.
    public func addReminder(taskID: String, memberID: String, at date: Date, repeatRule: String = "none", beforeDueMinutes: Int? = nil, forMemberID: String? = nil, direct: Bool = false, owner: String) async throws {
        guard UUID(uuidString: taskID) != nil, UUID(uuidString: memberID) != nil, ["none", "daily", "weekly"].contains(repeatRule) else { throw BackendError.invalidResponse }
        let target = forMemberID ?? memberID
        guard UUID(uuidString: target) != nil else { throw BackendError.invalidResponse }
        var body: [String: JSONValue] = ["task_id": .string(taskID), "member_id": .string(target), "remind_at": .string(ISO8601DateFormatter().string(from: date)), "repeat": .string(repeatRule)]
        if target != memberID { body["status"] = .string(direct ? "active" : "proposed"); body["proposed_by"] = .string(memberID) }
        if let beforeDueMinutes { body["before_due_minutes"] = .number(Double(beforeDueMinutes)) }
        let (_, status) = try await authorized("/rest/v1/task_reminders", method: "POST", expectedOwner: owner, body: .object(body))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// Approves a reminder someone suggested to me.
    public func approveReminder(id: String, owner: String) async throws {
        guard UUID(uuidString: id) != nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/task_reminders", method: "PATCH", expectedOwner: owner, body: .object(["status": .string("active")]), query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        guard !(try json(data).arrayValue.isEmpty) else { throw BackendError.conflict }
    }
    public func deleteReminder(id: String, owner: String) async throws {
        guard UUID(uuidString: id) != nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/task_reminders", method: "DELETE", expectedOwner: owner, query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        // Row security refuses silently (a reminder the admin set): nothing came back, nothing was removed.
        if !data.isEmpty, case .array(let rows) = try json(data), rows.isEmpty { throw BackendError.conflict }
    }
    // MARK: Calendar event reminders (event_reminders: the signed-in member's own, one per event)
    /// Minutes before the start of each event the signed-in member asked to be reminded of, by event id.
    public func eventReminders(owner: String) async throws -> [String: Int] {
        let (data, status) = try await authorized("/rest/v1/event_reminders", expectedOwner: owner, query: [.init(name: "select", value: "event_id,minutes_before")])
        guard status == 200 else { throw BackendError.server(status) }
        var result: [String: Int] = [:]
        for row in try json(data).arrayValue {
            if let event = row["event_id"].stringValue { result[event] = Int(row["minutes_before"].doubleValue ?? 0) }
        }
        return result
    }
    /// Sets (or with nil removes) my reminder for an event; the server works out when to send it.
    public func setEventReminder(eventID: String, memberID: String, minutesBefore: Int?, owner: String) async throws {
        guard UUID(uuidString: eventID) != nil, UUID(uuidString: memberID) != nil else { throw BackendError.invalidResponse }
        if let minutesBefore { guard (0...43200).contains(minutesBefore) else { throw BackendError.invalidResponse } }
        let (_, deleted) = try await authorized("/rest/v1/event_reminders", method: "DELETE", expectedOwner: owner,
                                                query: [.init(name: "event_id", value: "eq.\(eventID)"), .init(name: "member_id", value: "eq.\(memberID)")])
        guard (200..<300).contains(deleted) else { throw BackendError.server(deleted) }
        guard let minutesBefore else { return }
        let (_, status) = try await authorized("/rest/v1/event_reminders", method: "POST", expectedOwner: owner,
                                               body: .object(["event_id": .string(eventID), "member_id": .string(memberID), "minutes_before": .number(Double(minutesBefore))]))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    static func parseTimestamp(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    // MARK: Attachments (private `attachments` bucket; paths are `<parentId>/<uuid>-<name>`)
    private static func safeAttachmentPath(_ path: String) -> Bool {
        path.count <= 300 && !path.contains("..") && !path.hasPrefix("/") && path.split(separator: "/").count == 2 &&
            path.unicodeScalars.allSatisfy { $0.value > 31 && $0.value != 127 && !"\\?#%".unicodeScalars.contains($0) }
    }
    public func uploadAttachment(_ data: Data, path: String, mimeType: String, owner: String) async throws {
        guard !data.isEmpty, data.count <= 25 * 1024 * 1024, Self.safeAttachmentPath(path), mimeType.count <= 100, !mimeType.contains("\n") else { throw BackendError.invalidResponse }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let (_, status) = try await authorized("/storage/v1/object/attachments/\(encoded)", method: "POST", expectedOwner: owner, binary: (data, mimeType))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// A short-lived signed https URL for viewing an attachment.
    public func signedAttachmentURL(path: String, owner: String) async throws -> URL {
        guard Self.safeAttachmentPath(path) else { throw BackendError.invalidResponse }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        let (data, status) = try await authorized("/storage/v1/object/sign/attachments/\(encoded)", method: "POST", expectedOwner: owner, body: .object(["expiresIn": .number(3600)]))
        guard status == 200, let signed = try json(data)["signedURL"].stringValue, signed.hasPrefix("/object/sign/attachments/"),
              let url = URL(string: "/storage/v1" + signed, relativeTo: root)?.absoluteURL, url.scheme == "https", url.host == root.host else { throw BackendError.invalidResponse }
        return url
    }
    /// Removes the stored file and then the attachment row.
    public func deleteAttachment(id: String, path: String, owner: String) async throws {
        guard UUID(uuidString: id) != nil, Self.safeAttachmentPath(path) else { throw BackendError.invalidResponse }
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        _ = try await authorized("/storage/v1/object/attachments/\(encoded)", method: "DELETE", expectedOwner: owner)
        let (_, status) = try await authorized("/rest/v1/attachments", method: "DELETE", expectedOwner: owner, query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// Updates the member's own profile fields (name, emoji, color, photo). Nothing else on `members` is writable.
    public func updateMemberProfile(id: String, owner: String, fields: [String: JSONValue]) async throws {
        let allowed: Set<String> = ["display_name", "avatar_emoji", "color", "avatar_photo_url"]
        guard UUID(uuidString: id) != nil, !fields.isEmpty, Set(fields.keys).isSubset(of: allowed) else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/members", method: "PATCH", expectedOwner: owner, body: .object(fields), query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        _ = data
    }
    /// Uploads a prepared JPEG profile photo to the public avatars bucket and returns its public https URL.
    public func uploadAvatar(_ jpeg: Data, memberID: String, owner: String) async throws -> String {
        guard UUID(uuidString: memberID) != nil, !jpeg.isEmpty, jpeg.count <= 2_097_152, jpeg.starts(with: [0xFF, 0xD8, 0xFF]) else { throw BackendError.invalidResponse }
        let path = "\(memberID.lowercased())/\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        let (_, status) = try await authorized("/storage/v1/object/avatars/\(path)", method: "POST", expectedOwner: owner, binary: (jpeg, "image/jpeg"))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        guard let url = URL(string: "/storage/v1/object/public/avatars/\(path)", relativeTo: root)?.absoluteURL, url.scheme == "https", url.host == root.host else { throw BackendError.invalidResponse }
        return url.absoluteString
    }
    /// Who is signed in where (admin only): member id → the clients ("ios", "web") with a live sign-in.
    public func signInStatus(owner: String) async throws -> [String: Set<String>] {
        let (data, status) = try await authorized("/functions/v1/health-account", method: "POST", expectedOwner: owner, body: .object(["action": .string("sign_in_status")]))
        if status == 403 { throw BackendError.forbidden }
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        var result: [String: Set<String>] = [:]
        for row in try json(data)["signIns"].arrayValue {
            if let member = row["member_id"].stringValue, let platform = row["platform"].stringValue { result[member, default: []].insert(platform) }
        }
        return result
    }
    /// Ends every sign-in of a member on all devices (admin only), so the code can be used again.
    public func disconnectMember(_ memberID: String, owner: String) async throws {
        guard UUID(uuidString: memberID) != nil else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/functions/v1/health-account", method: "POST", expectedOwner: owner,
                                               body: .object(["action": .string("disconnect"), "memberId": .string(memberID.lowercased())]))
        if status == 403 { throw BackendError.forbidden }
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// Registers a new household member with a 4-digit PIN (edge function `health-account`, action `register`). A PIN that is already used throws `.conflict`.
    public func registerMember(name: String, pin: String, emoji: String, color: String, owner: String) async throws -> JSONValue {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 60, pin.count == 4, pin.allSatisfy({ $0.isASCII && $0.isNumber }), emoji.count <= 8, color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/functions/v1/health-account", method: "POST", expectedOwner: owner,
                                                  body: .object(["action": .string("register"), "name": .string(clean), "pin": .string(pin), "emoji": .string(emoji), "color": .string(color)]))
        if status == 400, (try? json(data))?["error"].stringValue == "pin_taken" { throw BackendError.conflict }
        if status == 403, (try? json(data))?["error"].stringValue == "admin_only" { throw BackendError.forbidden }
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        let member = try json(data)["member"]
        guard member["id"].stringValue != nil else { throw BackendError.invalidResponse }
        return member
    }
    /// Posts a household broadcast message (an `activity_log` row, which also triggers the web app's push notifications).
    public func sendBroadcast(_ message: String, actorID: String?, owner: String) async throws {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 500, actorID.map({ UUID(uuidString: $0) != nil }) ?? true else { throw BackendError.invalidResponse }
        let body: JSONValue = .object(["entity_type": .string("broadcast"), "entity_id": .string(UUID().uuidString.lowercased()), "action": .string("message"), "actor_id": actorID.map { .string($0) } ?? .null, "summary": .string(text)])
        let (_, status) = try await authorized("/rest/v1/activity_log", method: "POST", expectedOwner: owner, body: body)
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    // MARK: Push notifications (APNs device registration and per-member preferences)
    /// Registers (or re-assigns) this installation's APNs token for the signed-in member. `sandbox` is for Xcode debug builds.
    public func registerPushDevice(token: String, memberID: String, sandbox: Bool, owner: String) async throws {
        guard token.range(of: "^[0-9a-fA-F]{32,200}$", options: .regularExpression) != nil, UUID(uuidString: memberID) != nil else { throw BackendError.invalidResponse }
        let fields: JSONValue = .object(["member_id": .string(memberID), "environment": .string(sandbox ? "sandbox" : "production"), "updated_at": .string(ISO8601DateFormatter().string(from: Date()))])
        let (data, status) = try await authorized("/rest/v1/apns_devices", method: "PATCH", expectedOwner: owner, body: fields, query: [.init(name: "token", value: "eq.\(token.lowercased())")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        if try json(data).arrayValue.isEmpty {
            var insert = fields; if case .object(var f) = insert { f["token"] = .string(token.lowercased()); insert = .object(f) }
            let (_, created) = try await authorized("/rest/v1/apns_devices", method: "POST", expectedOwner: owner, body: insert)
            guard (200..<300).contains(created) else { throw BackendError.server(created) }
        }
    }
    public func unregisterPushDevice(token: String, owner: String) async throws {
        guard token.range(of: "^[0-9a-fA-F]{32,200}$", options: .regularExpression) != nil else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/rest/v1/apns_devices", method: "DELETE", expectedOwner: owner, query: [.init(name: "token", value: "eq.\(token.lowercased())")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    public static let notificationPrefKeys: Set<String> = ["on_create", "on_complete", "on_assigned_me", "on_shopping", "on_delete", "on_broadcast", "muted"]
    /// The member's notification preferences, or nil if they never changed any (everything defaults to on).
    public func notificationPrefs(memberID: String, owner: String) async throws -> JSONValue? {
        guard UUID(uuidString: memberID) != nil else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/notification_prefs", expectedOwner: owner, query: [.init(name: "select", value: Self.notificationPrefKeys.sorted().joined(separator: ",")), .init(name: "member_id", value: "eq.\(memberID)")])
        guard status == 200 else { throw BackendError.server(status) }
        return try json(data).arrayValue.first
    }
    public func saveNotificationPrefs(memberID: String, prefs: [String: Bool], owner: String) async throws {
        guard UUID(uuidString: memberID) != nil, !prefs.isEmpty, Set(prefs.keys).isSubset(of: Self.notificationPrefKeys) else { throw BackendError.invalidResponse }
        var fields: [String: JSONValue] = prefs.mapValues { .bool($0) }
        fields["updated_at"] = .string(ISO8601DateFormatter().string(from: Date()))
        let (data, status) = try await authorized("/rest/v1/notification_prefs", method: "PATCH", expectedOwner: owner, body: .object(fields), query: [.init(name: "member_id", value: "eq.\(memberID)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        if try json(data).arrayValue.isEmpty {
            fields["member_id"] = .string(memberID)
            let (_, created) = try await authorized("/rest/v1/notification_prefs", method: "POST", expectedOwner: owner, body: .object(fields))
            guard (200..<300).contains(created) else { throw BackendError.server(created) }
        }
    }
    /// Supermarket mode's learned departments and walking order for one list, shared by the household.
    public func saveShoppingAisles(sectionID: String, data: JSONValue, memberID: String, owner: String) async throws {
        guard UUID(uuidString: sectionID) != nil else { throw BackendError.invalidResponse }
        let body: JSONValue = .object(["section_id": .string(sectionID), "data": data, "updated_by": .string(memberID), "updated_at": .string(ISO8601DateFormatter().string(from: Date()))])
        let (_, status) = try await authorized("/rest/v1/shopping_aisles", method: "POST", expectedOwner: owner, body: body,
                                               query: [.init(name: "on_conflict", value: "section_id")], prefer: "resolution=merge-duplicates,return=minimal")
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    public func deleteGiftIdea(id: String, owner: String) async throws {
        guard UUID(uuidString: id) != nil else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/rest/v1/gift_ideas", method: "DELETE", expectedOwner: owner, query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// A view-only link to one list for someone without an account; returns its secret token.
    public func createGuestLink(sectionID: String, days: Int, owner: String) async throws -> String {
        let (data, status) = try await authorized("/rest/v1/rpc/create_guest_link", method: "POST", expectedOwner: owner,
                                                  body: .object(["p_section": .string(sectionID), "p_days": .number(Double(days))]))
        guard status == 200 else { throw BackendError.server(status) }
        guard let token = try json(data).stringValue, token.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { throw BackendError.invalidResponse }
        return token
    }
    public func revokeGuestLink(id: String, owner: String) async throws {
        guard UUID(uuidString: id) != nil else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/rest/v1/guest_links", method: "PATCH", expectedOwner: owner,
                                               body: .object(["revoked_at": .string(ISO8601DateFormatter().string(from: Date()))]), query: [.init(name: "id", value: "eq.\(id)")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }
    /// Whether the signed-in member is the household admin (admin-only actions such as messages to the whole house).
    public func isAppAdmin(owner: String) async throws -> Bool {
        let (data, status) = try await authorized("/rest/v1/rpc/is_app_admin", method: "POST", expectedOwner: owner, body: .object([:]))
        guard status == 200 else { throw BackendError.server(status) }
        guard case .bool(let admin) = try json(data) else { throw BackendError.invalidResponse }
        return admin
    }
    /// The household's calendar feed key (readable by signed-in members only).
    public func calendarFeedKey(owner: String) async throws -> String {
        let (data, status) = try await authorized("/rest/v1/rpc/calendar_feed_key", method: "POST", expectedOwner: owner, body: .object([:]))
        guard status == 200 else { throw BackendError.server(status) }
        guard let key = try json(data).stringValue, key.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else { throw BackendError.invalidResponse }
        return key
    }
    /// Read-only RPCs that return rows (allow-listed).
    public func rpcRows(_ name: String, owner: String, args: [String: JSONValue]) async throws -> [JSONValue] {
        guard Self.readRPCs.contains(name) else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/rest/v1/rpc/\(name)", method: "POST", expectedOwner: owner, body: .object(args))
        guard status == 200 else { throw BackendError.server(status) }
        return try json(data).arrayValue
    }
    public func householdRPC(_ name: String, owner: String, args: [String: JSONValue]) async throws {
        guard Self.householdRPCs.contains(name) else { throw BackendError.invalidResponse }
        let (_, status) = try await authorized("/rest/v1/rpc/\(name)", method: "POST", expectedOwner: owner, body: .object(args))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
    }

    public static let writableTables: Set<String> = ["meals", "water_logs", "weight_logs", "body_measurements", "nutrition_goals", "health_profiles", "personal_foods", "recipes", "workout_plans", "workout_sessions"]
    private static let readableTables = writableTables
    private static let functions: Set<String> = ["food-lookup", "nutrition-analyze", "wellness-ai", "wellness-chat", "wellness-training", "assistant"]

    /// Inserts (existing == nil) or updates with optimistic versioning, exactly like the web store.
    @discardableResult
    public func save(table: String, owner: String, payload: JSONValue, existing: HealthRow? = nil, id: String? = nil) async throws -> HealthRow {
        guard Self.writableTables.contains(table) else { throw BackendError.invalidResponse }
        let mutation = UUID().uuidString.lowercased()
        let data: Data, status: Int
        if let existing {
            guard existing.owner_user_id == owner, UUID(uuidString: existing.id) != nil else { throw BackendError.invalidResponse }
            let body: JSONValue = .object(["data": payload, "version": .number(Double(existing.version + 1)), "last_mutation_id": .string(mutation)])
            (data, status) = try await authorized("/rest/v1/\(table)", method: "PATCH", expectedOwner: owner, body: body,
                query: [.init(name: "id", value: "eq.\(existing.id)"), .init(name: "owner_user_id", value: "eq.\(owner)"), .init(name: "version", value: "eq.\(existing.version)")])
        } else {
            let rowID = (id ?? UUID().uuidString).lowercased()
            guard UUID(uuidString: rowID) != nil else { throw BackendError.invalidResponse }
            let body: JSONValue = .object(["id": .string(rowID), "owner_user_id": .string(owner), "data": payload, "last_mutation_id": .string(mutation)])
            (data, status) = try await authorized("/rest/v1/\(table)", method: "POST", expectedOwner: owner, body: body)
        }
        if status == 409 { throw BackendError.conflict }
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        let saved = try JSONDecoder().decode([HealthRow].self, from: data)
        guard saved.count == 1, saved[0].owner_user_id == owner else { throw BackendError.conflict }
        return saved[0]
    }

    /// Soft delete (sets deleted_at) guarded by the row version, so a concurrent edit is never lost.
    public func softDelete(table: String, row: HealthRow, owner: String) async throws {
        guard Self.writableTables.contains(table), row.owner_user_id == owner, UUID(uuidString: row.id) != nil else { throw BackendError.invalidResponse }
        let body: JSONValue = .object(["deleted_at": .string(ISO8601DateFormatter().string(from: Date())), "version": .number(Double(row.version + 1)), "last_mutation_id": .string(UUID().uuidString.lowercased())])
        let (data, status) = try await authorized("/rest/v1/\(table)", method: "PATCH", expectedOwner: owner, body: body,
            query: [.init(name: "id", value: "eq.\(row.id)"), .init(name: "owner_user_id", value: "eq.\(owner)"), .init(name: "version", value: "eq.\(row.version)"), .init(name: "deleted_at", value: "is.null")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        guard try json(data).arrayValue.count == 1 else { throw BackendError.conflict }
    }

    /// Calls one of the existing Supabase edge functions the web app uses.
    public func invoke(_ function: String, body: JSONValue, owner: String) async throws -> JSONValue {
        guard Self.functions.contains(function) else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/functions/v1/\(function)", method: "POST", expectedOwner: owner, body: body)
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        let result = try json(data)
        if result["error"] != .null { throw BackendError.invalidResponse }
        return result
    }

    public func rows(table: String, owner: String, extra: [URLQueryItem] = [], includeDeleted: Bool = false) async throws -> [HealthRow] {
        guard Self.readableTables.contains(table) else { throw BackendError.invalidResponse }
        var rows: [HealthRow] = [], offset = 0
        while true {
            let query: [URLQueryItem] = [.init(name: "select", value: "*"), .init(name: "owner_user_id", value: "eq.\(owner)"), .init(name: "order", value: "id.asc"), .init(name: "limit", value: "500"), .init(name: "offset", value: String(offset))] + (includeDeleted ? [] : [.init(name: "deleted_at", value: "is.null")]) + extra
            let (data, status) = try await authorized("/rest/v1/\(table)", expectedOwner: owner, query: query)
            guard status == 200 else { throw BackendError.server(status) }
            let batch = try JSONDecoder().decode([HealthRow].self, from: data)
            guard batch.allSatisfy({ $0.owner_user_id == owner }) else { throw BackendError.sessionChanged }
            rows += batch
            if batch.count < 500 { return rows }
            offset += 500; guard offset < 10_000 else { throw BackendError.invalidResponse }
        }
    }
    public func insertImportedWorkout(id: String, owner: String, payload: JSONValue) async throws {
        guard UUID(uuidString: id) != nil else { throw BackendError.invalidResponse }
        let body: JSONValue = .object(["id": .string(id), "owner_user_id": .string(owner), "data": payload, "last_mutation_id": .string(id)])
        let (_, status) = try await authorized("/rest/v1/workout_sessions", method: "POST", expectedOwner: owner, body: body)
        if status == 409 {
            let existing = try await rows(table: "workout_sessions", owner: owner, extra: [.init(name: "id", value: "eq.\(id)")], includeDeleted: true)
            guard existing.count == 1, existing[0].data["appleHealth"]["uuid"] == payload["appleHealth"]["uuid"] else { throw BackendError.conflict }
            if existing[0].deleted_at != nil {
                // An explicit re-import restores the same row; it never overwrites edited data.
                let (restored, restoreStatus) = try await authorized("/rest/v1/workout_sessions", method: "PATCH", expectedOwner: owner,
                    body: .object(["deleted_at": .null, "last_mutation_id": .string(UUID().uuidString.lowercased())]),
                    query: [.init(name: "id", value: "eq.\(id)"), .init(name: "owner_user_id", value: "eq.\(owner)"), .init(name: "version", value: "eq.\(existing[0].version)")])
                guard (200..<300).contains(restoreStatus), try json(restored).arrayValue.count == 1 else { throw BackendError.conflict }
            }
        } else if !(200..<300).contains(status) { throw BackendError.server(status) }
    }
    public func removeImportedWorkout(_ row: HealthRow, owner: String) async throws {
        guard row.owner_user_id == owner, UUID(uuidString: row.id) != nil,
              let source = row.data["appleHealth"]["uuid"].stringValue, UUID(uuidString: source) != nil else { throw BackendError.invalidResponse }
        let date = ISO8601DateFormatter().string(from: Date())
        let body: JSONValue = .object(["deleted_at": .string(date), "last_mutation_id": .string(UUID().uuidString.lowercased())])
        let (data, status) = try await authorized("/rest/v1/workout_sessions", method: "PATCH", expectedOwner: owner, body: body,
            query: [.init(name: "id", value: "eq.\(row.id)"), .init(name: "owner_user_id", value: "eq.\(owner)"), .init(name: "version", value: "eq.\(row.version)"), .init(name: "deleted_at", value: "is.null")])
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        guard try json(data).arrayValue.count == 1 else { throw BackendError.conflict }
    }
    /// Uploads a prepared JPEG to the private health-images bucket under the owner's folder and returns its path.
    public func uploadImage(_ jpeg: Data, owner: String) async throws -> String {
        guard !jpeg.isEmpty, jpeg.count <= 5_242_880, jpeg.starts(with: [0xFF, 0xD8, 0xFF]) else { throw BackendError.invalidResponse }
        let path = "\(owner)/\(UUID().uuidString.lowercased()).jpg"
        let (_, status) = try await authorized("/storage/v1/object/health-images/\(path)", method: "POST", expectedOwner: owner, binary: (jpeg, "image/jpeg"))
        guard (200..<300).contains(status) else { throw BackendError.server(status) }
        return path
    }

    public func imageData(path: String, owner: String) async throws -> Data {
        guard path.count <= 500, path.hasPrefix(owner + "/"), !path.contains(".."),
              path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_/ .".contains($0)) }) else { throw BackendError.invalidResponse }
        let (data, status) = try await authorized("/storage/v1/object/sign/health-images/\(path)", method: "POST", expectedOwner: owner, body: .object(["expiresIn": .number(60)]))
        guard status == 200, let signed = try json(data)["signedURL"].stringValue,
              signed.hasPrefix("/object/sign/health-images/"), let url = URL(string: "/storage/v1" + signed, relativeTo: root)?.absoluteURL,
              url.scheme == "https", url.host == root.host else { throw BackendError.invalidResponse }
        let (image, response) = try await network.data(from: url)
        guard current?.owner == owner else { throw BackendError.sessionChanged }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.mimeType?.hasPrefix("image/") == true, image.count <= 8 * 1024 * 1024 else { throw BackendError.invalidResponse }
        return image
    }
    public func signOut() async {
        let old = current; generation += 1; refreshTask?.cancel(); refreshTask = nil; refreshAttempt = nil; current = nil
        try? vault.clear()
        if let old { _ = try? await raw("/auth/v1/logout", method: "POST", token: old.accessToken, query: [.init(name: "scope", value: "local")]) }
    }
}
