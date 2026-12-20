import Foundation
import WellnessCore
import WatchConnectivity
import UserNotifications

/// iPhone side of the watch link: pushes the daily summary and applies water requests from the watch.
@MainActor
final class PhoneConnectivity: NSObject, WCSessionDelegate, ObservableObject {
    enum Link { case unsupported, none, paired, installed }
    @Published private(set) var link: Link = .none
    func refreshLink() {
        guard WCSession.isSupported() else { link = .unsupported; return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else { link = .none; return }
        link = session.isWatchAppInstalled ? .installed : .paired
    }
    static let shared = PhoneConnectivity()
    private weak var store: AppStore?
    private weak var home: HomeStore?
    private var lastSummary: Data?
    private var lastHousehold: Data?
    func start(store: AppStore, home: HomeStore? = nil) {
        self.store = store; if let home { self.home = home }
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    func push(_ summary: WatchSummary) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard let context = summary.encoded(), let data = context[WatchSummary.contextKey] as? Data else { return }
        lastSummary = data
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        sendContext(session)
    }
    /// Open items, today's meals and recent workouts. Sent only when something changed (application context is coalesced anyway).
    func push(_ household: WatchHousehold) {
        guard WCSession.isSupported() else { return }
        var comparable = household; comparable.updatedAt = .distantPast
        guard let data = household.encoded(), let probe = try? JSONEncoder().encode(comparable) else { return }
        if let last = lastHouseholdProbe, last == probe { return }
        lastHouseholdProbe = probe; lastHousehold = data
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        sendContext(session)
    }
    private var lastHouseholdProbe: Data?
    private func sendContext(_ session: WCSession) {
        var context: [String: Any] = [:]
        if let lastSummary { context[WatchSummary.contextKey] = lastSummary }
        if let lastHousehold { context[WatchHousehold.contextKey] = lastHousehold }
        guard !context.isEmpty else { return }
        try? session.updateApplicationContext(context)
    }
    private func handle(_ message: [String: Any]) {
        // The watch is untrusted input: only bounded, well-formed requests are accepted, and only while signed in.
        switch message["action"] as? String {
        case WatchSummary.waterAction:
            guard let ml = WatchSummary.validWater(message["ml"]) else { return }
            Task { await store?.addWater(ml) }
        case WatchHousehold.toggleAction:
            guard let id = WatchHousehold.validID(message["id"]), let home, let task = home.tasks.first(where: { $0.id == id }) else { return }
            if let done = message["done"] as? Bool, done == task.isCompleted { return }   // already as the watch wants it
            Task { await home.toggle(task) }
        case WatchHousehold.addAction:
            guard let sectionID = WatchHousehold.validID(message["section"]), let title = WatchHousehold.validTitle(message["title"]),
                  let home, let section = home.sections.first(where: { $0.id == sectionID }), ["tasks", "shopping", "medical"].contains(section.kind) else { return }
            Task { await home.addTask(title: title, section: section, parseDates: section.kind == "tasks") }
        default: return
        }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.refreshLink(); self.store?.publishToWatch() }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in self.refreshLink() } }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { Task { @MainActor in self.handle(message) } }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["action"] as? String == WatchHousehold.signInAction else {
            Task { @MainActor in self.handle(message) }
            replyHandler([:]); return
        }
        Task { @MainActor in replyHandler(await self.watchSignIn()) }
    }
    /// A sign-in for the paired watch, for the member signed in on this iPhone (the server checks it is the same one).
    private func watchSignIn() async -> [String: Any] {
        // Woken in the background by the watch: give the app a few seconds to restore its own sign-in first.
        for _ in 0..<24 where store?.phase == .starting { try? await Task.sleep(nanoseconds: 250_000_000) }
        guard let store, store.phase == .signedIn, let session = store.session, session.accessToken != "ui-test", let backend = store.backend else {
            return ["error": "phone_signed_out"]
        }
        do {
            let handoff = try await backend.watchHandoff()
            Self.notifyWatchSignedIn()
            return ["access": handoff.accessToken, "refresh": handoff.refreshToken, "member": handoff.member]
        } catch BackendError.rateLimited {
            return ["error": "failed"]
        } catch BackendError.alreadySignedIn {
            return ["error": "already_signed_in"]
        } catch BackendError.connection {
            return ["error": "offline"]
        } catch {
            return ["error": "failed"]
        }
    }
    /// Says on the iPhone that a watch was just signed in to this account, so a sign-in nobody asked for is noticed.
    private static func notifyWatchSignedIn() {
        let content = UNMutableNotificationContent()
        content.title = "השעון התחבר"
        content.body = "Apple Watch התחבר לחשבון שלך דרך האייפון. אם זה לא אתה, אפשר לנתק אותו בהגדרות."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "watch-signed-in", content: content, trigger: nil))
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { Task { @MainActor in self.handle(userInfo) } }
}

extension PhoneConnectivity {
    /// Builds what the watch shows from the household and health data on the phone, and sends it if it changed.
    func publishHousehold(home: HomeStore, store: AppStore) {
        guard store.phase == .signedIn, let session = store.session, session.accessToken != "ui-test", !home.sections.isEmpty else { return }
        let me = session.member
        let sections = home.displaySections.filter { ["tasks", "shopping", "medical"].contains($0.kind) }
        let sectionIDs = Set(sections.map(\.id))
        var items: [WatchHousehold.Item] = []
        for section in sections {
            let open = home.tasks(in: section.id).filter { !$0.isCompleted && !$0.isNote && $0.parentID == nil }
            let ordered = section.kind == "medical" ? open.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) } : open
            items += ordered.prefix(30).map { task in
                let qty = task.quantity.map { ($0.rounded() == $0 ? String(Int($0)) : $0.formatted()) + (task.unit.map { " " + $0 } ?? "") }
                return .init(id: task.id, sectionID: task.sectionID, title: String(task.title.prefix(80)), emoji: task.emoji, due: task.dueAt, quantity: qty,
                             mine: task.assigneeIDs.contains(me))
            }
        }
        let today = AppStore.dateKey(Date(), zone: store.timeZone)
        let todaysMeals = store.meals.filter { $0.data["date"].stringValue == today }
        let meals = todaysMeals.prefix(12).map { meal in
            WatchHousehold.Meal(id: meal.id, name: String(mealName(meal).prefix(60)), kind: meal.data["kind"].stringValue ?? "snack",
                                kcal: nutrientTotal(meals: [meal], nutrient: "kcal"), protein: nutrientTotal(meals: [meal], nutrient: "protein"))
        }
        let workouts = store.workouts.sorted { ($0.data["startedAt"].stringValue ?? $0.data["date"].stringValue ?? "") > ($1.data["startedAt"].stringValue ?? $1.data["date"].stringValue ?? "") }
            .prefix(8).map { w in
                let summary = WorkoutSummary(w)
                return WatchHousehold.Workout(id: w.id, name: String((w.data["name"].stringValue ?? "אימון").prefix(60)), date: w.data["date"].stringValue ?? "",
                                              minutes: summary.minutes, sets: summary.doneSets, active: w.data["status"].stringValue == "active")
            }
        push(WatchHousehold(sections: sections.map { .init(id: $0.id, name: $0.name, emoji: $0.emoji, kind: $0.kind) },
                            items: items.filter { sectionIDs.contains($0.sectionID) }, meals: Array(meals),
                            protein: nutrientTotal(meals: todaysMeals, nutrient: "protein"), proteinTarget: store.goal["protein"].doubleValue,
                            workouts: Array(workouts), updatedAt: Date(),
                            suggestions: Dictionary(uniqueKeysWithValues: sections.filter { $0.kind == "shopping" }.map { section in
                                let tasks = home.tasks(in: section.id).filter { $0.parentID == nil && !$0.isNote }
                                let open = Set(tasks.filter { !$0.isCompleted }.map { $0.title.lowercased() })
                                var seen = Set<String>()
                                let bought = tasks.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
                                    .map(\.title).filter { !open.contains($0.lowercased()) && seen.insert($0.lowercased()).inserted }
                                return (section.id, Array(bought.prefix(8)))
                            })))
    }
}
