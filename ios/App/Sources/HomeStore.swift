import Foundation
import Combine
import WellnessCore

/// Household data (shared with the web app). Reads through the signed-in member's session; every write is
/// optimistic and rolled back if the server rejects it.
@MainActor
final class HomeStore: ObservableObject {
    /// Set by the home screen's wellness card; the root shell switches to the health tab and clears it.
    @Published var openHealthRequested = false
    @Published var attachments: [HAttachment] = []
    @Published var sections: [HSection] = []
    @Published var tasks: [HTask] = [] { didSet { tasksBySection = Dictionary(grouping: tasks, by: \.sectionID).mapValues { $0.sorted { $0.position < $1.position } } } }
    /// `tasks` grouped and sorted once per change (rows ask for their category's tasks on every render).
    private var tasksBySection: [String: [HTask]] = [:]
    @Published var chores: [HChore] = []
    @Published var events: [HEvent] = []
    @Published var members: [HMember] = []
    /// Boards I am on (my personal board and categories shared with some of us), with their members.
    @Published var boards: [HBoard] = []
    @Published private(set) var loading = false
    @Published var error: String?
    @Published var selectedSectionID: String?
    @Published var activity: [HActivity] = []
    /// Tasks and categories deleted in the last 30 days (History), newest first.
    @Published var recentlyDeleted: [HDeleted] = []
    @Published var suggestions: [HSuggestion] = []
    @Published var notes: [HPrivateNote] = []
    /// Supermarket mode's learned departments and store order, per shopping list (shared by the household).
    @Published private(set) var aisleMemories: [String: ShoppingAisles.Memory] = [:]
    /// Gift ideas (never the ones for me: the server hides those).
    @Published var gifts: [HGift] = []
    /// Changes made without a connection, waiting to be sent in order (persisted, so they survive the app closing).
    @Published private(set) var pendingWrites: [QueuedHouseholdWrite] = []
    /// Changes the server refused; shown so the person can retry or discard them.
    @Published private(set) var refusedWrites: [QueuedHouseholdWrite] = []
    private(set) weak var app: AppStore?
    private var revision = 0
    private var flushing = false
    private var realtime: HouseholdRealtime?
    private let queueFile = HouseholdFile<[QueuedHouseholdWrite]>(name: "household-write-queue.json")
    private let refusedFile = HouseholdFile<[QueuedHouseholdWrite]>(name: "household-refused-writes.json")
    private let snapshotFile = HouseholdFile<HouseholdSnapshot>(name: "household-snapshot.json")
    func bind(_ app: AppStore) {
        self.app = app
        pendingWrites = queueFile.load() ?? []; refusedWrites = refusedFile.load() ?? []
    }

    var me: HMember? { members.first { $0.id == app?.session?.member } }
    var timeZone: TimeZone { app?.timeZone ?? .current }
    /// Categories as shown on the home screen: their own order, with the ones that have nothing open moved to the end.
    var displaySections: [HSection] {
        let empty = Set(sections.filter { section in
            switch section.kind {
            case "chores": return !chores.contains { $0.sectionID == section.id }
            case "info", "documents", "renewals": return !tasks.contains { $0.sectionID == section.id }
            default: return !tasks.contains { $0.sectionID == section.id && !$0.isCompleted }
            }
        }.map(\.id))
        return sections.filter { !empty.contains($0.id) } + sections.filter { empty.contains($0.id) }
    }
    var currentSection: HSection? { sections.first { $0.id == selectedSectionID } ?? sections.first }
    func member(_ id: String?) -> HMember? { id.flatMap { id in members.first { $0.id == id } } }
    func tasks(in section: String) -> [HTask] { tasksBySection[section] ?? [] }
    func chores(in section: String) -> [HChore] { chores.filter { $0.sectionID == section }.sorted { ($0.nextDue ?? .distantFuture) < ($1.nextDue ?? .distantFuture) } }

    // MARK: Loading
    /// Background refresh: only against the real backend, and never while a write is in flight (it would flicker optimistic rows).
    private static let loadFailedMessage = "לא הצלחנו לטעון את נתוני הבית. אפשר למשוך לרענון."
    func refreshIfLive() async {
        guard app?.backend != nil else { return }
        // A load already running read the server before this change: read again when it ends instead of dropping it.
        if loading { refreshAgain = true; return }
        await refresh()
    }
    private var refreshAgain = false
    /// Admin status does not change while signed in: asked once per session.
    private var adminChecked = false
    /// `userInitiated`: the person pulled to refresh, so a failure is always reported. Automatic refreshes (realtime,
    /// polling, coming back to the app) retry once and stay quiet while household data is already on screen.
    func refresh(userInitiated: Bool = false) async {
        guard let app, let owner = app.session?.owner else { return }
        if app.backend == nil, app.session?.accessToken == "ui-test" { loadFixtures(); return }
        guard let backend = app.backend else { return }
        if sections.isEmpty, tasks.isEmpty { loadSnapshot(owner: owner) }   // open with the last known data, even offline
        await flushPendingWrites()                                          // queued changes go out before the fresh read
        revision += 1; let request = revision; loading = true; refreshAgain = false
        defer { if request == revision { loading = false } }
        await load(request: request, owner: owner, backend: backend, app: app, userInitiated: userInitiated)
        if refreshAgain, request == revision, app.session?.owner == owner {
            refreshAgain = false; loading = false
            await refresh()
        }
    }
    private func load(request: Int, owner: String, backend: Backend, app: AppStore, userInitiated: Bool) async {
        do {
            async let s = backend.householdRows(table: "sections", owner: owner, order: "position.asc")
            async let t = backend.householdRows(table: "tasks", owner: owner, order: "position.asc")
            async let c = backend.householdRows(table: "chores", owner: owner, order: "next_due_at.asc")
            async let e = backend.householdRows(table: "family_events", owner: owner, order: "event_date.asc")
            async let m = backend.householdRows(table: "members", owner: owner, columns: "id,display_name,avatar_emoji,color,avatar_photo_url", order: "display_name.asc")
            async let sg = backend.householdRows(table: "ai_suggestions", owner: owner, filters: [.init(name: "status", value: "eq.open")], order: "created_at.desc", limit: 20, singlePage: true)
            async let pn = backend.householdRows(table: "ai_private_messages", owner: owner, filters: [.init(name: "member_id", value: "eq.\(app.session?.member ?? "")"), .init(name: "read_at", value: "is.null")], order: "created_at.desc", limit: 20, singlePage: true)
            // Everything at once: the secondary reads are quiet on failure and do not hold up the main ones.
            async let f = backend.householdRows(table: "attachments", owner: owner, order: "created_at.asc")
            async let boardRows = backend.householdRows(table: "boards", owner: owner, columns: "id,personal_member_id")
            async let boardMemberRows = backend.householdRows(table: "board_members", owner: owner, columns: "board_id,member_id")
            async let comments: Void = loadRecentComments()     // counts and unread marks; quiet on failure
            async let aisles: Void = loadAisles()
            async let giftIdeas: Void = loadGifts()
            let checkAdmin = !adminChecked
            async let admin: Bool? = checkAdmin ? (try? await backend.isAppAdmin(owner: owner)) : nil
            let result = try await (s, t, c, e, m)
            let assistant = (try? await (sg, pn)) ?? ([], [])
            let files = (try? await f) ?? []
            let boardsLoaded = try? await (boardRows, boardMemberRows)
            _ = await (comments, aisles, giftIdeas)
            let isAdminNow = await admin
            guard request == revision, app.session?.owner == owner else { return }
            snapshotFile.save(HouseholdSnapshot(owner: owner, sections: result.0, tasks: result.1, chores: result.2, events: result.3, members: result.4))
            sections = result.0.compactMap(HSection.init).sorted { $0.position < $1.position }
            tasks = result.1.compactMap(HTask.init); chores = result.2.compactMap(HChore.init)
            events = result.3.compactMap(HEvent.init); members = result.4.compactMap(HMember.init)
            if let boardsLoaded { boards = boardsLoaded.0.compactMap { HBoard($0, members: boardsLoaded.1) } }
            if let isAdminNow { isAdmin = isAdminNow; adminChecked = true }
            suggestions = assistant.0.compactMap(HSuggestion.init); notes = assistant.1.compactMap(HPrivateNote.init); attachments = files.compactMap(HAttachment.init)
            if selectedSectionID == nil || !sections.contains(where: { $0.id == selectedSectionID }) { selectedSectionID = sections.first?.id }
            // A successful load makes an earlier load error obsolete.
            if self.error == Self.loadFailedMessage { self.error = nil }
            await loadReminders()   // includes reminders other members suggested to me
        } catch is CancellationError {
            return   // cancelled (for example the pull to refresh was interrupted): not an error to show
        } catch {
            if request == revision, app.session?.owner == owner, await app.handleSessionLoss(error) { return }
            guard request == revision, app.session?.owner == owner else { return }
            if let urlError = error as? URLError, urlError.code == .cancelled { return }
            let showingData = !sections.isEmpty
            if !userInitiated && showingData {
                // A blip while the app wakes up or the network switches: try once more in a moment, without alarming anyone.
                if !retryingQuietly {
                    retryingQuietly = true
                    try? await Task.sleep(for: .seconds(3))
                    retryingQuietly = false
                    if request == revision, app.session?.owner == owner { loading = false; await refresh() }
                }
                return
            }
            self.error = Self.loadFailedMessage
        }
    }
    private var retryingQuietly = false
    func reset() {
        revision += 1; isAdmin = false; adminChecked = false; refreshAgain = false; lastDeleted = nil; notice = nil; shoppingHistory = [:]; sections = []; tasks = []; chores = []; events = []; members = []; suggestions = []; notes = []; recentComments = []; blocked = []; aisleMemories = [:]; gifts = []; selectedSectionID = nil; error = nil
        stopRealtime(); realtime = nil; reminders = [:]; eventReminders = [:]
        snapshotFile.remove()   // household data does not stay on the phone after signing out
    }
    private func loadSnapshot(owner: String) {
        guard let cached = snapshotFile.load(), cached.owner == owner else { return }
        sections = cached.sections.compactMap(HSection.init).sorted { $0.position < $1.position }
        tasks = cached.tasks.compactMap(HTask.init); chores = cached.chores.compactMap(HChore.init)
        events = cached.events.compactMap(HEvent.init); members = cached.members.compactMap(HMember.init)
        if selectedSectionID == nil { selectedSectionID = sections.first?.id }
    }

    // MARK: Live updates (realtime channel; the poll in Shell is the fallback)
    var realtimeConnected: Bool { realtime?.isConnected ?? false }
    func startRealtime() {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return }
        if realtime == nil {
            realtime = HouseholdRealtime(root: backend.realtimeRoot, publicKey: backend.realtimePublicKey,
                                         tables: ["sections", "tasks", "chores", "chore_completions", "family_events", "attachments", "members", "task_comments", "task_reminders", "shopping_aisles", "gift_ideas"],
                                         token: { await backend.accessToken(owner: owner) },
                                         onChange: { [weak self] changes in Task { @MainActor in await self?.applyLive(changes) } })
        }
        realtime?.start()
    }
    func stopRealtime() { realtime?.stop() }

    // MARK: Supermarket mode memory (shared)
    func aisleMemory(for sectionID: String) -> ShoppingAisles.Memory {
        if let shared = aisleMemories[sectionID] { return shared }
        // Learned on this phone before it was shared.
        if let data = UserDefaults.standard.data(forKey: "shopping-aisles.\(sectionID)"),
           let local = try? JSONDecoder().decode(ShoppingAisles.Memory.self, from: data) { return local }
        return .init()
    }
    func saveAisleMemory(_ memory: ShoppingAisles.Memory, for sectionID: String) {
        guard aisleMemory(for: sectionID) != memory else { return }
        aisleMemories[sectionID] = memory
        if let data = try? JSONEncoder().encode(memory) { UserDefaults.standard.set(data, forKey: "shopping-aisles.\(sectionID)") }
        guard let app, let owner = app.session?.owner, let backend = app.backend, let me,
              let data = try? JSONEncoder().encode(memory), let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }
        Task { try? await backend.saveShoppingAisles(sectionID: sectionID, data: json, memberID: me.id, owner: owner) }
    }
    func loadAisles() async {
        guard let app, let owner = app.session?.owner, let backend = app.backend,
              let rows = try? await backend.householdRows(table: "shopping_aisles", owner: owner, columns: "section_id,data"), app.session?.owner == owner else { return }
        var loaded: [String: ShoppingAisles.Memory] = [:]
        for row in rows {
            guard let id = row["section_id"].stringValue, let data = try? JSONEncoder().encode(row["data"]),
                  let memory = try? JSONDecoder().decode(ShoppingAisles.Memory.self, from: data) else { continue }
            loaded[id] = memory
        }
        aisleMemories = loaded
    }

    // MARK: Gift ideas
    func loadGifts() async {
        guard let app, let owner = app.session?.owner, let backend = app.backend,
              let rows = try? await backend.householdRows(table: "gift_ideas", owner: owner, order: "created_at.asc"), app.session?.owner == owner else { return }
        gifts = rows.compactMap(HGift.init)
    }
    @discardableResult
    func addGift(title: String, forMember: String?, forName: String?, eventID: String?, price: Double?, url: String?) async -> Bool {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return false }
        var fields: [String: JSONValue] = ["id": .string(UUID().uuidString.lowercased()), "title": .string(title)]
        if let forMember { fields["for_member_id"] = .string(forMember) }
        if let forName, !forName.isEmpty { fields["for_name"] = .string(forName) }
        if let eventID { fields["event_id"] = .string(eventID) }
        if let price { fields["price"] = .number(price) }
        if let url, !url.isEmpty { fields["url"] = .string(url) }
        do {
            let row = try await backend.householdInsert(table: "gift_ideas", owner: owner, fields: fields)
            if let gift = HGift(row) { gifts.removeAll { $0.id == gift.id }; gifts.append(gift) }
            return true
        } catch { self.error = "לא הצלחנו לשמור את הרעיון. בדקו חיבור ונסו שוב."; return false }
    }
    func setGiftTaken(_ gift: HGift, _ taken: Bool) async {
        guard let app, let owner = app.session?.owner, let backend = app.backend, let me else { return }
        let old = gifts
        if let i = gifts.firstIndex(where: { $0.id == gift.id }) { gifts[i].takenBy = taken ? me.id : nil }
        do { _ = try await backend.householdUpdate(table: "gift_ideas", owner: owner, id: gift.id, fields: ["taken_by": taken ? .string(me.id) : .null]) }
        catch { gifts = old; self.error = "לא הצלחנו לעדכן. בדקו חיבור ונסו שוב." }
    }
    func deleteGift(_ gift: HGift) async {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return }
        let old = gifts
        gifts.removeAll { $0.id == gift.id }
        do { try await backend.deleteGiftIdea(id: gift.id, owner: owner) } catch { gifts = old; self.error = "לא הצלחנו למחוק. בדקו חיבור ונסו שוב." }
    }

    // MARK: Guest links
    func guestLink(for section: HSection, days: Int = 7) async -> URL? {
        guard let app, let owner = app.session?.owner, let backend = app.backend,
              let token = try? await backend.createGuestLink(sectionID: section.id, days: days, owner: owner) else { return nil }
        return URL(string: "https://smart-home-kh-home.vercel.app/g/\(token)")
    }
    nonisolated static func guestURL(token: String) -> URL? { URL(string: "https://smart-home-kh-home.vercel.app/g/\(token)") }
    /// The list's links that still work (not revoked, not expired), newest first.
    func guestLinks(for section: HSection) async -> [HGuestLink] {
        guard let app, let owner = app.session?.owner, let backend = app.backend,
              let rows = try? await backend.householdRows(table: "guest_links", owner: owner, columns: "id,token,expires_at,revoked_at,created_at",
                                                          filters: [.init(name: "section_id", value: "eq.\(section.id)"), .init(name: "revoked_at", value: "is.null")],
                                                          order: "created_at.desc") else { return [] }
        return rows.compactMap(HGuestLink.init).filter { $0.expiresAt > Date() }
    }
    func revokeGuestLink(_ link: HGuestLink) async -> Bool {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return false }
        do { try await backend.revokeGuestLink(id: link.id, owner: owner); return true }
        catch { self.error = "לא הצלחנו לבטל את הקישור. בדקו חיבור ונסו שוב."; return false }
    }
    /// Applies what changed instead of reading the whole household again. Rows in tables kept elsewhere reload only
    /// their own part; a batch the channel could not describe (nil) falls back to a full read.
    private func applyLive(_ changes: [RealtimeChange]?) async {
        liveChanges += 1
        guard let changes, !loading else { await refreshIfLive(); return }
        let tables = Set(changes.map(\.table))
        func of(_ table: String) -> [RealtimeChange] { changes.filter { $0.table == table } }
        if tables.contains("sections") {
            sections = RealtimeDelta.apply(of("sections"), to: sections, id: \.id, make: HSection.init).sorted { $0.position < $1.position }
            if selectedSectionID == nil || !sections.contains(where: { $0.id == selectedSectionID }) { selectedSectionID = sections.first?.id }
        }
        // A new due date re-arms the reminders on the server: reload mine only then.
        let dueMoved = of("tasks").contains { change in
            guard change.kind == .update, let old = tasks.first(where: { $0.id == change.id }) else { return false }
            return old.dueAt != DateParsing.timestamp(change.record?["due_at"].stringValue)
        }
        if tables.contains("tasks") { tasks = RealtimeDelta.apply(of("tasks"), to: tasks, id: \.id, make: HTask.init) }
        if tables.contains("chores") { chores = RealtimeDelta.apply(of("chores"), to: chores, id: \.id, make: HChore.init) }
        if tables.contains("family_events") { events = RealtimeDelta.apply(of("family_events"), to: events, id: \.id, make: HEvent.init) }
        if tables.contains("members") { members = RealtimeDelta.apply(of("members"), to: members, id: \.id, make: HMember.init) }
        if tables.contains("attachments") { attachments = RealtimeDelta.apply(of("attachments"), to: attachments, id: \.id, make: HAttachment.init) }
        if tables.contains("shopping_aisles") { await loadAisles() }
        if tables.contains("gift_ideas") { gifts = RealtimeDelta.apply(of("gift_ideas"), to: gifts, id: \.id, make: HGift.init) }
        if tables.contains("chore_completions"), let app, let owner = app.session?.owner, let backend = app.backend,
           let rows = try? await backend.householdRows(table: "chores", owner: owner, order: "next_due_at.asc"), app.session?.owner == owner {
            chores = rows.compactMap(HChore.init)
        }
        if tables.contains("task_comments") { await loadRecentComments() }
        if tables.contains("task_reminders") || dueMoved { await loadReminders() }
    }

    // MARK: Offline queue
    enum WriteResult { case applied, queued, failed }
    /// Sends household writes in order. Without a connection they are kept (the optimistic change stays) and sent
    /// later; a write the server refuses rolls the change back and shows `failure`.
    @discardableResult
    private func write(_ failure: String, rollback: @escaping @MainActor () -> Void, _ writes: [HouseholdWrite]) async -> WriteResult {
        guard let app, let owner = app.session?.owner else { rollback(); return .failed }
        if app.backend == nil, app.session?.accessToken == "ui-test" { return .applied }
        guard let backend = app.backend else { rollback(); return .failed }
        // Something is already waiting: these must not overtake it.
        if pendingWrites.contains(where: { $0.owner == owner }) { enqueue(writes, owner: owner); return .queued }
        for (index, item) in writes.enumerated() {
            do { try await backend.perform(item, owner: owner) } catch {
                guard app.session?.owner == owner else { return .failed }
                switch HouseholdQueue.classify(error) {
                case .done: continue
                case .retry where (error as? BackendError) == BackendError.connection:
                    enqueue(Array(writes[index...]), owner: owner); return .queued
                default:
                    if await app.handleSessionLoss(error) { return .failed }
                    rollback(); self.error = failure; return .failed
                }
            }
        }
        return app.session?.owner == owner ? .applied : .failed
    }
    private func enqueue(_ writes: [HouseholdWrite], owner: String) {
        pendingWrites += writes.map { QueuedHouseholdWrite(owner: owner, write: $0) }
        queueFile.save(pendingWrites)
    }
    /// Sends what waited offline. Called before every refresh (start, foreground, connection back, live change).
    func flushPendingWrites() async {
        guard !flushing, let app, let owner = app.session?.owner, let backend = app.backend,
              pendingWrites.contains(where: { $0.owner == owner }) else { return }
        flushing = true; defer { flushing = false }
        while true {
            let batch = pendingWrites
            let result = await HouseholdQueue.flush(batch, owner: owner) { try await backend.perform($0, owner: owner) }
            guard app.session?.owner == owner else { return }
            let sent = Set(batch.map(\.id)), kept = Dictionary(uniqueKeysWithValues: result.pending.map { ($0.id, $0) })
            // Writes queued while this ran stay behind the ones that are still waiting.
            pendingWrites = pendingWrites.compactMap { item -> QueuedHouseholdWrite? in sent.contains(item.id) ? kept[item.id] : item }
            refusedWrites += result.refused
            queueFile.save(pendingWrites); refusedFile.save(refusedWrites)
            let stoppedOnRetry = result.pending.contains { $0.owner == owner }
            if stoppedOnRetry || !pendingWrites.contains(where: { $0.owner == owner && !sent.contains($0.id) }) { break }
        }
    }
    func retryRefused() async {
        guard !refusedWrites.isEmpty else { return }
        pendingWrites += refusedWrites.map { QueuedHouseholdWrite(owner: $0.owner, write: $0.write, createdAt: $0.createdAt) }
        refusedWrites = []; queueFile.save(pendingWrites); refusedFile.save(refusedWrites)
        await refresh()
    }
    func discardRefused() { refusedWrites = []; refusedFile.save(refusedWrites) }

    /// Bumped on every live change from another device, so an open task conversation reloads.
    @Published private(set) var liveChanges = 0

    // MARK: Task conversation
    // MARK: Conversations overview: counts on task rows, the inbox, unread marks
    /// Newest first, across every conversation.
    @Published var recentComments: [Backend.TaskComment] = []
    /// When this phone last opened each conversation ("t-<id>" / "s-<id>").
    @Published private var chatSeen: [String: Date] = (UserDefaults.standard.dictionary(forKey: "chat.seen.v1") as? [String: Date]) ?? [:]
    /// Messages from before the first time this ran are not "new".
    private let chatBaseline: Date = {
        if let saved = UserDefaults.standard.object(forKey: "chat.baseline.v1") as? Date { return saved }
        let now = Date(); UserDefaults.standard.set(now, forKey: "chat.baseline.v1"); return now
    }()
    struct ChatThread: Identifiable {
        let key: String; let taskID: String?; let sectionID: String?; let count: Int; let last: Backend.TaskComment; let unread: Bool
        var id: String { key }
    }
    private static func threadKey(_ c: Backend.TaskComment) -> String { c.taskID.map { "t-" + $0 } ?? "s-" + (c.sectionID ?? "") }
    var chatThreads: [ChatThread] {
        var grouped: [String: [Backend.TaskComment]] = [:]
        for c in recentComments { grouped[Self.threadKey(c), default: []].append(c) }
        return grouped.compactMap { key, list -> ChatThread? in
            guard let last = list.max(by: { $0.createdAt < $1.createdAt }) else { return nil }
            let seen = max(chatSeen[key] ?? .distantPast, chatBaseline)
            let unread = list.contains { $0.authorID != me?.id && $0.createdAt > seen }
            return ChatThread(key: key, taskID: last.taskID, sectionID: last.sectionID, count: list.count, last: last, unread: unread)
        }.sorted { $0.last.createdAt > $1.last.createdAt }
    }
    func chatThread(forTask id: String) -> ChatThread? { chatThreads.first { $0.taskID == id } }
    var unreadChats: Int { chatThreads.filter(\.unread).count }
    func markSeen(_ target: ChatTarget) {
        chatSeen[target.id] = Date()
        UserDefaults.standard.set(chatSeen, forKey: "chat.seen.v1")
    }
    /// The App Review demo and UI tests: messages kept on the phone, no server.
    var isDemo: Bool { app?.backend == nil && app?.session?.accessToken == "ui-test" }
    var demoComments: [Backend.TaskComment] = []
    func loadRecentComments() async {
        if isDemo { recentComments = demoComments.filter { !blocked.contains($0.authorID) }.sorted { $0.createdAt > $1.createdAt }; return }
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return }
        if let list = try? await backend.recentComments(owner: owner), app.session?.owner == owner { recentComments = list.filter { !blocked.contains($0.authorID) } }
        if let list = try? await backend.blockedMembers(owner: owner), app.session?.owner == owner { blocked = Set(list); recentComments.removeAll { blocked.contains($0.authorID) } }
    }

    // MARK: Safety: report and block

    /// Members the signed-in member blocked: their messages are hidden here and send them no notifications.
    @Published var blocked: Set<String> = []
    /// Reports a message to the app's operator. In the App Review demo (no server) it is accepted on the phone.
    func report(_ comment: Backend.TaskComment, reason: String) async -> Bool {
        guard let app, app.session != nil, let me else { return false }
        guard let owner = app.session?.owner, let backend = app.backend else { return true }
        do { try await backend.reportComment(comment, reporterID: me.id, reason: reason, owner: owner); return true }
        catch { self.error = "הדיווח לא נשלח. נסה שוב בעוד רגע."; return false }
    }
    func setBlocked(_ memberID: String, _ isBlocked: Bool) async {
        guard let app, app.session != nil, let me, memberID != me.id else { return }
        if let owner = app.session?.owner, let backend = app.backend {
            do { try await backend.setBlocked(memberID, blocked: isBlocked, blockerID: me.id, owner: owner) }
            catch { self.error = "לא הצלחנו לעדכן את החסימה. נסה שוב."; return }
        }
        if isBlocked { blocked.insert(memberID); recentComments.removeAll { $0.authorID == memberID } } else { blocked.remove(memberID); await loadRecentComments() }
    }

    func comments(for task: HTask) async -> [Backend.TaskComment]? { await comments(about: .task(task)) }
    func comments(about target: ChatTarget) async -> [Backend.TaskComment]? {
        if isDemo {
            let id = target.subject.id
            return demoComments.filter { ($0.taskID ?? $0.sectionID) == id && !blocked.contains($0.authorID) }.sorted { $0.createdAt < $1.createdAt }
        }
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return nil }
        return try? await backend.comments(about: target.subject, owner: owner).filter { !blocked.contains($0.authorID) }
    }
    func postComment(_ body: String, on task: HTask) async -> Bool { await postComment(body, about: .task(task)) }
    func postComment(_ body: String, about target: ChatTarget, mentions: [String] = []) async -> Bool {
        if isDemo, let me {
            let text = body.trimmingCharacters(in: .whitespacesAndNewlines); guard !text.isEmpty else { return false }
            var task: String?, section: String?
            if case .task(let id) = target.subject { task = id } else { section = target.subject.id }
            demoComments.append(.init(id: UUID().uuidString.lowercased(), taskID: task, sectionID: section, authorID: me.id, body: text, createdAt: Date()))
            markSeen(target); await loadRecentComments(); return true
        }
        guard let app, let owner = app.session?.owner, let backend = app.backend, let me else { return false }
        do {
            try await backend.addComment(about: target.subject, authorID: me.id, body: body, mentions: mentions.filter { $0 != me.id }, owner: owner)
            markSeen(target); await loadRecentComments(); return true
        }
        catch { self.error = "לא הצלחנו לשלוח את ההודעה. בדקו חיבור ונסו שוב."; return false }
    }
    func deleteComment(_ comment: Backend.TaskComment) async -> Bool {
        if isDemo { demoComments.removeAll { $0.id == comment.id }; await loadRecentComments(); return true }
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return false }
        return (try? await backend.deleteTaskComment(id: comment.id, owner: owner)) != nil
    }

    // MARK: "Remind me" (the signed-in member's own reminders, see the web app's reminder picker)
    /// My pending reminders by task id.
    @Published private(set) var reminders: [String: [Backend.Reminder]] = [:]
    func loadReminders() async {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return }
        if let pending = try? await backend.pendingReminders(owner: owner), app.session?.owner == owner { reminders = Dictionary(grouping: pending, by: \.taskID) }
        if let mine = try? await backend.eventReminders(owner: owner), app.session?.owner == owner { eventReminders = mine }
    }
    /// My calendar event reminders: minutes before the start (0 = at the start; all-day events count from 09:00), by event id.
    @Published private(set) var eventReminders: [String: Int] = [:]
    /// Sets or (nil) removes my reminder for an event. Needs a connection: the server sends it.
    @discardableResult
    func setEventReminder(eventID: String, minutesBefore: Int?) async -> Bool {
        guard eventReminders[eventID] != minutesBefore else { return true }
        guard let app, let owner = app.session?.owner, let backend = app.backend, let me else { return false }
        do {
            try await backend.setEventReminder(eventID: eventID, memberID: me.id, minutesBefore: minutesBefore, owner: owner)
            eventReminders[eventID] = minutesBefore; return true
        } catch { self.error = "האירוע נשמר, אבל לא הצלחנו לשמור את התזכורת. בדקו חיבור ונסו שוב."; return false }
    }
    /// Adds a reminder for a task: at a time (once / "daily" / "weekly"), or `beforeDueMinutes` before its due date.
    /// Needs a connection: the server sends the reminder.
    /// `forMember`: suggest it to another member; it starts only after they approve it. The household admin sets it
    /// for them directly instead (no approval; the server checks that the caller is the admin).
    func addReminder(_ task: HTask, at date: Date, repeatRule: String = "none", beforeDueMinutes: Int? = nil, forMember: String? = nil) async -> Bool {
        guard let app, let owner = app.session?.owner, let backend = app.backend, let me else { return false }
        do {
            try await backend.addReminder(taskID: task.id, memberID: me.id, at: date, repeatRule: repeatRule, beforeDueMinutes: beforeDueMinutes, forMemberID: forMember == me.id ? nil : forMember, direct: isAdmin, owner: owner)
            await loadReminders(); return true
        } catch { self.error = "לא הצלחנו לשמור את התזכורת. בדקו חיבור ונסו שוב."; return false }
    }
    /// Reminders other members suggested to me, waiting for my approval.
    var incomingProposals: [Backend.Reminder] { reminders.values.flatMap { $0 }.filter { $0.status == "proposed" && $0.memberID == me?.id } }
    func approveReminder(_ reminder: Backend.Reminder) async {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return }
        do { try await backend.approveReminder(id: reminder.id, owner: owner); await loadReminders() }
        catch { self.error = "לא הצלחנו לאשר את התזכורת. בדקו חיבור ונסו שוב." }
    }
    func removeReminder(_ reminder: Backend.Reminder) async {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return }
        do { try await backend.deleteReminder(id: reminder.id, owner: owner); reminders[reminder.taskID]?.removeAll { $0.id == reminder.id } }
        catch { self.error = "לא הצלחנו למחוק את התזכורת. בדקו חיבור ונסו שוב." }
    }

    func loadActivity() async {
        guard let app, let owner = app.session?.owner else { return }
        if app.backend == nil, app.session?.accessToken == "ui-test" { return }
        guard let backend = app.backend else { return }
        do {
            let since = DateParsing.iso(Date().addingTimeInterval(-30 * 86400))
            async let log = backend.householdRows(table: "activity_log", owner: owner, order: "created_at.desc", limit: 100, singlePage: true)
            async let goneTasks = backend.householdRows(table: "tasks", owner: owner, columns: "id,title,emoji,parent_task_id,deleted_at", filters: [.init(name: "deleted_at", value: "gte.\(since)")], order: "deleted_at.desc", limit: 200, singlePage: true, deletedOnly: true)
            async let goneSections = backend.householdRows(table: "sections", owner: owner, columns: "id,name,emoji,deleted_at", filters: [.init(name: "deleted_at", value: "gte.\(since)")], order: "deleted_at.desc", limit: 50, singlePage: true, deletedOnly: true)
            let (rows, taskRows, sectionRows) = try await (log, goneTasks, goneSections)
            guard app.session?.owner == owner else { return }
            activity = rows.compactMap(HActivity.init)
            let deletedTasks = taskRows.compactMap { HDeleted($0, kind: .task) }
            // A subtask deleted together with its parent comes back with it, so it is not listed on its own.
            let topLevel = deletedTasks.filter { t in !deletedTasks.contains { $0.id == t.parentID && $0.deletedAt == t.deletedAt } }
            recentlyDeleted = (topLevel + sectionRows.compactMap { HDeleted($0, kind: .section) }).sorted { $0.deletedAt > $1.deletedAt }
        } catch { if app.session?.owner == owner { self.error = "לא הצלחנו לטעון את ההיסטוריה." } }
    }

    /// Brings back a deleted task (with the subtasks deleted together with it) or category, then reloads.
    func restore(_ item: HDeleted) async {
        guard let app, let owner = app.session?.owner else { return }
        if app.backend == nil, app.session?.accessToken == "ui-test" { recentlyDeleted.removeAll { $0.id == item.id }; return }
        guard let backend = app.backend else { return }
        var writes: [HouseholdWrite] = []
        var fields: [String: JSONValue] = ["deleted_at": .null]; if let me { fields["updated_by"] = .string(me.id) }
        switch item.kind {
        case .section:
            writes = [.update(table: "sections", id: item.id, fields: ["deleted_at": .null])]
        case .task:
            let children = (try? await backend.householdRows(table: "tasks", owner: owner, columns: "id,deleted_at", filters: [.init(name: "parent_task_id", value: "eq.\(item.id)")], deletedOnly: true)) ?? []
            let together = children.filter { DateParsing.timestamp($0.str("deleted_at")) == item.deletedAt }.compactMap { $0.str("id") }
            writes = ([item.id] + together).map { .update(table: "tasks", id: $0, fields: fields) }
        }
        let backup = recentlyDeleted
        recentlyDeleted.removeAll { $0.id == item.id }
        let result = await write(item.kind == .task ? "לא הצלחנו לשחזר את המשימה." : "לא הצלחנו לשחזר את הקטגוריה.", rollback: { [weak self] in self?.recentlyDeleted = backup }, writes)
        if result == .applied { await refresh() }
    }
    func undo(_ action: HistoryUndo) async {
        switch action {
        case .deleteTask(let id): if let task = tasks.first(where: { $0.id == id }) { await delete(task) }
        case .setCompleted(let id, let done): if let task = tasks.first(where: { $0.id == id }), task.isCompleted != done { await toggle(task) }
        case .restoreTask(let id), .restoreSection(let id): if let item = recentlyDeleted.first(where: { $0.id == id }) { await restore(item) }
        }
        await loadActivity()
    }

    // MARK: Shopping helpers
    struct ScannedProduct { let name: String; let price: Double? }
    /// Family-taught names and per-chain prices first (barcode_products), then the shared food-lookup function (Open Food Facts).
    func lookupBarcode(_ code: String) async -> ScannedProduct? {
        guard code.count >= 8, code.count <= 14, code.allSatisfy(\.isNumber), let app, let owner = app.session?.owner else { return nil }
        if let backend = app.backend,
           let row = try? await backend.householdRows(table: "barcode_products", owner: owner, filters: [.init(name: "barcode", value: "eq.\(code)")], limit: 1, singlePage: true).first, let name = row.str("product_name") {
            let prices = ["price_rami_levy", "price_shufersal", "price_osher_ad", "price_carrefour", "price_super_pharm"].compactMap { row.num($0) }
            return ScannedProduct(name: name, price: prices.min())
        }
        if let foods = await app.searchFoods(query: code, barcode: code), let name = foods.first?["name"].stringValue { return ScannedProduct(name: name, price: nil) }
        return nil
    }
    func addShoppingItem(title: String, price: Double?, section: HSection) async {
        // The id also covers an item that was already on the list (the scanned price then updates it); matching by
        // title missed names with spaces around them, which addTask trims.
        let id = await addTask(title: title, section: section)
        if let price, let id, let added = tasks.first(where: { $0.id == id }), added.price != price {
            await update(added, fields: ["price": .number(price), "currency": .string("ILS")]) { $0.price = price }
        }
    }
    func shareText(for section: HSection) -> String {
        let open = tasks(in: section.id).filter { $0.parentID == nil && !$0.isCompleted }
        let lines = open.map { t -> String in
            var line = "• \(t.title)"
            if let q = t.quantity { line += " ×\(q.formatted())" + (t.unit.map { " \($0)" } ?? "") }
            return line
        }
        return "\(section.emoji ?? "🛒") \(section.name)\n" + lines.joined(separator: "\n")
    }

    // MARK: Category order
    private func setSectionPosition(_ sectionID: String, _ position: String) async {
        guard let index = sections.firstIndex(where: { $0.id == sectionID }) else { return }
        let backup = sections
        sections[index].position = position; sections.sort { $0.position < $1.position }
        var fields: [String: JSONValue] = ["position": .string(position)]; if let me { fields["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשנות את סדר הקטגוריות.", rollback: { [weak self] in self?.sections = backup }, [.update(table: "sections", id: sectionID, fields: fields)])
    }
    /// Drag a category tab onto another: it takes that place (after it when dragged forward, before it when dragged back).
    func reorderSection(_ sectionID: String, onto targetID: String) async {
        let ordered = sections.sorted { $0.position < $1.position }
        guard let position = Reorder.position(ordered.map { ($0.id, $0.position) }, moving: sectionID, onto: targetID) else { return }
        await setSectionPosition(sectionID, position)
    }
    /// The arrange sheet's drag handles (List.onMove offsets).
    func moveSections(from source: IndexSet, to destination: Int) async {
        var ordered = sections.sorted { $0.position < $1.position }
        guard source.count == 1, let from = source.first, ordered.indices.contains(from) else { return }
        let item = ordered.remove(at: from)
        let to = min(max(0, destination > from ? destination - 1 : destination), ordered.count)
        ordered.insert(item, at: to)
        guard let position = try? FractionalIndex.between(to > 0 ? ordered[to - 1].position : nil, to + 1 < ordered.count ? ordered[to + 1].position : nil) else { return }
        await setSectionPosition(item.id, position)
    }

    // MARK: Ordering
    /// Moves a top-level task one step up or down inside its section; the new rank sits between its new neighbours (same scheme as the web app).
    func move(_ task: HTask, in section: HSection, by step: Int) async {
        let siblings = tasks.filter { $0.sectionID == section.id && $0.parentID == nil && !$0.isCompleted }.sorted { $0.position < $1.position }
        guard let index = siblings.firstIndex(where: { $0.id == task.id }) else { return }
        let target = index + step
        guard siblings.indices.contains(target) else { return }
        let before: String?, after: String?
        if step < 0 { before = target > 0 ? siblings[target - 1].position : nil; after = siblings[target].position }
        else { before = siblings[target].position; after = target + 1 < siblings.count ? siblings[target + 1].position : nil }
        guard let position = try? FractionalIndex.between(before, after) else { return }
        await update(task, fields: ["position": .string(position)]) { $0.position = position }
    }

    /// Drag and drop: puts `taskID` where `targetID` is (below it when dragging downward, above it when dragging upward).
    func reorder(_ taskID: String, onto targetID: String) async {
        guard taskID != targetID, let moving = tasks.first(where: { $0.id == taskID }), let target = tasks.first(where: { $0.id == targetID }),
              moving.sectionID == target.sectionID, moving.parentID == nil, target.parentID == nil, !moving.isCompleted, !target.isCompleted else { return }
        let siblings = tasks.filter { $0.sectionID == moving.sectionID && $0.parentID == nil && !$0.isCompleted }.sorted { $0.position < $1.position }
        guard let from = siblings.firstIndex(where: { $0.id == taskID }), let to = siblings.firstIndex(where: { $0.id == targetID }) else { return }
        _ = (from, to)
        guard let position = Reorder.position(siblings.map { ($0.id, $0.position) }, moving: taskID, onto: targetID) else { return }
        await update(moving, fields: ["position": .string(position)]) { $0.position = position }
    }

    /// Drag and drop of a task onto a task: reorders inside the same category, or moves it into the other task's category (just before it).
    func drop(_ taskID: String, onto targetID: String) async {
        guard let moving = tasks.first(where: { $0.id == taskID }), let target = tasks.first(where: { $0.id == targetID }) else { return }
        if moving.sectionID == target.sectionID { await reorder(taskID, onto: targetID); return }
        guard let section = sections.first(where: { $0.id == target.sectionID }) else { return }
        await moveToSection(taskID, section: section, before: targetID)
    }
    /// Moves a top-level task (and its subtasks) into another category. Only task and shopping categories accept tasks.
    func moveToSection(_ taskID: String, section: HSection, before targetID: String? = nil) async {
        guard section.kind == "tasks" || section.kind == "shopping",
              let moving = tasks.first(where: { $0.id == taskID }), moving.parentID == nil, !moving.isNote, moving.sectionID != section.id else { return }
        let siblings = tasks.filter { $0.sectionID == section.id && $0.parentID == nil && !$0.isCompleted }.sorted { $0.position < $1.position }
        guard let position = Reorder.positionInOtherList(siblings.map { ($0.id, $0.position) }, before: targetID) else { return }
        let subtasks = tasks.filter { $0.parentID == moving.id }
        await update(moving, fields: ["section_id": .string(section.id), "position": .string(position)]) { $0.sectionID = section.id; $0.position = position }
        for sub in subtasks { await update(sub, fields: ["section_id": .string(section.id)]) { $0.sectionID = section.id } }
    }

    // MARK: Assistant suggestions and notes
    func dismiss(_ suggestion: HSuggestion) async {
        let backup = suggestions; suggestions.removeAll { $0.id == suggestion.id }
        _ = await write("לא הצלחנו לדחות את ההצעה.", rollback: { [weak self] in self?.suggestions = backup }, [.update(table: "ai_suggestions", id: suggestion.id, fields: ["status": .string("dismissed")])])
    }
    func markRead(_ note: HPrivateNote) async {
        let backup = notes; notes.removeAll { $0.id == note.id }
        _ = await write("לא הצלחנו לסמן את ההודעה כנקראה.", rollback: { [weak self] in self?.notes = backup }, [.update(table: "ai_private_messages", id: note.id, fields: ["read_at": .string(DateParsing.iso(Date()))])])
    }
    static let applicableActions: Set<String> = ["create_task", "create_chore", "create_family_event", "complete_chore", "toggle_task_completed", "create_section"]
    /// Short Hebrew description of an action, shown before the person confirms it.
    func describe(_ a: JSONValue) -> String {
        let section = sections.first { $0.id == a.str("sectionId") }?.name
        switch a.str("type") ?? "" {
        case "create_task": return "להוסיף משימה: \(a.str("title") ?? "")" + (section.map { " (בקטגוריה \($0))" } ?? "")
        case "create_chore": return "להוסיף מטלה חוזרת: \(a.str("title") ?? "")" + (section.map { " (בקטגוריה \($0))" } ?? "")
        case "create_family_event": return "להוסיף אירוע: \(a.str("title") ?? "") ב־\(a.str("eventDate") ?? "")"
        case "create_section": return "ליצור קטגוריה חדשה: \(a.str("name") ?? "")"
        case "complete_chore": return "לסמן כבוצעה: \(chores.first { $0.id == a.str("choreId") }?.title ?? "מטלה")"
        case "toggle_task_completed": return "לשנות סימון של: \(tasks.first { $0.id == a.str("taskId") }?.title ?? "משימה")"
        default: return "פעולה לא נתמכת"
        }
    }
    /// Performs one proposed action through the same writes a person would make. Returns false if it cannot be applied here.
    @discardableResult
    func perform(_ a: JSONValue) async -> Bool {
        switch a.str("type") ?? "" {
        case "create_task":
            guard let section = sections.first(where: { $0.id == a.str("sectionId") }), let title = a.str("title") else { return false }
            await addTask(title: title, section: section, quantity: a.num("quantity")); return true
        case "create_chore":
            guard let section = sections.first(where: { $0.id == a.str("sectionId") }), let title = a.str("title") else { return false }
            await addChore(title: title, section: section, freq: ["daily", "weekly", "monthly"].contains(a.str("freq") ?? "") ? a.str("freq")! : "weekly", interval: 1); return true
        case "create_family_event":
            guard let title = a.str("title"), let day = DateParsing.day(a.str("eventDate"), zone: timeZone) else { return false }
            await saveEvent(id: nil, title: title, kind: a.str("kind") ?? "other", date: day, yearly: a.str("kind") == "birthday", notes: "", emoji: nil); return true
        case "complete_chore":
            guard let chore = chores.first(where: { $0.id == a.str("choreId") }) else { return false }
            await complete(chore); return true
        case "toggle_task_completed":
            guard let task = tasks.first(where: { $0.id == a.str("taskId") }) else { return false }
            await toggle(task); return true
        case "create_section":
            guard let name = a.str("name") else { return false }
            await addSection(name: name, emoji: a.str("emoji") ?? "", kind: ["tasks", "shopping", "chores", "info"].contains(a.str("kind") ?? "") ? a.str("kind")! : "tasks"); return true
        default: return false
        }
    }
    /// Applies a suggestion, then marks it applied (or dismissed if it cannot be applied).
    func apply(_ suggestion: HSuggestion) async {
        guard await perform(suggestion.action) else { await dismiss(suggestion); return }
        let backup = suggestions; suggestions.removeAll { $0.id == suggestion.id }
        _ = await write("לא הצלחנו לסמן את ההצעה כמיושמת.", rollback: { [weak self] in self?.suggestions = backup }, [.update(table: "ai_suggestions", id: suggestion.id, fields: ["status": .string("applied")])])
    }

    // MARK: Sections
    static let sectionKinds = ["tasks", "shopping", "chores", "info", "medical", "documents", "renewals"]
    /// Who sees a category. A board I am on that is not my personal one is shared with its members.
    func sharing(of section: HSection) -> HSharing {
        guard let boardID = section.boardID else { return .household }
        guard let board = boards.first(where: { $0.id == boardID }) else { return .personal }
        return board.personalMemberID != nil ? .personal : .shared(board.memberIDs)
    }
    /// Changes who a shared category is shared with (I always stay on it).
    func setSharedMembers(_ section: HSection, memberIDs: [String]) async {
        guard case .shared = sharing(of: section), let boardID = section.boardID, let index = boards.firstIndex(where: { $0.id == boardID }) else { return }
        let others = memberIDs.filter { $0 != me?.id }
        let backup = boards
        boards[index].memberIDs = Array(Set(others + [me?.id].compactMap { $0 }))
        let ok = await run("לא הצלחנו לעדכן עם מי הקטגוריה משותפת.", rollback: { [weak self] in self?.boards = backup }) { backend, owner in
            try await backend.setBoardMembers(board: boardID, memberIDs: others, owner: owner)
        }
        if ok { await refresh() }
    }
    /// `sharing`: everyone (default), only me (on my own board, created on first use) or some of us (a new shared board).
    /// The last two need a connection once.
    func addSection(name: String, emoji: String, kind: String, sharing: HSharing = .household, tools: [String]? = nil) async {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80, Self.sectionKinds.contains(kind), let position = try? FractionalIndex.atEnd(sections.map(\.position).max()) else { return }
        let id = UUID().uuidString.lowercased()
        var fields: [String: JSONValue] = ["id": .string(id), "name": .string(clean), "kind": .string(kind), "position": .string(position)]
        switch sharing {
        case .household: break
        case .personal:
            guard let app, let owner = app.session?.owner, let backend = app.backend,
                  let board = try? await backend.myPersonalBoard(owner: owner) else {
                if isDemo { fields["board_id"] = .string(UUID().uuidString.lowercased()); break }
                error = "לא הצלחנו ליצור קטגוריה אישית. בדקו חיבור ונסו שוב."; return
            }
            fields["board_id"] = .string(board)
        case .shared(let memberIDs):
            let others = memberIDs.filter { $0 != me?.id }
            guard let app, let owner = app.session?.owner, let backend = app.backend,
                  let board = try? await backend.createSharedBoard(memberIDs: others, owner: owner) else {
                if isDemo {
                    let board = UUID().uuidString.lowercased(); fields["board_id"] = .string(board)
                    boards.append(HBoard(.object(["id": .string(board)]), members: (others + [me?.id].compactMap { $0 }).map { .object(["board_id": .string(board), "member_id": .string($0)]) })!)
                    break
                }
                error = "לא הצלחנו ליצור קטגוריה משותפת. בדקו חיבור ונסו שוב."; return
            }
            fields["board_id"] = .string(board)
            boards.append(HBoard(.object(["id": .string(board)]), members: (others + [me?.id].compactMap { $0 }).map { .object(["board_id": .string(board), "member_id": .string($0)]) })!)
        }
        if let tools, kind == "tasks" || kind == "shopping" { fields["tools"] = .array(tools.map { .string($0) }) }
        let icon = emoji.trimmingCharacters(in: .whitespaces); if !icon.isEmpty { fields["emoji"] = .string(String(icon.prefix(8))) }
        if let me { fields["created_by"] = .string(me.id) }
        guard let section = HSection(.object(fields)) else { return }
        let backup = sections; sections.append(section); selectedSectionID = id
        _ = await write("לא הצלחנו ליצור את הקטגוריה.", rollback: { [weak self] in self?.sections = backup; self?.selectedSectionID = backup.first?.id }, [.insert(table: "sections", fields: fields)])
    }
    /// Which tools (scan, share, prices) the category shows.
    func setTools(_ section: HSection, _ tools: [String]) async {
        guard let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        let backup = sections; sections[index].tools = tools
        var fields: [String: JSONValue] = ["tools": .array(tools.map { .string($0) })]; if let me { fields["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשמור את כלי הקטגוריה.", rollback: { [weak self] in self?.sections = backup }, [.update(table: "sections", id: section.id, fields: fields)])
    }
    func rename(_ section: HSection, name: String, emoji: String) async {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 80, let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        let backup = sections; sections[index].name = clean; sections[index].emoji = emoji.isEmpty ? nil : emoji
        var fields: [String: JSONValue] = ["name": .string(clean), "emoji": emoji.isEmpty ? .null : .string(String(emoji.prefix(8)))]
        if let me { fields["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשמור את שם הקטגוריה.", rollback: { [weak self] in self?.sections = backup }, [.update(table: "sections", id: section.id, fields: fields)])
    }
    func delete(_ section: HSection) async {
        let backup = sections; let tasksBackup = tasks; let choresBackup = chores
        sections.removeAll { $0.id == section.id }; tasks.removeAll { $0.sectionID == section.id }; chores.removeAll { $0.sectionID == section.id }
        if selectedSectionID == section.id { selectedSectionID = sections.first?.id }
        _ = await write("לא הצלחנו למחוק את הקטגוריה.", rollback: { [weak self] in self?.sections = backup; self?.tasks = tasksBackup; self?.chores = choresBackup }, [.update(table: "sections", id: section.id, fields: ["deleted_at": .string(DateParsing.iso(Date()))])])
    }

    // MARK: Writes
    private func now() -> String { DateParsing.iso(Date()) }
    private func run(_ failure: String, rollback: @escaping @MainActor () -> Void, _ work: (Backend, String) async throws -> Void) async -> Bool {
        guard let app, let owner = app.session?.owner else { rollback(); return false }
        if app.backend == nil, app.session?.accessToken == "ui-test" { return true }
        guard let backend = app.backend else { rollback(); return false }
        do { try await work(backend, owner); return app.session?.owner == owner }
        catch { rollback(); if app.session?.owner == owner { self.error = failure }; return false }
    }

    /// Adds a task. With `parseDates`, phrases like "מחר" or "25/1" set the due date and are removed from the title.
    static func fold(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    static func sameItem(_ a: String, _ b: String) -> Bool { fold(a) == fold(b) }

    /// Items bought on each shopping list before (cleared or deleted), most used first, for suggestions while typing.
    @Published private(set) var shoppingHistory: [String: [String]] = [:]
    func loadShoppingHistory(for section: HSection) async {
        guard section.kind == "shopping", shoppingHistory[section.id] == nil, let app, let owner = app.session?.owner, let backend = app.backend else { return }
        let filters: [URLQueryItem] = [.init(name: "section_id", value: "eq.\(section.id)"), .init(name: "parent_task_id", value: "is.null"), .init(name: "is_note", value: "is.false")]
        guard let rows = try? await backend.householdRows(table: "tasks", owner: owner, columns: "title", filters: filters, order: "deleted_at.desc", limit: 500, singlePage: true, deletedOnly: true),
              app.session?.owner == owner else { return }
        shoppingHistory[section.id] = Self.rankByUse(rows.compactMap { $0.str("title") })
    }
    /// Distinct titles, the most often used first (ties: the most recent first), each in its latest spelling.
    static func rankByUse(_ titles: [String]) -> [String] {
        var seen: [String: (title: String, count: Int, first: Int)] = [:]
        for (i, t) in titles.enumerated() {
            let key = fold(t); guard !key.isEmpty else { continue }
            if let s = seen[key] { seen[key] = (s.title, s.count + 1, s.first) } else { seen[key] = (t.trimmingCharacters(in: .whitespacesAndNewlines), 1, i) }
        }
        return seen.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.first < $1.first }.map(\.title)
    }
    /// What to offer while typing on a shopping list: past items (and bought ones still shown) whose name, or a word
    /// in it, starts with what was typed. Items still to buy aren't offered, nor the exact text already typed.
    func shoppingSuggestions(for text: String, in section: HSection, limit: Int = 4) -> [String] {
        let typed = Self.fold(text)
        guard section.kind == "shopping", !typed.isEmpty else { return [] }
        let mine = tasks.filter { $0.sectionID == section.id && $0.parentID == nil && !$0.isNote }
        let open = Set(mine.filter { !$0.isCompleted }.map { Self.fold($0.title) })
        let bought = mine.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }.map(\.title)
        var out: [String] = [], used = open
        for title in Self.rankByUse(bought) + (shoppingHistory[section.id] ?? []) {
            let key = Self.fold(title)
            guard !used.contains(key), key != typed, key.hasPrefix(typed) || key.split(separator: " ").contains(where: { $0.hasPrefix(typed) }) else { continue }
            used.insert(key); out.append(title)
            if out.count == limit { break }
        }
        return out
    }
    @discardableResult
    func addTask(title: String, section: HSection, parent: HTask? = nil, isNote: Bool = false, quantity: Double? = nil, parseDates: Bool = false, extra: [String: JSONValue] = [:]) async -> String? {
        var due: Date?
        var clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if parseDates, !isNote, section.kind != "info" { let parsed = QuickAdd.parse(clean, calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = timeZone; return c }()); clean = parsed.title; due = parsed.due }
        // A shopping item that is already on the list isn't added twice: one still to buy stays as it is, and one
        // already bought comes back to the list.
        if section.kind == "shopping", parent == nil, !isNote, quantity == nil, extra.isEmpty, !clean.isEmpty,
           let existing = tasks.first(where: { $0.sectionID == section.id && $0.parentID == nil && Self.sameItem($0.title, clean) }) {
            if existing.isCompleted { await toggle(existing); notice = "״\(existing.title)״ חזר לרשימה" }
            else { notice = "״\(existing.title)״ כבר ברשימה" }
            return existing.id
        }
        guard !clean.isEmpty, clean.count <= 500, let position = try? FractionalIndex.atEnd(tasks.filter { $0.sectionID == section.id && $0.parentID == parent?.id }.map(\.position).max()) else { return nil }
        let id = UUID().uuidString.lowercased()
        var fields: [String: JSONValue] = ["id": .string(id), "section_id": .string(section.id), "parent_task_id": parent.map { .string($0.id) } ?? .null, "position": .string(position), "title": .string(clean)]
        if let me = me {
            fields["created_by"] = .string(me.id)
            // Whoever adds an item is assigned to it by default, as on the web; notes have no assignee.
            if !isNote { fields["assignee_kind"] = .string("member"); fields["assignee_member_id"] = .string(me.id); fields["assignee_member_ids"] = .array([.string(me.id)]) }
        }
        if isNote { fields["is_note"] = .bool(true) }
        if let quantity { fields["quantity"] = .number(quantity) }
        if let due { fields["due_at"] = .string(DateParsing.iso(due)) }
        for (key, value) in extra where ["due_at", "provider", "location", "notes", "assignee_kind", "assignee_member_ids", "assignee_member_id", "emoji", "price", "currency", "repeat_months"].contains(key) { fields[key] = value }
        let local = HTask(.object(fields).withDefaults)
        if let local { tasks.append(local) }
        _ = await write("לא הצלחנו להוסיף את המשימה.", rollback: { [weak self] in self?.tasks.removeAll { $0.id == id } }, [.insert(table: "tasks", fields: fields)])
        return id
    }
    func toggle(_ task: HTask) async {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let old = tasks[index], willComplete = !old.isCompleted
        tasks[index].isCompleted = willComplete; tasks[index].completedAt = willComplete ? Date() : nil
        var fields: [String: JSONValue] = ["is_completed": .bool(willComplete), "completed_at": willComplete ? .string(now()) : .null, "completed_by": willComplete ? (me.map { .string($0.id) } ?? .null) : .null]
        if let me { fields["updated_by"] = .string(me.id) }
        let result = await write("לא הצלחנו לעדכן את המשימה.", rollback: { [weak self] in if let i = self?.tasks.firstIndex(where: { $0.id == old.id }) { self?.tasks[i] = old } }, [.update(table: "tasks", id: task.id, fields: fields)])
        // A repeating task: the server made (or, when unchecked, removed) its next time. Show it without waiting for realtime.
        if result == .applied, old.repeatRule != nil, old.dueAt != nil {
            await refreshIfLive()
            if willComplete, let next = tasks.first(where: { $0.title == old.title && $0.sectionID == old.sectionID && !$0.isCompleted && $0.repeatRule != nil && ($0.dueAt ?? .distantPast) > (old.dueAt ?? .distantFuture) })?.dueAt {
                notice = "״\(old.title)״ חוזרת · הפעם הבאה " + (TaskDates.summary(next, nil) ?? "")
            }
        }
    }
    func update(_ task: HTask, fields: [String: JSONValue], apply: (inout HTask) -> Void) async {
        guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let old = tasks[index]; apply(&tasks[index])
        var payload = fields; if let me { payload["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשמור את השינויים.", rollback: { [weak self] in if let i = self?.tasks.firstIndex(where: { $0.id == old.id }) { self?.tasks[i] = old } }, [.update(table: "tasks", id: task.id, fields: payload)])
    }
    func delete(_ task: HTask) async {
        await deleteTasks(tasks.filter { $0.id == task.id || $0.parentID == task.id }, label: "״\(task.title)״ נמחק")
    }
    /// Clears bought items; regulars stay (as bought) so they can come back with one tap.
    func clearCompleted(in section: HSection) async {
        let bought = tasks.filter { $0.sectionID == section.id && $0.isCompleted && $0.parentID == nil && !$0.isStaple }
        let ids = Set(bought.map(\.id))
        guard !bought.isEmpty else { return }
        await deleteTasks(tasks.filter { ids.contains($0.id) || ($0.parentID.map(ids.contains) ?? false) }, label: bought.count == 1 ? "פריט אחד נוקה" : "\(bought.count) פריטים נוקו")
    }
    /// The last deletion from the lists, which the home screen offers back for a few seconds.
    struct DeletedBatch: Equatable { let id = UUID(); let label: String; let tasks: [HTask] }
    @Published private(set) var lastDeleted: DeletedBatch?
    /// A short note on the home screen (an item that was already on the list, or came back to it).
    @Published var notice: String?
    private func deleteTasks(_ removed: [HTask], label: String) async {
        guard !removed.isEmpty else { return }
        let ids = Set(removed.map(\.id))
        tasks.removeAll { ids.contains($0.id) }
        // Cleared shopping items stay available as suggestions without reloading the history.
        for task in removed where task.parentID == nil && !task.isNote {
            guard var past = shoppingHistory[task.sectionID], !past.contains(where: { Self.sameItem($0, task.title) }) else { continue }
            past.insert(task.title, at: 0); shoppingHistory[task.sectionID] = past
        }
        let batch = DeletedBatch(label: label, tasks: removed)
        lastDeleted = batch
        var fields: [String: JSONValue] = ["deleted_at": .string(now())]; if let me { fields["updated_by"] = .string(me.id) }
        let result = await write("לא הצלחנו למחוק.", rollback: { [weak self] in self?.tasks.append(contentsOf: removed) }, removed.map { .update(table: "tasks", id: $0.id, fields: fields) })
        if result == .failed, lastDeleted == batch { lastDeleted = nil }
    }
    /// Puts back what the last deletion removed (the toast's "ביטול").
    func undoLastDelete() async {
        guard let batch = lastDeleted else { return }
        lastDeleted = nil
        let ids = Set(batch.tasks.map(\.id))
        tasks.removeAll { ids.contains($0.id) }; tasks.append(contentsOf: batch.tasks)
        var fields: [String: JSONValue] = ["deleted_at": .null]; if let me { fields["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשחזר.", rollback: { [weak self] in self?.tasks.removeAll { ids.contains($0.id) } }, batch.tasks.map { .update(table: "tasks", id: $0.id, fields: fields) })
    }
    func dismissUndo(_ batch: DeletedBatch) { if lastDeleted == batch { lastDeleted = nil } }
    /// Regular shopping items (milk, bread…): tagged, kept after they are bought, and put back on the list together.
    func setStaple(_ task: HTask, _ on: Bool) async {
        var tags = task.tags.filter { $0 != HTask.stapleTag }; if on { tags.append(HTask.stapleTag) }
        await update(task, fields: ["tags": .array(tags.map { .string($0) })]) { $0.tags = tags }
    }
    /// Bought regulars of a section, ready to go back on the list.
    func boughtStaples(in section: HSection) -> [HTask] { tasks.filter { $0.sectionID == section.id && $0.parentID == nil && $0.isCompleted && $0.isStaple } }
    func restockStaples(in section: HSection) async { for task in boughtStaples(in: section) { await toggle(task) } }

    func complete(_ chore: HChore) async {
        guard let me, completingChores.insert(chore.id).inserted else { return } // a double tap must not log the chore twice
        defer { completingChores.remove(chore.id) }
        let result = await write("לא הצלחנו לסמן את המטלה כבוצעה.", rollback: {}, [.rpc(name: "complete_chore", args: ["p_chore_id": .string(chore.id), "p_completed_by": .string(me.id)])])
        if result == .applied { await refresh() }
    }
    /// The last ten completions of a chore, newest first.
    func completions(of chore: HChore) async -> [(who: String, when: Date)] {
        if app?.backend == nil, app?.session?.accessToken == "ui-test" { return [(me?.name ?? "חיים", Date())] }
        guard let app, let owner = app.session?.owner, let backend = app.backend,
              let rows = try? await backend.householdRows(table: "chore_completions", owner: owner, filters: [.init(name: "chore_id", value: "eq.\(chore.id)")], order: "completed_at.desc", limit: 10, singlePage: true) else { return [] }
        return rows.compactMap { row in DateParsing.timestamp(row.str("completed_at")).map { (who: member(row.str("completed_by"))?.name ?? "?", when: $0) } }
    }
    private var completingChores: Set<String> = []
    private var addingChore = false
    func addChore(title: String, section: HSection, freq: String, interval: Int) async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 300, ["daily", "weekly", "monthly"].contains(freq),
              let position = try? FractionalIndex.atEnd(chores.filter { $0.sectionID == section.id }.map(\.position).max()) else { return }
        guard !addingChore else { return }; addingChore = true; defer { addingChore = false } // a double tap must not add it twice
        let id = UUID().uuidString.lowercased()
        var fields: [String: JSONValue] = ["id": .string(id), "section_id": .string(section.id), "position": .string(position), "title": .string(clean), "freq": .string(freq),
                                           "interval_n": .number(Double(max(1, min(60, interval)))), "assignee_kind": .string("anyone"), "anchor_date": .string(DateParsing.dayString(Date(), zone: timeZone)), "next_due_at": .string(now())]
        if let me { fields["created_by"] = .string(me.id) }
        let ok = await write("לא הצלחנו להוסיף את המטלה.", rollback: {}, [.insert(table: "chores", fields: fields)]) == .applied
        if ok { await refresh() }
    }
    func update(_ chore: HChore, fields: [String: JSONValue], apply: (inout HChore) -> Void) async {
        guard let index = chores.firstIndex(where: { $0.id == chore.id }) else { return }
        let old = chores[index]; apply(&chores[index])
        var payload = fields; if let me { payload["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשמור את המטלה.", rollback: { [weak self] in if let i = self?.chores.firstIndex(where: { $0.id == old.id }) { self?.chores[i] = old } }, [.update(table: "chores", id: chore.id, fields: payload)])
    }
    /// Sets (or clears, with nil) the single responsible member of a chore.
    func setAssignee(_ chore: HChore, to memberID: String?) async {
        guard let index = chores.firstIndex(where: { $0.id == chore.id }), chores[index].assigneeIDs != (memberID.map { [$0] } ?? []) else { return }
        let old = chores[index]
        chores[index].assigneeIDs = memberID.map { [$0] } ?? []; chores[index].assigneeKind = memberID == nil ? "anyone" : "member"
        var fields: [String: JSONValue] = ["assignee_kind": .string(memberID == nil ? "anyone" : "member"), "assignee_member_ids": .array(memberID.map { [.string($0)] } ?? []), "assignee_member_id": memberID.map { .string($0) } ?? .null]
        if let me { fields["updated_by"] = .string(me.id) }
        _ = await write("לא הצלחנו לשנות את האחראי.", rollback: { [weak self] in if let i = self?.chores.firstIndex(where: { $0.id == old.id }) { self?.chores[i] = old } }, [.update(table: "chores", id: chore.id, fields: fields)])
    }
    /// Sets (or clears, with nil) the single responsible member of a task.
    func setAssignee(_ task: HTask, to memberID: String?) async {
        guard task.assigneeIDs != (memberID.map { [$0] } ?? []) else { return }
        await update(task, fields: ["assignee_kind": .string(memberID == nil ? "unassigned" : "member"), "assignee_member_ids": .array(memberID.map { [.string($0)] } ?? []), "assignee_member_id": memberID.map { .string($0) } ?? .null]) {
            $0.assigneeIDs = memberID.map { [$0] } ?? []; $0.assigneeKind = memberID == nil ? "unassigned" : "member"
        }
    }
    func attachments(task: String? = nil, chore: String? = nil) -> [HAttachment] { attachments.filter { ($0.taskID != nil && $0.taskID == task) || ($0.choreID != nil && $0.choreID == chore) } }
    /// Uploads a file and records it on a task or chore. Files over 25 MB are refused.
    func addAttachment(data: Data, fileName: String, mimeType: String, taskID: String? = nil, choreID: String? = nil) async {
        guard let parent = taskID ?? choreID, !data.isEmpty, data.count <= 25 * 1024 * 1024 else { error = "הקובץ גדול מדי (עד 25MB)."; return }
        let id = UUID().uuidString.lowercased(), name = HAttachment.safeName(fileName), path = "\(parent.lowercased())/\(id)-\(name)"
        var fields: [String: JSONValue] = ["id": .string(id), "storage_path": .string(path), "file_name": .string(name), "mime_type": .string(mimeType), "size_bytes": .number(Double(data.count)), "kind": .string(HAttachment.kind(forMime: mimeType))]
        fields["task_id"] = taskID.map { .string($0) } ?? .null; fields["chore_id"] = choreID.map { .string($0) } ?? .null
        if let me { fields["created_by"] = .string(me.id) }
        var uploaded = false
        let ok = await run("לא הצלחנו להעלות את הקובץ.", rollback: {}) { backend, owner in
            try await backend.uploadAttachment(data, path: path, mimeType: mimeType, owner: owner); uploaded = true
            do { _ = try await backend.householdInsert(table: "attachments", owner: owner, fields: fields) }
            catch { try? await backend.deleteAttachment(id: id, path: path, owner: owner); throw error }
        }
        _ = uploaded
        if ok, let row = HAttachment(.object(fields)) { attachments.append(row) }
    }
    func delete(_ attachment: HAttachment) async {
        let old = attachments; attachments.removeAll { $0.id == attachment.id }
        _ = await run("לא הצלחנו למחוק את הקובץ.", rollback: { [weak self] in self?.attachments = old }) { backend, owner in
            try await backend.deleteAttachment(id: attachment.id, path: attachment.path, owner: owner)
        }
    }
    func url(for attachment: HAttachment) async -> URL? {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return nil }
        return try? await backend.signedAttachmentURL(path: attachment.path, owner: owner)
    }
    /// A local copy of the attachment (kept in Caches under its own name), so it opens in the app's viewer instead of Safari.
    func localFile(for attachment: HAttachment) async -> URL? {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("attachments/\(attachment.id)", isDirectory: true)
        let file = folder.appendingPathComponent(attachment.fileName)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let remote = await url(for: attachment),
              let (data, response) = try? await URLSession.shared.data(from: remote),
              (response as? HTTPURLResponse)?.statusCode ?? 200 < 300 else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        } catch { return nil }
    }
    /// Compares the open items of a shopping section across supermarket chains.
    func comparePrices(for section: HSection) async -> PriceComparison.Result? {
        let items = tasks(in: section.id).filter { $0.parentID == nil && !$0.isCompleted && !$0.isNote }.map { PriceComparison.Item(id: $0.id, title: $0.title, notes: $0.notes) }
        guard !items.isEmpty else { return nil }
        let excluded = PriceComparison.excludedChains(forSection: section.name)
        if app?.backend == nil, app?.session?.accessToken == "ui-test" { return try? await PriceComparison.compare(items, excluding: excluded, source: UITestFixtures.priceSource) }
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return nil }
        return try? await PriceComparison.compare(items, excluding: excluded, source: BackendPriceSource(backend: backend, owner: owner))
    }
    /// For the household admin only: member id → where that member is signed in ("ios", "web"). Nil for everyone else.
    @Published private(set) var signIns: [String: Set<String>]?
    func loadSignIns() async {
        guard let app, let backend = app.backend, let owner = app.session?.owner else { signIns = nil; return }
        do { let status = try await backend.signInStatus(owner: owner); if app.session?.owner == owner { signIns = status } }
        catch { if case BackendError.forbidden = error { signIns = nil } }
    }
    /// Ends a member's sign-ins on every device, so their code can be used on a new one (admin only).
    func disconnect(_ member: HMember) async -> Bool {
        guard let app, let backend = app.backend, let owner = app.session?.owner else { return false }
        do { try await backend.disconnectMember(member.id, owner: owner); await loadSignIns(); return true }
        catch { self.error = "לא הצלחנו לנתק את \(member.name). אפשר לנסות שוב."; return false }
    }
    enum AddMemberResult { case added(HMember), pinTaken, adminOnly, failed }
    /// Registers a new household member with a 4-digit PIN.
    func addMember(name: String, pin: String, emoji: String, color: String) async -> AddMemberResult {
        if app?.backend == nil, app?.session?.accessToken == "ui-test" {
            guard let m = HMember(.object(["id": .string(UUID().uuidString.lowercased()), "display_name": .string(name), "avatar_emoji": .string(emoji), "color": .string(color)])) else { return .failed }
            members.append(m); return .added(m)
        }
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return .failed }
        do {
            let row = try await backend.registerMember(name: name, pin: pin, emoji: emoji, color: color, owner: owner)
            guard app.session?.owner == owner, let m = HMember(row) else { return .failed }
            members.append(m); members.sort { $0.name < $1.name }; return .added(m)
        } catch BackendError.conflict { return .pinTaken } catch BackendError.forbidden { return .adminOnly } catch { return .failed }
    }
    /// Sends a message to the whole household (shows up in history and in the web app's notifications).
    /// Messages to the whole house are the admin's (the server enforces it; this only hides the action for everyone else).
    @Published private(set) var isAdmin = false
    func sendBroadcast(_ text: String) async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 500 else { return false }
        return await run("לא הצלחנו לשלוח את ההודעה.", rollback: {}) { backend, owner in try await backend.sendBroadcast(clean, actorID: me?.id, owner: owner) }
    }
    /// Saves the signed-in member's profile; an optional JPEG becomes the new profile photo.
    @discardableResult
    func saveProfile(name: String, emoji: String, color: String, photoJPEG: Data?, removePhoto: Bool) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let me, !clean.isEmpty, clean.count <= 60, color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil, emoji.count <= 8 else { return false }
        let old = members
        var fields: [String: JSONValue] = ["display_name": .string(clean), "avatar_emoji": .string(emoji), "color": .string(color)]
        if removePhoto && photoJPEG == nil { fields["avatar_photo_url"] = .null }
        if let i = members.firstIndex(where: { $0.id == me.id }) { members[i].name = clean; members[i].emoji = emoji; members[i].color = color; if removePhoto && photoJPEG == nil { members[i].photoURL = nil } }
        var uploaded: String?
        let ok = await run("לא הצלחנו לשמור את הפרופיל.", rollback: { [weak self] in self?.members = old }) { backend, owner in
            if let photoJPEG { uploaded = try await backend.uploadAvatar(photoJPEG, memberID: me.id, owner: owner); fields["avatar_photo_url"] = .string(uploaded!) }
            try await backend.updateMemberProfile(id: me.id, owner: owner, fields: fields)
        }
        if ok, let uploaded, let i = members.firstIndex(where: { $0.id == me.id }) { members[i].photoURL = URL(string: uploaded) }
        return ok
    }
    func delete(_ chore: HChore) async {
        let old = chores; chores.removeAll { $0.id == chore.id }
        _ = await write("לא הצלחנו למחוק את המטלה.", rollback: { [weak self] in self?.chores = old }, [.update(table: "chores", id: chore.id, fields: ["deleted_at": .string(DateParsing.iso(Date()))])])
    }

    /// `endDate`: the last day of an event that spans several days (nil for a one-day event).
    func saveEvent(id: String?, title: String, kind: String, date: Date, endDate: Date? = nil, yearly: Bool, notes: String, emoji: String?,
                   startTime: String? = nil, endTime: String? = nil, location: String = "", participants: [String] = [], reminderMinutes: Int?? = .none) async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 300, ["birthday", "medical", "other"].contains(kind) else { return }
        let startDay = DateParsing.dayString(date, zone: timeZone)
        let endDay = endDate.map { DateParsing.dayString($0, zone: timeZone) }.flatMap { $0 > startDay ? $0 : nil }
        var fields: [String: JSONValue] = ["title": .string(clean), "kind": .string(kind), "event_date": .string(startDay), "end_date": endDay.map { .string($0) } ?? .null, "recurrence": .string(yearly ? "yearly" : "none"),
                                           "notes": notes.isEmpty ? .null : .string(String(notes.prefix(2000))), "emoji": emoji.map { .string($0) } ?? .null]
        // An end time needs a start, and on a one-day event it cannot be before the start ("HH:MM" compares as text).
        let end = startTime.flatMap { s in endTime.flatMap { endDay != nil || $0 >= s ? $0 : nil } }
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        fields["start_time"] = startTime.map { .string($0) } ?? .null
        fields["end_time"] = end.map { .string($0) } ?? .null
        fields["location"] = place.isEmpty ? .null : .string(String(place.prefix(300)))
        fields["participant_ids"] = .array(participants.prefix(30).map { .string($0) })
        let backup = events
        if let id {
            if let me { fields["updated_by"] = .string(me.id) }
            if let i = events.firstIndex(where: { $0.id == id }), let updated = HEvent(.object(fields.merging(["id": .string(id)]) { $1 })) { events[i] = updated }
            let result = await write("לא הצלחנו לשמור את האירוע.", rollback: { [weak self] in self?.events = backup }, [.update(table: "family_events", id: id, fields: fields)])
            if case .some(let minutes) = reminderMinutes, eventReminders[id] != minutes {
                if result == .applied { await setEventReminder(eventID: id, minutesBefore: minutes) }
                else if result == .queued { error = "אין חיבור: האירוע יישמר כשהחיבור יחזור, את התזכורת אפשר לשנות אחר כך." }
            }
        } else {
            let newID = UUID().uuidString.lowercased(); fields["id"] = .string(newID); if let me { fields["created_by"] = .string(me.id) }
            if let created = HEvent(.object(fields)) { events.append(created) }
            let result = await write("לא הצלחנו להוסיף את האירוע.", rollback: { [weak self] in self?.events = backup }, [.insert(table: "family_events", fields: fields)])
            // The reminder row points at the event, so it can only be added once the event is on the server.
            if case .some(.some(let minutes)) = reminderMinutes {
                if result == .applied { await setEventReminder(eventID: newID, minutesBefore: minutes) }
                else if result == .queued { error = "אין חיבור: האירוע יישמר כשהחיבור יחזור, את התזכורת אפשר להוסיף אחר כך." }
            }
        }
    }
    func delete(_ event: HEvent) async {
        let backup = events; events.removeAll { $0.id == event.id }
        _ = await write("לא הצלחנו למחוק את האירוע.", rollback: { [weak self] in self?.events = backup }, [.update(table: "family_events", id: event.id, fields: ["deleted_at": .string(DateParsing.iso(Date()))])])
    }
}

private extension JSONValue {
    /// Adds the server-side defaults an optimistic local row needs before the server replies.
    var withDefaults: JSONValue {
        guard case .object(var f) = self else { return self }
        f["is_completed"] = f["is_completed"] ?? .bool(false); f["assignee_kind"] = f["assignee_kind"] ?? .string("unassigned")
        return .object(f)
    }
}

/// Price data for the comparison: exact barcode lookups and trigram title search on `barcode_products`.
struct BackendPriceSource: PriceComparison.Source {
    let backend: Backend, owner: String
    func product(barcode: String) async throws -> PriceComparison.Product? {
        try await backend.householdRows(table: "barcode_products", owner: owner, filters: [.init(name: "barcode", value: "eq.\(barcode)")], limit: 1, singlePage: true).first.flatMap(PriceComparison.Product.init)
    }
    func search(_ query: String) async throws -> [PriceComparison.Product] { try await backend.searchBarcodeProducts(query, owner: owner) }
}
