import SwiftUI
import WatchKit
import WellnessCore

@main
struct WellnessWatchApp: App {
    @StateObject private var model = WatchModel()
    var body: some Scene {
        WindowGroup {
            WatchRoot()
                .environmentObject(model)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he_IL"))
                .onAppear { Self.scheduleRefresh() }
        }
        // Keeps the watch face complications current while the app is closed (watchOS decides the exact time).
        .backgroundTask(.appRefresh("glance")) {
            await model.refresh()
            await model.publishGlance()
            await Self.scheduleRefresh()
        }
    }

    @MainActor static func scheduleRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(30 * 60), userInfo: nil) { _ in }
    }
}

/// The watch app on its own: it signs in with the member's code and reads and writes the household lists and today's
/// health numbers straight from the server, the same rows the iPhone app and the website use. The iPhone is not needed.
@MainActor
final class WatchModel: ObservableObject {
    enum Phase: Equatable { case starting, signedOut, signedIn }
    @Published private(set) var phase: Phase = .starting
    @Published private(set) var summary: WatchSummary?
    @Published private(set) var household: WatchHousehold?
    @Published private(set) var loading = false
    /// A short message for the person (a failed load or write); cleared by the next success.
    @Published var error: String?
    @Published private(set) var pendingWater = 0
    @Published private(set) var feedback = 0
    /// Items ticked here and not yet confirmed by the server (hidden from the open list meanwhile).
    @Published private(set) var ticked: Set<String> = []
    /// Items added here, shown until the next load includes them.
    @Published private(set) var added: [WatchHousehold.Item] = []
    /// Workout plans and recent sessions (the same rows the iPhone logs), for logging sets from the wrist.
    @Published private(set) var plans: [HealthRow] = []
    @Published private(set) var sessions: [HealthRow] = []
    var activeSession: HealthRow? {
        sessions.filter { $0.data["status"].stringValue == "active" }.max { ($0.data["startedAt"].stringValue ?? "") < ($1.data["startedAt"].stringValue ?? "") }
    }

    private let backend: Backend?
    /// The App Review demo (the same 8-digit code as on the iPhone): sample pages kept on the watch, nothing sent.
    static let demoCode = "31415926"
    private var demo = false
    private var session: Session?
    /// Top-level, non-note task rows (open and done): what the lists show and where a new item goes.
    private var taskRows: [JSONValue] = []
    private var timeZone: TimeZone = .current
    private var lastLoad: Date?
    private let cacheURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("watch-cache.json")

    init() {
        let info = Bundle.main.infoDictionary ?? [:]
        if let host = info["SUPABASE_HOST"] as? String, !host.contains("/"),
           let root = URL(string: "https://\(host)"), let key = info["SUPABASE_PUBLIC_KEY"] as? String {
            backend = try? Backend(root: root, publicKey: key, vault: KeychainVault())
        } else { backend = nil }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo") { loadDemo(); return }
#endif
        Task { await start() }
    }

    // MARK: Sign-in

    private func start() async {
        WatchLink.shared.activate()
        guard let backend, let stored = await backend.storedSession() else { phase = .signedOut; return }
        session = stored; phase = .signedIn
        loadCache(owner: stored.owner)
        await refresh()
    }
    /// Signs in with the member's 4-digit code. Returns a message to show, or nil on success.
    func signIn(pin: String) async -> String? {
        if pin == Self.demoCode { loadDemo(); return nil }
        guard pin.count == 4 else { return "הקוד הוא 4 ספרות." }
        guard let backend else { return "האפליקציה לא מוגדרת לחיבור לשרת." }
        do {
            let new = try await backend.login(pin: pin, client: "watch")
            session = new; phase = .signedIn; error = nil
            await refresh()
            return nil
        } catch let e as BackendError {
            switch e {
            case .invalidPIN: return "הקוד שגוי."
            case .rateLimited: return "יותר מדי ניסיונות. נסו שוב בעוד כמה דקות."
            case .alreadySignedIn: return "הקוד כבר מחובר בשעון אחר. מנהל הבית יכול לנתק אותו ממסך בני הבית."
            case .connection: return "אין חיבור לאינטרנט."
            default: return "לא הצלחנו להתחבר. נסו שוב."
            }
        } catch { return "לא הצלחנו להתחבר. נסו שוב." }
    }
    /// "התחברות דרך האייפון": the iPhone app, signed in, gets the watch a sign-in of its own. Returns a message to show, or nil.
    func signInFromPhone() async -> String? {
        guard let backend else { return "האפליקציה לא מוגדרת לחיבור לשרת." }
        switch await WatchLink.shared.requestSignIn() {
        case .tokens(let accessToken, let refreshToken, let member):
            do {
                let new = try await backend.adopt(accessToken: accessToken, refreshToken: refreshToken, member: member)
                session = new; phase = .signedIn; error = nil
                await refresh()
                return nil
            } catch let e as BackendError where e == .connection { return "אין חיבור לאינטרנט." }
            catch { return "לא הצלחנו להתחבר. נסו שוב או הקלידו את הקוד." }
        case .phoneSignedOut: return "קודם צריך להתחבר באפליקציה באייפון."
        case .alreadySignedIn: return "הקוד כבר מחובר בשעון אחר. מנהל הבית יכול לנתק אותו ממסך בני הבית."
        case .unreachable: return "האייפון לא זמין. ודאו שהוא קרוב ומחובר, או הקלידו את הקוד."
        case .failed: return "לא הצלחנו להתחבר דרך האייפון. נסו שוב או הקלידו את הקוד."
        }
    }
    func signOut() async {
        await backend?.signOut()
        endSession()
    }
    private func endSession() {
        demo = false; session = nil; summary = nil; household = nil; taskRows = []; plans = []; sessions = []; ticked = []; added = []; pendingWater = 0; error = nil
        try? FileManager.default.removeItem(at: cacheURL)
        WatchGlanceStore.save(.signedOut)
        phase = .signedOut
    }
    /// The server no longer accepts this sign-in (signed out elsewhere, or the admin disconnected it).
    private func handle(_ error: Error, message: String) {
        if let e = error as? BackendError, e == .sessionRequired || e == .sessionChanged { endSession(); return }
        if error is CancellationError { return }
        self.error = (error as? BackendError) == .connection ? "אין חיבור לאינטרנט." : message
    }

    // MARK: Loading

    /// Reloads unless it loaded in the last few seconds (opening the app, coming back to it, pulling down).
    func refreshIfStale() async {
        if let lastLoad, Date().timeIntervalSince(lastLoad) < 15 { return }
        await refresh()
    }
    func refresh() async {
        guard let backend, let session, !loading else { return }
        let owner = session.owner
        loading = true; defer { loading = false }
        do {
            let profile = try await backend.rows(table: "health_profiles", owner: owner).first
            let zone = TimeZone(identifier: profile?.data["timezone"].stringValue ?? "") ?? .current
            let today = Self.dateKey(Date(), zone: zone)
            let since = Self.dateKey(Date().addingTimeInterval(-21 * 86_400), zone: zone)
            async let sections = backend.householdRows(table: "sections", owner: owner, columns: "id,name,emoji,kind,position", order: "position.asc")
            async let tasks = backend.householdRows(table: "tasks", owner: owner,
                columns: "id,section_id,title,emoji,due_at,quantity,unit,is_completed,completed_at,position,assignee_member_id,assignee_member_ids",
                filters: [.init(name: "parent_task_id", value: "is.null"), .init(name: "is_note", value: "is.false")], order: "position.asc")
            async let meals = backend.rows(table: "meals", owner: owner, extra: [.init(name: "data->>date", value: "eq.\(today)")])
            async let water = backend.rows(table: "water_logs", owner: owner, extra: [.init(name: "data->>date", value: "eq.\(today)")])
            async let goals = backend.rows(table: "nutrition_goals", owner: owner)
            async let workouts = backend.rows(table: "workout_sessions", owner: owner, extra: [.init(name: "data->>date", value: "gte.\(since)")])
            async let planRows = backend.rows(table: "workout_plans", owner: owner)
            let (s, t, m, w, g, wo) = try await (sections, tasks, meals, water, goals, workouts)
            let pl = (try? await planRows) ?? plans
            guard self.session?.owner == owner else { return }
            sessions = wo; plans = pl.filter { $0.data["archived"].boolValue != true }
            timeZone = zone; taskRows = t
            let builtSummary = Self.summary(today: today, meals: m, water: w, goals: g, profile: profile)
            let builtHousehold = Self.household(sections: s, tasks: t, meals: m, goals: g, workouts: wo, today: today, me: session.member)
            if builtSummary != summary { pendingWater = 0 }
            summary = builtSummary; household = builtHousehold
            ticked = ticked.filter { id in builtHousehold.items.contains { $0.id == id } }
            added.removeAll { a in builtHousehold.items.contains { $0.sectionID == a.sectionID && Self.fold($0.title) == Self.fold(a.title) } }
            lastLoad = Date(); error = nil
            saveCache(owner: owner)
        } catch { handle(error, message: "לא הצלחנו לרענן.") }
    }

    /// The "להיום" row on the lists page (never a real section id).
    static let todayID = "today"
    /// Tasks and appointments due by the end of today (overdue first), from every list.
    func dueToday() -> [WatchHousehold.Item] {
        guard let household else { return [] }
        let endOfToday = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
        let lists = Set(household.sections.filter { $0.kind != "shopping" }.map(\.id))
        return household.sections.filter { lists.contains($0.id) }.flatMap { openItems(in: $0.id) }
            .filter { ($0.due ?? .distantFuture) < endOfToday }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }
    func openItems(in section: String) -> [WatchHousehold.Item] {
        let known = household?.items ?? []
        let extra = added.filter { a in a.sectionID == section && !known.contains { $0.sectionID == section && Self.fold($0.title) == Self.fold(a.title) } }
        return (known.filter { $0.sectionID == section } + extra).filter { !ticked.contains($0.id) }
    }

    // MARK: Writes (the same rows and fields as the iPhone app)

    func tick(_ item: WatchHousehold.Item) {
        ticked.insert(item.id); feedback += 1
        if demo { return }
        Task { if await !setDone(item.id, true) { ticked.remove(item.id) }; publishGlance() }
    }
    func undoTick(_ item: WatchHousehold.Item) {
        ticked.remove(item.id)
        if demo { return }
        Task { if await !setDone(item.id, false) { ticked.insert(item.id) }; publishGlance() }
    }
    private func setDone(_ id: String, _ done: Bool) async -> Bool {
        guard let backend, let session else { return false }
        var fields: [String: JSONValue] = ["is_completed": .bool(done), "completed_at": done ? .string(Self.iso(Date())) : .null,
                                           "completed_by": done ? .string(session.member) : .null, "updated_by": .string(session.member)]
        do {
            _ = try await backend.householdUpdate(table: "tasks", owner: session.owner, id: id, fields: fields)
            if let i = taskRows.firstIndex(where: { $0["id"].stringValue == id }), case .object(var row) = taskRows[i] {
                row["is_completed"] = .bool(done); taskRows[i] = .object(row)
            }
            return true
        } catch { handle(error, message: "לא הצלחנו לעדכן את הפריט."); return false }
    }
    func add(_ title: String, to sectionID: String) {
        guard let clean = WatchHousehold.validTitle(title), let section = household?.sections.first(where: { $0.id == sectionID }) else { return }
        if demo { added.append(.init(id: UUID().uuidString.lowercased(), sectionID: sectionID, title: clean, mine: true)); feedback += 1; return }
        let inSection = taskRows.filter { $0["section_id"].stringValue == sectionID }
        // As on the iPhone: a shopping item already on the list isn't added twice, and one already bought comes back.
        if section.kind == "shopping", let existing = inSection.first(where: { Self.fold($0["title"].stringValue ?? "") == Self.fold(clean) }),
           let id = existing["id"].stringValue {
            if existing["is_completed"].boolValue == true {
                feedback += 1
                Task { if await setDone(id, false) { await refresh() } }
            }
            return
        }
        var due: Date?, text = clean
        if section.kind == "tasks" {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
            let parsed = QuickAdd.parse(clean, calendar: calendar)
            if !parsed.title.isEmpty { text = parsed.title; due = parsed.due }
        }
        guard let backend, let session,
              let position = try? FractionalIndex.atEnd(inSection.compactMap { $0["position"].stringValue }.max()) else { return }
        let id = UUID().uuidString.lowercased(), me = session.member
        var fields: [String: JSONValue] = ["id": .string(id), "section_id": .string(sectionID), "parent_task_id": .null, "position": .string(position),
                                           "title": .string(text), "created_by": .string(me), "assignee_kind": .string("member"),
                                           "assignee_member_id": .string(me), "assignee_member_ids": .array([.string(me)])]
        if let due { fields["due_at"] = .string(Self.iso(due)) }
        added.append(.init(id: id, sectionID: sectionID, title: text, due: due, mine: true)); feedback += 1
        taskRows.append(.object(fields.merging(["is_completed": .bool(false)]) { a, _ in a }))
        Task {
            do { _ = try await backend.householdInsert(table: "tasks", owner: session.owner, fields: fields) }
            catch {
                added.removeAll { $0.id == id }; taskRows.removeAll { $0["id"].stringValue == id }
                handle(error, message: "לא הצלחנו להוסיף את הפריט.")
            }
        }
    }
    func addWater(_ ml: Int) {
        if demo { pendingWater += ml; feedback += 1; return }
        guard let backend, let session, WatchSummary.validWater(ml) != nil else { return }
        let date = Self.dateKey(Date(), zone: timeZone)
        pendingWater += ml; feedback += 1
        Task {
            do {
                _ = try await backend.save(table: "water_logs", owner: session.owner, payload: .object(["date": .string(date), "amount": .number(Double(ml))]))
                if var s = summary, s.date == date { s.waterML += Double(ml); s.updatedAt = Date(); summary = s }
                pendingWater = max(0, pendingWater - ml)
                publishGlance()
            } catch { pendingWater = max(0, pendingWater - ml); handle(error, message: "לא הצלחנו לשמור את המים.") }
        }
    }

    // MARK: Workouts from the wrist (same rows as the iPhone logger)

    func startWorkout(_ plan: HealthRow) async -> HealthRow? {
        guard let payload = LiveWorkout.startPayload(plan: plan, history: sessions, date: Self.dateKey(Date(), zone: timeZone), startedAt: Date()) else {
            error = "בתוכנית הזו אין תרגילים."; return nil
        }
        if demo {
            let row = HealthRow(id: UUID().uuidString.lowercased(), owner_user_id: "demo", data: payload, version: 1)
            sessions.append(row); return row
        }
        guard let backend, let session else { return nil }
        do {
            let row = try await backend.save(table: "workout_sessions", owner: session.owner, payload: payload)
            sessions.append(row); error = nil; return row
        } catch { handle(error, message: "לא הצלחנו להתחיל את האימון."); return nil }
    }
    /// Saves a session; when the iPhone saved it meanwhile, merges with that copy (no tick is lost) and saves again.
    func saveWorkout(_ row: HealthRow, data: JSONValue) async -> HealthRow? {
        if demo {
            let saved = HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: data, version: row.version + 1)
            if let i = sessions.firstIndex(where: { $0.id == row.id }) { sessions[i] = saved }
            return saved
        }
        guard let backend, let session else { return nil }
        var base = row, body = data
        for attempt in 0..<3 {
            do {
                let saved = try await backend.save(table: "workout_sessions", owner: session.owner, payload: body, existing: base)
                if let i = sessions.firstIndex(where: { $0.id == row.id }) { sessions[i] = saved }
                error = nil; return saved
            } catch BackendError.conflict where attempt < 2 {
                guard let server = try? await backend.rows(table: "workout_sessions", owner: session.owner, extra: [.init(name: "id", value: "eq.\(row.id)")]).first else { break }
                base = server; body = LiveWorkout.merge(local: body, server: server.data)
            } catch { handle(error, message: "לא הצלחנו לשמור את הסט."); return nil }
        }
        error = "לא הצלחנו לשמור את הסט."; return nil
    }
    /// The server copy (sets ticked on the iPhone show up here).
    func latestWorkout(_ id: String) async -> HealthRow? {
        if demo { return sessions.first { $0.id == id } }
        guard let backend, let session, let row = try? await backend.rows(table: "workout_sessions", owner: session.owner, extra: [.init(name: "id", value: "eq.\(id)")]).first else { return nil }
        if let i = sessions.firstIndex(where: { $0.id == id }) { sessions[i] = row }
        return row
    }

    // MARK: Building what the pages show

    static func summary(today: String, meals: [HealthRow], water: [HealthRow], goals: [HealthRow], profile: HealthRow?) -> WatchSummary {
        let goal = goals.filter { ($0.data["date"].stringValue ?? "9999") <= today }.max { ($0.data["date"].stringValue ?? "") < ($1.data["date"].stringValue ?? "") }
        return WatchSummary(date: today, kcalConsumed: nutrientTotal(meals: meals, nutrient: "kcal"), kcalTarget: goal?.data["kcal"].doubleValue,
                            waterML: water.reduce(0) { $0 + ($1.data["amount"].doubleValue ?? 0) },
                            waterTarget: profile?.data["waterTarget"].doubleValue ?? 2000, steps: nil, updatedAt: Date())
    }
    static func household(sections: [JSONValue], tasks: [JSONValue], meals: [HealthRow], goals: [HealthRow], workouts: [HealthRow], today: String, me: String) -> WatchHousehold {
        let lists = sections.compactMap { s -> WatchHousehold.Section? in
            guard let id = s["id"].stringValue, let name = s["name"].stringValue, let kind = s["kind"].stringValue,
                  ["tasks", "shopping", "medical"].contains(kind) else { return nil }
            return .init(id: id, name: name, emoji: s["emoji"].stringValue, kind: kind)
        }
        var items: [WatchHousehold.Item] = []
        for section in lists {
            let open = tasks.filter { $0["section_id"].stringValue == section.id && $0["is_completed"].boolValue != true }
            let mapped = open.compactMap { t -> WatchHousehold.Item? in
                guard let id = t["id"].stringValue, let title = t["title"].stringValue else { return nil }
                var assignees = t["assignee_member_ids"].arrayValue.compactMap(\.stringValue)
                if assignees.isEmpty, let single = t["assignee_member_id"].stringValue { assignees = [single] }
                let quantity = t["quantity"].doubleValue.map { q in
                    (q.rounded() == q ? String(Int(q)) : q.formatted()) + (t["unit"].stringValue.map { " " + $0 } ?? "")
                }
                return .init(id: id, sectionID: section.id, title: String(title.prefix(80)), emoji: t["emoji"].stringValue,
                             due: parseTimestamp(t["due_at"].stringValue), quantity: quantity, mine: assignees.contains(me))
            }
            let ordered = section.kind == "medical" ? mapped.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) } : mapped
            items += ordered.prefix(30)
        }
        // Categories with something open first, as on the iPhone.
        let busy = Set(items.map(\.sectionID))
        let orderedLists = lists.filter { busy.contains($0.id) } + lists.filter { !busy.contains($0.id) }
        let goal = goals.filter { ($0.data["date"].stringValue ?? "9999") <= today }.max { ($0.data["date"].stringValue ?? "") < ($1.data["date"].stringValue ?? "") }
        let mealItems = meals.prefix(12).map { meal in
            WatchHousehold.Meal(id: meal.id, name: String(mealName(meal).prefix(60)), kind: meal.data["kind"].stringValue ?? "snack",
                                kcal: nutrientTotal(meals: [meal], nutrient: "kcal"), protein: nutrientTotal(meals: [meal], nutrient: "protein"))
        }
        let recent = workouts.sorted { ($0.data["startedAt"].stringValue ?? $0.data["date"].stringValue ?? "") > ($1.data["startedAt"].stringValue ?? $1.data["date"].stringValue ?? "") }
            .prefix(8).map(workout)
        // Bought before and not on the list now, most recent first: one tap on the watch adds it back.
        var suggestions: [String: [String]] = [:]
        for section in lists where section.kind == "shopping" {
            let rows = tasks.filter { $0["section_id"].stringValue == section.id }
            let open = Set(rows.filter { $0["is_completed"].boolValue != true }.compactMap { $0["title"].stringValue.map(fold) })
            var seen = Set<String>()
            suggestions[section.id] = rows.filter { $0["is_completed"].boolValue == true }
                .sorted { ($0["completed_at"].stringValue ?? "") > ($1["completed_at"].stringValue ?? "") }
                .compactMap { $0["title"].stringValue }
                .filter { !open.contains(fold($0)) && seen.insert(fold($0)).inserted }
                .prefix(8).map { String($0.prefix(80)) }
        }
        return WatchHousehold(sections: orderedLists, items: items, meals: Array(mealItems), protein: nutrientTotal(meals: meals, nutrient: "protein"),
                              proteinTarget: goal?.data["protein"].doubleValue, workouts: Array(recent), updatedAt: Date(), suggestions: suggestions)
    }
    private static func mealName(_ meal: HealthRow) -> String {
        let name = meal.data["name"].stringValue ?? ""
        return name.isEmpty ? meal.data["items"].arrayValue.compactMap { $0["food"]["name"].stringValue }.prefix(2).joined(separator: " ו") : name
    }
    private static func workout(_ w: HealthRow) -> WatchHousehold.Workout {
        let sets = w.data["exercises"].arrayValue.filter { $0["skipped"].boolValue != true }.flatMap { $0["performed"].arrayValue }
        var minutes: Int?
        if let start = parseTimestamp(w.data["startedAt"].stringValue), let end = parseTimestamp(w.data["endedAt"].stringValue), end > start {
            minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        } else if let seconds = w.data["appleHealth"]["durationSeconds"].doubleValue { minutes = Int((seconds / 60).rounded()) }
        return .init(id: w.id, name: String((w.data["name"].stringValue ?? "אימון").prefix(60)), date: w.data["date"].stringValue ?? "",
                     minutes: minutes, sets: sets.filter { $0["done"].boolValue == true }.count, active: w.data["status"].stringValue == "active")
    }

    // MARK: Helpers

    static func dateKey(_ date: Date, zone: TimeZone) -> String {
        FormatterCache.posix("yyyy-MM-dd", zone: zone).string(from: date)
    }
    private static let fractional: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain = ISO8601DateFormatter()
    static func parseTimestamp(_ s: String?) -> Date? { s.flatMap { fractional.date(from: $0) ?? plain.date(from: $0) } }
    static func iso(_ date: Date) -> String { plain.string(from: date) }
    /// Same item, whatever the case, spacing or Hebrew points.
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "he_IL"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The last pages shown, so the app opens with them at once (and offline) while it reloads.
    private struct Cache: Codable { var owner: String; var summary: WatchSummary?; var household: WatchHousehold?; var tasks: [JSONValue]; var timeZone: String }
    private func saveCache(owner: String) {
        let cache = Cache(owner: owner, summary: summary, household: household, tasks: taskRows, timeZone: timeZone.identifier)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        publishGlance()
    }
    /// What the watch face complications show (kcal left, items to buy, tasks due today).
    func publishGlance() {
        guard !demo, session != nil else { return }
        let shopping = household?.sections.filter { $0.kind == "shopping" }.reduce(0) { $0 + openItems(in: $1.id).count } ?? 0
        let s = summary
        WatchGlanceStore.save(WatchGlance(signedIn: true, date: s?.date ?? Self.dateKey(Date(), zone: timeZone),
                                          kcalConsumed: s?.kcalConsumed ?? 0, kcalTarget: s?.kcalTarget,
                                          waterML: s?.waterML ?? 0, waterTarget: s?.waterTarget ?? 0,
                                          shoppingCount: shopping, tasksToday: dueToday().count, updatedAt: Date()))
    }
    private func loadCache(owner: String) {
        guard let data = try? Data(contentsOf: cacheURL), let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.owner == owner else { return }
        household = cache.household; taskRows = cache.tasks; timeZone = TimeZone(identifier: cache.timeZone) ?? .current
        // Yesterday's numbers are not today's.
        if cache.summary?.date == Self.dateKey(Date(), zone: timeZone) { summary = cache.summary }
    }

    private func loadDemo() {
        demo = true; phase = .signedIn; error = nil
        summary = WatchSummary(date: "2026-11-17", kcalConsumed: 1240, kcalTarget: 1800, waterML: 750, waterTarget: 2000, steps: 6420, updatedAt: Date())
        household = WatchHousehold(
            sections: [.init(id: "a0000000-0000-4000-8000-000000000001", name: "משימות בית", emoji: "🏠", kind: "tasks"), .init(id: "a0000000-0000-4000-8000-000000000002", name: "קניות", emoji: "🛒", kind: "shopping")],
            items: [.init(id: "b0000000-0000-4000-8000-000000000001", sectionID: "a0000000-0000-4000-8000-000000000001", title: "לתאם טכנאי למזגן", due: Date(), mine: true),
                    .init(id: "b0000000-0000-4000-8000-000000000004", sectionID: "a0000000-0000-4000-8000-000000000002", title: "חלב", quantity: "2 ליטר", mine: false)],
            meals: [.init(id: "m1", name: "שקשוקה", kind: "breakfast", kcal: 420, protein: 24), .init(id: "m2", name: "סלט עוף", kind: "lunch", kcal: 610, protein: 45)],
            protein: 69, proteinTarget: 130,
            workouts: [.init(id: "w1", name: "אימון A – חזה וגב", date: "2026-11-16", minutes: 52, sets: 18, active: false)], updatedAt: Date())
        plans = [HealthRow(id: "c0000000-0000-4000-8000-000000000001", owner_user_id: "demo", data: .object(["name": .string("אימון A – חזה וגב"), "archived": .bool(false), "exercises": .array([
            .object(["id": .string("d0000000-0000-4000-8000-000000000001"), "name": .string("לחיצת חזה במוט"), "kind": .string("strength"), "sets": .number(3), "reps": .number(8), "weight": .number(60), "rest": .number(90)]),
            .object(["id": .string("d0000000-0000-4000-8000-000000000002"), "name": .string("חתירה בכבל"), "kind": .string("strength"), "sets": .number(3), "reps": .number(10), "weight": .number(45), "rest": .number(75)])])]), version: 1)]
    }
}
