import SwiftUI
import UserNotifications
import WellnessCore

/// Gentle, opt-in reminders that only fire when something is missing: no meal logged by the evening, or no weigh-in by
/// the morning time. Most people stop logging within the first week; a reminder on a missed day (not on every day,
/// and never on a day already logged) is the nudge that helps without nagging.
@MainActor enum HealthReminders {
    static let mealKey = "reminders.meal", mealTimeKey = "reminders.mealMinutes"
    static let weightKey = "reminders.weight", weightTimeKey = "reminders.weightMinutes"
    private static let prefix = "health-reminder-"
    private static var lastSignature = ""

    static var mealMinutes: Int { UserDefaults.standard.object(forKey: mealTimeKey) as? Int ?? 20 * 60 + 30 }
    static var weightMinutes: Int { UserDefaults.standard.object(forKey: weightTimeKey) as? Int ?? 7 * 60 + 30 }

    /// Schedules the next 7 days: today only if still missing and the time has not passed; later days always (they are
    /// rescheduled whenever the app sees new data). Called after every data change, so it only touches the
    /// notification center when the plan actually changes.
    static func reschedule(store: AppStore) {
        let defaults = UserDefaults.standard
        let meal = defaults.bool(forKey: mealKey) && store.phase == .signedIn, weight = defaults.bool(forKey: weightKey) && store.phase == .signedIn
        var cal = Calendar(identifier: .gregorian); cal.timeZone = store.timeZone
        let now = Date(), today = cal.startOfDay(for: now)
        let todayKey = AppStore.dateKey(today, zone: store.timeZone)
        let mealToday = store.meals.contains { $0.data["date"].stringValue == todayKey }
        let weighedToday = store.weightLogs.contains { $0.data["date"].stringValue == todayKey }
        var requests: [(id: String, date: Date, title: String, body: String)] = []
        for offset in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            let key = AppStore.dateKey(day, zone: store.timeZone)
            if meal, !(offset == 0 && mealToday), let at = cal.date(byAdding: .minute, value: mealMinutes, to: day), at > now {
                requests.append(("\(prefix)meal-\(key)", at, "עוד לא נרשמה ארוחה היום", "גם תיעוד חלקי עוזר: צלם או תאר ארוחה אחת, זה לוקח כמה שניות."))
            }
            if weight, !(offset == 0 && weighedToday), let at = cal.date(byAdding: .minute, value: weightMinutes, to: day), at > now {
                requests.append(("\(prefix)weight-\(key)", at, "שקילת בוקר", "שקילה יומית קצרה, אחרי השירותים ולפני אוכל, נותנת מגמה מדויקת."))
            }
        }
        let signature = requests.map(\.id).joined(separator: ",") + "|\(mealMinutes)|\(weightMinutes)"
        guard signature != lastSignature else { return }
        lastSignature = signature
        let center = UNUserNotificationCenter.current(), ours = prefix
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(ours) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            for r in requests {
                let content = UNMutableNotificationContent()
                content.title = r.title; content.body = r.body; content.sound = .default
                let parts = cal.dateComponents([.year, .month, .day, .hour, .minute], from: r.date)
                center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }
    }
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
}

/// Settings card for the two reminders.
struct HealthRemindersCard: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(HealthReminders.mealKey) private var meal = false
    @AppStorage(HealthReminders.mealTimeKey) private var mealMinutes = 20 * 60 + 30
    @AppStorage(HealthReminders.weightKey) private var weight = false
    @AppStorage(HealthReminders.weightTimeKey) private var weightMinutes = 7 * 60 + 30
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
    private func toggled(_ on: Bool, reset: @escaping () -> Void) {
        guard on else { HealthReminders.reschedule(store: store); return }
        Task { if await HealthReminders.requestPermission() { HealthReminders.reschedule(store: store) } else { reset() } }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill").foregroundStyle(Color.kcalAmber)
                Text("תזכורות חכמות").font(.hb(.headline, .semibold))
            }
            Text("נשלחות רק ביום שעוד לא תיעדת בו, לא כל יום.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
            Toggle("תזכורת לתעד ארוחה", isOn: $meal).tint(Color.wellnessPrimary)
                .onChange(of: meal) { _, on in toggled(on) { meal = false } }
            if meal { DatePicker("שעה", selection: time($mealMinutes), displayedComponents: .hourAndMinute).onChange(of: mealMinutes) { _, _ in HealthReminders.reschedule(store: store) } }
            Toggle("תזכורת לשקילת בוקר", isOn: $weight).tint(Color.wellnessPrimary)
                .onChange(of: weight) { _, on in toggled(on) { weight = false } }
            if weight { DatePicker("שעה", selection: time($weightMinutes), displayedComponents: .hourAndMinute).onChange(of: weightMinutes) { _, _ in HealthReminders.reschedule(store: store) } }
        }.font(.hb(.body)).frame(maxWidth: .infinity, alignment: .leading).wellnessCard(padding: 16)
    }
}
