import SwiftUI
import WellnessCore

// MARK: - Renewals and recurring payments ("renewals" categories)

/// Car test, insurance, licences, municipal tax, subscriptions. Each renewal is a task: due_at is the next renewal
/// day, price the amount, provider the company and repeat_months how often it comes back. "חידשתי" moves the date to
/// the next period, and the reminders before it (a month, a week) come back with it.
struct RenewalsPanelBody: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    @State private var adding = false
    @State private var editing: HTask?
    @State private var renewing: HTask?
    private var all: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil } }
    private var active: [HTask] { all.filter { !$0.isCompleted }.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) } }
    private var done: [HTask] { all.filter(\.isCompleted) }

    /// "2 בחודש הקרוב", "הבא בעוד 40 ימים", or how many there are.
    static func countText(_ tasks: [HTask]) -> String {
        let open = tasks.filter { !$0.isCompleted }
        let soon = open.filter { ($0.dueAt ?? .distantFuture) < Date().addingTimeInterval(30 * 86_400) }.count
        if soon > 0 { return soon == 1 ? "אחד בחודש הקרוב" : "\(soon) בחודש הקרוב" }
        if let next = open.compactMap(\.dueAt).min() { return "הבא " + RenewalText.left(until: next) }
        return open.isEmpty ? "אין חידושים" : "\(open.count) חידושים"
    }
    /// What all the recurring ones cost in a year, roughly.
    private var yearly: Double? {
        let costs = active.compactMap { t -> Double? in
            guard let price = t.price, let months = t.repeatMonths, months > 0 else { return nil }
            return price * 12 / Double(months)
        }
        return costs.isEmpty ? nil : costs.reduce(0, +)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { adding = true } label: {
                Label("חידוש או תשלום חדש", systemImage: "plus.circle.fill").font(.hb(.subheadline, .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(.white).background(Color.kindRenewals, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }.buttonStyle(PressableStyle()).accessibilityIdentifier("renewal-add-\(section.id)")
            if active.isEmpty {
                Text("טסט לרכב, ביטוחים, רישיונות, ארנונה ומנויים: הוסיפו מועד, ונזכיר חודש ושבוע לפני.")
                    .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            ForEach(active) { task in
                RenewalCard(task: task, onRenew: { renewing = task }, onOpen: SwipeGuard.tap { editing = task })
                    .swipeToDelete { Task { await home.delete(task) } }
                    .contextMenu {
                        Button { renewing = task } label: { Label(task.repeatMonths == nil ? "סימון כטופל" : "חידשתי", systemImage: "checkmark.seal") }
                        Button { editing = task } label: { Label("עריכה", systemImage: "pencil") }
                        Button(role: .destructive) { Task { await home.delete(task) } } label: { Label("מחיקה", systemImage: "trash") }
                    }
            }
            if let yearly, yearly > 0 {
                Text("בערך ₪\(yearly.formatted(.number.precision(.fractionLength(0)))) בשנה על התשלומים החוזרים")
                    .font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2)
            }
            if !done.isEmpty {
                DisclosureGroup("טופלו (\(done.count))") {
                    ForEach(done) { task in
                        Button { editing = task } label: {
                            Text([task.emoji, task.title].compactMap { $0 }.joined(separator: " ")).font(.hb(.subheadline)).strikethrough().foregroundStyle(Color.wellnessSecondary)
                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        }.buttonStyle(.plain)
                    }
                }.font(.hb(.subheadline, .semibold)).tint(Color.wellnessSecondary)
            }
        }
        .sheet(isPresented: $adding) { RenewalSheet(section: section).environmentObject(home) }
        .sheet(item: $editing) { TaskEditorSheet(task: $0, section: section).environmentObject(home) }
        .confirmationDialog(renewing.map(confirmTitle) ?? "", isPresented: Binding(get: { renewing != nil }, set: { if !$0 { renewing = nil } }), titleVisibility: .visible) {
            if let task = renewing {
                Button(task.repeatMonths == nil ? "סימון כטופל" : "חידשתי") { Task { await home.renew(task) }; renewing = nil }
            }
        } message: {
            if let task = renewing, let next = home.nextRenewal(task) { Text("המועד הבא: \(next.formatted(.dateTime.day().month(.wide).year().locale(RenewalText.locale))). התזכורות יחזרו לפניו.") }
        }
    }
    private func confirmTitle(_ task: HTask) -> String { task.repeatMonths == nil ? "לסמן את ״\(task.title)״ כטופל?" : "חידשת את ״\(task.title)״?" }
}

enum RenewalText {
    static let locale = Locale(identifier: "he_IL")
    static let periods: [(months: Int?, name: String)] = [(nil, "פעם אחת"), (1, "כל חודש"), (2, "כל חודשיים"), (3, "כל 3 חודשים"), (6, "כל חצי שנה"), (12, "כל שנה"), (24, "כל שנתיים"), (60, "כל 5 שנים"), (120, "כל 10 שנים")]
    static func period(_ months: Int?) -> String { periods.first { $0.months == months }?.name ?? months.map { "כל \($0) חודשים" } ?? "פעם אחת" }
    /// "היום", "מחר", "בעוד 12 ימים", "לפני 3 ימים".
    static func left(until date: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "היום"
        case 1: return "מחר"
        case 2: return "בעוד יומיים"
        case 3...60: return "בעוד \(days) ימים"
        case 61...: return "בעוד \(Int((Double(days) / 30.4).rounded())) חודשים"
        case -1: return "אתמול"
        default: return "לפני \(-days) ימים"
        }
    }
}

/// One renewal: what and with whom, when (with how long is left, in color when it is close), the amount and period,
/// and "חידשתי" right on the card.
struct RenewalCard: View {
    let task: HTask
    let onRenew: () -> Void
    let onOpen: () -> Void
    private var days: Int? {
        task.dueAt.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: $0)).day ?? 0 }
    }
    private var tint: Color {
        guard let days else { return Color.wellnessSecondary }
        return days < 0 ? Color.fatCoralText : days <= 30 ? Color.amberInk : Color.kindRenewals
    }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    VStack(spacing: 0) {
                        if let due = task.dueAt {
                            Text(due.formatted(.dateTime.day().locale(RenewalText.locale))).font(.hb(.title3, .bold)).monospacedDigit().foregroundStyle(Color.wellnessInk)
                            Text(due.formatted(.dateTime.month(.abbreviated).locale(RenewalText.locale))).font(.hb(.caption2, .semibold)).foregroundStyle(tint)
                            if !Calendar.current.isDate(due, equalTo: Date(), toGranularity: .year) {
                                Text(due.formatted(.dateTime.year().locale(RenewalText.locale))).font(.hb(.caption2)).monospacedDigit().foregroundStyle(Color.wellnessSecondary)
                            }
                        } else {
                            Image(systemName: "calendar.badge.questionmark").font(.title3).foregroundStyle(Color.wellnessSecondary)
                        }
                    }.frame(width: 54, height: 60).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text([task.emoji, task.title].compactMap { $0 }.joined(separator: " ")).font(.hb(.callout, .semibold)).foregroundStyle(Color.wellnessInk).multilineTextAlignment(.leading)
                        if let due = task.dueAt { Text(RenewalText.left(until: due)).font(.hb(.footnote, .semibold)).foregroundStyle(tint) }
                        let details = [task.provider?.isEmpty == false ? task.provider : nil,
                                       task.price.map { "₪\($0.formatted())" },
                                       task.repeatMonths.map { RenewalText.period($0) }].compactMap { $0 }
                        if !details.isEmpty { Text(details.joined(separator: " · ")).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).lineLimit(2) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("renewal-open-\(task.id)")
            Button(action: onRenew) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).foregroundStyle(Color.kindRenewals).frame(width: 44, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(task.repeatMonths == nil ? "סימון כטופל" : "חידשתי").accessibilityIdentifier("renewal-renew-\(task.id)")
        }
        .padding(10)
        .background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder((days ?? 99) <= 30 ? tint.opacity(0.45) : .clear))
    }
}

/// A new renewal in one screen: what (with common ones a tap away), when, how often, how much, with whom, and the
/// reminders before it.
struct RenewalSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let section: HSection
    @State private var title = ""
    @State private var emoji: String?
    @State private var date = Calendar.current.startOfDay(for: Date().addingTimeInterval(30 * 86_400))
    @State private var months: Int? = 12
    @State private var amount = ""
    @State private var provider = ""
    @State private var notes = ""
    @State private var monthBefore = true
    @State private var weekBefore = true
    @State private var dayBefore = false
    @State private var saving = false
    private static let suggestions: [(title: String, emoji: String, months: Int?)] = [
        ("טסט לרכב", "🚗", 12), ("ביטוח רכב", "🚗", 12), ("רישיון רכב", "🚗", 12), ("ביטוח דירה", "🏠", 12), ("ארנונה", "🏛️", 2),
        ("רישיון נהיגה", "🪪", 120), ("דרכון", "🛂", 120), ("ביטוח בריאות", "🩺", 12), ("מנוי חדר כושר", "🏋️", 12), ("מנוי סטרימינג", "📺", 1),
    ]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if scanning {
                        HStack { ProgressView(); Text("קורא את המסמך…").foregroundStyle(Color.wellnessSecondary) }
                    } else {
                        ScanPhotoButton(title: "צלמו פוליסה, רישיון או חשבונית") { image in Task { await fill(from: image) } }
                            .accessibilityIdentifier("renewal-scan")
                    }
                } footer: { if let scanNote { Text(scanNote) } }
                Section {
                    TextField("מה (למשל: טסט לרכב)", text: $title).font(.hb(.title3, .semibold)).accessibilityIdentifier("renewal-title")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.suggestions, id: \.title) { s in
                                Button("\(s.emoji) \(s.title)") { title = s.title; emoji = s.emoji; months = s.months }
                                    .font(.hb(.footnote, .semibold)).padding(.horizontal, 12).frame(minHeight: 32)
                                    .foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule()).buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section {
                    DatePicker("מועד החידוש", selection: $date, displayedComponents: .date).environment(\.locale, RenewalText.locale)
                    Picker("חוזר", selection: $months) {
                        ForEach(RenewalText.periods, id: \.name) { Text($0.name).tag($0.months) }
                    }
                }
                Section {
                    HStack {
                        Text("₪").foregroundStyle(Color.wellnessSecondary)
                        TextField("סכום (לא חובה)", text: $amount).keyboardType(.decimalPad).decimalInput($amount, integer: 6, fraction: 2).accessibilityIdentifier("renewal-amount")
                    }
                    TextField("חברה או גוף (לא חובה)", text: $provider).accessibilityIdentifier("renewal-provider")
                    TextField("הערות: מספר פוליסה, מה להביא…", text: $notes, axis: .vertical).lineLimit(1...4)
                } footer: { Text("אחרי השמירה אפשר לצרף את הפוליסה או הרישיון מתוך הפריט.") }
                Section {
                    Toggle("חודש לפני", isOn: $monthBefore).tint(Color.kindRenewals)
                    Toggle("שבוע לפני", isOn: $weekBefore).tint(Color.kindRenewals)
                    Toggle("יום לפני", isOn: $dayBefore).tint(Color.kindRenewals)
                } header: { Text("תזכורת אליי") } footer: { Text("ב־9:00 בבוקר. אחרי ״חידשתי״ התזכורות חוזרות לפני המועד הבא.") }
            }
            .wellnessList().navigationTitle("חידוש חדש").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("שמירה") { Task { await save() } }.bold().disabled(saving || title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("renewal-save")
                }
            }
        }
    }
    @State private var scanning = false
    @State private var scanNote: String?
    @MainActor private func fill(from image: UIImage) async {
        scanning = true; defer { scanning = false }
        guard let read = await home.scanRenewal(image) else { scanNote = "לא הצלחנו לקרוא את המסמך. אפשר למלא ידנית."; return }
        if !read.title.isEmpty { title = read.title }
        if !read.provider.isEmpty { provider = read.provider }
        if let due = read.due { date = due }
        if let amount = read.amount { self.amount = String(format: amount.rounded() == amount ? "%.0f" : "%.2f", amount) }
        if let m = read.months { months = RenewalText.periods.compactMap(\.months).contains(m) ? m : 12 }
        scanNote = "מילאנו מהמסמך. בדקו את הפרטים לפני השמירה."
    }
    @MainActor private func save() async {
        saving = true; defer { saving = false }
        let day = Calendar.current.startOfDay(for: date)
        var extra: [String: JSONValue] = ["due_at": .string(DateParsing.iso(day))]
        if let me = home.me {
            extra["assignee_kind"] = .string("member"); extra["assignee_member_ids"] = .array([.string(me.id)]); extra["assignee_member_id"] = .string(me.id)
        }
        if let months { extra["repeat_months"] = .number(Double(months)) }
        if let price = Double(amount.replacingOccurrences(of: ",", with: ".")), price > 0 { extra["price"] = .number(price); extra["currency"] = .string("ILS") }
        let cleanProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines), cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanProvider.isEmpty { extra["provider"] = .string(String(cleanProvider.prefix(120))) }
        if !cleanNotes.isEmpty { extra["notes"] = .string(String(cleanNotes.prefix(4000))) }
        // The emoji of a suggestion, while its title was kept as it was.
        if let emoji, Self.suggestions.contains(where: { $0.emoji == emoji && $0.title == title.trimmingCharacters(in: .whitespaces) }) { extra["emoji"] = .string(emoji) }
        guard let id = await home.addTask(title: title, section: section, extra: extra), let task = home.tasks.first(where: { $0.id == id }) else { return }
        // All-day: the reminders count from 09:00 on the day (as the server does).
        let base = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        for (on, minutes) in [(monthBefore, 43_200), (weekBefore, 10_080), (dayBefore, 1_440)] where on {
            let at = base.addingTimeInterval(-Double(minutes) * 60)
            if at > Date() { _ = await home.addReminder(task, at: at, beforeDueMinutes: minutes) }
        }
        dismiss()
    }
}

extension HomeStore {
    /// The same day of the month, `repeat_months` later (month-end dates stay at month end). Nil for a one-time item.
    func nextRenewal(_ task: HTask) -> Date? {
        guard let months = task.repeatMonths, let due = task.dueAt else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        return Renewal.next(after: due, months: months, calendar: calendar)
    }
    /// "חידשתי": a recurring item moves to its next date (its reminders follow); a one-time one is marked done.
    func renew(_ task: HTask) async {
        guard let next = nextRenewal(task) else { await toggle(task); return }
        await update(task, fields: ["due_at": .string(DateParsing.iso(next))]) { $0.dueAt = next }
    }
}
