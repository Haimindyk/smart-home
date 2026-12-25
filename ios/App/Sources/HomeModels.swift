import Foundation
import WellnessCore

// Household domain (shared with the web app): sections, tasks, chores, events, members.

enum DateParsing {
    private static let fractional: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let plain: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    static func timestamp(_ s: String?) -> Date? { s.flatMap { fractional.date(from: $0) ?? plain.date(from: $0) } }
    static func iso(_ d: Date) -> String { plain.string(from: d) }
    /// Calendar day strings (yyyy-MM-dd) are interpreted in the given zone.
    static func day(_ s: String?, zone: TimeZone) -> Date? {
        guard let s else { return nil }
        return FormatterCache.posix("yyyy-MM-dd", zone: zone).date(from: String(s.prefix(10)))
    }
    static func dayString(_ d: Date, zone: TimeZone) -> String {
        FormatterCache.posix("yyyy-MM-dd", zone: zone).string(from: d)
    }
}

extension JSONValue {
    func str(_ key: String) -> String? { self[key].stringValue }
    func flag(_ key: String) -> Bool { self[key].boolValue == true }
    func num(_ key: String) -> Double? { self[key].doubleValue }
    func strings(_ key: String) -> [String] { self[key].arrayValue.compactMap(\.stringValue) }
}

struct HSection: Identifiable, Equatable {
    let id: String; var name: String; var emoji: String?; var kind: String; var position: String; var color: String?
    /// Set for a category on a private board (a personal category is on the member's own board).
    var boardID: String?
    var isPersonal: Bool { boardID != nil }
    /// Tools chosen for the category ("scan", "share", "prices"); nil = the default for its kind.
    var tools: [String]?
    /// What the category shows: its choice, or what shopping lists always had. Only task and shopping lists have tools.
    var toolSet: Set<String> {
        guard kind == "tasks" || kind == "shopping" else { return [] }
        return Set(tools ?? (kind == "shopping" ? ["scan", "share", "prices"] : [])).intersection(["scan", "share", "prices"])
    }
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let name = j.str("name") else { return nil }
        self.id = id; self.name = name; emoji = j.str("emoji"); kind = j.str("kind") ?? "tasks"; position = j.str("position") ?? ""; color = j.str("color")
        boardID = j.str("board_id")
        if case .array(let list) = j["tools"] { tools = list.compactMap(\.stringValue) }
    }
}

struct HTask: Identifiable, Equatable {
    let id: String; var sectionID: String; var parentID: String?; var title: String; var notes: String?; var emoji: String?
    var priority: Int?; var dueAt: Date?; var dueEndAt: Date?; var isCompleted: Bool; var completedAt: Date?
    var assigneeKind: String; var assigneeIDs: [String]; var quantity: Double?; var unit: String?; var price: Double?
    var position: String; var isNote: Bool; var tags: [String]
    /// Appointments (a "medical" category): with whom and where.
    var provider: String?; var location: String?
    /// Renewals ("renewals" categories): how many months until it comes back (12 = yearly); nil = once.
    var repeatMonths: Int?
    /// A repeating task: completing it makes the server create its next time (tasks_recur_on_complete).
    var repeatRule: TaskRepeat?
    /// The tag that marks a regular shopping item (shared with the web app).
    static let stapleTag = "קבוע"
    var isStaple: Bool { tags.contains(Self.stapleTag) }
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let section = j.str("section_id"), let title = j.str("title") else { return nil }
        self.id = id; sectionID = section; parentID = j.str("parent_task_id"); self.title = title; notes = j.str("notes"); emoji = j.str("emoji")
        priority = j.num("priority").map { Int($0) }; dueAt = DateParsing.timestamp(j.str("due_at")); dueEndAt = DateParsing.timestamp(j.str("due_end_at")); isCompleted = j.flag("is_completed"); completedAt = DateParsing.timestamp(j.str("completed_at"))
        assigneeKind = j.str("assignee_kind") ?? "unassigned"
        var ids = j.strings("assignee_member_ids"); if ids.isEmpty, let single = j.str("assignee_member_id") { ids = [single] }
        assigneeIDs = ids; quantity = j.num("quantity"); unit = j.str("unit"); price = j.num("price")
        position = j.str("position") ?? ""; isNote = j.flag("is_note"); tags = j.strings("tags")
        provider = j.str("provider"); location = j.str("location")
        repeatMonths = j.num("repeat_months").map { Int($0) }
        repeatRule = TaskRepeat(j["recurrence"])
    }
}

/// How a task repeats: {"freq": "daily" | "weekly" | "monthly" | "yearly", "interval": n} (shared with the web app).
struct TaskRepeat: Equatable, Hashable {
    var freq: String; var interval: Int
    init(freq: String, interval: Int = 1) { self.freq = freq; self.interval = max(1, interval) }
    init?(_ j: JSONValue?) {
        guard let j, let freq = j.str("freq"), ["daily", "weekly", "monthly", "yearly"].contains(freq) else { return nil }
        self.init(freq: freq, interval: j.num("interval").map { Int($0) } ?? 1)
    }
    var json: JSONValue { interval == 1 ? .object(["freq": .string(freq)]) : .object(["freq": .string(freq), "interval": .number(Double(interval))]) }
    /// The choices offered in the editor (nil = does not repeat).
    static let options: [TaskRepeat?] = [nil, TaskRepeat(freq: "daily"), TaskRepeat(freq: "weekly"), TaskRepeat(freq: "weekly", interval: 2), TaskRepeat(freq: "monthly"), TaskRepeat(freq: "yearly")]
    static func name(_ rule: TaskRepeat?) -> String {
        guard let rule else { return "לא חוזרת" }
        switch (rule.freq, rule.interval) {
        case ("daily", 1): return "כל יום"
        case ("weekly", 1): return "כל שבוע"
        case ("weekly", 2): return "כל שבועיים"
        case ("monthly", 1): return "כל חודש"
        case ("yearly", 1): return "כל שנה"
        case ("daily", let n): return "כל \(n) ימים"
        case ("weekly", let n): return "כל \(n) שבועות"
        case ("monthly", let n): return "כל \(n) חודשים"
        default: return "כל \(rule.interval) שנים"
        }
    }
}

/// Who sees a category: the whole household, only me (my personal board), or the members of a shared board.
enum HSharing: Equatable {
    case household, personal, shared([String])
}

/// A board: my personal one, or one shared with some of the household (boards + board_members).
struct HBoard: Identifiable, Equatable {
    let id: String; var personalMemberID: String?; var memberIDs: [String]
    init?(_ j: JSONValue, members: [JSONValue]) {
        guard let id = j.str("id") else { return nil }
        self.id = id; personalMemberID = j.str("personal_member_id")
        memberIDs = members.filter { $0.str("board_id") == id }.compactMap { $0.str("member_id") }
    }
}

struct HChore: Identifiable, Equatable {
    let id: String; var sectionID: String; var title: String; var emoji: String?; var freq: String; var intervalN: Int
    var nextDue: Date?; var assigneeKind: String; var assigneeIDs: [String]; var notes: String?; var position: String; var weekdays: [Int]
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let section = j.str("section_id"), let title = j.str("title") else { return nil }
        self.id = id; sectionID = section; self.title = title; emoji = j.str("emoji"); freq = j.str("freq") ?? "weekly"; intervalN = Int(j.num("interval_n") ?? 1)
        nextDue = DateParsing.timestamp(j.str("next_due_at")); assigneeKind = j.str("assignee_kind") ?? "anyone"
        var ids = j.strings("assignee_member_ids"); if ids.isEmpty, let single = j.str("assignee_member_id") { ids = [single] }
        assigneeIDs = ids; notes = j.str("notes"); position = j.str("position") ?? ""
        weekdays = j["weekdays"].arrayValue.compactMap { $0.doubleValue.map { Int($0) } }.filter { (0...6).contains($0) }
    }
}

struct HEvent: Identifiable, Equatable {
    let id: String; var title: String; var emoji: String?; var kind: String; var eventDate: String; var endDate: String?; var recurrence: String; var notes: String?
    /// "HH:MM" (nil = all day), where, and the member ids taking part.
    var startTime: String?; var endTime: String?; var location: String?; var participantIDs: [String] = []
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let title = j.str("title"), let date = j.str("event_date") else { return nil }
        self.id = id; self.title = title; emoji = j.str("emoji"); kind = j.str("kind") ?? "other"; eventDate = String(date.prefix(10)); endDate = j.str("end_date").map { String($0.prefix(10)) }
        recurrence = j.str("recurrence") ?? "none"; notes = j.str("notes")
        startTime = j.str("start_time").map { String($0.prefix(5)) }; endTime = j.str("end_time").map { String($0.prefix(5)) }
        location = j.str("location"); participantIDs = j.strings("participant_ids")
    }
    /// "19:30–21:00", "19:30" or nil for an all-day event.
    var timeText: String? { startTime.map { s in endTime.map { "\(s)–\($0)" } ?? s } }
    /// First occurrence on or after `from` (yearly events repeat on the same month/day; Feb 29 falls back to Feb 28).
    func nextOccurrence(from: Date, zone: TimeZone) -> Date? {
        guard let base = DateParsing.day(eventDate, zone: zone) else { return nil }
        guard recurrence == "yearly" else { return base }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let start = cal.startOfDay(for: from)
        let c = cal.dateComponents([.month, .day], from: base)
        for offset in 0...1 {
            var comps = DateComponents(); comps.year = cal.component(.year, from: start) + offset; comps.month = c.month; comps.day = c.day
            if let d = cal.date(from: comps), cal.component(.month, from: d) == c.month, d >= start { return d }
            comps.day = (c.day == 29 && c.month == 2) ? 28 : c.day
            if let d = cal.date(from: comps), d >= start { return d }
        }
        return nil
    }
}

struct HMember: Identifiable, Equatable {
    let id: String; var name: String; var emoji: String?; var color: String; var photoURL: URL?
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let name = j.str("display_name") else { return nil }
        self.id = id; self.name = name; emoji = j.str("avatar_emoji"); color = j.str("color") ?? "#888888"
        photoURL = j.str("avatar_photo_url").flatMap { URL(string: $0) }.flatMap { $0.scheme == "https" ? $0 : nil }
    }
}

struct HActivity: Identifiable, Equatable {
    let id: String; var action: String; var entityType: String; var entityID: String?; var summary: String; var actorID: String?; var createdAt: Date?
    init?(_ j: JSONValue) {
        guard let id = j.str("id") else { return nil }
        self.id = id; action = j.str("action") ?? ""; entityType = j.str("entity_type") ?? ""; entityID = j.str("entity_id"); summary = j.str("summary") ?? ""
        actorID = j.str("actor_id"); createdAt = DateParsing.timestamp(j.str("created_at"))
    }
}

/// Something deleted in the last 30 days that History can bring back (the web app's "recently deleted").
struct HDeleted: Identifiable, Equatable {
    enum Kind: String { case task, section }
    let id: String; let kind: Kind; var title: String; var emoji: String?; var parentID: String?; var deletedAt: Date
    init?(_ j: JSONValue, kind: Kind) {
        guard let id = j.str("id"), let deletedAt = DateParsing.timestamp(j.str("deleted_at")) else { return nil }
        self.id = id; self.kind = kind; title = j.str(kind == .task ? "title" : "name") ?? ""; emoji = j.str("emoji")
        parentID = j.str("parent_task_id"); self.deletedAt = deletedAt
    }
}

/// What undoing one History entry would do now, or nil when it no longer applies (same rules as src/lib/history/undo.ts):
/// the item's current state decides, so undoing several entries in any order is safe.
enum HistoryUndo: Equatable {
    case deleteTask(String), restoreTask(String), setCompleted(String, Bool), restoreSection(String)
    static func `for`(_ entry: HActivity, tasks: [HTask], deleted: [HDeleted]) -> HistoryUndo? {
        guard let id = entry.entityID else { return nil }
        let live = tasks.first { $0.id == id }
        let gone = deleted.contains { $0.id == id }
        switch (entry.entityType, entry.action) {
        case ("task", "created"): return live != nil ? .deleteTask(id) : nil
        case ("task", "deleted"): return gone ? .restoreTask(id) : nil
        case ("task", "completed"): return live?.isCompleted == true ? .setCompleted(id, false) : nil
        case ("task", "uncompleted"): return live.map { $0.isCompleted ? nil : .setCompleted(id, true) } ?? nil
        case ("section", "deleted"): return gone ? .restoreSection(id) : nil
        default: return nil
        }
    }
}

struct HSuggestion: Identifiable, Equatable {
    let id: String; var emoji: String?; var summary: String; var action: JSONValue
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let summary = j.str("summary") else { return nil }
        self.id = id; emoji = j.str("emoji"); self.summary = summary; action = j["action"]
    }
    /// Action types the app can apply itself (the same vocabulary as the web app's applyProposedAction).
    var isApplicable: Bool { ["create_task", "create_chore", "create_family_event", "complete_chore", "toggle_task_completed", "create_section"].contains(action.str("type") ?? "") }
}

struct HPrivateNote: Identifiable, Equatable {
    let id: String; var memberID: String; var summary: String
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let member = j.str("member_id"), let summary = j.str("summary") else { return nil }
        self.id = id; memberID = member; self.summary = summary
    }
}

struct HAttachment: Identifiable, Equatable {
    let id: String; var taskID: String?; var choreID: String?; var path: String; var fileName: String; var mimeType: String?; var size: Int; var kind: String
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let path = j.str("storage_path"), let name = j.str("file_name") else { return nil }
        self.id = id; taskID = j.str("task_id"); choreID = j.str("chore_id"); self.path = path; fileName = name; mimeType = j.str("mime_type"); size = Int(j.num("size_bytes") ?? 0); kind = j.str("kind") ?? "file"
    }
    static func kind(forMime mime: String) -> String {
        if mime.hasPrefix("image/") { return "image" }; if mime == "application/pdf" { return "pdf" }
        if mime.hasPrefix("audio/") { return "audio" }; if mime.hasPrefix("video/") { return "video" }; return "file"
    }
    static func safeName(_ name: String) -> String {
        let cleaned = String(name.unicodeScalars.map { $0.value < 32 || "/\\?#%".unicodeScalars.contains($0) ? "_" : Character($0) }).trimmingCharacters(in: .whitespaces)
        return String((cleaned.isEmpty ? "file" : cleaned).suffix(80))
    }
}

/// A gift idea (gift_ideas): for a member (hidden from them by the server), a calendar event, or a named person.
struct HGuestLink: Identifiable, Equatable {
    let id: String; let token: String; let expiresAt: Date
    var url: URL? { HomeStore.guestURL(token: token) }
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let token = j.str("token"), let exp = DateParsing.timestamp(j.str("expires_at")) else { return nil }
        self.id = id; self.token = token; expiresAt = exp
    }
}

struct HGift: Identifiable, Equatable {
    let id: String; var title: String; var forMemberID: String?; var forName: String?; var eventID: String?
    var price: Double?; var url: URL?; var notes: String?; var takenBy: String?; var createdBy: String?
    init?(_ j: JSONValue) {
        guard let id = j.str("id"), let title = j.str("title") else { return nil }
        self.id = id; self.title = title; forMemberID = j.str("for_member_id"); forName = j.str("for_name"); eventID = j.str("event_id")
        price = j.num("price"); url = j.str("url").flatMap(URL.init(string:)); notes = j.str("notes"); takenBy = j.str("taken_by"); createdBy = j.str("created_by")
    }
}
