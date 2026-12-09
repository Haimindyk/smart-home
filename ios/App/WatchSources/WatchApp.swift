import SwiftUI
import WatchConnectivity

@main
struct WellnessWatchApp: App {
    @StateObject private var model = WatchModel()
    var body: some Scene {
        WindowGroup {
            WatchHome()
                .environmentObject(model)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he_IL"))
        }
    }
}

/// Receives the daily summary and the household lists from the iPhone, and sends water, ticks and new items back.
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published var summary: WatchSummary?
    @Published var household: WatchHousehold?
    @Published var pendingWater = 0
    @Published var feedback = 0
    /// Items ticked here and not yet confirmed by the phone (hidden from the open list meanwhile).
    @Published var ticked: Set<String> = []
    /// Items added here, shown until the phone's next update includes them.
    @Published var added: [WatchHousehold.Item] = []
    override init() {
        super.init()
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo") {
            summary = WatchSummary(date: "2026-11-17", kcalConsumed: 1240, kcalTarget: 1800, waterML: 750, waterTarget: 2000, steps: 6420, updatedAt: Date())
            household = WatchHousehold(
                sections: [.init(id: "a0000000-0000-4000-8000-000000000001", name: "משימות בית", emoji: "🏠", kind: "tasks"), .init(id: "a0000000-0000-4000-8000-000000000002", name: "קניות", emoji: "🛒", kind: "shopping")],
                items: [.init(id: "b0000000-0000-4000-8000-000000000001", sectionID: "a0000000-0000-4000-8000-000000000001", title: "לתאם טכנאי למזגן", due: Date(), mine: true),
                        .init(id: "b0000000-0000-4000-8000-000000000004", sectionID: "a0000000-0000-4000-8000-000000000002", title: "חלב", quantity: "2 ליטר", mine: false)],
                meals: [.init(id: "m1", name: "שקשוקה", kind: "breakfast", kcal: 420, protein: 24), .init(id: "m2", name: "סלט עוף", kind: "lunch", kcal: 610, protein: 45)],
                protein: 69, proteinTarget: 130,
                workouts: [.init(id: "w1", name: "אימון A – חזה וגב", date: "2026-11-16", minutes: 52, sets: 18, active: false)], updatedAt: Date())
            return
        }
#endif
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        summary = WatchSummary.decode(session.receivedApplicationContext)
        household = WatchHousehold.decode(session.receivedApplicationContext)
    }
    func openItems(in section: String) -> [WatchHousehold.Item] {
        let known = household?.items ?? []
        let extra = added.filter { a in a.sectionID == section && !known.contains { $0.title == a.title && $0.sectionID == section } }
        return (known.filter { $0.sectionID == section } + extra).filter { !ticked.contains($0.id) }
    }
    func tick(_ item: WatchHousehold.Item) {
        ticked.insert(item.id); feedback += 1
        send(["action": WatchHousehold.toggleAction, "id": item.id, "done": true])
    }
    func undoTick(_ item: WatchHousehold.Item) {
        ticked.remove(item.id)
        send(["action": WatchHousehold.toggleAction, "id": item.id, "done": false])
    }
    func add(_ title: String, to section: String) {
        guard let clean = WatchHousehold.validTitle(title) else { return }
        added.append(.init(id: UUID().uuidString.lowercased(), sectionID: section, title: clean, mine: true)); feedback += 1
        send(["action": WatchHousehold.addAction, "section": section, "title": clean])
    }
    private func send(_ message: [String: Any]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        // Delivered now when the phone is reachable, otherwise queued by the system and delivered later.
        if session.isReachable { session.sendMessage(message, replyHandler: nil, errorHandler: { _ in session.transferUserInfo(message) }) }
        else { session.transferUserInfo(message) }
    }
    func addWater(_ ml: Int) {
        pendingWater += ml; feedback += 1
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        let message: [String: Any] = ["action": WatchSummary.waterAction, "ml": ml]
        if session.isReachable { session.sendMessage(message, replyHandler: nil, errorHandler: { _ in session.transferUserInfo(message) }) }
        else { session.transferUserInfo(message) }
    }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            if let s = WatchSummary.decode(session.receivedApplicationContext) { self.summary = s }
            if let h = WatchHousehold.decode(session.receivedApplicationContext) { self.household = h }
        }
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let s = WatchSummary.decode(applicationContext), h = WatchHousehold.decode(applicationContext)
        DispatchQueue.main.async {
            if let s, s != self.summary { self.summary = s; self.pendingWater = 0 }
            if let h {
                self.household = h
                // The phone's list is the truth once it arrives: ticks it already applied and items it already has are done.
                self.ticked = self.ticked.filter { id in h.items.contains { $0.id == id } }
                self.added.removeAll { a in h.items.contains { $0.sectionID == a.sectionID && $0.title == a.title } || a.id.isEmpty }
            }
        }
    }
}
