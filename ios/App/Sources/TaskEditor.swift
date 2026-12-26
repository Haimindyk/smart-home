import SwiftUI
import WellnessCore

// MARK: - Task editor

/// Editing a task: title and notes first, then one compact row per detail (date, reminder, priority, who), each
/// opening its own small picker. The conversation and the less common actions live in the bottom bar.
struct TaskEditorSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let task: HTask
    let section: HSection
    @State private var title = ""
    @State private var notes = ""
    @State private var priority = 0
    @State private var hasDue = false
    @State private var due = Date()
    @State private var hasEnd = false
    @State private var dueEnd = Date()
    @State private var assignees: Set<String> = []
    @State private var quantity = ""
    @State private var unit = ""
    @State private var confirmDelete = false
    @State private var subtask = ""
    @State private var pickingDate = false
    @State private var editingReminders = false
    @State private var chatting = false
    @State private var provider = ""
    @State private var location = ""
    @State private var amount = ""
    @State private var repeatMonths: Int?
    @State private var repeatRule: TaskRepeat?

    private var isInfo: Bool { section.kind == "info" }
    private var isMedical: Bool { section.kind == "medical" }
    private var isDocument: Bool { section.kind == "documents" }
    private var isRenewal: Bool { section.kind == "renewals" }
    /// Tasks that can have a place (where to go): everything except shopping items, notes and documents.
    private var hasPlace: Bool { !isInfo && !isDocument && section.kind != "shopping" }
    /// Tasks that can repeat (renewals have their own period; shopping has regular items).
    private var canRepeat: Bool { !isInfo && !isDocument && !isRenewal && section.kind != "shopping" && !task.isNote }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("כותרת", text: $title, axis: .vertical).font(.hb(.title3, .semibold)).lineLimit(1...3)
                    TextField("הערות", text: $notes, axis: .vertical).lineLimit(1...6).foregroundStyle(Color.wellnessInk)
                    let links = Links.urls(in: notes)
                    if !links.isEmpty { NoteLinkChips(urls: links).accessibilityIdentifier("task-note-links") }
                }
                if isMedical {
                    Section {
                        Label { TextField("אצל מי (רופא, מטפל, מרפאה)", text: $provider) } icon: { Image(systemName: "stethoscope").foregroundStyle(Color.kindMedical) }
                        PlaceField(place: $location, prompt: "איפה", tint: .kindMedical, identifier: "task-location")
                    }
                } else if hasPlace {
                    Section { PlaceField(place: $location, identifier: "task-location") }
                }
                if isRenewal {
                    Section {
                        Label { TextField("חברה או גוף", text: $provider) } icon: { Image(systemName: "building.2").foregroundStyle(Color.kindRenewals) }
                        Label {
                            TextField("סכום", text: $amount).keyboardType(.decimalPad).decimalInput($amount, integer: 6, fraction: 2)
                        } icon: { Image(systemName: "shekelsign.circle").foregroundStyle(Color.kindRenewals) }
                        Picker(selection: $repeatMonths) {
                            ForEach(RenewalText.periods, id: \.name) { Text($0.name).tag($0.months) }
                        } label: { Label("חוזר", systemImage: "arrow.clockwise").foregroundStyle(Color.wellnessInk) }
                    }
                }
                if !isInfo { chatCard }
                if !isInfo {
                    Section {
                        DetailRow(icon: isDocument ? "hourglass" : "calendar", tint: .proteinBlue, title: isDocument ? "בתוקף עד" : isRenewal ? "מועד החידוש" : "מועד", value: TaskDates.summary(hasDue ? due : nil, hasDue && hasEnd ? dueEnd : nil) ?? "ללא") { pickingDate = true }
                            .accessibilityIdentifier("task-date")
                        if canRepeat { repeatRow }
                        if !task.isCompleted {
                            DetailRow(icon: "bell.fill", tint: .kcalAmber, title: "תזכורת", value: reminderSummary, badge: pendingProposals > 0) { editingReminders = true }
                                .accessibilityIdentifier("task-reminders")
                        }
                        if !isMedical && !isDocument && !isRenewal { priorityRow }
                        if !isDocument { assigneeRow }
                    }
                }
                if section.kind == "shopping" {
                    Section { HStack { TextField("כמות", text: $quantity).keyboardType(.decimalPad).decimalInput($quantity, integer: 4, fraction: 2); Divider(); TextField("יחידה (ק״ג, יח׳…)", text: $unit) } }
                }
                AttachmentsSection(taskID: task.id)
                if !isInfo && !isDocument && !isRenewal && task.parentID == nil { subtasks }
            }
            .wellnessList().navigationTitle(isInfo ? "הערה" : isMedical ? "תור" : isDocument ? "מסמך" : isRenewal ? "חידוש" : "משימה").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("שמירה") { Task { await save() } }.bold().disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
                ToolbarItemGroup(placement: .bottomBar) { Spacer(); moreMenu }
            }
            .confirmationDialog("למחוק?", isPresented: $confirmDelete, titleVisibility: .visible) { Button("מחיקה", role: .destructive) { Task { await home.delete(task); dismiss() } } }
            .sheet(isPresented: $pickingDate) {
                TaskDateSheet(hasDue: $hasDue, due: $due, hasEnd: $hasEnd, dueEnd: $dueEnd).presentationDetents([.large]).presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $editingReminders) { TaskReminderSheet(task: task).environmentObject(home).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
            .sheet(isPresented: $chatting) { ChatSheet(target: .task(task)).environmentObject(home).presentationDragIndicator(.visible) }
            .onAppear(perform: load)
            .task { await home.loadReminders() }
        }
    }

    // MARK: Rows

    /// The conversation, right under the title: the latest message, or an invitation to ask.
    private var chatCard: some View {
        let thread = home.chatThread(forTask: task.id)
        return Section {
            Button { chatting = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(LinearGradient(colors: [Color.proteinBlue, Color.proteinBlue.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .topTrailing) { if thread?.unread == true { Circle().fill(Color.fatCoral).frame(width: 12, height: 12).overlay(Circle().stroke(Color.wellnessCard, lineWidth: 2)).offset(x: 3, y: -3) } }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("שיחה על המשימה").font(.hb(.subheadline, .bold)).foregroundStyle(Color.wellnessInk)
                            if let thread { Text("\(thread.count)").font(.hb(.caption2, .bold)).foregroundStyle(Color.proteinBlue).padding(.horizontal, 6).padding(.vertical, 1).background(Color.proteinBlue.opacity(0.12), in: Capsule()) }
                        }
                        if let last = thread?.last {
                            Text("\(home.member(last.authorID)?.name ?? ""): \(last.body)").font(.hb(.footnote)).foregroundStyle(thread?.unread == true ? Color.wellnessInk : Color.wellnessSecondary).lineLimit(1)
                        } else {
                            Text("שאלה או עדכון? מי שעל המשימה יקבל התראה").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.left").font(.caption.weight(.semibold)).foregroundStyle(Color.wellnessSecondary.opacity(0.6))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("task-chat-open")
        }
    }

    private var repeatRow: some View {
        Menu {
            Picker("חוזרת", selection: $repeatRule) {
                ForEach(TaskRepeat.options + (TaskRepeat.options.contains(repeatRule) ? [] : [repeatRule]), id: \.self) { rule in
                    Text(TaskRepeat.name(rule)).tag(rule)
                }
            }
        } label: {
            DetailRowLabel(icon: "repeat", tint: .kindChores, title: "חוזרת",
                           value: repeatRule != nil && !hasDue ? "\(TaskRepeat.name(repeatRule)) · צריך מועד" : TaskRepeat.name(repeatRule))
        }
        .accessibilityIdentifier("task-repeat")
    }

    private var priorityRow: some View {
        Menu {
            Picker("עדיפות", selection: $priority) {
                ForEach(TaskPriority.all, id: \.value) { p in Label(p.name, systemImage: p.value == 0 ? "flag.slash" : "flag.fill").tag(p.value) }
            }
        } label: {
            DetailRowLabel(icon: "flag.fill", tint: TaskPriority.color(priority), title: "עדיפות", value: TaskPriority.name(priority))
        }.accessibilityIdentifier("task-priority")
    }

    private var assigneeRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailRowLabel(icon: "person.2.fill", tint: .fatCoral, title: isMedical ? "בשביל מי" : "מי אחראי", value: assignees.isEmpty ? (isMedical ? "" : "כולם") : "", chevron: false)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(home.members) { m in
                        let on = assignees.contains(m.id)
                        Button { withAnimation(.snappy) { if on { assignees.remove(m.id) } else { assignees.insert(m.id) } } } label: {
                            VStack(spacing: 4) {
                                MemberAvatar(member: m, size: 40)
                                    .overlay(Circle().strokeBorder(on ? Color.wellnessPrimary : .clear, lineWidth: 2.5).padding(-3))
                                    .opacity(on || assignees.isEmpty ? 1 : 0.45)
                                Text(m.name).font(.hb(.caption2, on ? .bold : .regular)).foregroundStyle(on ? Color.wellnessInk : Color.wellnessSecondary).lineLimit(1)
                            }.frame(minWidth: 52)
                        }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected] : []).sensoryFeedback(.selection, trigger: on)
                    }
                }.padding(.vertical, 4).padding(.horizontal, 2)
            }
        }
    }

    private var subtasks: some View {
        Section("תת-משימות") {
            ForEach(home.tasks.filter { $0.parentID == task.id }.sorted { $0.position < $1.position }) { child in
                HStack(spacing: 10) {
                    Button { Task { await home.toggle(child) } } label: { Image(systemName: child.isCompleted ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(child.isCompleted ? Color.wellnessPrimary : Color.wellnessSecondary).frame(width: 36, height: 36) }.buttonStyle(.plain)
                    Text(child.title).strikethrough(child.isCompleted).foregroundStyle(child.isCompleted ? Color.wellnessSecondary : Color.wellnessInk)
                }.swipeActions { Button(role: .destructive) { Task { await home.delete(child) } } label: { Label("מחיקה", systemImage: "trash") } }
            }
            HStack { Image(systemName: "plus").foregroundStyle(Color.wellnessSecondary); TextField("תת-משימה חדשה", text: $subtask).submitLabel(.done).onSubmit { let text = subtask; subtask = ""; Task { await home.addTask(title: text, section: section, parent: task) } }.accessibilityIdentifier("subtask-field") }
        }
    }

    private var moreMenu: some View {
        Menu {
            if task.parentID == nil, !task.isNote {
                let targets = home.sections.filter { ($0.kind == "tasks" || $0.kind == "shopping") && $0.id != section.id }
                if !targets.isEmpty {
                    Menu {
                        ForEach(targets) { target in
                            Button { Task { await home.moveToSection(task.id, section: target); dismiss() } } label: {
                                Label((target.emoji.map { $0 + " " } ?? "") + target.name, systemImage: target.isPersonal ? "lock.fill" : "folder")
                            }
                        }
                    } label: { Label("העברה לקטגוריה אחרת", systemImage: "arrow.right.doc.on.clipboard") }.accessibilityIdentifier("task-move")
                }
            }
            Button(role: .destructive) { confirmDelete = true } label: { Label("מחיקה", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle").font(.title3) }.accessibilityLabel("עוד").accessibilityIdentifier("task-more")
    }

    // MARK: Data

    private var pendingProposals: Int {
        (home.reminders[task.id] ?? []).filter { $0.status == "proposed" && $0.memberID == home.me?.id }.count
    }
    /// Every reminder the reminders sheet lists: mine, and the ones I set for (or suggested to) other members.
    private var shownReminders: [Backend.Reminder] {
        let myID = home.me?.id
        return (home.reminders[task.id] ?? []).filter { ($0.status == "active" && $0.memberID == myID) || ($0.proposedBy == myID && $0.memberID != myID) }
    }
    private var reminderSummary: String {
        if pendingProposals > 0 { return "הצעה ממתינה לאישורך" }
        let shown = shownReminders
        switch shown.count {
        case 0: return "ללא"
        case 1:
            let r = shown[0]
            guard r.memberID != home.me?.id else { return ReminderText.describe(r) }
            let name = home.member(r.memberID)?.name ?? ""
            return r.status == "proposed" ? "הוצעה ל\(name), ממתינה לאישור" : "\(ReminderText.describe(r)) · ל\(name)"
        default: return "\(shown.count) תזכורות"
        }
    }
    private func load() {
        title = task.title; notes = task.notes ?? ""; priority = task.priority ?? 0
        if let d = task.dueAt { hasDue = true; due = d }
        if let e = task.dueEndAt { hasEnd = true; dueEnd = e } else { dueEnd = due }
        assignees = Set(task.assigneeIDs); quantity = task.quantity.map { $0.formatted() } ?? ""; unit = task.unit ?? ""
        provider = task.provider ?? ""; location = task.location ?? ""
        amount = task.price.map { $0.formatted(.number.grouping(.never)) } ?? ""; repeatMonths = task.repeatMonths
        repeatRule = task.repeatRule
    }
    @MainActor private func save() async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let qty = Double(quantity.replacingOccurrences(of: ",", with: "."))
        let ids = home.members.map(\.id).filter { assignees.contains($0) }
        let end: Date? = hasDue && hasEnd && dueEnd > due ? dueEnd : nil
        var fields: [String: JSONValue] = [
            "title": .string(cleanTitle), "notes": notes.isEmpty ? .null : .string(String(notes.prefix(4000))), "priority": priority == 0 ? .null : .number(Double(priority)),
            "due_at": hasDue ? .string(DateParsing.iso(due)) : .null,
            "due_end_at": end.map { .string(DateParsing.iso($0)) } ?? .null,
            "assignee_kind": .string(ids.isEmpty ? "unassigned" : "member"), "assignee_member_ids": .array(ids.map { .string($0) }), "assignee_member_id": ids.first.map { .string($0) } ?? .null,
        ]
        if section.kind == "shopping" { fields["quantity"] = qty.map { .number($0) } ?? .null; fields["unit"] = unit.isEmpty ? .null : .string(String(unit.prefix(40))) }
        let cleanProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines), cleanPlace = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if isMedical { fields["provider"] = cleanProvider.isEmpty ? .null : .string(String(cleanProvider.prefix(120))) }
        if hasPlace { fields["location"] = cleanPlace.isEmpty ? .null : .string(String(cleanPlace.prefix(200))) }
        let price = Double(amount.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil }
        if canRepeat { fields["recurrence"] = repeatRule?.json ?? .null }
        if isRenewal {
            fields["provider"] = cleanProvider.isEmpty ? .null : .string(String(cleanProvider.prefix(120)))
            fields["price"] = price.map { .number($0) } ?? .null
            if price != nil { fields["currency"] = .string("ILS") }
            fields["repeat_months"] = repeatMonths.map { .number(Double($0)) } ?? .null
        }
        // The sheet closes at once; the change shows right away and is saved in the background (offline it waits).
        dismiss()
        await home.update(task, fields: fields) { t in
            t.title = cleanTitle; t.notes = notes.isEmpty ? nil : notes; t.priority = priority == 0 ? nil : priority; t.dueAt = hasDue ? due : nil; t.dueEndAt = end
            t.assigneeIDs = ids; t.assigneeKind = ids.isEmpty ? "unassigned" : "member"
            if section.kind == "shopping" { t.quantity = qty; t.unit = unit.isEmpty ? nil : unit }
            if isMedical { t.provider = cleanProvider.isEmpty ? nil : cleanProvider }
            if hasPlace { t.location = cleanPlace.isEmpty ? nil : cleanPlace }
            if canRepeat { t.repeatRule = repeatRule }
            if isRenewal { t.provider = cleanProvider.isEmpty ? nil : cleanProvider; t.price = price; t.repeatMonths = repeatMonths }
        }
    }
}

// MARK: - Shared pieces

enum TaskPriority {
    static let all: [(value: Int, name: String)] = [(0, "ללא"), (1, "רגיל"), (2, "חשוב"), (3, "דחוף")]
    static func name(_ value: Int) -> String { all.first { $0.value == value }?.name ?? "ללא" }
    static func color(_ value: Int) -> Color { switch value { case 3: .fatCoral; case 2: .kcalAmber; case 1: .proteinBlue; default: .wellnessSecondary } }
}

/// "ד׳ 3 בדצמ׳ · 09:00" or "3 בדצמ׳ – 9 בדצמ׳". A time of exactly midnight means "no time" and is not shown.
enum TaskDates {
    static let locale = Locale(identifier: "he_IL")
    static func hasTime(_ date: Date) -> Bool {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date); return c.hour != 0 || c.minute != 0
    }
    static func summary(_ start: Date?, _ end: Date?) -> String? {
        guard let start else { return nil }
        let thisYear = Calendar.current.isDate(start, equalTo: Date(), toGranularity: .year)
        let day: Date.FormatStyle = thisYear ? .dateTime.day().month(.abbreviated).locale(locale) : .dateTime.day().month(.abbreviated).year().locale(locale)
        if let end, !Calendar.current.isDate(start, inSameDayAs: end) { return start.formatted(day) + " – " + end.formatted(day) }
        var text = Calendar.current.isDateInToday(start) ? "היום" : Calendar.current.isDateInTomorrow(start) ? "מחר" : start.formatted(.dateTime.weekday(.abbreviated).locale(locale)) + " " + start.formatted(day)
        if hasTime(start) { text += " · " + start.formatted(.dateTime.hour().minute().locale(locale)) }
        return text
    }
}

/// One tappable row: a tinted icon, the detail's name and its current value.
private struct DetailRow: View {
    let icon: String; let tint: Color; let title: String; let value: String
    var badge = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { DetailRowLabel(icon: icon, tint: tint, title: title, value: value, badge: badge) }.foregroundStyle(Color.wellnessInk)
    }
}

private struct DetailRowLabel: View {
    let icon: String; let tint: Color; let title: String; let value: String
    var badge = false
    var chevron = true
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title).font(.hb(.body)).foregroundStyle(Color.wellnessInk)
            Spacer(minLength: 8)
            if badge { Circle().fill(Color.fatCoral).frame(width: 8, height: 8) }
            Text(value).font(.hb(.subheadline)).foregroundStyle(value == "ללא" ? Color.wellnessSecondary : Color.wellnessInk).lineLimit(1)
            if chevron { Image(systemName: "chevron.left").font(.caption.weight(.semibold)).foregroundStyle(Color.wellnessSecondary.opacity(0.6)) }
        }.frame(minHeight: 40).contentShape(Rectangle())
    }
}

// MARK: - Date: one day or a range, on a calendar

/// Tap a day for a single date; tap a second, later day to make it a range ("מ־… עד …"). An optional time applies to the start.
struct TaskDateSheet: View {
    @Binding var hasDue: Bool
    @Binding var due: Date
    @Binding var hasEnd: Bool
    @Binding var dueEnd: Date
    /// Calendar events set their times in their own editor (start and end), and always have a date.
    var allowsTime = true
    var allowsNone = true
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date?
    @State private var end: Date?
    @State private var month = Date()
    @State private var withTime = false
    @State private var time = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.firstWeekday = 1; c.locale = TaskDates.locale; c.timeZone = .current; return c }
    private var monthStart: Date { cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(TaskDates.summary(start.map { applyTime($0) }, end) ?? "בחר יום").font(.hb(.title2, .bold)).contentTransition(.opacity)
                        Text(start == nil ? "הקש על יום בלוח." : end == nil ? "נמשך כמה ימים? הקש על יום הסיום." : "הקש על יום כדי להתחיל מחדש.")
                            .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                    }
                    quickChips
                    calendar.wellnessCard(padding: 12)
                    if allowsTime { VStack(spacing: 0) {
                        Toggle(isOn: $withTime.animation()) { Label(end == nil ? "שעה" : "שעת התחלה", systemImage: "clock") }.tint(Color.wellnessPrimary).accessibilityIdentifier("task-date-time")
                        if withTime {
                            DatePicker("", selection: $time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel).labelsHidden().environment(\.locale, TaskDates.locale).frame(maxHeight: 150)
                        }
                    }.wellnessCard(padding: 14) }
                }.padding(20)
            }
            .wellnessScreen().navigationTitle("מועד").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if allowsNone { Button("ללא מועד") { hasDue = false; hasEnd = false; dismiss() }.disabled(!hasDue && start == nil) }
                    else { Button("ביטול") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) { Button("אישור") { apply(); dismiss() }.bold().disabled(start == nil).accessibilityIdentifier("task-date-done") }
            }
            .onAppear {
                if hasDue {
                    start = cal.startOfDay(for: due); month = due
                    if hasEnd, !cal.isDate(due, inSameDayAs: dueEnd) { end = cal.startOfDay(for: dueEnd) }
                    if allowsTime, TaskDates.hasTime(due) { withTime = true; time = due }
                }
            }
        }
    }

    private var quickChips: some View {
        let today = cal.startOfDay(for: Date())
        let weekendOffset = (6 - cal.component(.weekday, from: today) + 7) % 7   // next Friday (today if Friday)
        let options: [(String, Date)] = [
            ("היום", today),
            ("מחר", cal.date(byAdding: .day, value: 1, to: today) ?? today),
            ("סוף השבוע", cal.date(byAdding: .day, value: weekendOffset, to: today) ?? today),
            ("בשבוע הבא", cal.date(byAdding: .day, value: 7, to: today) ?? today),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    let on = end == nil && start.map { cal.isDate($0, inSameDayAs: option.1) } == true
                    Button { withAnimation(.snappy) { start = option.1; end = nil; month = option.1 } } label: {
                        Text(option.0).font(.hb(.subheadline, .semibold)).padding(.horizontal, 14).frame(minHeight: 36)
                            .foregroundStyle(on ? Color.wellnessOnPrimary : Color.wellnessInk)
                            .background(on ? Color.wellnessPrimary : Color.wellnessCard, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.wellnessHairline, lineWidth: on ? 0 : 1))
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var calendar: some View {
        let first = cal.component(.weekday, from: monthStart) - 1
        let count = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let letters = ["א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳"]
        return VStack(spacing: 8) {
            HStack {
                Text(monthStart, format: .dateTime.month(.wide).year().locale(TaskDates.locale)).font(.hb(.headline, .bold))
                Spacer()
                Button { withAnimation(.snappy) { month = cal.date(byAdding: .month, value: -1, to: month) ?? month } } label: { Image(systemName: "chevron.right").frame(width: 40, height: 40) }.accessibilityLabel("חודש קודם")
                Button { withAnimation(.snappy) { month = cal.date(byAdding: .month, value: 1, to: month) ?? month } } label: { Image(systemName: "chevron.left").frame(width: 40, height: 40) }.accessibilityLabel("חודש הבא")
            }.foregroundStyle(Color.wellnessInk)
            HStack(spacing: 0) { ForEach(letters, id: \.self) { Text($0).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).frame(maxWidth: .infinity) } }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(0..<(first + count), id: \.self) { index in
                    if index < first { Color.clear.frame(height: 42) }
                    else { dayCell(cal.date(byAdding: .day, value: index - first, to: monthStart) ?? monthStart) }
                }
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let isStart = start.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let isEnd = end.map { cal.isDate($0, inSameDayAs: day) } ?? false
        let inside = start != nil && end != nil && day > start! && day < end!
        let edge = isStart || isEnd
        return Button { tap(day) } label: {
            Text("\(cal.component(.day, from: day))")
                .font(.hb(.callout, edge || cal.isDateInToday(day) ? .bold : .regular)).monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 42)
                .foregroundStyle(edge ? Color.wellnessOnPrimary : Color.wellnessInk)
                .background {
                    ZStack {
                        // The band joining the two ends of a range.
                        if inside || (end != nil && edge) {
                            Rectangle().fill(Color.wellnessPrimary.opacity(0.15))
                                .padding(.leading, isEnd ? 21 : 0).padding(.trailing, isStart ? 21 : 0)
                        }
                        if edge { Circle().fill(Color.wellnessPrimary).frame(width: 40, height: 40) }
                        else if cal.isDateInToday(day) { Circle().strokeBorder(Color.wellnessInk, lineWidth: 1.2).frame(width: 40, height: 40) }
                    }
                }
        }.buttonStyle(.plain)
            .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(TaskDates.locale)))
            .accessibilityAddTraits(edge ? [.isSelected] : [])
            .sensoryFeedback(.selection, trigger: edge)
    }

    private func tap(_ day: Date) {
        withAnimation(.snappy) {
            if let s = start, end == nil, day > s { end = day }          // second tap later: a range
            else { start = day; end = nil }                               // first tap, earlier day, or starting over
        }
    }

    private func applyTime(_ day: Date) -> Date {
        guard withTime else { return cal.startOfDay(for: day) }
        let parts = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: day) ?? day
    }

    private func apply() {
        guard let start else { return }
        hasDue = true
        due = applyTime(start)
        if let end {
            hasEnd = true
            // The range runs to the end of its last day.
            dueEnd = cal.date(bySettingHour: 23, minute: 59, second: 0, of: end) ?? end
        } else { hasEnd = false; dueEnd = due }
    }
}

// MARK: - Reminders

enum ReminderText {
    static let locale = Locale(identifier: "he_IL")
    static let days = ["ראשון", "שני", "שלישי", "רביעי", "חמישי", "שישי", "שבת"]
    static let beforeDue = [(0, "במועד"), (60, "שעה לפני המועד"), (1440, "יום לפני המועד"), (2880, "יומיים לפני המועד"), (10080, "שבוע לפני המועד")]
    static func describe(_ r: Backend.Reminder) -> String {
        let time = r.remindAt.formatted(.dateTime.hour().minute().locale(locale))
        if let minutes = r.beforeDueMinutes { return beforeDue.first { $0.0 == minutes }?.1 ?? "לפני המועד" }
        switch r.repeatRule {
        case "daily": return "כל יום ב־" + time
        case "weekly": return "כל יום " + days[(Calendar.current.component(.weekday, from: r.remindAt) - 1) % 7] + " ב־" + time
        default: return TaskDates.summary(r.remindAt, nil) ?? time
        }
    }
}

/// "Remind me", simplified: tap a suggestion and it is set. A specific time or a repeating reminder are one step away.
struct TaskReminderSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let task: HTask
    @State private var busy = false
    @State private var forMember = ""
    @State private var custom = Date().addingTimeInterval(3600)
    @State private var showCustom = false
    @State private var showRepeat = false
    @State private var repeatRule = "daily"
    @State private var weekday = Calendar.current.component(.weekday, from: Date())
    @State private var repeatTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var added = 0

    private var all: [Backend.Reminder] { home.reminders[task.id] ?? [] }
    private var myID: String { home.me?.id ?? "" }

    struct Suggestion { let label: String; let icon: String; let at: Date; let beforeDue: Int? }
    /// A task with a date gets reminders counted from it ("a day before"), which move with it; an all-day date counts
    /// from 09:00 on its day (as the server does). "In an hour" or "tomorrow" only make sense without a date, or when
    /// the date is close.
    private var suggestions: [Suggestion] {
        let now = Date(), c = Calendar.current
        var list: [Suggestion] = []
        if let due = task.dueAt, due > now {
            let timed = TaskDates.hasTime(due)
            let base = timed ? due : (c.date(bySettingHour: 9, minute: 0, second: 0, of: due) ?? due)
            let options: [(Int, String, String)] = timed
                ? [(0, "בזמן המועד", "bell.fill"), (60, "שעה לפני", "clock"), (1440, "יום לפני", "calendar"), (10080, "שבוע לפני", "calendar.badge.clock")]
                : [(0, "ביום המועד ב־9:00", "sun.max.fill"), (1440, "יום לפני ב־9:00", "calendar"), (2880, "יומיים לפני", "calendar"), (10080, "שבוע לפני", "calendar.badge.clock")]
            for (minutes, label, icon) in options {
                let at = base.addingTimeInterval(-Double(minutes) * 60)
                if at > now { list.append(Suggestion(label: label, icon: icon, at: at, beforeDue: minutes)) }
            }
            if due.timeIntervalSince(now) > 2 * 86_400 { return list }
        }
        list.append(Suggestion(label: "בעוד שעה", icon: "clock", at: now.addingTimeInterval(3600), beforeDue: nil))
        if let tonight = c.date(bySettingHour: 20, minute: 0, second: 0, of: now), tonight.timeIntervalSince(now) > 3600 { list.append(Suggestion(label: "הערב 20:00", icon: "moon.fill", at: tonight, beforeDue: nil)) }
        if let tomorrow = c.date(byAdding: .day, value: 1, to: now), let morning = c.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow),
           task.dueAt.map({ morning < $0 }) ?? true { list.append(Suggestion(label: "מחר 09:00", icon: "sun.max.fill", at: morning, beforeDue: nil)) }
        return list
    }
    /// The reminder of mine (or my suggestion to the chosen member) that a suggestion already set, if any.
    private func existing(_ s: Suggestion) -> Backend.Reminder? {
        let target = forMember.isEmpty ? myID : forMember
        return all.first { r in
            r.memberID == target && r.repeatRule == "none" &&
                (s.beforeDue.map { r.beforeDueMinutes == $0 } ?? (r.beforeDueMinutes == nil && abs(r.remindAt.timeIntervalSince(s.at)) < 90))
        }
    }

    /// "לי" or "לנועה", for the buttons ("להזכיר לי בזמן הזה").
    private var targetName: String { forMember.isEmpty ? "לי" : "ל\(home.member(forMember)?.name ?? "בן הבית")" }

    var body: some View {
        NavigationStack {
            List {
                let proposals = all.filter { $0.status == "proposed" && $0.memberID == myID }
                if !proposals.isEmpty {
                    Section {
                        ForEach(proposals) { r in
                            HStack(alignment: .top, spacing: 12) {
                                MemberAvatar(member: home.member(r.proposedBy), size: 36)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("\(home.member(r.proposedBy)?.name ?? "") מציע/ה להזכיר לך").font(.hb(.subheadline, .semibold))
                                    Text(ReminderText.describe(r)).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                                    HStack {
                                        Button("אישור") { run { await home.approveReminder(r) } }.buttonStyle(.borderedProminent).tint(Color.wellnessPrimary)
                                        Button("לא תודה", role: .destructive) { run { await home.removeReminder(r) } }.buttonStyle(.bordered)
                                    }
                                }
                            }.padding(.vertical, 4)
                        }
                    } header: { Label("מחכות לאישור שלך", systemImage: "hand.raised.fill") }
                }

                // 1. Who gets it: the same avatars as when assigning a task.
                let others = home.members.filter { $0.id != myID }
                if !others.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                personButton(id: "", member: home.me, name: "אני")
                                ForEach(others) { m in personButton(id: m.id, member: m, name: m.name) }
                            }.padding(.vertical, 4).padding(.horizontal, 2)
                        }.accessibilityIdentifier("reminder-for")
                        if !forMember.isEmpty {
                            Label(home.isAdmin ? "התזכורת תיקבע ל\(home.member(forMember)?.name ?? "בן הבית") מיד, והוא/היא יקבל/תקבל הודעה."
                                               : "זו הצעה: היא תפעל אחרי ש\(home.member(forMember)?.name ?? "בן הבית") יאשר/תאשר אותה.",
                                  systemImage: home.isAdmin ? "checkmark.seal.fill" : "paperplane.fill")
                                .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                        }
                    } header: { Text("למי להזכיר") }
                }

                // 2. When: tap a time to set it, tap again to remove it.
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(suggestions, id: \.label) { s in
                            let set = existing(s)
                            Button { if let set { run { await home.removeReminder(set) } } else { add(s.at, beforeDue: s.beforeDue) } } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: set != nil ? "checkmark.circle.fill" : s.icon).font(.title3).foregroundStyle(set != nil ? Color.wellnessOnPrimary : Color.kcalAmber)
                                    Text(s.label).font(.hb(.subheadline, .semibold)).foregroundStyle(set != nil ? Color.wellnessOnPrimary : Color.wellnessInk).multilineTextAlignment(.center)
                                    Text(s.at.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(ReminderText.locale)))
                                        .font(.hb(.caption2)).foregroundStyle(set != nil ? Color.wellnessOnPrimary.opacity(0.85) : Color.wellnessSecondary)
                                }.frame(maxWidth: .infinity, minHeight: 84).padding(.vertical, 4)
                                    .background(set != nil ? Color.wellnessPrimary : Color.wellnessCanvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(set != nil ? .clear : Color.wellnessHairline))
                            }.buttonStyle(.plain).disabled(busy)
                                .accessibilityAddTraits(set != nil ? .isSelected : [])
                        }
                    }.listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } header: { Text("מתי להזכיר") } footer: {
                    Text("נגיעה קובעת, נגיעה נוספת מבטלת. אפשר לבחור כמה." + (task.dueAt != nil ? " תזכורת לפני המועד זזה איתו אם משנים את התאריך." : ""))
                }

                // 3. Another time, or every day / week.
                Section {
                    DisclosureGroup(isExpanded: $showCustom) {
                        DatePicker("תאריך ושעה", selection: $custom, in: Date()..., displayedComponents: [.date, .hourAndMinute]).environment(\.locale, ReminderText.locale)
                        Button { add(custom) } label: { Label("להזכיר \(targetName) בזמן הזה", systemImage: "bell.badge.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Color.wellnessPrimary).disabled(busy)
                    } label: { Label("בזמן אחר", systemImage: "calendar.badge.clock") }
                    DisclosureGroup(isExpanded: $showRepeat) {
                        Picker("כל", selection: $repeatRule) { Text("כל יום").tag("daily"); Text("כל שבוע").tag("weekly") }.pickerStyle(.segmented)
                        if repeatRule == "weekly" { Picker("ביום", selection: $weekday) { ForEach(1...7, id: \.self) { Text(ReminderText.days[$0 - 1]).tag($0) } } }
                        DatePicker("בשעה", selection: $repeatTime, displayedComponents: .hourAndMinute).environment(\.locale, ReminderText.locale)
                        Button { add(firstRepeat(), repeatRule: repeatRule) } label: { Label("להזכיר \(targetName) \(repeatRule == "daily" ? "כל יום" : "כל שבוע")", systemImage: "repeat").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(Color.wellnessPrimary).disabled(busy).accessibilityIdentifier("reminder-repeat-set")
                    } label: { Label("תזכורת חוזרת", systemImage: "repeat") }
                }

                // 4. What is already set, with whom it is for.
                let active = all.filter { ($0.status == "active" && $0.memberID == myID) || ($0.proposedBy == myID && $0.memberID != myID) }
                if !active.isEmpty {
                    Section {
                        ForEach(active) { r in
                            let waiting = r.status == "proposed"
                            let forOther = r.memberID != myID
                            // Set for me by the admin: it stays until the admin removes it.
                            let setByAdmin = !forOther && r.proposedBy != nil && r.proposedBy != myID
                            HStack(spacing: 12) {
                                MemberAvatar(member: home.member(r.memberID), size: 32).opacity(waiting ? 0.5 : 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Label(ReminderText.describe(r), systemImage: r.repeatRule == "none" ? "bell.fill" : "repeat")
                                        .font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk)
                                    Text(waiting ? "ממתינה לאישור של \(home.member(r.memberID)?.name ?? "")"
                                         : forOther ? "ל\(home.member(r.memberID)?.name ?? "")"
                                         : setByAdmin ? "לך · נקבעה ע״י \(home.member(r.proposedBy)?.name ?? "")" : "לך")
                                        .font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                                }
                                Spacer()
                                if !setByAdmin {
                                    Button { run { await home.removeReminder(r) } } label: { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(Color.wellnessSecondary) }
                                        .buttonStyle(.plain).accessibilityLabel("ביטול התזכורת")
                                }
                            }
                        }
                    } header: { Text(active.count > 1 ? "נקבעו \(active.count) תזכורות" : "נקבעה תזכורת") }
                }
            }
            .wellnessList().navigationTitle("תזכורת").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סיום") { dismiss() }.bold() } }
            .sensoryFeedback(.success, trigger: added)
            .task {
                // "Another time" starts from the day before a far-off date, at 09:00, not from an hour from now.
                if let due = task.dueAt, due.timeIntervalSinceNow > 2 * 86_400, let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: due),
                   let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: dayBefore) { custom = morning }
                await home.loadReminders()
            }
        }
    }

    /// A person to remind, as an avatar (like choosing who a task is on). Empty id = me.
    private func personButton(id: String, member: HMember?, name: String) -> some View {
        let on = forMember == id
        return Button { withAnimation(.snappy) { forMember = id } } label: {
            VStack(spacing: 4) {
                MemberAvatar(member: member, size: 44)
                    .overlay(Circle().strokeBorder(on ? Color.wellnessPrimary : .clear, lineWidth: 2.5).padding(-3))
                    .opacity(on ? 1 : 0.5)
                Text(name).font(.hb(.caption, on ? .bold : .regular)).foregroundStyle(on ? Color.wellnessInk : Color.wellnessSecondary).lineLimit(1)
            }.frame(minWidth: 56)
        }
        .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier(id.isEmpty ? "reminder-for-me" : "reminder-for-\(id)")
        .sensoryFeedback(.selection, trigger: on)
    }

    private func firstRepeat() -> Date {
        var parts = Calendar.current.dateComponents([.hour, .minute], from: repeatTime)
        if repeatRule == "weekly" { parts.weekday = weekday }
        return Calendar.current.nextDate(after: Date(), matching: parts, matchingPolicy: .nextTime) ?? Date().addingTimeInterval(86_400)
    }
    private func run(_ work: @escaping () async -> Void) { busy = true; Task { await work(); busy = false } }
    private func add(_ date: Date, repeatRule: String = "none", beforeDue: Int? = nil) {
        run {
            if await home.addReminder(task, at: date, repeatRule: repeatRule, beforeDueMinutes: beforeDue, forMember: forMember.isEmpty ? nil : forMember) {
                added += 1; showCustom = false; showRepeat = false
            }
        }
    }
}
