import EventKit
import SwiftUI

/// Picks events from the calendars on this iPhone (iCloud, Google, Exchange...) and copies them to the household
/// calendar. Only the chosen events are copied, once: nothing stays linked, and nothing is written to the iPhone's
/// calendar. An event that is already on the household calendar (same title and day) is marked and not offered again.
struct CalendarImportSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var eventStore = EKEventStore()

    enum Phase: Equatable { case asking, denied, loaded }
    struct Item: Identifiable {
        let id: String; let title: String; let start: Date; let end: Date; let allDay: Bool
        let location: String?; let notes: String?; let calendar: String; let color: CGColor?
        let yearly: Bool
    }
    @State private var phase: Phase = .asking
    @State private var items: [Item] = []
    @State private var chosen: Set<String> = []
    @State private var days = 60
    @State private var importing = false
    @State private var importedCount: Int?

    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = home.timeZone; return c }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .asking:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .denied:
                    ContentUnavailableView {
                        Label("אין גישה ליומן", systemImage: "calendar.badge.exclamationmark")
                    } description: {
                        Text("כדי לבחור אירועים מהיומן באייפון צריך לאפשר גישה מלאה ליומנים בהגדרות.")
                    } actions: {
                        Button("פתיחת ההגדרות") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    }
                case .loaded:
                    list
                }
            }
            .wellnessList()
            .navigationTitle("ייבוא מהיומן").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "ייבוא" : "ייבוא (\(chosen.count))") { Task { await importChosen() } }
                        .bold().disabled(chosen.isEmpty || importing).accessibilityIdentifier("calendar-import-confirm")
                }
            }
            .task { await load() }
            .onChange(of: days) { _, _ in Task { await load() } }
        }
    }

    private var list: some View {
        List {
            Section {
                Picker("טווח", selection: $days) {
                    Text("חודש").tag(30); Text("חודשיים").tag(60); Text("חצי שנה").tag(182); Text("שנה").tag(365)
                }.pickerStyle(.segmented)
            } footer: {
                Text("האירועים שתבחר יועתקו ללוח של הבית ויופיעו לכל בני הבית. שום דבר לא משתנה ביומן באייפון.")
            }
            if let importedCount {
                Section { Label(importedCount == 1 ? "אירוע אחד נוסף ללוח" : "\(importedCount) אירועים נוספו ללוח", systemImage: "checkmark.circle.fill").foregroundStyle(Color.wellnessPrimary) }
            }
            if items.isEmpty {
                ContentUnavailableView("אין אירועים בטווח הזה", systemImage: "calendar")
            }
            ForEach(groupedDays, id: \.self) { day in
                Section(day.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                    ForEach(items.filter { cal.isDate($0.start, inSameDayAs: day) }) { item in row(item) }
                }
            }
        }
    }

    private var groupedDays: [Date] {
        var seen = Set<Date>(); var out: [Date] = []
        for item in items { let d = cal.startOfDay(for: item.start); if seen.insert(d).inserted { out.append(d) } }
        return out
    }

    private func alreadyThere(_ item: Item) -> Bool {
        let day = DateParsing.dayString(item.start, zone: home.timeZone)
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // A yearly event keeps its first date (a birthday's birth year): compare its month and day.
        return home.events.contains { e in
            guard e.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title else { return false }
            return e.recurrence == "yearly" ? e.eventDate.suffix(5) == day.suffix(5) : e.eventDate == day
        }
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        let there = alreadyThere(item)
        Button {
            if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: there ? "checkmark.seal.fill" : chosen.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(there ? Color.wellnessSecondary : chosen.contains(item.id) ? Color.wellnessPrimary : Color.wellnessSecondary.opacity(0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.hb(.body, .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(2)
                    Text(detail(item, there: there)).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let color = item.color { Circle().fill(Color(cgColor: color)).frame(width: 9, height: 9) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(there).accessibilityIdentifier("calendar-import-row")
    }

    private func detail(_ item: Item, there: Bool) -> String {
        var parts: [String] = []
        if there { parts.append("כבר בלוח") }
        parts.append(item.allDay ? "כל היום" : item.start.formatted(.dateTime.hour().minute().locale(TaskDates.locale)))
        if let place = item.location, !place.isEmpty { parts.append(place) }
        parts.append(item.calendar)
        return parts.joined(separator: " · ")
    }

    // MARK: Loading and importing

    @MainActor private func load() async {
        let granted: Bool
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: granted = true
        case .notDetermined: granted = (try? await eventStore.requestFullAccessToEvents()) ?? false
        default: granted = false
        }
        guard granted else { phase = .denied; return }
        let start = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: days, to: start) ?? start
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        // Holidays and birthdays calendars are subscribed system calendars: shown too, the person chooses.
        let found = eventStore.events(matching: predicate)
            .filter { !($0.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startDate < $1.startDate }
            .prefix(400)
        items = found.map { e in
            Item(id: (e.calendarItemIdentifier) + "-\(Int(e.startDate.timeIntervalSince1970))", title: e.title ?? "",
                 start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                 location: e.location?.trimmingCharacters(in: .whitespacesAndNewlines), notes: e.notes,
                 calendar: e.calendar?.title ?? "", color: e.calendar?.cgColor,
                 yearly: e.recurrenceRules?.contains { $0.frequency == .yearly && $0.interval == 1 } == true || e.calendar?.type == .birthday)
        }
        chosen = chosen.filter { id in items.contains { $0.id == id } }
        phase = .loaded
    }

    @MainActor private func importChosen() async {
        importing = true; defer { importing = false }
        var count = 0
        for item in items where chosen.contains(item.id) && !alreadyThere(item) {
            // All-day events end at midnight after their last day.
            let lastDay = item.allDay ? (cal.date(byAdding: .second, value: -1, to: item.end) ?? item.end) : item.end
            let multiDay = !cal.isDate(item.start, inSameDayAs: lastDay)
            let time: (Date) -> String = { d in
                let c = cal.dateComponents([.hour, .minute], from: d); return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            }
            let birthday = item.yearly && item.allDay
            await home.saveEvent(id: nil, title: String(item.title.prefix(300)), kind: birthday ? "birthday" : "other", date: item.start,
                                 endDate: multiDay ? lastDay : nil, yearly: item.yearly, notes: String((item.notes ?? "").prefix(2000)),
                                 emoji: birthday ? "🎂" : nil,
                                 startTime: item.allDay ? nil : time(item.start), endTime: item.allDay ? nil : time(item.end),
                                 location: item.location ?? "", participants: [])
            count += 1
        }
        chosen = []
        importedCount = count
    }
}
