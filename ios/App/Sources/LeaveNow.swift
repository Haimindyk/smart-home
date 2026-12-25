import CoreLocation
import MapKit
import SwiftUI
import UIKit
import UserNotifications

/// "Time to leave": for my events and tasks that have a place and a time in the next day and a half, the phone works out
/// the drive from where I am now (Apple Maps) and schedules a notification for when I need to set out, with 10 minutes
/// to spare. Tapping it opens Waze to the place. Everything runs on the phone; the location is never sent anywhere
/// (only Apple Maps sees it, to work out the route). Off until turned on in settings.
@MainActor
final class LeaveNow: NSObject, CLLocationManagerDelegate {
    static let shared = LeaveNow()
    static let enabledKey = "leaveNow.enabled"
    nonisolated static let category = "LEAVE_NOW", wazeAction = "LEAVE_WAZE", mapsAction = "LEAVE_MAPS"
    private static let prefix = "leave-now-"
    /// Minutes kept spare on top of the drive.
    static let spareMinutes = 10
    private static let firedKey = "leaveNow.fired"

    struct Trip: Equatable {
        let id: String; let title: String; let start: Date; let place: String
        var key: String { "\(id)-\(Int(start.timeIntervalSince1970))" }
    }

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []
    private var lastRun = Date.distantPast
    private var lastSignature = ""
    private var running = false
    /// Drive times by place, for a short while (the place does not move; the traffic does, slowly).
    private var etaCache: [String: (seconds: TimeInterval, at: Date)] = [:]

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    static var isOn: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    // MARK: Permission

    /// Asks for location while using the app (the system prompt appears once). True when it is allowed.
    func requestPermission() async -> Bool {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: return true
        case .denied, .restricted: return false
        default:
            manager.requestWhenInUseAuthorization()
            for _ in 0..<120 {
                try? await Task.sleep(for: .milliseconds(500))
                let status = manager.authorizationStatus
                if status != .notDetermined { return status == .authorizedWhenInUse || status == .authorizedAlways }
            }
            return false
        }
    }

    // MARK: Which trips

    /// My timed events and tasks with a place, starting between now and 36 hours from now.
    static func trips(home: HomeStore, now: Date = Date()) -> [Trip] {
        let me = home.me?.id
        let horizon = now.addingTimeInterval(36 * 3600)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = home.timeZone
        // A due time of midnight (in the household's zone) means an all-day task: no trip.
        func hasTime(_ d: Date) -> Bool { let c = cal.dateComponents([.hour, .minute], from: d); return (c.hour ?? 0) != 0 || (c.minute ?? 0) != 0 }
        var list: [Trip] = []
        for task in home.tasks where !task.isCompleted && task.parentID == nil {
            guard let due = task.dueAt, due > now, due < horizon, hasTime(due),
                  let place = task.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty else { continue }
            guard task.assigneeIDs.isEmpty || task.assigneeIDs.contains(me ?? "") else { continue }
            list.append(Trip(id: "t-" + task.id, title: task.title, start: due, place: place))
        }
        for event in home.events {
            guard let time = event.startTime, let place = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty,
                  event.participantIDs.isEmpty || event.participantIDs.contains(me ?? "") else { continue }
            let parts = time.split(separator: ":").compactMap { Int($0) }
            guard parts.count >= 2, var day = DateParsing.day(event.eventDate, zone: home.timeZone) else { continue }
            if event.recurrence == "yearly" {
                // This year's (or next year's) date.
                let year = cal.component(.year, from: now)
                var c = cal.dateComponents([.month, .day], from: day); c.year = year
                if let d = cal.date(from: c) { day = d < cal.startOfDay(for: now) ? (cal.date(byAdding: .year, value: 1, to: d) ?? d) : d }
            }
            guard let start = cal.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day), start > now, start < horizon else { continue }
            list.append(Trip(id: "e-" + event.id, title: event.title, start: start, place: place))
        }
        return list.sorted { $0.start < $1.start }.prefix(12).map { $0 }
    }

    // MARK: Scheduling

    /// Recomputes the notifications. Cheap when nothing changed: the drive is worked out again at most every 15
    /// minutes, or when a trip is added, moved or removed.
    func reschedule(home: HomeStore, force: Bool = false) async {
        guard !running else { return }
        let center = UNUserNotificationCenter.current()
        guard Self.isOn, home.me != nil, manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways else {
            if !lastSignature.isEmpty || force { await removePending(keeping: []); lastSignature = "" }
            return
        }
        let trips = Self.trips(home: home)
        let signature = trips.map { "\($0.key)|\($0.place)" }.joined(separator: ",")
        guard force || signature != lastSignature || Date().timeIntervalSince(lastRun) > 15 * 60 else { return }
        running = true; defer { running = false }
        // Trips that are gone (deleted, done, moved) lose their notification first, whatever happens next.
        let ids = Set(trips.map { Self.prefix + $0.key })
        await removePending(keeping: Array(ids))
        guard !trips.isEmpty else { lastRun = Date(); lastSignature = signature; return }
        // Without a location now, try again on the next change instead of waiting 15 minutes.
        guard let here = await currentLocation() else { return }
        lastRun = Date(); lastSignature = signature
        let pendingNow = Set(await center.pendingNotificationRequests().map(\.identifier))

        var fired = Set(UserDefaults.standard.stringArray(forKey: Self.firedKey) ?? [])
        var keep: [String] = []
        for trip in trips {
            let id = Self.prefix + trip.key
            // No route right now (no signal, a search error): keep the notification already set from the last time.
            guard let seconds = await driveTime(from: here, to: trip.place, arriving: trip.start) else {
                if pendingNow.contains(id) { keep.append(id) }
                continue
            }
            if seconds < 3 * 60 { continue }   // already there, or around the corner
            let minutes = Int((seconds / 60 / 5).rounded(.up)) * 5
            let leaveAt = trip.start.addingTimeInterval(-Double(minutes + Self.spareMinutes) * 60)
            let content = UNMutableNotificationContent()
            content.title = "הגיע הזמן לצאת · \(trip.title)"
            content.body = "מתחיל ב־\(trip.start.formatted(.dateTime.hour().minute().locale(TaskDates.locale))) ב\(trip.place). הנסיעה כ־\(minutes) דק׳ עכשיו."
            content.sound = .default; content.categoryIdentifier = Self.category
            content.userInfo = ["leave_place": trip.place]
            if leaveAt > Date() {
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: leaveAt)
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
                keep.append(id)
            } else if !fired.contains(trip.key), Date() < trip.start.addingTimeInterval(-seconds / 2) {
                // Already late to set out, and not yet told: once, now.
                content.title = "צריך לצאת עכשיו · \(trip.title)"
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)))
                fired.insert(trip.key); keep.append(id)
            }
        }
        await removePending(keeping: keep)
        // Remember only recent "told now" trips.
        let live = Set(trips.map(\.key))
        UserDefaults.standard.set(Array(fired.intersection(live)), forKey: Self.firedKey)
    }

    private func removePending(keeping keep: [String]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) && !keep.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
    }

    // MARK: Location and route

    private func currentLocation() async -> CLLocation? {
        if let last = manager.location, Date().timeIntervalSince(last.timestamp) < 10 * 60 { return last }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { manager.requestLocation() }
        }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in self.finish(last) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
    private func finish(_ location: CLLocation?) {
        let list = waiting; waiting = []
        list.forEach { $0.resume(returning: location) }
    }

    private func driveTime(from here: CLLocation, to place: String, arriving: Date) async -> TimeInterval? {
        if let hit = etaCache[place], Date().timeIntervalSince(hit.at) < 15 * 60 { return hit.seconds }
        let search = MKLocalSearch.Request()
        search.naturalLanguageQuery = place
        search.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 200_000, longitudinalMeters: 200_000)
        guard let destination = try? await MKLocalSearch(request: search).start().mapItems.first else { return nil }
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = destination
        request.transportType = .automobile
        request.arrivalDate = arriving
        guard let eta = try? await MKDirections(request: request).calculateETA() else { return nil }
        etaCache[place] = (eta.expectedTravelTime, Date())
        return eta.expectedTravelTime
    }

    // MARK: Notification actions

    nonisolated static var notificationCategory: UNNotificationCategory {
        let waze = UNNotificationAction(identifier: wazeAction, title: "ניווט ב־Waze", options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "car.fill"))
        let maps = UNNotificationAction(identifier: mapsAction, title: "מפות", options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "map"))
        return UNNotificationCategory(identifier: category, actions: [waze, maps], intentIdentifiers: [], options: [])
    }

    /// Tapping the notification (or "Waze") opens Waze to the place; "מפות" opens Apple Maps. True when it was ours.
    static func handle(_ response: UNNotificationResponse) async -> Bool {
        let content = response.notification.request.content
        guard content.categoryIdentifier == category, let place = content.userInfo["leave_place"] as? String else { return false }
        let url = response.actionIdentifier == mapsAction ? PlaceLinks.appleMaps(place) : PlaceLinks.waze(place)
        if let url { await UIApplication.shared.open(url) }
        return true
    }
}

/// Settings card: turn "time to leave" on (asks for notifications and location while using the app).
struct LeaveNowCard: View {
    @EnvironmentObject private var home: HomeStore
    @AppStorage(LeaveNow.enabledKey) private var enabled = false
    @State private var denied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "car.fill").foregroundStyle(Color.proteinBlue)
                Text("הגיע הזמן לצאת").font(.hb(.headline, .semibold))
            }
            Toggle(isOn: Binding(get: { enabled }, set: { on in toggled(on) })) {
                Text("התראה כשצריך לצאת לאירוע או משימה עם מיקום").font(.hb(.subheadline))
            }.accessibilityIdentifier("leave-now-toggle")
            Text("זמן הנסיעה מחושב בטלפון לפי המפות של Apple, עם \(LeaveNow.spareMinutes) דקות מרווח. נגיעה בהתראה פותחת את Waze. המיקום לא נשמר ולא נשלח אלינו.")
                .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
            if denied {
                Button("אין הרשאת מיקום. פתיחת ההגדרות") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    .font(.hb(.footnote, .semibold))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).wellnessCard(padding: 16)
    }
    private func toggled(_ on: Bool) {
        denied = false
        guard on else { enabled = false; Task { await LeaveNow.shared.reschedule(home: home, force: true) }; return }
        Task {
            let notifications = await HealthReminders.requestPermission()
            let location = await LeaveNow.shared.requestPermission()
            enabled = notifications && location
            denied = !location
            if enabled { await LeaveNow.shared.reschedule(home: home, force: true) }
        }
    }
}
