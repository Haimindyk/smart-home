import SwiftUI
import WellnessCore

// MARK: - Chores

struct ChorePanelBody: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    @State private var confirmDelete: HChore?
    @State private var editing: HChore?
    @State private var draft = ""
    private func status(_ chore: HChore) -> (text: String, color: Color) {
        guard let due = chore.nextDue else { return ("", Color.wellnessSecondary) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = home.timeZone
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: due)).day ?? 0
        switch days {
        case -1: return ("מאתמול", .fatCoralText)
        case ..<0: return ("באיחור של \(Self.dayCount(-days))", .fatCoralText)
        case 0: return ("להיום", .kcalAmberText)
        case 1: return ("מחר", Color.wellnessSecondary)
        default: return ("בעוד \(Self.dayCount(days))", Color.wellnessSecondary)
        }
    }
    /// "יום", "יומיים", "5 ימים".
    static func dayCount(_ n: Int) -> String { n == 1 ? "יום" : n == 2 ? "יומיים" : "\(n) ימים" }
    private func repeatText(_ c: HChore) -> String {
        let n = max(1, c.intervalN)
        switch c.freq {
        case "daily": return n == 1 ? "כל יום" : n == 2 ? "כל יומיים" : "כל \(n) ימים"
        case "weekly": return n == 1 ? "כל שבוע" : n == 2 ? "כל שבועיים" : "כל \(n) שבועות"
        case "monthly": return n == 1 ? "כל חודש" : n == 2 ? "כל חודשיים" : "כל \(n) חודשים"
        default: return "לפי הצורך"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.wellnessOnPrimary).frame(width: 26, height: 26).background(Color.wellnessPrimary.opacity(0.9), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                TextField("מטלה חדשה (כל שבוע)…", text: $draft).font(.hb(.subheadline)).submitLabel(.done)
                    .onSubmit { let text = draft; draft = ""; Task { await home.addChore(title: text, section: section, freq: "weekly", interval: 1) } }
            }.padding(.horizontal, 10).frame(minHeight: 44).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.wellnessHairline))
            let chores = home.chores(in: section.id)
            if chores.isEmpty { Text("אין מטלות עדיין").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).frame(maxWidth: .infinity).padding(.vertical, 22) }
            ForEach(chores) { chore in
                let s = status(chore)
                let isDue = (chore.nextDue ?? .distantFuture) <= Date()
                HStack(spacing: 8) {
                    Button { guard !SwipeGuard.justSwiped else { return }; Task { await home.complete(chore) } } label: {
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).frame(width: 36, height: 36)
                            .foregroundStyle(isDue ? Color.wellnessOnPrimary : Color.wellnessInk)
                            .background(isDue ? Color.wellnessPrimary : Color.clear, in: Circle())
                            .overlay(Circle().strokeBorder(isDue ? Color.clear : Color.wellnessHairline, lineWidth: 1.5))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(PressableStyle()).sensoryFeedback(.success, trigger: chore.nextDue).accessibilityLabel("סמן \(chore.title) כבוצע").accessibilityIdentifier("chore-complete-\(chore.id)")
                    Button { guard !SwipeGuard.justSwiped else { return }; editing = chore } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                if let e = chore.emoji, !e.isEmpty { Text(e).font(.hb(.subheadline)) }
                                Text(chore.title).font(.hb(.callout, .medium)).foregroundStyle(isDue ? Color.wellnessInk : Color.wellnessSecondary).multilineTextAlignment(.leading)
                            }
                            HStack(spacing: 6) {
                                Text(repeatText(chore)).font(.hb(.caption2, .medium)).padding(.horizontal, 7).frame(height: 20).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                if !s.text.isEmpty { Text(s.text).font(.hb(.caption2, .semibold)).foregroundStyle(s.color) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("chore-open-\(chore.id)")
                    if !chore.assigneeIDs.isEmpty {
                        AssigneeButton(currentID: chore.assigneeIDs.first, size: 30, ids: chore.assigneeIDs, badge: true) { id in Task { await home.setAssignee(chore, to: id) } }.accessibilityIdentifier("chore-assignee-\(chore.id)")
                    } else {
                        AssigneeButton(currentID: nil, size: 30) { id in Task { await home.setAssignee(chore, to: id) } }.accessibilityIdentifier("chore-assignee-\(chore.id)")
                    }
                    ChoreHistoryButton(chore: chore)
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.wellnessChip.opacity(0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.wellnessHairline))
                .swipeToDelete { confirmDelete = chore }
            }
        }
        .sheet(item: $editing) { ChoreEditorSheet(chore: $0).environmentObject(home) }
        .confirmationDialog("למחוק את המטלה?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("מחיקה", role: .destructive) { if let c = confirmDelete { Task { await home.delete(c) } }; confirmDelete = nil }
        }
    }
}

/// Last completions of a chore (who and when), in a small popover like the web app's history button.
struct ChoreHistoryButton: View {
    @EnvironmentObject private var home: HomeStore
    let chore: HChore
    @State private var open = false
    @State private var rows: [(who: String, when: Date)] = []
    @State private var loaded = false
    var body: some View {
        Button { open = true } label: { Image(systemName: "clock.arrow.circlepath").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.wellnessSecondary).frame(width: 36, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("היסטוריית ביצוע").accessibilityIdentifier("chore-history-\(chore.id)")
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("היסטוריה").font(.hb(.caption, .semibold)).foregroundStyle(Color.wellnessSecondary)
                    if !loaded { ProgressView() }
                    else if rows.isEmpty { Text("עוד לא בוצע").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary) }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        HStack { Text(r.who).font(.hb(.footnote)); Spacer(minLength: 16); Text(r.when, format: .dateTime.day().month(.abbreviated)).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary) }
                    }
                }.padding(14).frame(minWidth: 230).presentationCompactAdaptation(.popover)
                    .task { rows = await home.completions(of: chore); loaded = true }
            }
    }
}

// MARK: - Quick add (the + button on the home tab)

struct QuickAddSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var sectionID = ""
    @State private var title = ""
    @State private var quantity = ""
    @State private var freq = "weekly"
    @State private var interval = 1
    @State private var saving = false
    @FocusState private var focused: Bool
    /// Documents need a file, so they are added from their own category.
    private var sections: [HSection] { home.displaySections.filter { $0.kind != "documents" } }
    private var section: HSection? { sections.first { $0.id == sectionID } ?? sections.first }
    private var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty && section != nil && !saving }
    private var prompt: String {
        switch section?.kind ?? "" {
        case "shopping": "מה צריך לקנות?"
        case "chores": "איזו מטלה חוזרת?"
        case "info": "מה לרשום?"
        case "medical": "איזה תור או טיפול?"
        case "renewals": "מה צריך לחדש?"
        default: "מה צריך לעשות?"
        }
    }
    private var heading: String {
        switch section?.kind ?? "" {
        case "shopping": "פריט לקנייה"
        case "chores": "מטלה חוזרת"
        case "info": "הערה חדשה"
        case "medical": "תור חדש"
        case "renewals": "חידוש חדש"
        default: "משימה חדשה"
        }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField(prompt, text: $title, axis: .vertical)
                            .font(.hb(.title3, .semibold)).lineLimit(1...4).focused($focused)
                            .submitLabel(.done).onSubmit { if canSave { Task { await add() } } }
                            .accessibilityIdentifier("quick-add-title")
                        if section?.kind == "shopping" {
                            Divider()
                            HStack(spacing: 10) {
                                Image(systemName: "number").font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessSecondary)
                                TextField("כמות (לא חובה)", text: $quantity).keyboardType(.decimalPad).decimalInput($quantity, integer: 4, fraction: 2).font(.hb(.body))
                            }
                        }
                    }.wellnessCard()
                    if sections.count > 1 {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("לאיזו קטגוריה?").font(.hb(.footnote, .semibold)).foregroundStyle(Color.wellnessSecondary).padding(.horizontal, 4)
                            ScrollViewReader { proxy in
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(sections) { item in
                                            Button { withAnimation(.snappy) { sectionID = item.id } } label: { SectionChip(section: item, selected: item.id == section?.id) }
                                                .buttonStyle(PressableStyle()).id(item.id).accessibilityIdentifier("quick-add-section-\(item.id)")
                                        }
                                    }.padding(.horizontal, 4).padding(.vertical, 2)
                                }.scrollClipDisabled()
                                .onAppear { if let id = section?.id { proxy.scrollTo(id, anchor: .center) } }
                            }
                        }.sensoryFeedback(.selection, trigger: sectionID)
                    }
                    if section?.kind == "chores" {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("כל כמה זמן?", systemImage: "arrow.triangle.2.circlepath").font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk)
                            Picker("כל", selection: $freq) { Text("יום").tag("daily"); Text("שבוע").tag("weekly"); Text("חודש").tag("monthly") }.pickerStyle(.segmented)
                            Stepper(value: $interval, in: 1...60) {
                                Text(interval == 1 ? (freq == "daily" ? "כל יום" : freq == "weekly" ? "כל שבוע" : "כל חודש") : "כל \(interval) " + (freq == "daily" ? "ימים" : freq == "weekly" ? "שבועות" : "חודשים")).font(.hb(.body))
                            }
                        }.wellnessCard()
                    }
                }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively).keyboardDoneButton()
            .background(Color.wellnessCanvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button { Task { await add() } } label: {
                    if saving { ProgressView().tint(Color.wellnessOnPrimary) } else { Text(section.map { "הוספה ל\($0.name)" } ?? "הוספה").lineLimit(1) }
                }.buttonStyle(PrimaryButton()).disabled(!canSave).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.wellnessCanvas).accessibilityIdentifier("quick-add-save")
            }
            .navigationTitle(heading).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } } }
            .onAppear {
                sectionID = home.currentSection.flatMap { current in sections.contains { $0.id == current.id } ? current.id : nil } ?? sections.first?.id ?? ""
                focused = true
            }
        }
    }
    @MainActor private func add() async {
        guard let section, canSave else { return }
        saving = true; defer { saving = false }
        if section.kind == "chores" { await home.addChore(title: title, section: section, freq: freq, interval: interval) }
        else { await home.addTask(title: title, section: section, isNote: section.kind == "info", quantity: Double(quantity.replacingOccurrences(of: ",", with: "."))) }
        home.selectedSectionID = section.id
        dismiss()
    }
}

// MARK: - Calendar

struct CalendarScreen: View {
    @EnvironmentObject private var home: HomeStore
    @EnvironmentObject private var store: AppStore
    @State private var month = Date()
    @State private var selected: Date?
    @State private var editing: HEvent?
    @State private var editingTask: HTask?
    @State private var editingChore: HChore?
    @State private var subscribing = false
    @State private var importing = false
    @State private var adding = false
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = home.timeZone; c.firstWeekday = 1; c.locale = Locale(identifier: "he_IL"); return c }
    /// Everything with a date shows here, like the web calendar: events (including several-day ones), tasks with a
    /// due date or date range, and each chore's next due day.
    private enum Item { case event(HEvent), task(HTask), chore(HChore) }
    private struct Occurrence: Identifiable {
        let item: Item; let key: String; let date: Date
        /// The whole span (several-day events and tasks with a date range); equal for a one-day item.
        var start: Date; var end: Date
        var id: String { key + "\(date.timeIntervalSince1970)" }
    }
    private var monthStart: Date { cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month }
    /// Each day from `start` to `end` (inclusive, at most a year) that falls inside the shown month.
    private func days(from start: Date, to end: Date, monthEnd: Date) -> [Date] {
        var out: [Date] = []; var day = cal.startOfDay(for: start); let last = cal.startOfDay(for: max(start, end))
        var guardCount = 0
        while day <= last, guardCount < 366 {
            if day >= monthStart, day < monthEnd { out.append(day) }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next; guardCount += 1
        }
        return out
    }
    private var occurrences: [Occurrence] {
        guard let range = cal.range(of: .day, in: .month, for: monthStart), let end = cal.date(byAdding: .day, value: range.count, to: monthStart) else { return [] }
        var list: [Occurrence] = []
        for e in home.events {
            let span: Int = {
                guard let s = DateParsing.day(e.eventDate, zone: home.timeZone), let f = e.endDate.flatMap({ DateParsing.day($0, zone: home.timeZone) }) else { return 0 }
                return max(0, cal.dateComponents([.day], from: s, to: f).day ?? 0)
            }()
            // Look back by the span so an event that started last month still shows its days in this one.
            let from = cal.date(byAdding: .day, value: -span, to: monthStart) ?? monthStart
            guard let start = e.nextOccurrence(from: from, zone: home.timeZone), let last = cal.date(byAdding: .day, value: span, to: start) else { continue }
            list += days(from: start, to: last, monthEnd: end).map { Occurrence(item: .event(e), key: "e-" + e.id, date: $0, start: start, end: last) }
        }
        for t in home.tasks where !t.isNote {
            guard let due = t.dueAt else { continue }
            let last = max(due, t.dueEndAt ?? due)
            list += days(from: due, to: last, monthEnd: end).map { Occurrence(item: .task(t), key: "t-" + t.id, date: $0, start: due, end: last) }
        }
        for c in home.chores {
            guard let due = c.nextDue else { continue }
            list += days(from: due, to: due, monthEnd: end).map { Occurrence(item: .chore(c), key: "c-" + c.id, date: $0, start: due, end: due) }
        }
        // Within a day: all-day items first, then by time.
        return list.sorted { $0.date != $1.date ? $0.date < $1.date : (clock($0) ?? "") < (clock($1) ?? "") }
    }
    /// "18:30" or "18:30–20:00", in the household's time zone; nil for an all-day item.
    private func clock(_ occ: Occurrence) -> String? {
        switch occ.item {
        case .event(let e): return e.timeText
        case .task(let t):
            guard let due = t.dueAt else { return nil }
            let parts = cal.dateComponents([.hour, .minute], from: due)
            guard parts.hour != 0 || parts.minute != 0 else { return nil }
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        case .chore: return nil
        }
    }
    /// A chosen day lists what falls on it. The month list shows each item once (on its first day this month),
    /// with its date range, instead of repeating a several-day item on every day.
    private var shown: [Occurrence] {
        if let day = selected { return occurrences.filter { cal.isDate($0.date, inSameDayAs: day) } }
        var seen = Set<String>()
        // In the current month what already passed is not listed (it stays on the grid): an item still going on
        // (a range that started earlier) shows from today.
        let today = cal.startOfDay(for: Date())
        let upcoming = isCurrentMonth ? occurrences.filter { $0.date >= today } : occurrences
        return upcoming.filter { seen.insert($0.key).inserted }
    }
    private var isCurrentMonth: Bool { cal.isDate(monthStart, equalTo: Date(), toGranularity: .month) }
    private func isRange(_ occ: Occurrence) -> Bool { !cal.isDate(occ.start, inSameDayAs: occ.end) }
    /// "3 בדצמ׳ – 9 בדצמ׳" (the year only when it is not this year).
    private func rangeText(_ occ: Occurrence) -> String {
        let sameYear = cal.component(.year, from: occ.start) == cal.component(.year, from: occ.end) && cal.component(.year, from: occ.end) == cal.component(.year, from: Date())
        let style: Date.FormatStyle = sameYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year()
        return occ.start.formatted(style) + " – " + occ.end.formatted(style)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(monthStart, format: .dateTime.month(.wide).year()).font(.hb(.title, .bold))
                        if !cal.isDate(monthStart, equalTo: Date(), toGranularity: .month) || selected != nil {
                            Button("היום") { withAnimation(.snappy) { month = Date(); selected = cal.startOfDay(for: Date()) } }
                                .font(.hb(.caption, .bold)).padding(.horizontal, 12).frame(minHeight: 32).background(Color.wellnessCard, in: Capsule()).overlay(Capsule().strokeBorder(Color.wellnessHairline)).accessibilityIdentifier("calendar-today")
                        }
                        Spacer()
                        // A new event, on the chosen day when one is selected.
                        Button { adding = true } label: { Image(systemName: "plus").font(.headline).frame(width: 44, height: 44).background(Color.wellnessCard, in: Circle()) }
                            .accessibilityLabel(selected == nil ? "אירוע חדש" : "אירוע חדש ביום הזה").accessibilityIdentifier("calendar-add-event")
                        NavigationLink { GiftListView().environmentObject(home) } label: { Image(systemName: "gift").frame(width: 44, height: 44).background(Color.wellnessCard, in: Circle()) }
                            .accessibilityLabel("רשימת מתנות").accessibilityIdentifier("calendar-gifts")
                        Menu {
                            Button { importing = true } label: { Label("ייבוא אירועים מהיומן באייפון", systemImage: "square.and.arrow.down") }
                                .accessibilityIdentifier("calendar-import")
                            Button { subscribing = true } label: { Label("הוספת לוח הבית ליומן שלי", systemImage: "calendar.badge.plus") }
                        } label: { Image(systemName: "calendar.badge.plus").frame(width: 44, height: 44).background(Color.wellnessCard, in: Circle()) }
                            .accessibilityLabel("יומן באייפון").accessibilityIdentifier("calendar-subscribe")
                        Button { step(-1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44).background(Color.wellnessCard, in: Circle()) }.accessibilityLabel("חודש קודם")
                        Button { step(1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44).background(Color.wellnessCard, in: Circle()) }.accessibilityLabel("חודש הבא")
                    }.foregroundStyle(Color.wellnessInk)
                    grid.wellnessCard(padding: 12)
                    Text(selected.map { $0.formatted(.dateTime.weekday(.wide).day().month(.wide)) } ?? (isCurrentMonth ? "מהיום והלאה" : "החודש ביומן")).sectionTitle()
                    if shown.isEmpty { ContentUnavailableView("אין כלום ביומן", systemImage: "calendar", description: Text("אירועים, משימות עם מועד ומטלות יופיעו כאן.")) }
                    ForEach(shown) { occ in
                        Button {
                            switch occ.item {
                            case .event(let e): editing = e
                            case .task(let t): editingTask = t
                            case .chore(let c): editingChore = c
                            }
                        } label: { eventRow(occ) }.buttonStyle(PressableStyle()).accessibilityIdentifier(occ.key.hasPrefix("e-") ? "event-" + occ.key.dropFirst(2) : "calendar-" + occ.key)
                    }
                }.padding(20).padding(.bottom, 90)
            }.wellnessScreen().toolbar(.hidden, for: .navigationBar).refreshable { await Task { await home.refresh(userInitiated: true) }.value }
            .sheet(isPresented: $subscribing) { SubscribeCalendarSheet().environmentObject(store) }
            .sheet(isPresented: $importing) { CalendarImportSheet().environmentObject(home).presentationDragIndicator(.visible) }
            .sheet(item: $editing) { EventEditorSheet(event: $0).environmentObject(home).presentationDragIndicator(.visible) }
            .sheet(isPresented: $adding) { EventEditorSheet(event: nil, defaultDate: selected).environmentObject(home).presentationDragIndicator(.visible) }
            .sheet(item: $editingTask) { task in
                if let section = home.sections.first(where: { $0.id == task.sectionID }) { TaskEditorSheet(task: task, section: section).environmentObject(home).presentationDragIndicator(.visible) }
            }
            .sheet(item: $editingChore) { ChoreEditorSheet(chore: $0).environmentObject(home).presentationDragIndicator(.visible) }
        }
    }
    private func step(_ n: Int) { withAnimation(.snappy) { month = cal.date(byAdding: .month, value: n, to: month) ?? month; selected = nil } }
    private var grid: some View {
        let first = cal.component(.weekday, from: monthStart) - 1
        let days = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let letters = ["א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳"]
        return VStack(spacing: 6) {
            HStack(spacing: 0) { ForEach(letters, id: \.self) { Text($0).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).frame(maxWidth: .infinity) } }
            let cells = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: cells, spacing: 4) {
                ForEach(0..<(first + days), id: \.self) { index in
                    if index < first { Color.clear.frame(height: 44) }
                    else {
                        let day = cal.date(byAdding: .day, value: index - first, to: monthStart) ?? monthStart
                        let has = occurrences.contains { cal.isDate($0.date, inSameDayAs: day) }
                        let isSel = selected.map { cal.isDate($0, inSameDayAs: day) } ?? false
                        Button { withAnimation(.snappy) { selected = isSel ? nil : day } } label: {
                            VStack(spacing: 3) {
                                Text("\(index - first + 1)").font(.hb(.callout, cal.isDateInToday(day) ? .bold : .regular)).monospacedDigit()
                                Circle().fill(has ? Color.kcalAmber : .clear).frame(width: 5, height: 5)
                            }.frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(isSel ? Color.wellnessOnPrimary : Color.wellnessInk)
                                .background { if isSel { Circle().fill(Color.wellnessPrimary) } else if cal.isDateInToday(day) { Circle().strokeBorder(Color.wellnessInk, lineWidth: 1.5) } }
                        }.buttonStyle(.plain).accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (has ? ", יש אירועים" : ""))
                    }
                }
            }
        }
    }
    private func eventRow(_ occ: Occurrence) -> some View {
        let tint: Color, emoji: String, title: String, subtitle: String, done: Bool
        switch occ.item {
        case .event(let e):
            tint = e.kind == "birthday" ? .fatCoral : e.kind == "medical" ? .proteinBlue : .carbsGold
            emoji = e.emoji ?? (e.kind == "birthday" ? "🎂" : e.kind == "medical" ? "🩺" : "📌"); title = e.title; done = false
            subtitle = ([e.kind == "birthday" ? "יום הולדת" : e.kind == "medical" ? "רפואי" : "אירוע", e.location.map { "📍 " + $0 },
                         e.recurrence == "yearly" ? "כל שנה" : nil, isRange(occ) ? rangeText(occ) : nil, home.eventReminders[e.id] != nil ? "🔔" : nil] as [String?]).compactMap { $0 }.joined(separator: " · ")
        case .task(let t):
            tint = .proteinBlue; emoji = t.emoji ?? "✅"; title = t.title; done = t.isCompleted
            let section = home.sections.first { $0.id == t.sectionID }?.name
            subtitle = ["משימה", section, isRange(occ) ? rangeText(occ) : nil, t.isCompleted ? "בוצעה" : nil].compactMap { $0 }.joined(separator: " · ")
        case .chore(let c):
            tint = .carbsGold; emoji = c.emoji ?? "🧹"; title = c.title; done = false; subtitle = "מטלה · המועד הבא"
        }
        return HStack(spacing: 12) {
            VStack(spacing: 0) { Text(occ.date, format: .dateTime.day()).font(.hb(.title3, .bold)).monospacedDigit(); Text(occ.date, format: .dateTime.month(.abbreviated)).font(.hb(.caption2)) }
                .frame(width: 52, height: 56).background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).foregroundStyle(Color.wellnessInk)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) { Text(emoji); Text(title).font(.hb(.headline, .semibold)).foregroundStyle(done ? Color.wellnessSecondary : Color.wellnessInk).strikethrough(done) }
                HStack(spacing: 6) {
                    if let time = clock(occ) {
                        Label(time, systemImage: "clock.fill").font(.hb(.caption, .bold)).monospacedDigit().foregroundStyle(Color.wellnessInk)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(tint.opacity(0.16), in: Capsule())
                            .accessibilityLabel("בשעה " + time)
                    }
                    Text(subtitle).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).lineLimit(2)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if case .event(let e) = occ.item {
                let people = e.participantIDs.compactMap { id in home.members.first { $0.id == id } }
                if !people.isEmpty {
                    HStack(spacing: -8) {
                        ForEach(people.prefix(3)) { m in MemberAvatar(member: m, size: 24).overlay(Circle().strokeBorder(Color.wellnessCard, lineWidth: 2)) }
                        if people.count > 3 { Text("+\(people.count - 3)").font(.hb(.caption2, .bold)).frame(width: 24, height: 24).background(Color.wellnessChip, in: Circle()) }
                    }.accessibilityElement(children: .ignore).accessibilityLabel("משתתפים: " + people.map(\.name).joined(separator: ", "))
                }
            }
        }.wellnessCard(padding: 12)
    }
}

struct EventEditorSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let event: HEvent?
    /// A new event starts on this day (the day chosen in the calendar).
    var defaultDate: Date? = nil
    @State private var title = ""
    @State private var kind = "other"
    @State private var date = Date()
    @State private var multiDay = false
    @State private var endDate = Date()
    @State private var yearly = false
    @State private var notes = ""
    @State private var confirmDelete = false
    @State private var timed = false
    @State private var startTime = Date()
    @State private var hasEnd = false
    @State private var endTime = Date()
    @State private var location = ""
    @State private var participants: [String] = []
    @State private var pickingDate = false
    /// Minutes before the start for my reminder, -1 for none.
    @State private var reminder = -1
    @Environment(\.openURL) private var openURL
    private var reminderOptions: [(Int, String)] {
        timed ? [(-1, "ללא"), (0, "בתחילת האירוע"), (15, "15 דקות לפני"), (60, "שעה לפני"), (1440, "יום לפני")]
              : [(-1, "ללא"), (0, "ביום האירוע ב־9:00"), (1440, "יום לפני ב־9:00"), (10080, "שבוע לפני")]
    }
    /// 0 all day, 1 a time, 2 a time range.
    private var timeMode: Binding<Int> {
        Binding(get: { timed ? (hasEnd ? 2 : 1) : 0 }, set: { mode in
            withAnimation {
                timed = mode > 0; hasEnd = mode == 2
                if hasEnd, endTime <= startTime { endTime = startTime.addingTimeInterval(3600) }
            }
        })
    }
    /// Closes at once: the event shows in the calendar right away and is saved in the background (offline it waits).
    private func save() {
        let home = home, id = event?.id, title = title, kind = kind, date = date, end = multiDay ? endDate : nil, yearly = yearly, notes = notes, emoji = event?.emoji
        let start = timed ? Self.hhmm(startTime) : nil, finish = timed && hasEnd ? Self.hhmm(endTime) : nil, location = location, participants = participants
        let minutes: Int? = reminder < 0 ? nil : reminder
        dismiss()
        Task { await home.saveEvent(id: id, title: title, kind: kind, date: date, endDate: end, yearly: yearly, notes: notes, emoji: emoji,
                                    startTime: start, endTime: finish, location: location, participants: participants, reminderMinutes: .some(minutes)) }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("כותרת", text: $title).accessibilityIdentifier("event-title"); TextField("הערות", text: $notes, axis: .vertical).lineLimit(1...5) }
                // The same date picker as tasks: quick days (today, tomorrow, the weekend, next week), and a second
                // tap on the calendar makes it a range of days.
                Section {
                    Button { pickingDate = true } label: {
                        HStack {
                            Label("תאריך", systemImage: "calendar").foregroundStyle(Color.wellnessInk)
                            Spacer()
                            Text(TaskDates.summary(Calendar.current.startOfDay(for: date), multiDay ? endDate : nil) ?? "").foregroundStyle(Color.wellnessInk)
                            Image(systemName: "chevron.left").font(.caption.weight(.semibold)).foregroundStyle(Color.wellnessSecondary.opacity(0.6))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("event-date")
                    Toggle("חוזר כל שנה", isOn: $yearly).tint(Color.wellnessPrimary)
                }
                Section("שעה") {
                    Picker("שעה", selection: timeMode) { Text("כל היום").tag(0); Text("שעה").tag(1); Text("טווח שעות").tag(2) }
                        .pickerStyle(.segmented).accessibilityIdentifier("event-time-mode")
                    if timed {
                        DatePicker(hasEnd ? "משעה" : "בשעה", selection: $startTime, displayedComponents: .hourAndMinute).environment(\.locale, Locale(identifier: "he_IL"))
                            .onChange(of: startTime) { old, new in if hasEnd { endTime = endTime.addingTimeInterval(new.timeIntervalSince(old)) } }
                        if hasEnd { DatePicker("עד שעה", selection: $endTime, displayedComponents: .hourAndMinute).environment(\.locale, Locale(identifier: "he_IL")) }
                    }
                }
                Section {
                    Picker(selection: $reminder) {
                        ForEach(reminderOptions, id: \.0) { option in Text(option.1).tag(option.0) }
                    } label: { Label("תזכורת", systemImage: reminder < 0 ? "bell.slash" : "bell") }
                    .pickerStyle(.menu).accessibilityIdentifier("event-reminder")
                    .onChange(of: timed) { _, _ in if !reminderOptions.contains(where: { $0.0 == reminder }) { reminder = reminder >= 1440 ? 1440 : 0 } }
                } footer: { if reminder >= 0 { Text("התזכורת נשלחת רק אליך.") } }
                Section {
                    PlaceField(place: $location, prompt: "מיקום", identifier: "event-location")
                }
                if !home.members.isEmpty {
                    Section("משתתפים") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(home.members) { m in
                                    let on = participants.contains(m.id)
                                    Button {
                                        if on { participants.removeAll { $0 == m.id } } else { participants.append(m.id) }
                                    } label: {
                                        HStack(spacing: 6) { MemberAvatar(member: m, size: 24); Text(m.name).font(.hb(.subheadline, on ? .semibold : .regular)) }
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(on ? Color.wellnessPrimary.opacity(0.15) : Color.wellnessChip, in: Capsule())
                                            .overlay(Capsule().strokeBorder(on ? Color.wellnessPrimary : Color.clear))
                                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("event-participant-\(m.id)")
                                }
                            }.padding(.vertical, 2)
                        }
                    }
                }
                Section("סוג") { Picker("סוג", selection: $kind) { Text("יום הולדת").tag("birthday"); Text("רפואי").tag("medical"); Text("אחר").tag("other") }.pickerStyle(.segmented).onChange(of: kind) { _, k in if event == nil { yearly = k == "birthday" } } }
                if let event, kind == "birthday" {
                    Section {
                        NavigationLink { GiftListView(event: event) } label: { Label("רשימת מתנות", systemImage: "gift") }
                            .accessibilityIdentifier("event-gifts")
                    } footer: { Text("רעיונות למתנה שכל הבית רואה, חוץ מבעל/ת השמחה.") }
                }
                if event != nil { Section { Button("מחיקה", role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity) } }
            }
            .wellnessList().navigationTitle(event == nil ? "אירוע חדש" : "עריכת אירוע").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("שמירה") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("event-save") }
            }
            .sheet(isPresented: $pickingDate) {
                TaskDateSheet(hasDue: .constant(true), due: $date, hasEnd: $multiDay, dueEnd: $endDate, allowsTime: false, allowsNone: false)
                    .presentationDetents([.large]).presentationDragIndicator(.visible)
            }
            .confirmationDialog("למחוק את האירוע?", isPresented: $confirmDelete, titleVisibility: .visible) { Button("מחיקה", role: .destructive) { if let event { Task { await home.delete(event); dismiss() } } } }
            .onAppear {
                guard let event else { if let defaultDate { date = defaultDate; endDate = defaultDate }; return }
                title = event.title; kind = event.kind; yearly = event.recurrence == "yearly"; notes = event.notes ?? ""; date = DateParsing.day(event.eventDate, zone: home.timeZone) ?? Date()
                if let end = event.endDate.flatMap({ DateParsing.day($0, zone: home.timeZone) }), end > date { multiDay = true; endDate = end } else { endDate = date }
                location = event.location ?? ""; participants = event.participantIDs
                reminder = home.eventReminders[event.id] ?? -1
                if let start = event.startTime.flatMap(Self.time) { timed = true; startTime = start }
                if let end = event.endTime.flatMap(Self.time) { hasEnd = true; endTime = end }
            }
        }
    }
}

extension EventEditorSheet {
    /// "HH:MM" of a picked time (the picker's own calendar, so what the person sees is what is saved).
    static func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
    /// Today at "HH:MM" (only the time is used).
    static func time(_ text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }
}

/// Full chore editor (the web app's chore sheet): title, emoji, notes, frequency, weekdays, assignees.
struct ChoreEditorSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let chore: HChore
    @State private var title = ""
    @State private var emoji = ""
    @State private var notes = ""
    @State private var freq = "weekly"
    @State private var interval = 1
    @State private var weekdays: Set<Int> = []
    @State private var anyone = true
    @State private var assignees: Set<String> = []
    @State private var confirmDelete = false
    private static let dayNames = ["א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳"]
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        TextField("🧹", text: $emoji).multilineTextAlignment(.center).frame(width: 54).onChange(of: emoji) { _, v in if v.count > 4 { emoji = String(v.prefix(4)) } }
                        TextField("שם המטלה", text: $title).font(.hb(.headline, .semibold)).accessibilityIdentifier("chore-title")
                    }
                    TextField("הערות", text: $notes, axis: .vertical).lineLimit(1...5)
                }
                Section("תדירות") {
                    Picker("תדירות", selection: $freq) { Text("יומי").tag("daily"); Text("שבועי").tag("weekly"); Text("חודשי").tag("monthly"); Text("לפי הצורך").tag("as_needed") }.pickerStyle(.segmented)
                    if freq != "as_needed" { Stepper(value: $interval, in: 1...60) { Text("כל \(interval) \(unit)").font(.hb(.body)) } }
                    if freq == "weekly" {
                        HStack(spacing: 6) {
                            ForEach(0..<7, id: \.self) { d in
                                Button { if weekdays.contains(d) { weekdays.remove(d) } else { weekdays.insert(d) } } label: {
                                    Text(Self.dayNames[d]).font(.hb(.subheadline, .semibold)).frame(maxWidth: .infinity, minHeight: 40)
                                        .foregroundStyle(weekdays.contains(d) ? Color.wellnessOnPrimary : Color.wellnessInk)
                                        .background(weekdays.contains(d) ? Color.wellnessPrimary : Color.wellnessChip, in: Capsule())
                                }.buttonStyle(.plain).accessibilityAddTraits(weekdays.contains(d) ? [.isSelected] : [])
                            }
                        }.padding(.vertical, 4)
                    }
                }
                Section("מי אחראי") {
                    Picker("אחראי", selection: $anyone) { Text("כל אחד").tag(true); Text("אנשים מסוימים").tag(false) }.pickerStyle(.segmented)
                    if !anyone {
                        ForEach(home.members) { m in
                            Button { if assignees.contains(m.id) { assignees.remove(m.id) } else { assignees.insert(m.id) } } label: {
                                HStack(spacing: 12) { MemberAvatar(member: m, size: 32); Text(m.name).foregroundStyle(Color.wellnessInk); Spacer(); if assignees.contains(m.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.wellnessInk) } }.frame(minHeight: 44)
                            }.accessibilityAddTraits(assignees.contains(m.id) ? [.isSelected] : [])
                        }
                    }
                }
                AttachmentsSection(choreID: chore.id)
                Section { Button("מחיקה", role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity) }
            }
            .wellnessList().navigationTitle("עריכת מטלה").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("שמירה") { Task { await save(); dismiss() } }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("chore-save") }
            }
            .onAppear { title = chore.title; emoji = chore.emoji ?? ""; notes = chore.notes ?? ""; freq = chore.freq; interval = max(1, chore.intervalN); weekdays = Set(chore.weekdays)
                anyone = chore.assigneeIDs.isEmpty; assignees = Set(chore.assigneeIDs) }
            .confirmationDialog("למחוק את המטלה?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("מחיקה", role: .destructive) { Task { await home.delete(chore); dismiss() } }
            }
        }
    }
    private var unit: String { freq == "daily" ? "ימים" : freq == "weekly" ? "שבועות" : "חודשים" }
    private func save() async {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 300 else { return }
        let ids = home.members.map(\.id).filter { assignees.contains($0) && !anyone }
        let days = freq == "weekly" ? weekdays.sorted() : []
        let fields: [String: JSONValue] = [
            "title": .string(clean), "emoji": emoji.isEmpty ? .null : .string(emoji), "notes": notes.isEmpty ? .null : .string(String(notes.prefix(2000))),
            "freq": .string(freq), "interval_n": .number(Double(interval)), "weekdays": days.isEmpty ? .null : .array(days.map { .number(Double($0)) }),
            "assignee_kind": .string(ids.isEmpty ? "anyone" : "member"), "assignee_member_ids": .array(ids.map { .string($0) }), "assignee_member_id": ids.first.map { .string($0) } ?? .null]
        await home.update(chore, fields: fields) { c in
            c.title = clean; c.emoji = emoji.isEmpty ? nil : emoji; c.notes = notes.isEmpty ? nil : notes; c.freq = freq; c.intervalN = interval; c.weekdays = days
            c.assigneeIDs = ids; c.assigneeKind = ids.isEmpty ? "anyone" : "member"
        }
    }
}

/// How to subscribe to the family calendar from Apple/Google Calendar (the web app's subscribe dialog).
struct SubscribeCalendarSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var copied = false
    /// The subscribe link carries the household's feed key, which is read from the server when the sheet opens.
    @State private var feed: URL?
    @State private var loading = true
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let feed {
                        Button { if var c = URLComponents(url: feed, resolvingAgainstBaseURL: false) { c.scheme = "webcal"; if let url = c.url { openURL(url) } } } label: { Label("פתיחה ביומן", systemImage: "calendar.badge.plus").font(.hb(.headline, .semibold)) }.accessibilityIdentifier("calendar-open")
                        HStack {
                            Text(feed.absoluteString).font(.footnote.monospaced()).foregroundStyle(Color.wellnessSecondary).lineLimit(2).environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
                            Spacer(minLength: 8)
                            Button { UIPasteboard.general.string = feed.absoluteString; copied = true } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("העתקת קישור היומן")
                        }
                    } else if loading { ProgressView() } else { Text("הקישור ליומן אינו זמין כרגע.").foregroundStyle(Color.wellnessSecondary) }
                } footer: { Text("בטלפון זה פותח את אפליקציית היומן ומציע להוסיף את הלוח כמנוי. אם לא קרה כלום, השתמשו בקישור. הקישור פרטי: כל מי שמחזיק בו רואה את היומן המשפחתי.") }
                Section("יומן Apple (iPhone / Mac)") { Text("הגדרות ← יומן ← חשבונות ← הוספת חשבון ← אחר ← \"הוספת יומן מנוי\" ← הדביקו את הקישור.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary) }
                Section("Google Calendar (במחשב)") { Text("היכנסו ל-calendar.google.com ← ליד \"יומנים אחרים\" לחצו על + ← \"לפי כתובת URL\" ← הדביקו את הקישור שהעתקתם.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary) }
            }
            .wellnessList().navigationTitle("הוספה ליומן שלי").navigationBarTitleDisplayMode(.inline)
            .task {
                defer { loading = false }
                guard let backend = store.backend, let owner = store.session?.owner,
                      let key = try? await backend.calendarFeedKey(owner: owner) else { return }
                feed = backend.calendarFeedURL(key: key)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
        }
    }
}
