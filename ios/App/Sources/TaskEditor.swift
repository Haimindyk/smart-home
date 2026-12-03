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
    @State private var commentCount = 0

    private var isInfo: Bool { section.kind == "info" }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("כותרת", text: $title, axis: .vertical).font(.hb(.title3, .semibold)).lineLimit(1...3)
                    TextField("הערות", text: $notes, axis: .vertical).lineLimit(1...6).foregroundStyle(Color.wellnessInk)
                    let links = Links.urls(in: notes)
                    if !links.isEmpty { NoteLinkChips(urls: links).accessibilityIdentifier("task-note-links") }
                }
                if !isInfo {
                    Section {
                        DetailRow(icon: "calendar", tint: .proteinBlue, title: "מועד", value: TaskDates.summary(hasDue ? due : nil, hasDue && hasEnd ? dueEnd : nil) ?? "ללא") { pickingDate = true }
                            .accessibilityIdentifier("task-date")
                        if !task.isCompleted {
                            DetailRow(icon: "bell.fill", tint: .kcalAmber, title: "תזכורת", value: reminderSummary, badge: pendingProposals > 0) { editingReminders = true }
                                .accessibilityIdentifier("task-reminders")
                        }
                        priorityRow
                        assigneeRow
                    }
                }
                if section.kind == "shopping" {
                    Section { HStack { TextField("כמות", text: $quantity).keyboardType(.decimalPad); Divider(); TextField("יחידה (ק״ג, יח׳…)", text: $unit) } }
                }
                AttachmentsSection(taskID: task.id)
                if !isInfo && task.parentID == nil { subtasks }
            }
            .wellnessList().navigationTitle(isInfo ? "הערה" : "משימה").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("שמירה") { Task { await save() } }.bold().disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
                ToolbarItemGroup(placement: .bottomBar) {
                    if !isInfo {
                        Button { chatting = true } label: {
                            Label(commentCount > 0 ? "שיחה · \(commentCount)" : "שיחה", systemImage: commentCount > 0 ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                                .labelStyle(.titleAndIcon)
                        }.accessibilityIdentifier("task-chat-open")
                    }
                    Spacer()
                    moreMenu
                }
            }
            .confirmationDialog("למחוק?", isPresented: $confirmDelete, titleVisibility: .visible) { Button("מחיקה", role: .destructive) { Task { await home.delete(task); dismiss() } } }
            .sheet(isPresented: $pickingDate) {
                TaskDateSheet(hasDue: $hasDue, due: $due, hasEnd: $hasEnd, dueEnd: $dueEnd).presentationDetents([.large]).presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $editingReminders) { TaskReminderSheet(task: task).environmentObject(home).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
            .sheet(isPresented: $chatting, onDismiss: { Task { await loadCommentCount() } }) { TaskChatSheet(task: task).environmentObject(home).presentationDragIndicator(.visible) }
            .onAppear(perform: load)
            .task { await home.loadReminders(); await loadCommentCount() }
        }
    }

    // MARK: Rows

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
            DetailRowLabel(icon: "person.2.fill", tint: .fatCoral, title: "מי אחראי", value: assignees.isEmpty ? "כולם" : "", chevron: false)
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
                    } label: { Label("העברה למדור אחר", systemImage: "arrow.right.doc.on.clipboard") }.accessibilityIdentifier("task-move")
                }
            }
            Button(role: .destructive) { confirmDelete = true } label: { Label("מחיקה", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle").font(.title3) }.accessibilityLabel("עוד").accessibilityIdentifier("task-more")
    }

    // MARK: Data

    private var myReminders: [Backend.Reminder] {
        (home.reminders[task.id] ?? []).filter { $0.memberID == home.me?.id && $0.status == "active" }
    }
    private var pendingProposals: Int {
        (home.reminders[task.id] ?? []).filter { $0.status == "proposed" && $0.memberID == home.me?.id }.count
    }
    private var reminderSummary: String {
        if pendingProposals > 0 { return "הצעה ממתינה לאישורך" }
        switch myReminders.count {
        case 0: return "ללא"
        case 1: return ReminderText.describe(myReminders[0])
        default: return "\(myReminders.count) תזכורות"
        }
    }
    private func loadCommentCount() async {
        if let loaded = await home.comments(for: task) { commentCount = loaded.count }
    }
    private func load() {
        title = task.title; notes = task.notes ?? ""; priority = task.priority ?? 0
        if let d = task.dueAt { hasDue = true; due = d }
        if let e = task.dueEndAt { hasEnd = true; dueEnd = e } else { dueEnd = due }
        assignees = Set(task.assigneeIDs); quantity = task.quantity.map { $0.formatted() } ?? ""; unit = task.unit ?? ""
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
        await home.update(task, fields: fields) { t in
            t.title = cleanTitle; t.notes = notes.isEmpty ? nil : notes; t.priority = priority == 0 ? nil : priority; t.dueAt = hasDue ? due : nil; t.dueEndAt = end
            t.assigneeIDs = ids; t.assigneeKind = ids.isEmpty ? "unassigned" : "member"
            if section.kind == "shopping" { t.quantity = qty; t.unit = unit.isEmpty ? nil : unit }
        }
        dismiss()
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
                    VStack(spacing: 0) {
                        Toggle(isOn: $withTime.animation()) { Label(end == nil ? "שעה" : "שעת התחלה", systemImage: "clock") }.tint(Color.wellnessPrimary).accessibilityIdentifier("task-date-time")
                        if withTime {
                            DatePicker("", selection: $time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel).labelsHidden().environment(\.locale, TaskDates.locale).frame(maxHeight: 150)
                        }
                    }.wellnessCard(padding: 14)
                }.padding(20)
            }
            .wellnessScreen().navigationTitle("מועד").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ללא מועד") { hasDue = false; hasEnd = false; dismiss() }.disabled(!hasDue && start == nil) }
                ToolbarItem(placement: .confirmationAction) { Button("אישור") { apply(); dismiss() }.bold().disabled(start == nil).accessibilityIdentifier("task-date-done") }
            }
            .onAppear {
                if hasDue {
                    start = cal.startOfDay(for: due); month = due
                    if hasEnd, !cal.isDate(due, inSameDayAs: dueEnd) { end = cal.startOfDay(for: dueEnd) }
                    if TaskDates.hasTime(due) { withTime = true; time = due }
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
    static let beforeDue = [(60, "שעה לפני המועד"), (1440, "יום לפני המועד"), (2880, "יומיים לפני"), (10080, "שבוע לפני")]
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

    private var suggestions: [(label: String, icon: String, at: Date, beforeDue: Int?)] {
        let now = Date(), c = Calendar.current
        var list: [(label: String, icon: String, at: Date, beforeDue: Int?)] = [("בעוד שעה", "clock", now.addingTimeInterval(3600), nil)]
        if let tonight = c.date(bySettingHour: 20, minute: 0, second: 0, of: now), tonight.timeIntervalSince(now) > 3600 { list.append(("הערב 20:00", "moon.fill", tonight, nil)) }
        if let tomorrow = c.date(byAdding: .day, value: 1, to: now), let morning = c.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) { list.append(("מחר 09:00", "sun.max.fill", morning, nil)) }
        if let due = task.dueAt {
            for (minutes, label) in ReminderText.beforeDue.prefix(2) where due.addingTimeInterval(-Double(minutes) * 60) > now {
                list.append((label, "calendar.badge.clock", now, minutes))
            }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            List {
                let proposals = all.filter { $0.status == "proposed" && $0.memberID == myID }
                if !proposals.isEmpty {
                    Section("הצעות לאישורך") {
                        ForEach(proposals) { r in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(home.member(r.proposedBy)?.name ?? "") מציע/ה: \(ReminderText.describe(r))").font(.hb(.subheadline))
                                HStack {
                                    Button("אישור") { run { await home.approveReminder(r) } }.buttonStyle(.borderedProminent).tint(Color.wellnessPrimary)
                                    Button("לא תודה", role: .destructive) { run { await home.removeReminder(r) } }.buttonStyle(.bordered)
                                }
                            }.padding(.vertical, 4)
                        }
                    }
                }
                let active = all.filter { ($0.status == "active" && $0.memberID == myID) || ($0.status == "proposed" && $0.proposedBy == myID && $0.memberID != myID) }
                if !active.isEmpty {
                    Section("מוגדר") {
                        ForEach(active) { r in
                            let waiting = r.status == "proposed"
                            HStack {
                                Label(waiting ? "\(ReminderText.describe(r)) · ממתין ל\(home.member(r.memberID)?.name ?? "")" : ReminderText.describe(r),
                                      systemImage: waiting ? "hourglass" : r.repeatRule == "none" ? "bell.fill" : "repeat")
                                    .foregroundStyle(waiting ? Color.wellnessSecondary : Color.wellnessInk)
                                Spacer()
                                Button { run { await home.removeReminder(r) } } label: { Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(Color.wellnessSecondary) }
                                    .buttonStyle(.plain).accessibilityLabel("ביטול")
                            }
                        }
                    }
                }
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(suggestions, id: \.label) { s in
                            Button { add(s.at, beforeDue: s.beforeDue) } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: s.icon).font(.title3).foregroundStyle(Color.kcalAmber)
                                    Text(s.label).font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk).multilineTextAlignment(.center)
                                }.frame(maxWidth: .infinity, minHeight: 72)
                                    .background(Color.wellnessCanvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }.buttonStyle(.plain).disabled(busy)
                        }
                    }.listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    DisclosureGroup("זמן אחר", isExpanded: $showCustom) {
                        DatePicker("מתי", selection: $custom, in: Date()..., displayedComponents: [.date, .hourAndMinute]).environment(\.locale, ReminderText.locale)
                        Button("קבע תזכורת") { add(custom) }.disabled(busy)
                    }
                    DisclosureGroup("תזכורת חוזרת", isExpanded: $showRepeat) {
                        Picker("כל", selection: $repeatRule) { Text("כל יום").tag("daily"); Text("כל שבוע").tag("weekly") }.pickerStyle(.segmented)
                        if repeatRule == "weekly" { Picker("ביום", selection: $weekday) { ForEach(1...7, id: \.self) { Text(ReminderText.days[$0 - 1]).tag($0) } } }
                        DatePicker("בשעה", selection: $repeatTime, displayedComponents: .hourAndMinute).environment(\.locale, ReminderText.locale)
                        Button("קבע תזכורת חוזרת") { add(firstRepeat(), repeatRule: repeatRule) }.disabled(busy).accessibilityIdentifier("reminder-repeat-set")
                    }
                } header: { Text("להזכיר") } footer: {
                    Text(forMember.isEmpty ? "התזכורת מגיעה רק אליך, פעם אחת, ואפשר לסמן ממנה \"בוצע\". אם תתעלם ממנה לא יגיעו עוד התראות." : "זו הצעה: היא תפעל רק אחרי ש\(home.member(forMember)?.name ?? "בן הבית") יאשר/תאשר אותה.")
                }
                let others = home.members.filter { $0.id != myID }
                if !others.isEmpty {
                    Section {
                        Picker("בשביל", selection: $forMember) {
                            Text("אני").tag("")
                            ForEach(others) { m in Text(m.name).tag(m.id) }
                        }.accessibilityIdentifier("reminder-for")
                    }
                }
            }
            .wellnessList().navigationTitle("תזכורת").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סיום") { dismiss() }.bold() } }
            .sensoryFeedback(.success, trigger: added)
            .task { await home.loadReminders() }
        }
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

// MARK: - Conversation

/// The task's conversation in its own sheet, like a messages thread.
struct TaskChatSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let task: HTask
    @State private var comments: [Backend.TaskComment] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var loaded = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if loaded && comments.isEmpty {
                            ContentUnavailableView("אין עדיין הודעות", systemImage: "bubble.left.and.bubble.right", description: Text("שאלה על המשימה? (למשל ״איזה מרכך?״). מי שמשויך אליה יקבל התראה מיד."))
                                .padding(.top, 40)
                        }
                        ForEach(comments) { c in bubble(c).id(c.id) }
                    }.padding(16)
                }
                .onChange(of: comments.count) { _, _ in if let last = comments.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("הודעה…", text: $draft, axis: .vertical).lineLimit(1...4)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.wellnessHairline))
                        .accessibilityIdentifier("task-chat-field")
                    Button { send() } label: {
                        Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(Color.wellnessOnPrimary).frame(width: 40, height: 40).background(Color.wellnessPrimary, in: Circle())
                    }.disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("שליחה").accessibilityIdentifier("task-chat-send")
                }.padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
            }
            .wellnessScreen().navigationTitle(task.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סגירה") { dismiss() } } }
            .task(id: home.liveChanges) { if let list = await home.comments(for: task) { comments = list }; loaded = true }
        }
    }
    private func bubble(_ c: Backend.TaskComment) -> some View {
        let mine = c.authorID == home.me?.id
        return HStack(alignment: .bottom, spacing: 8) {
            if mine { Spacer(minLength: 40) } else { MemberAvatar(member: home.member(c.authorID), size: 28) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine { Text(home.member(c.authorID)?.name ?? "?").font(.hb(.caption2, .semibold)).foregroundStyle(Color.wellnessSecondary) }
                Text(Links.attributed(c.body)).font(.hb(.body)).foregroundStyle(mine ? Color.wellnessOnPrimary : Color.wellnessInk).tint(mine ? Color.wellnessOnPrimary : Color.wellnessPrimary)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(mine ? Color.wellnessPrimary : Color.wellnessCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text(c.createdAt.formatted(.relative(presentation: .named))).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
            }
            if !mine { Spacer(minLength: 40) }
        }
        .contextMenu {
            if mine { Button(role: .destructive) { Task { if await home.deleteComment(c) { comments.removeAll { $0.id == c.id } } } } label: { Label("מחיקה", systemImage: "trash") } }
        }
    }
    private func send() {
        let text = draft
        sending = true
        Task {
            if await home.postComment(text, on: task) {
                draft = ""
                if let list = await home.comments(for: task) { comments = list }
            }
            sending = false
        }
    }
}
