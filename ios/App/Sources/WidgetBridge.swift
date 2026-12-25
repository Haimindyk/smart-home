import ActivityKit
import Foundation
import UserNotifications
import WellnessCore

/// Publishes what the widgets show and sends task ticks made outside the app (widget button, notification action).
@MainActor
enum WidgetBridge {
    /// The running app's stores, when there is a UI. A tick from a widget or a notification goes through them so the
    /// screen, the offline queue and the realtime state stay in step.
    static weak var home: HomeStore?
    static weak var store: AppStore?

    /// Called once at launch, before any intent or notification action can arrive.
    nonisolated static func install() {
        TaskCompletionRelay.handler = { id in await WidgetBridge.complete(taskID: id) }
        TaskReminderActions.register()
    }

    // MARK: Publishing

    static func publish() {
        guard let store, let home else { return }
        guard store.phase == .signedIn, let session = store.session else {
            if store.phase == .signedOut { WidgetStore.clear() }
            return
        }
        guard session.accessToken != "ui-test" else { return }    // demo and UI-test data never reach the widgets
        guard !home.sections.isEmpty else { return }               // not loaded yet: keep the last published data
        SiriHousehold.listsChanged(home.sections)                  // list names Siri can hear in a phrase
        let me = session.member
        let sectionNames = Dictionary(uniqueKeysWithValues: home.sections.map { ($0.id, $0.name) })
        let taskSections = Set(home.sections.filter { $0.kind == "tasks" }.map(\.id))
        let open = home.tasks.filter { task in
            !task.isCompleted && !task.isNote && task.parentID == nil && taskSections.contains(task.sectionID)
                && (task.assigneeIDs.isEmpty || task.assigneeIDs.contains(me))
        }
        let endOfToday = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
        let ordered = open.sorted { a, b in
            let aUrgent = (a.dueAt ?? .distantFuture) < endOfToday, bUrgent = (b.dueAt ?? .distantFuture) < endOfToday
            if aUrgent != bUrgent { return aUrgent }
            if aUrgent, let ad = a.dueAt, let bd = b.dueAt, ad != bd { return ad < bd }
            if (a.dueAt == nil) != (b.dueAt == nil) { return a.dueAt != nil }
            return a.position < b.position
        }
        let waiting = Set(WidgetStore.pendingCompletions())
        let shown = ordered.filter { !waiting.contains($0.id) }
        let today = AppStore.dateKey(Date(), zone: store.timeZone)
        let meals = store.meals.filter { $0.data["date"].stringValue == today }
        let goal = store.goals.filter { ($0.data["date"].stringValue ?? "9999") <= today }
            .max { ($0.data["date"].stringValue ?? "") < ($1.data["date"].stringValue ?? "") }?.data ?? .null
        // The first shopping list (in the home screen's order) with something to buy.
        let shoppingSection = home.displaySections.first { section in
            section.kind == "shopping" && home.tasks.contains { $0.sectionID == section.id && !$0.isCompleted && $0.parentID == nil && !$0.isNote }
        } ?? home.displaySections.first { $0.kind == "shopping" }
        let toBuy = shoppingSection.map { s in home.tasks(in: s.id).filter { !$0.isCompleted && $0.parentID == nil && !$0.isNote && !waiting.contains($0.id) } } ?? []
        WidgetStore.save(WidgetSnapshot(
            signedIn: true,
            tasks: shown.prefix(8).map { WidgetTask(id: $0.id, title: $0.title, emoji: $0.emoji, section: sectionNames[$0.sectionID] ?? "", due: $0.dueAt) },
            openCount: shown.count,
            date: today,
            kcal: nutrientTotal(meals: meals, nutrient: "kcal"), kcalTarget: store.kcalTarget(on: Date(), goal: goal),
            protein: nutrientTotal(meals: meals, nutrient: "protein"), proteinTarget: goal["protein"].doubleValue,
            updatedAt: Date(),
            shoppingList: shoppingSection?.name, shoppingListID: shoppingSection?.id,
            shopping: toBuy.prefix(12).map { item in
                let amount = item.quantity.map { "×" + $0.formatted() + (item.unit.map { " " + $0 } ?? "") }
                return WidgetTask(id: item.id, title: item.title, emoji: item.emoji, section: shoppingSection?.name ?? "", due: nil, detail: amount)
            },
            shoppingCount: toBuy.count,
            shoppingLists: home.displaySections.filter { $0.kind == "shopping" }.prefix(8).map { section in
                let open = home.tasks(in: section.id).filter { !$0.isCompleted && $0.parentID == nil && !$0.isNote && !waiting.contains($0.id) }
                return WidgetShoppingList(id: section.id, name: section.name, items: open.prefix(12).map { item in
                    let amount = item.quantity.map { "×" + $0.formatted() + (item.unit.map { " " + $0 } ?? "") }
                    return WidgetTask(id: item.id, title: item.title, emoji: item.emoji, section: section.name, due: nil, detail: amount)
                }, count: open.count)
            }))
    }

    // MARK: Ticks from outside the app

    /// Sends the ticks waiting in the inbox through the running app (called when household data is on screen).
    static func drainInbox() async {
        guard let home, let store, store.phase == .signedIn, !home.tasks.isEmpty else { return }
        let ids = WidgetStore.pendingCompletions()
        guard !ids.isEmpty else { return }
        for id in ids {
            if let task = home.tasks.first(where: { $0.id == id }), !task.isCompleted { await home.toggle(task) }
        }
        // toggle() queues the write when offline, so the inbox entry can go either way.
        WidgetStore.completionsSent(ids)
        publish()
    }

    static func complete(taskID: String) async {
        if home != nil, store?.phase == .signedIn, !(home?.tasks.isEmpty ?? true) { await drainInbox(); return }
        // Started in the background only for this tick: send it directly with the saved sign-in.
        if await HeadlessTaskCompletion.send(taskID: taskID) { WidgetStore.completionsSent([taskID]) }
    }
}

/// Marks a task done without any UI (the app was launched in the background by a widget button or a notification
/// action). If anything is missing the tick stays in the inbox and the app sends it the next time it opens.
enum HeadlessTaskCompletion {
    static func send(taskID: String) async -> Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let host = info["SUPABASE_HOST"] as? String, !host.contains("/"), let root = URL(string: "https://\(host)"),
              let key = info["SUPABASE_PUBLIC_KEY"] as? String,
              let backend = try? Backend(root: root, publicKey: key, vault: KeychainVault()),
              let session = try? await backend.restore() else { return false }
        let now = DateParsing.iso(Date())
        let fields: [String: JSONValue] = ["is_completed": .bool(true), "completed_at": .string(now), "completed_by": .string(session.member), "updated_by": .string(session.member)]
        do { try await backend.perform(.update(table: "tasks", id: taskID, fields: fields), owner: session.owner); return true }
        catch { return false }
    }
}

/// "בוצע" and "עוד שעה" on a reminder notification. Nothing else is ever sent: ignoring a reminder is fine.
enum TaskReminderActions {
    static let category = "TASK_REMINDER"
    static let done = "TASK_DONE"
    static let snooze = "TASK_SNOOZE"

    static func register() {
        let doneAction = UNNotificationAction(identifier: done, title: "בוצע", options: [], icon: UNNotificationActionIcon(systemImageName: "checkmark.circle"))
        let snoozeAction = UNNotificationAction(identifier: snooze, title: "הזכר לי בעוד שעה", options: [], icon: UNNotificationActionIcon(systemImageName: "clock"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [doneAction, snoozeAction], intentIdentifiers: [], options: []),
            LeaveNow.notificationCategory,
        ])
    }

    /// Returns true when the response was one of these actions.
    @MainActor
    static func handle(_ response: UNNotificationResponse) async -> Bool {
        let content = response.notification.request.content
        guard let taskID = content.userInfo["task_id"] as? String, !taskID.isEmpty else { return false }
        switch response.actionIdentifier {
        case done:
            WidgetStore.markDone(taskID)
            await WidgetBridge.complete(taskID: taskID)
            return true
        case snooze:
            // Once, an hour from now, on this phone only (the reminder itself is not changed).
            let again = UNMutableNotificationContent()
            again.title = content.title; again.body = content.body; again.sound = .default
            again.categoryIdentifier = category; again.userInfo = content.userInfo; again.threadIdentifier = content.threadIdentifier
            let request = UNNotificationRequest(identifier: "snooze-\(taskID)", content: again, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600, repeats: false))
            try? await UNUserNotificationCenter.current().add(request)
            return true
        default:
            return false
        }
    }
}

/// The running workout on the Lock Screen and in the Dynamic Island. One at a time; ends when the workout is saved.
@MainActor
enum WorkoutLiveActivityController {
    private static var activity: Activity<WorkoutActivityAttributes>?

    static func update(workoutID: String, name: String, startedAt: Date, exercises: [JSONValue], restEnd: Date?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = ActivityContent(state: contentState(exercises: exercises, restEnd: restEnd), staleDate: nil)
        if activity == nil {
            activity = Activity<WorkoutActivityAttributes>.activities.first { $0.attributes.workoutID == workoutID && $0.activityState == .active }
        }
        if let activity {
            Task { await activity.update(content) }
        } else {
            activity = try? Activity.request(attributes: WorkoutActivityAttributes(workoutID: workoutID, name: name, startedAt: startedAt), content: content, pushType: nil)
        }
    }

    static func end() {
        let running = Activity<WorkoutActivityAttributes>.activities
        activity = nil
        guard !running.isEmpty else { return }
        for item in running { Task { await item.end(nil, dismissalPolicy: .immediate) } }
    }

    static func contentState(exercises: [JSONValue], restEnd: Date?) -> WorkoutActivityAttributes.ContentState {
        let sets = exercises.map { $0["performed"].arrayValue }
        let done = sets.joined().filter { $0["done"].boolValue == true }.count
        let total = sets.reduce(0) { $0 + $1.count }
        var exercise = exercises.last?["name"].stringValue ?? "אימון", setText = "הושלם"
        for (index, list) in sets.enumerated() {
            if let next = list.firstIndex(where: { $0["done"].boolValue != true }) {
                exercise = exercises[index]["name"].stringValue ?? "תרגיל"
                setText = "סט \(next + 1) מתוך \(list.count)"
                break
            }
        }
        return .init(doneSets: done, totalSets: total, exercise: exercise, setText: setText, restEnd: restEnd.flatMap { $0 > Date() ? $0 : nil })
    }
}
