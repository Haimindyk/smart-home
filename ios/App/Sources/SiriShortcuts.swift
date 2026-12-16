import AppIntents
import SwiftUI
import WellnessCore

// Siri and the Shortcuts app: "היי סירי, תוסיפי לקניות בבית שלנו", then the item. Every phrase Siri knows names the
// app ("K&H", or the spoken name "בית שלנו" / "הבית שלנו" from INAlternativeAppNames in the Info.plist). The intents run
// in the app's process without opening it: through the household on screen when the app is running, so the list, the
// offline queue and realtime stay in step, or straight to the server with the saved sign-in when it is not.

/// What Siri does with the household lists, whether the app is running or not.
@MainActor
enum SiriHousehold {
    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case signedOut, noList(String), unreachable, empty
        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .signedOut: "צריך להיכנס לאפליקציה K&H קודם."
            case .noList(let kind): kind == "shopping" ? "אין עדיין רשימת קניות בבית." : "אין עדיין רשימת משימות בבית."
            case .unreachable: "אין כרגע חיבור לבית. אפשר לנסות שוב בעוד רגע."
            case .empty: "לא הבנתי מה להוסיף."
            }
        }
    }
    enum Outcome { case added, alreadyThere, backOnList }

    /// The running app's household, once it has loaded.
    private static var live: HomeStore? {
        guard let home = WidgetBridge.home, WidgetBridge.store?.phase == .signedIn, !home.sections.isEmpty,
              WidgetBridge.store?.session?.accessToken != "ui-test" else { return nil }
        return home
    }
    private static func connect() async throws -> (Backend, Session) {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let host = info["SUPABASE_HOST"] as? String, !host.contains("/"), let root = URL(string: "https://\(host)"),
              let key = info["SUPABASE_PUBLIC_KEY"] as? String,
              let backend = try? Backend(root: root, publicKey: key, vault: KeychainVault()) else { throw Failure.unreachable }
        guard let session = try? await backend.restore() else { throw Failure.signedOut }
        return (backend, session)
    }

    /// The household's lists of one kind ("shopping" or "tasks"), in the order the home screen shows them.
    static func lists(kind: String) async throws -> [HSection] {
        if let home = live { return home.sections.filter { $0.kind == kind } }
        let (backend, session) = try await connect()
        guard let rows = try? await backend.householdRows(table: "sections", owner: session.owner, filters: [.init(name: "kind", value: "eq.\(kind)")], order: "position.asc")
        else { throw Failure.unreachable }
        return rows.compactMap(HSection.init)
    }
    /// The chosen list, or the first one of its kind (the main shopping list for most homes).
    static func list(_ id: String?, kind: String) async throws -> HSection {
        let all = try await lists(kind: kind)
        if let id, let chosen = all.first(where: { $0.id == id }) { return chosen }
        guard let first = all.first else { throw Failure.noList(kind) }
        return first
    }

    /// Adds an item like the "+" on the list: an item already to buy is left alone and a bought one comes back.
    static func add(_ title: String, to list: HSection) async throws -> Outcome {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 500 else { throw Failure.empty }
        let shopping = list.kind == "shopping"
        if let home = live {
            if shopping, let existing = home.tasks.first(where: { $0.sectionID == list.id && $0.parentID == nil && HomeStore.sameItem($0.title, clean) }) {
                if existing.isCompleted { await home.toggle(existing); return .backOnList }
                return .alreadyThere
            }
            guard await home.addTask(title: clean, section: list, parseDates: !shopping) != nil else { throw Failure.unreachable }
            return .added
        }
        let (backend, session) = try await connect()
        guard let rows = try? await backend.householdRows(table: "tasks", owner: session.owner, columns: "id,title,is_completed,position",
                                                          filters: [.init(name: "section_id", value: "eq.\(list.id)"), .init(name: "parent_task_id", value: "is.null")])
        else { throw Failure.unreachable }
        let me = session.member
        if shopping, let existing = rows.first(where: { HomeStore.sameItem($0.str("title") ?? "", clean) }), let id = existing.str("id") {
            guard existing["is_completed"].boolValue == true else { return .alreadyThere }
            let fields: [String: JSONValue] = ["is_completed": .bool(false), "completed_at": .null, "completed_by": .null, "updated_by": .string(me)]
            do { try await backend.perform(.update(table: "tasks", id: id, fields: fields), owner: session.owner) } catch { throw Failure.unreachable }
            return .backOnList
        }
        var name = clean, due: Date?
        if !shopping { let parsed = QuickAdd.parse(clean, calendar: Calendar(identifier: .gregorian)); name = parsed.title; due = parsed.due }
        guard !name.isEmpty, let position = try? FractionalIndex.atEnd(rows.compactMap { $0.str("position") }.max()) else { throw Failure.empty }
        var fields: [String: JSONValue] = [
            "id": .string(UUID().uuidString.lowercased()), "section_id": .string(list.id), "parent_task_id": .null, "position": .string(position),
            "title": .string(name), "created_by": .string(me),
            // Whoever adds an item is assigned to it by default, as in the app and on the web.
            "assignee_kind": .string("member"), "assignee_member_id": .string(me), "assignee_member_ids": .array([.string(me)]),
        ]
        if let due { fields["due_at"] = .string(DateParsing.iso(due)) }
        do { try await backend.perform(.insert(table: "tasks", fields: fields), owner: session.owner) } catch { throw Failure.unreachable }
        return .added
    }

    /// What is still on a list (top-level items not done yet), in list order.
    static func openItems(in list: HSection) async throws -> [String] {
        if let home = live {
            return home.tasks.filter { $0.sectionID == list.id && $0.parentID == nil && !$0.isCompleted && !$0.isNote }
                .sorted { $0.position < $1.position }.map(\.title)
        }
        let (backend, session) = try await connect()
        guard let rows = try? await backend.householdRows(table: "tasks", owner: session.owner, columns: "title,is_completed,is_note",
                                                          filters: [.init(name: "section_id", value: "eq.\(list.id)"), .init(name: "parent_task_id", value: "is.null"), .init(name: "is_completed", value: "is.false")],
                                                          order: "position.asc")
        else { throw Failure.unreachable }
        return rows.filter { $0["is_note"].boolValue != true }.compactMap { $0.str("title") }
    }

    /// Several items in one sentence: "חלב, ביצים, בטטה".
    static func items(in spoken: String) -> [String] {
        spoken.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Tells Siri the list names it can hear in a phrase ("תוסיפי לסופר בבית שלנו") when they change.
    private static var spokenLists = ""
    static func listsChanged(_ sections: [HSection]) {
        let names = sections.filter { $0.kind == "shopping" || $0.kind == "tasks" }.map { "\($0.id)=\($0.name)" }.joined(separator: "|")
        guard names != spokenLists else { return }
        spokenLists = names
        HouseholdShortcuts.updateAppShortcutParameters()
    }
}

// MARK: Lists Siri can name

struct ShoppingListEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "רשימת קניות"
    static let defaultQuery = ShoppingListQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    init(_ section: HSection) { id = section.id; name = section.name }
}
struct ShoppingListQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ShoppingListEntity] {
        try await SiriHousehold.lists(kind: "shopping").filter { identifiers.contains($0.id) }.map(ShoppingListEntity.init)
    }
    func suggestedEntities() async throws -> [ShoppingListEntity] {
        try await SiriHousehold.lists(kind: "shopping").map(ShoppingListEntity.init)
    }
}

struct TaskListEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "רשימת משימות"
    static let defaultQuery = TaskListQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    init(_ section: HSection) { id = section.id; name = section.name }
}
struct TaskListQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [TaskListEntity] {
        try await SiriHousehold.lists(kind: "tasks").filter { identifiers.contains($0.id) }.map(TaskListEntity.init)
    }
    func suggestedEntities() async throws -> [TaskListEntity] {
        try await SiriHousehold.lists(kind: "tasks").map(TaskListEntity.init)
    }
}

// MARK: Intents

struct AddShoppingItemIntent: AppIntent {
    static let title: LocalizedStringResource = "הוספה לרשימת הקניות"
    static let description = IntentDescription("מוסיף פריט לרשימת הקניות של הבית. בלי רשימה, הפריט נכנס לרשימת הקניות הראשונה.")
    static let openAppWhenRun = false

    @Parameter(title: "פריט", requestValueDialog: "מה להוסיף לרשימה?") var item: String
    @Parameter(title: "רשימה") var list: ShoppingListEntity?

    static var parameterSummary: some ParameterSummary { Summary("הוספת \(\.$item) ל\(\.$list)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = try await SiriHousehold.list(list?.id, kind: "shopping")
        let names = SiriHousehold.items(in: item)
        guard !names.isEmpty else { throw SiriHousehold.Failure.empty }
        var added: [String] = [], already: [String] = []
        for name in names {
            switch try await SiriHousehold.add(name, to: target) {
            case .added, .backOnList: added.append(name)
            case .alreadyThere: already.append(name)
            }
        }
        if added.isEmpty { return .result(dialog: "\(already.joined(separator: ", ")) כבר ברשימה.") }
        let note = already.isEmpty ? "" : " \(already.joined(separator: ", ")) כבר היה ברשימה."
        return .result(dialog: "הוספתי \(added.joined(separator: ", ")) לרשימת \(target.name).\(note)")
    }
}

struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "הוספת משימה"
    static let description = IntentDescription("מוסיף משימה לרשימת המשימות של הבית. אפשר לומר מועד, כמו ״מחר״.")
    static let openAppWhenRun = false

    @Parameter(title: "משימה", requestValueDialog: "איזו משימה להוסיף?") var title: String
    @Parameter(title: "רשימה") var list: TaskListEntity?

    static var parameterSummary: some ParameterSummary { Summary("הוספת \(\.$title) ל\(\.$list)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = try await SiriHousehold.list(list?.id, kind: "tasks")
        _ = try await SiriHousehold.add(title, to: target)
        return .result(dialog: "הוספתי את המשימה לרשימת \(target.name).")
    }
}

struct ReadShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "מה ברשימת הקניות"
    static let description = IntentDescription("מקריא מה עוד צריך לקנות.")
    static let openAppWhenRun = false

    @Parameter(title: "רשימה") var list: ShoppingListEntity?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = try await SiriHousehold.list(list?.id, kind: "shopping")
        let open = try await SiriHousehold.openItems(in: target)
        if open.isEmpty { return .result(dialog: "רשימת \(target.name) ריקה.") }
        let spoken = open.prefix(15).joined(separator: ", ")
        let more = open.count > 15 ? " ועוד \(open.count - 15)." : "."
        return .result(dialog: "ברשימת \(target.name) יש \(open.count == 1 ? "פריט אחד" : "\(open.count) פריטים"): \(spoken)\(more)")
    }
}

// MARK: Phrases

/// "ב\(.applicationName)" is said "בבית שלנו" (the spoken name "בית שלנו") or "בK&H".
struct HouseholdShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddShoppingItemIntent(), phrases: [
            "תוסיפי לקניות ב\(.applicationName)",
            "תוסיף לקניות ב\(.applicationName)",
            "הוסיפי לקניות ב\(.applicationName)",
            "הוסף לקניות ב\(.applicationName)",
            "תוסיפי לרשימת הקניות ב\(.applicationName)",
            "תוסיף לרשימת הקניות ב\(.applicationName)",
            "הוסף לרשימת הקניות ב\(.applicationName)",
            "תוסיפי ל\(\.$list) ב\(.applicationName)",
            "תוסיף ל\(\.$list) ב\(.applicationName)",
            "הוסף ל\(\.$list) ב\(.applicationName)",
            "צריך לקנות ב\(.applicationName)",
        ], shortTitle: "הוספה לקניות", systemImageName: "cart.badge.plus")
        AppShortcut(intent: AddTaskIntent(), phrases: [
            "תוסיפי משימה ב\(.applicationName)",
            "תוסיף משימה ב\(.applicationName)",
            "הוסף משימה ב\(.applicationName)",
            "משימה חדשה ב\(.applicationName)",
            "תוסיפי משימה ל\(\.$list) ב\(.applicationName)",
        ], shortTitle: "משימה חדשה", systemImageName: "checklist")
        AppShortcut(intent: ReadShoppingListIntent(), phrases: [
            "מה ברשימת הקניות ב\(.applicationName)",
            "מה צריך לקנות ב\(.applicationName)",
            "מה יש ב\(\.$list) ב\(.applicationName)",
            "תקריאי את רשימת הקניות ב\(.applicationName)",
        ], shortTitle: "מה לקנות", systemImageName: "list.bullet")
    }
}

// MARK: Settings

/// How to talk to the app through Siri, with a link to set a personal phrase in Shortcuts.
struct SiriHelpScreen: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("אפשר להוסיף לרשימות ולשמוע מה לקנות בלי לפתוח את האפליקציה. אומרים לסירי את המשפט עם ״בבית שלנו״ בסוף:")
                    .font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                VStack(alignment: .leading, spacing: 10) {
                    example("״היי סירי, תוסיפי לקניות בבית שלנו״", "סירי שואלת מה להוסיף: ״בטטה״. אפשר כמה פריטים עם פסיקים.")
                    example("״היי סירי, תוסיפי לסופר בבית שלנו״", "לרשימת קניות מסוימת, לפי השם שלה.")
                    example("״היי סירי, תוסיפי משימה בבית שלנו״", "אפשר לומר מועד: ״להתקשר לחשמלאי מחר״.")
                    example("״היי סירי, מה צריך לקנות בבית שלנו?״", "סירי מקריאה את מה שעוד לא נקנה.")
                }.frame(maxWidth: .infinity, alignment: .leading).wellnessCard(padding: 16)
                SiriTipView(intent: AddShoppingItemIntent())
                Text("רוצה משפט קצר משלך, כמו ״צריך לקנות״? באפליקציית קיצורי הדרך מקישים על ״הוספה לקניות״ של K&H ומשנים את שם הקיצור. השם החדש הוא המשפט לסירי.")
                    .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                ShortcutsLink().shortcutsLinkStyle(.automaticOutline).frame(maxWidth: .infinity)
            }.padding(16)
        }.wellnessScreen().navigationTitle("סירי").navigationBarTitleDisplayMode(.inline)
    }
    private func example(_ phrase: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(phrase).font(.hb(.subheadline, .semibold))
            Text(detail).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
        }
    }
}
