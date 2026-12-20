import Foundation
import Combine
import SwiftUI
import WellnessCore

@MainActor
final class AppStore: ObservableObject {
    enum Phase: Equatable { case starting, signedOut, signedIn, signingOut, retry }
    @Published private(set) var phase: Phase = .starting
    @Published private(set) var session: Session?
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published var error: String?
    /// Set by any "add a meal" button; the root shell opens the same camera-first screen as the + button.
    @Published var addMealRequested = false
    @Published var selectedDate = Date()
    @Published private(set) var meals: [HealthRow] = []
    /// The meal that was just removed; shown with an Undo button for a few seconds.
    @Published var undoableMeal: HealthRow?
    /// Meals whose delete request is still in flight (an undo waits for it).
    private var deletingMeals: Set<String> = []
    /// Opt-in contribution of corrected meals to improve the recognition model (server policy wellness-training-v1).
    @Published private(set) var trainingEnabled = false
    @Published private(set) var trainingCount = 0
    @Published private(set) var trainingShared: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "trainingSharedMeals") ?? [])
    @Published private(set) var personalFoods: [HealthRow] = []
    @Published private(set) var recipes: [HealthRow] = []
    @Published private(set) var goals: [HealthRow] = []
    @Published private(set) var plans: [HealthRow] = []
    @Published private(set) var workouts: [HealthRow] = []
    @Published private(set) var profile: JSONValue = .null
    private var profileRow: HealthRow?
    @Published private(set) var waterLogs: [HealthRow] = []
    @Published private(set) var weightLogs: [HealthRow] = []
    @Published private(set) var bodyMeasurements: [HealthRow] = []
    @Published private(set) var candidates: [AppleWorkout] = []
    @Published private(set) var steps: Double?
    /// Apple Health daily summaries ("yyyy-MM-dd" → metric → value), last 30 days, for the activity screen.
    @Published private(set) var dailyMetrics: [String: [String: Double]] = [:]
    private var lastMetricsSync: Date?
    @Published private(set) var burnedKcal: Double?
    @Published private(set) var healthLoaded = false
    /// The member's diary (goals, profile, meals) has been read from the server at least once since signing in.
    @Published private(set) var diaryLoaded = false
    /// Apple Health was connected on this phone once; from then on it is read automatically (iOS remembers the permission).
    @Published private(set) var healthConnected = UserDefaults.standard.bool(forKey: "healthConnected")
    private func markHealthConnected() { if !healthConnected { healthConnected = true; UserDefaults.standard.set(true, forKey: "healthConnected") } }
    /// Activity for a day: what this phone read from Health, else what was synced earlier (server), else today's live reading.
    func activity(on date: Date) -> (steps: Double?, activeKcal: Double?) {
        let day = dailyMetrics[Self.dateKey(date, zone: timeZone)] ?? [:]
        let today = Self.dateKey(date, zone: timeZone) == Self.dateKey(Date(), zone: timeZone)
        return (today ? (steps ?? day["steps"]) : day["steps"], today ? (burnedKcal ?? day["activeKcal"]) : day["activeKcal"])
    }
    @Published var selection: Set<UUID> = []
    /// New Apple Health workouts are added to the log by themselves (on by default); removing one keeps it out for good.
    @Published private(set) var autoImportWorkouts = UserDefaults.standard.object(forKey: "autoImportWorkouts") as? Bool ?? true
    /// Apple Health workouts the person removed from the log (this phone, plus removals found on the server), never re-imported automatically.
    private var dismissedWorkoutIDs = Set(UserDefaults.standard.stringArray(forKey: "dismissedAppleWorkouts") ?? [])
    private var dismissedSyncedFor: String?
    private var autoImporting = false
    private var lastAutoImportCheck: Date?
    @Published var importMessage: String?
    let health = HealthReader()
    /// nil while a synthetic session (UI tests, the App Review demo) is open, so nothing can reach the server.
    private(set) var backend: Backend?
    /// The real connection, put back when the demo session ends.
    private var liveBackend: Backend?
    /// An 8-digit code that opens the app with sample data on this phone only. Real codes are 4 digits, so it can never match a family member.
    static let demoCode = "31415926"
    private var revision = 0
    private var healthRevision = 0
    init() {
#if DEBUG
        if let scenario = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-test-") }) {
            // Simulator UI tests are fully synthetic and cannot reach a production API.
            backend = nil
            phase = scenario == "--ui-test-login" ? .signedOut : .signedIn
            if phase == .signedIn {
                session = Session(accessToken: "ui-test", refreshToken: "ui-test", owner: UITestFixtures.owner, member: "11111111-1111-4111-8111-111111111111")
                profile = .object(["timezone": .string("UTC"), "birthDate": .string("1990-01-01"), "aiProviderConsent": .bool(scenario == "--ui-test-coach" || scenario == "--ui-test-meal-ai"), "aiGoogleMealConsent": .bool(scenario == "--ui-test-coach" || scenario == "--ui-test-meal-ai"), "aiGoogleCoachConsent": .bool(scenario == "--ui-test-coach" || scenario == "--ui-test-meal-ai")])
                goals = scenario == "--ui-test-health-setup" ? [] : UITestFixtures.goals(date: dateKey)
                if scenario == "--ui-test-health-setup" { UserDefaults.standard.removeObject(forKey: Self.healthSetupKey(UITestFixtures.owner)) }
                diaryLoaded = true
                demoAssistantConsent = scenario == "--ui-test-home"
                if scenario == "--ui-test-meal" || scenario == "--ui-test-meal-ai" { steps = 1454; burnedKcal = 320 }
                if scenario == "--ui-test-meal" || scenario == "--ui-test-meal-ai" || scenario == "--ui-test-coach" { meals = UITestFixtures.meals(date: dateKey, estimated: scenario == "--ui-test-meal-ai"); workouts = UITestFixtures.workouts(date: dateKey); plans = UITestFixtures.plans(); weightLogs = UITestFixtures.weights(zone: timeZone); recipes = UITestFixtures.recipes() }
            }
            return
        }
#endif
        let info = Bundle.main.infoDictionary ?? [:]
        if let host = info["SUPABASE_HOST"] as? String, !host.contains("/"),
           let root = URL(string: "https://\(host)"), let key = info["SUPABASE_PUBLIC_KEY"] as? String {
            backend = try? Backend(root: root, publicKey: key, vault: KeychainVault())
        } else { backend = nil }
        liveBackend = backend
    }
    /// The App Review demo: the same sample household and health data the UI tests use, kept on the phone.
    private func openDemo() {
        backend = nil
        session = Session(accessToken: "ui-test", refreshToken: "ui-test", owner: UITestFixtures.owner, member: "11111111-1111-4111-8111-111111111111")
        profile = .object(["timezone": .string(TimeZone.current.identifier), "birthDate": .string("1990-01-01"), "aiProviderConsent": .bool(false)])
        goals = UITestFixtures.goals(date: dateKey)
        meals = UITestFixtures.meals(date: dateKey); workouts = UITestFixtures.workouts(date: dateKey); plans = UITestFixtures.plans()
        weightLogs = UITestFixtures.weights(zone: timeZone); recipes = UITestFixtures.recipes()
        steps = 6_240; burnedKcal = 410; diaryLoaded = true
        phase = .signedIn
    }
    /// Real sessions open on the household home screen (like the web app); synthetic test sessions keep the health screens unless asked otherwise.
    var startsOnHealth: Bool {
#if DEBUG
        if let scenario = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-test-") }) { return scenario != "--ui-test-home" && scenario != "--ui-test-login" }
#endif
        return false
    }
    /// The first visit to the health area offers to set goals, once per member on this phone, while there are none yet.
    var needsHealthSetup: Bool {
        guard diaryLoaded, let owner = session?.owner, goals.isEmpty, profile["objective"].stringValue == nil else { return false }
        return !UserDefaults.standard.bool(forKey: Self.healthSetupKey(owner))
    }
    func markHealthSetupOffered() { if let owner = session?.owner { UserDefaults.standard.set(true, forKey: Self.healthSetupKey(owner)) } }
    private static func healthSetupKey(_ owner: String) -> String { "healthSetupOffered.\(owner)" }
    var timeZone: TimeZone { TimeZone(identifier: profile["timezone"].stringValue ?? "") ?? .current }
    var dateKey: String { Self.dateKey(selectedDate, zone: timeZone) }
    /// "yyyy-MM-dd" in `zone`. Called for every meal and day on screen, so it avoids building a DateFormatter each time.
    static func dateKey(_ date: Date, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 1970, d.month ?? 1, d.day ?? 1)
    }
    var goal: JSONValue {
        goals.filter { ($0.data["date"].stringValue ?? "9999") <= dateKey }
            .max { ($0.data["date"].stringValue ?? "") < ($1.data["date"].stringValue ?? "") }?.data ?? .null
    }
    /// The profile as the goal calculator reads it.
    var goalProfile: GoalCalculator.Profile {
        .init(birthDate: profile["birthDate"].stringValue, height: profile["height"].doubleValue, weight: profile["weight"].doubleValue,
              physiology: profile["physiology"].stringValue, activity: profile["activity"].stringValue ?? "light", objective: profile["objective"].stringValue ?? "maintain")
    }
    /// Calories that the day's measured activity (Apple Health active energy) adds to the target: only the activity beyond
    /// what the chosen activity level already counts, and 75% of it (GoalCalculator.activityCredit).
    func activityCredit(on date: Date) -> Int {
        GoalCalculator.activityCredit(activeKcal: activity(on: date).activeKcal, profile: goalProfile, on: Self.dateKey(date, zone: timeZone))
    }
    /// The day's calorie target with the activity credit, or nil without a goal.
    func kcalTarget(on date: Date, goal: JSONValue) -> Double? {
        goal["kcal"].doubleValue.map { $0 + Double(activityCredit(on: date)) }
    }
    var dayMeals: [HealthRow] { Array(meals.filter { $0.data["date"].stringValue == dateKey }.reversed()).sorted { ($0.data["time"].stringValue ?? "") > ($1.data["time"].stringValue ?? "") } }
    var activePlans: [HealthRow] { plans.filter { $0.data["archived"].boolValue != true } }
    var importedIDs: Set<String> { Set(workouts.compactMap { $0.data["appleHealth"]["uuid"].stringValue }) }

    func start() async {
        guard phase == .starting || phase == .retry else { return }
        guard let backend else { error = "צריך להגדיר את חיבור האפליקציה לפני הבנייה. ההוראות נמצאות ב־ios/README.md."; phase = .retry; return }
        error = nil
        // Open at once with the sign-in and household data kept on this phone; the server confirms the sign-in
        // meanwhile. Waiting for it first cost one to three round trips (more when the access token had expired).
        if phase == .starting, let stored = await backend.storedSession() {
            session = stored; phase = .signedIn
        }
        do {
            let restored = try await backend.restore()
            session = restored
            phase = restored == nil ? .signedOut : .signedIn
            if restored != nil { await refresh() }
        } catch {
            if let e = error as? BackendError, e == .sessionRequired || e == .sessionChanged {
                await backend.signOut(); session = nil; phase = .signedOut
            } else if phase == .signedIn {
                await refresh()   // offline or a busy server: the saved data stays on screen and the load says what failed
            } else { self.error = Self.message(error); phase = .retry }
        }
    }
    /// True right after a load started, so coming to the foreground at launch does not load everything a second time.
    var refreshedRecently: Bool { lastRefreshAt.map { Date().timeIntervalSince($0) < 15 } ?? false }
    private var lastRefreshAt: Date?
    func login(_ pin: String) async {
        if pin == Self.demoCode, !busy { error = nil; openDemo(); return }
        guard !busy, let backend else { return }
        busy = true; error = nil
        defer { busy = false }
        do { session = try await backend.login(pin: pin); phase = .signedIn; await refresh(); await PushManager.shared.refresh(); await PushManager.shared.uploadIfPossible() }
        catch { self.error = Self.message(error) }
    }
    func refresh() async {
        guard let owner = session?.owner, let backend else { return }
        revision += 1; let request = revision; loading = true; lastRefreshAt = Date()
        defer { if request == revision { loading = false } }
        do {
            async let m = backend.rows(table: "meals", owner: owner)
            async let g = backend.rows(table: "nutrition_goals", owner: owner)
            async let p = backend.rows(table: "workout_plans", owner: owner)
            async let w = backend.rows(table: "workout_sessions", owner: owner)
            async let h = backend.rows(table: "health_profiles", owner: owner)
            async let wl = backend.rows(table: "water_logs", owner: owner)
            async let wt = backend.rows(table: "weight_logs", owner: owner)
            async let pf = backend.rows(table: "personal_foods", owner: owner)
            async let rc = backend.rows(table: "recipes", owner: owner)
            async let bm = backend.rows(table: "body_measurements", owner: owner)
            let snapshot = try await (m, g, p, w, h)
            let extras = try await (wl, wt)
            let library = try await (pf, rc)
            let measured = (try? await bm) ?? bodyMeasurements
            guard request == revision, session?.owner == owner else { return }
            diaryLoaded = true
            meals = snapshot.0; goals = snapshot.1; plans = snapshot.2; workouts = snapshot.3; profile = snapshot.4.first?.data ?? .null; profileRow = snapshot.4.first
            waterLogs = extras.0; weightLogs = extras.1; personalFoods = library.0; recipes = library.1; bodyMeasurements = measured
            // Activity synced earlier (this or another phone) shows even before Health is read again.
            if let synced = try? await backend.dailyMetrics(owner: owner), session?.owner == owner {
                dailyMetrics = synced.merging(dailyMetrics) { server, local in server.merging(local) { _, fresh in fresh } }
            }
            candidates = pendingAppleWorkouts(candidates, existing: importedIDs)
            selection.formIntersection(Set(candidates.map(\.id)))
            publishToWatch()
        } catch is CancellationError {
            return   // cancelled (for example the pull to refresh was interrupted): not an error to show
        } catch {
            if request == revision, session?.owner == owner, await handleSessionLoss(error) { return }
            guard request == revision, session?.owner == owner else { return }
            // A connection blip while data is already on screen (typically right after coming back to the app):
            // retry once quietly instead of showing an error for data that is in fact fine.
            let transient: Bool = { if case BackendError.connection = error { return true }; if case BackendError.server(let code) = error { return code >= 500 }; return false }()
            if transient, profileRow != nil || !meals.isEmpty || !workouts.isEmpty {
                if !retryingQuietly {
                    retryingQuietly = true
                    try? await Task.sleep(for: .seconds(3))
                    retryingQuietly = false
                    if request == revision, session?.owner == owner { await refresh() }
                }
                return
            }
            self.error = Self.message(error)
        }
    }
    private var retryingQuietly = false
    /// The server no longer accepts this sign-in (for example another sign-in replaced it): go back to the code screen
    /// with an explanation, instead of a vague "could not load" while every request keeps failing.
    @discardableResult
    func handleSessionLoss(_ error: Error) async -> Bool {
        guard let e = error as? BackendError, e == .sessionRequired, phase == .signedIn else { return false }
        await backend?.signOut()
        session = nil; phase = .signedOut
        self.error = "החיבור במכשיר הזה הסתיים. הקלד את הקוד שוב."
        return true
    }
    /// Today's steps and active calories for the Today screen. Does nothing for the UI-test fixtures, and fails quietly when Health is unavailable or denied.
    func loadTodayActivity() async {
        guard let owner = session?.owner, session?.accessToken != "ui-test" else { return }
        do {
            try await health.requestAccess()
            async let stepCount = health.todaySteps()
            async let energy = health.todayActiveEnergy()
            let (s, e) = (try? await stepCount, try? await energy)
            guard session?.owner == owner else { return }
            if let s { steps = s }
            if let e { burnedKcal = e }
            markHealthConnected()
        } catch {}
        await syncDailyMetrics()
        await autoImportIfNeeded()
    }
    /// Reads 30 days of Apple Health summaries and uploads them for the coach (at most every 30 minutes unless forced).
    /// Quiet on failure: the activity screen still shows what was read on the phone.
    func syncDailyMetrics(force: Bool = false) async {
        guard let owner = session?.owner, session?.accessToken != "ui-test", health.available else { return }
        if !force, let last = lastMetricsSync, Date().timeIntervalSince(last) < 30 * 60 { return }
        lastMetricsSync = Date()
        let metrics = await health.dailyMetrics(days: 30, zone: timeZone)
        guard session?.owner == owner else { return }
        // Keep days already known (synced earlier or from another device) and overlay what the phone just read.
        dailyMetrics.merge(metrics) { old, new in old.merging(new) { _, fresh in fresh } }
        guard let backend, !metrics.isEmpty else { return }
        _ = try? await backend.upsertDailyMetrics(HealthDaily.payload(metrics), owner: owner)
    }
    func readHealth() async {
        guard !busy, let owner = session?.owner else { return }
        busy = true; error = nil; importMessage = nil
        healthRevision += 1; let request = healthRevision
        defer { if request == healthRevision { busy = false } }
        do {
            try await health.requestAccess()
            let found = try await health.workouts()
            let count = try? await health.todaySteps()
            guard session?.owner == owner, request == healthRevision else { return }
            candidates = pendingAppleWorkouts(found, existing: importedIDs); steps = count
            selection = []; healthLoaded = true
            markHealthConnected()
            Task { await syncDailyMetrics(force: true) }
            if autoImportWorkouts { await importAutomatically(found, owner: owner) }
        } catch { if session?.owner == owner, request == healthRevision { self.error = "לא הצלחנו לקרוא את הפעילות. אפשר לנסות שוב ולבדוק הרשאות ביישום בריאות." } }
    }
    func importSelected() async {
        guard !busy, let owner = session?.owner, let backend else { return }
        let chosen = candidates.filter { selection.contains($0.id) }
        guard !chosen.isEmpty else { return }
        busy = true; error = nil; importMessage = nil
        healthRevision += 1; let request = healthRevision
        let zone = timeZone.identifier
        defer { if request == healthRevision { busy = false } }
        var saved: Set<UUID> = []
        do {
            for workout in chosen {
                guard session?.owner == owner, request == healthRevision else { throw BackendError.sessionChanged }
                if try await attachToSession(workout, owner: owner, backend: backend) {
                    saved.insert(workout.id); dismissedWorkoutIDs.remove(workout.id.uuidString.lowercased()); continue
                }
                let payload = try workout.payload(timeZone: zone)
                let id = try HealthReader.rowID(workout, owner: owner)
                try await backend.insertImportedWorkout(id: id, owner: owner, payload: payload)
                saved.insert(workout.id)
                dismissedWorkoutIDs.remove(workout.id.uuidString.lowercased())
            }
        } catch { if session?.owner == owner { self.error = "הייבוא נעצר. \(saved.count) אימונים נשמרו; אפשר לנסות שוב בלי ליצור כפילויות." } }
        guard session?.owner == owner, request == healthRevision else { return }
        candidates.removeAll { saved.contains($0.id) }; selection.subtract(saved)
        if saved.count == chosen.count { importMessage = "נוספו \(saved.count) אימונים" }
        await refresh()
    }
    /// Deletes the account and personal data on the server (App Store guideline 5.1.1(v)), then signs out.
    /// In the App Review demo nothing is stored on a server, so the demo session simply ends.
    func deleteAccount() async -> Bool {
        guard let owner = session?.owner else { return false }
        if let backend {
            busy = true
            do { try await backend.deleteAccount(owner: owner) }
            catch { busy = false; self.error = "מחיקת החשבון לא הושלמה. בדוק את החיבור ונסה שוב."; return false }
            busy = false
        }
        await logout()
        return true
    }
    func logout() async {
        if let token = PushManager.shared.deviceToken, let owner = session?.owner { try? await backend?.unregisterPushDevice(token: token, owner: owner) }
        revision += 1; healthRevision += 1
        session = nil; meals = []; goals = []; plans = []; workouts = []; profile = .null; profileRow = nil; waterLogs = []; weightLogs = []; bodyMeasurements = []
        candidates = []; selection = []; dismissedSyncedFor = nil; lastAutoImportCheck = nil; steps = nil; burnedKcal = nil; healthLoaded = false; diaryLoaded = false; importMessage = nil; error = nil; dailyMetrics = [:]
        busy = false; loading = false; phase = .signingOut
        await backend?.signOut()
        backend = liveBackend
        phase = .signedOut
    }
    func removeImportedWorkout(_ row: HealthRow) async -> Bool {
        guard !busy, let owner = session?.owner, let backend else { return false }
        busy = true
        defer { if session?.owner == owner { busy = false } }
        do {
            try await backend.removeImportedWorkout(row, owner: owner)
            guard session?.owner == owner else { return false }
            rememberDismissed(row)
            workouts.removeAll { $0.id == row.id }
            return true
        } catch { if session?.owner == owner { self.error = "לא הצלחנו למחוק את האימון. רענן את הנתונים ונסה שוב." }; return false }
    }
    // MARK: - Automatic Apple Health import
    func setAutoImportWorkouts(_ on: Bool) async {
        autoImportWorkouts = on
        UserDefaults.standard.set(on, forKey: "autoImportWorkouts")
        if on { await readHealth() }
    }
    /// Checks Apple Health for new workouts (at most every 10 minutes unless forced) and adds them to the log.
    /// Runs only after Health was connected, so it never shows a permission prompt by itself.
    func autoImportIfNeeded(force: Bool = false) async {
        guard autoImportWorkouts, healthConnected, !autoImporting, !busy, let owner = session?.owner, backend != nil, health.available else { return }
        if !force, let last = lastAutoImportCheck, Date().timeIntervalSince(last) < 10 * 60 { return }
        lastAutoImportCheck = Date()
        guard let found = try? await health.workouts(), session?.owner == owner else { return }
        await importAutomatically(found, owner: owner)
    }
    private func importAutomatically(_ found: [AppleWorkout], owner: String) async {
        guard !autoImporting, let backend else { return }
        autoImporting = true; defer { autoImporting = false }
        await syncDismissedWorkouts(owner: owner, backend: backend)
        let fresh = pendingAppleWorkouts(found, existing: importedIDs.union(dismissedWorkoutIDs))
        guard !fresh.isEmpty, session?.owner == owner else { return }
        let zone = timeZone.identifier
        var saved: Set<UUID> = []
        for workout in fresh {
            guard session?.owner == owner, let payload = try? workout.payload(timeZone: zone), let id = try? HealthReader.rowID(workout, owner: owner) else { continue }
            // A failure (offline, server busy) is retried quietly on the next check.
            do {
                if try await attachToSession(workout, owner: owner, backend: backend) { saved.insert(workout.id); continue }
                try await backend.insertImportedWorkout(id: id, owner: owner, payload: payload); saved.insert(workout.id)
            } catch { break }
        }
        guard session?.owner == owner, !saved.isEmpty else { return }
        candidates.removeAll { saved.contains($0.id) }; selection.subtract(saved)
        importMessage = saved.count == 1 ? "אימון חדש נוסף מ־Apple Health" : "\(saved.count) אימונים חדשים נוספו מ־Apple Health"
        await refresh()
    }
    /// An Apple Health workout recorded during a logged session (the Workout app, or this app's watch workout) is
    /// attached to that session, so one workout has the sets and the heart-rate/energy data. False when none matches.
    private func attachToSession(_ workout: AppleWorkout, owner: String, backend: Backend) async throws -> Bool {
        guard let match = LiveWorkout.matchSession(start: workout.start, end: workout.end, linkedID: workout.linkedSessionID, sessions: workouts),
              case .object(var fields) = match.data else { return false }
        fields["appleHealth"] = LiveWorkout.appleHealth(uuid: workout.id, sourceName: workout.sourceName, activityType: workout.activityType,
                                                        duration: workout.duration, energyKcal: workout.energyKcal, distanceMeters: workout.distanceMeters)
        let saved = try await backend.save(table: "workout_sessions", owner: owner, payload: .object(fields), existing: match)
        if session?.owner == owner, let index = workouts.firstIndex(where: { $0.id == saved.id }) { workouts[index] = saved }
        return true
    }
    /// Workouts removed on another device are soft-deleted rows on the server: read them once per session so they stay removed here too.
    private func syncDismissedWorkouts(owner: String, backend: Backend) async {
        guard dismissedSyncedFor != owner else { return }
        guard let removed = try? await backend.rows(table: "workout_sessions", owner: owner, extra: [.init(name: "deleted_at", value: "not.is.null")], includeDeleted: true) else { return }
        let ids = removed.compactMap { $0.data["appleHealth"]["uuid"].stringValue?.lowercased() }
        dismissedWorkoutIDs.formUnion(ids); dismissedSyncedFor = owner
        UserDefaults.standard.set(Array(dismissedWorkoutIDs.prefix(2000)), forKey: "dismissedAppleWorkouts")
    }
    private func rememberDismissed(_ row: HealthRow) {
        guard let id = row.data["appleHealth"]["uuid"].stringValue?.lowercased() else { return }
        dismissedWorkoutIDs.insert(id)
        UserDefaults.standard.set(Array(dismissedWorkoutIDs.prefix(2000)), forKey: "dismissedAppleWorkouts")
    }
    // MARK: - Apple Watch
    func watchSummary() -> WatchSummary {
        WatchSummary(date: dateKey, kcalConsumed: nutrientTotal(meals: dayMeals, nutrient: "kcal"), kcalTarget: kcalTarget(on: selectedDate, goal: goal),
                     waterML: dayWater, waterTarget: waterTarget, steps: steps, updatedAt: Date())
    }
    /// Sends today's numbers to the watch. Always today (not the browsed date), so the watch is never confusing.
    func publishToWatch() {
        guard session != nil, phase == .signedIn else { return }
        let saved = selectedDate
        let today = Self.dateKey(Date(), zone: timeZone)
        let meals = meals.filter { $0.data["date"].stringValue == today }
        let water = waterLogs.filter { $0.data["date"].stringValue == today }.reduce(0.0) { $0 + ($1.data["amount"].doubleValue ?? 0) }
        _ = saved
        PhoneConnectivity.shared.push(WatchSummary(date: today, kcalConsumed: nutrientTotal(meals: meals, nutrient: "kcal"), kcalTarget: kcalTarget(on: Date(), goal: goals.filter { ($0.data["date"].stringValue ?? "9999") <= today }.max { ($0.data["date"].stringValue ?? "") < ($1.data["date"].stringValue ?? "") }?.data ?? .null),
                                                      waterML: water, waterTarget: waterTarget, steps: steps, updatedAt: Date()))
    }

    // MARK: - Writes (same rows and edge functions as the web app)
    var waterTarget: Double { profile["waterTarget"].doubleValue ?? 2000 }
    var dayWaterLogs: [HealthRow] { waterLogs.filter { $0.data["date"].stringValue == dateKey } }
    var dayWater: Double { dayWaterLogs.reduce(0) { $0 + ($1.data["amount"].doubleValue ?? 0) } }
    var latestWeight: Double? { weightLogs.max { ($0.data["date"].stringValue ?? "") < ($1.data["date"].stringValue ?? "") }?.data["weight"].doubleValue }

    private var creatingMeal = false
    private var creatingTraining = false
    private var loggingWeight = false
    private var creatingRecipe = false
    private func write(_ failure: String, _ work: (Backend, String) async throws -> Void) async -> Bool {
        guard let owner = session?.owner, let backend else { return false }
        do { try await work(backend, owner); let ok = session?.owner == owner; if ok { publishToWatch() }; return ok }
        catch { if session?.owner == owner { self.error = error as? BackendError == .conflict ? "הנתון השתנה במקום אחר. רענן ונסה שוב." : failure }; return false }
    }
    func addWater(_ ml: Int) async {
        let date = dateKey
        _ = await write("לא הצלחנו לשמור את המים.") { backend, owner in
            let row = try await backend.save(table: "water_logs", owner: owner, payload: .object(["date": .string(date), "amount": .number(Double(ml))]))
            if session?.owner == owner { waterLogs.append(row) }
        }
    }
    func undoWater() async {
        guard let last = dayWaterLogs.last else { return }
        _ = await write("לא הצלחנו לבטל את הכוס האחרונה.") { backend, owner in
            try await backend.softDelete(table: "water_logs", row: last, owner: owner)
            if session?.owner == owner { waterLogs.removeAll { $0.id == last.id } }
        }
    }
    func logWeight(_ kg: Double) async -> Bool {
        guard kg.isFinite, kg >= 20, kg <= 400 else { error = "המשקל חייב להיות בין 20 ל־400 ק״ג."; return false }
        guard !loggingWeight else { return false }; loggingWeight = true; defer { loggingWeight = false } // a double tap must not log it twice
        let date = dateKey
        return await write("לא הצלחנו לשמור את המשקל.") { backend, owner in
            // One weigh-in a day: a second one today replaces the first.
            let existing = weightLogs.first { $0.data["date"].stringValue == date }
            let row = try await backend.save(table: "weight_logs", owner: owner, payload: .object(["date": .string(date), "weight": .number((kg * 10).rounded() / 10)]), existing: existing)
            if session?.owner == owner { weightLogs.removeAll { $0.id == row.id }; weightLogs.append(row) }
        }
    }
    /// Body measurements in cm (bodyFat in %), one row a day: saving the same day again merges into it.
    static let measurementKinds: [(key: String, title: String, unit: String)] = [("waist", "בטן", "ס״מ"), ("chest", "חזה", "ס״מ"), ("hips", "ירכיים/אגן", "ס״מ"), ("arm", "זרוע", "ס״מ"), ("thigh", "ירך", "ס״מ"), ("neck", "צוואר", "ס״מ"), ("bodyFat", "אחוז שומן", "%")]
    func saveMeasurements(date: String, values: [String: Double]) async -> Bool {
        let clean = values.filter { key, value in value.isFinite && (key == "bodyFat" ? (2...70).contains(value) : (10...300).contains(value)) }
        guard !clean.isEmpty, clean.count == values.count else { error = "המידות חייבות להיות בין 10 ל־300 ס״מ ואחוז השומן בין 2 ל־70."; return false }
        return await write("לא הצלחנו לשמור את המדידות.") { backend, owner in
            let existing = bodyMeasurements.first { $0.data["date"].stringValue == date }
            var fields = existing?.data.objectValue ?? [:]
            fields["date"] = .string(date)
            for (key, value) in clean { fields[key] = .number((value * 10).rounded() / 10) }
            let row = try await backend.save(table: "body_measurements", owner: owner, payload: .object(fields), existing: existing)
            if session?.owner == owner { bodyMeasurements.removeAll { $0.id == row.id }; bodyMeasurements.append(row) }
        }
    }
    func deleteMeasurement(_ row: HealthRow) async {
        _ = await write("לא הצלחנו למחוק את המדידה.") { backend, owner in
            try await backend.softDelete(table: "body_measurements", row: row, owner: owner)
            if session?.owner == owner { bodyMeasurements.removeAll { $0.id == row.id } }
        }
    }
    func searchFoods(query: String, barcode: String? = nil) async -> [JSONValue]? {
        guard let owner = session?.owner, let backend else { return nil }
        var body: [String: JSONValue] = ["query": .string(query), "labelOnly": .bool(false)]
        if let barcode { body["barcode"] = .string(barcode) }
        do {
            let result = try await backend.invoke("food-lookup", body: .object(body), owner: owner)
            return session?.owner == owner ? result["foods"].arrayValue : nil
        } catch {
            if session?.owner == owner {
                if case BackendError.server(let code) = error, code == 502 { self.error = "מאגר המוצרים (Open Food Facts) איטי או לא זמין כרגע. נסה שוב בעוד רגע, או הוסף ידנית." }
                else { self.error = "החיפוש לא הושלם. בדוק חיבור ונסה שוב." }
            }
            return nil
        }
    }
    func saveMeal(kind: String, name: String, food: JSONValue, quantity: Double) async -> Bool {
        guard !creatingMeal else { return false }; creatingMeal = true; defer { creatingMeal = false } // a double tap must not log the meal twice
        guard quantity > 0, quantity <= 10_000 else { return false }
        let date = dateKey
        let item: JSONValue = .object(["id": .string(UUID().uuidString.lowercased()), "food": food, "quantity": .number(quantity)])
        let payload: JSONValue = .object(["date": .string(date), "kind": .string(kind), "name": .string(name), "items": .array([item]), "time": .string(Self.timeKey(Date(), zone: timeZone)), "imagePath": .null])
        let ok = await write("לא הצלחנו לשמור את הארוחה.") { backend, owner in
            let row = try await backend.save(table: "meals", owner: owner, payload: payload)
            if session?.owner == owner { meals.append(row) }
        }
        if ok { await rememberFood(food) }
        return ok
    }
    /// Latest distinct meals (by name), newest first, for one-tap re-logging.
    var recentMeals: [HealthRow] {
        var seen = Set<String>()
        return meals.sorted { ($0.data["date"].stringValue ?? "") > ($1.data["date"].stringValue ?? "") }.filter { meal in
            let name = meal.data["name"].stringValue?.isEmpty == false ? meal.data["name"].stringValue! : (meal.data["items"].arrayValue.first?["food"]["name"].stringValue ?? meal.id)
            return seen.insert(name).inserted
        }.prefix(8).map { $0 }
    }
    func relogMeal(_ source: HealthRow, kind: String) async -> Bool {
        guard !creatingMeal else { return false }; creatingMeal = true; defer { creatingMeal = false } // a double tap must not log the meal twice
        let items = source.data["items"].arrayValue.map { item -> JSONValue in
            guard case .object(var fields) = item else { return item }
            fields["id"] = .string(UUID().uuidString.lowercased()); return .object(fields)
        }
        guard !items.isEmpty else { return false }
        let payload: JSONValue = .object(["date": .string(dateKey), "kind": .string(kind), "name": .string(source.data["name"].stringValue ?? ""), "items": .array(items), "time": .string(Self.timeKey(Date(), zone: timeZone)), "imagePath": source.data["imagePath"]])
        return await write("לא הצלחנו להוסיף את הארוחה.") { backend, owner in
            let row = try await backend.save(table: "meals", owner: owner, payload: payload)
            if session?.owner == owner { meals.append(row) }
        }
    }
    /// Edits name, kind and items of an existing meal; everything else (date, photo, favorite…) is preserved.
    func updateMeal(_ staleRow: HealthRow, name: String, kind: String, items: [JSONValue]) async -> Bool {
        // A sheet may hold an older copy of the meal (e.g. after an AI correction or a time edit): start from the store's latest.
        let row = meals.first(where: { $0.id == staleRow.id }) ?? staleRow
        guard !items.isEmpty, case .object(var fields) = row.data else { return false }
        fields["name"] = .string(name); fields["kind"] = .string(kind); fields["items"] = .array(items)
        let payload = JSONValue.object(fields)
        return await write("לא הצלחנו לשמור את השינויים בארוחה.") { backend, owner in
            let saved = try await backend.save(table: "meals", owner: owner, payload: payload, existing: row)
            if session?.owner == owner, let index = meals.firstIndex(where: { $0.id == row.id }) { meals[index] = saved }
        }
    }
    /// The meals of the day before the selected one (all of them, or of one kind), in the order they were eaten.
    func mealsDayBefore(kind: String? = nil) -> [HealthRow] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        guard let day = cal.date(byAdding: .day, value: -1, to: selectedDate) else { return [] }
        let key = Self.dateKey(day, zone: timeZone)
        return meals.filter { $0.data["date"].stringValue == key && (kind == nil || $0.data["kind"].stringValue == kind) }
            .sorted { ($0.data["time"].stringValue ?? "") < ($1.data["time"].stringValue ?? "") }
    }
    /// "כמו אתמול": the day before's meals (of one kind, or all) logged again on the selected day. Returns how many.
    func copyDayBefore(kind: String? = nil) async -> Int {
        var copied = 0
        for meal in mealsDayBefore(kind: kind) where await copyMeal(meal, to: selectedDate) { copied += 1 }
        return copied
    }
    /// Copies a meal to another day (new item ids, same items and photo).
    func copyMeal(_ source: HealthRow, to date: Date) async -> Bool {
        guard !creatingMeal else { return false }; creatingMeal = true; defer { creatingMeal = false } // a double tap must not log the meal twice
        let items = source.data["items"].arrayValue.map { item -> JSONValue in
            guard case .object(var f) = item else { return item }
            f["id"] = .string(UUID().uuidString.lowercased()); return .object(f)
        }
        guard !items.isEmpty else { return false }
        let payload: JSONValue = .object(["date": .string(Self.dateKey(date, zone: timeZone)), "kind": source.data["kind"], "name": .string(source.data["name"].stringValue ?? ""), "items": .array(items), "time": source.data["time"], "imagePath": .null])
        return await write("לא הצלחנו להעתיק את הארוחה.") { backend, owner in
            let row = try await backend.save(table: "meals", owner: owner, payload: payload)
            if session?.owner == owner { meals.append(row) }
        }
    }
    /// Marks or unmarks a meal as a favorite (listed first when adding a meal).
    func setFavorite(_ row: HealthRow, _ on: Bool) async -> Bool {
        guard case .object(var fields) = row.data else { return false }
        fields["favorite"] = on ? .bool(true) : .null
        if !on { fields.removeValue(forKey: "favorite") }
        let payload = JSONValue.object(fields)
        return await write("לא הצלחנו לעדכן את המועדפים.") { backend, owner in
            let saved = try await backend.save(table: "meals", owner: owner, payload: payload, existing: row)
            if session?.owner == owner, let i = meals.firstIndex(where: { $0.id == row.id }) { meals[i] = saved }
        }
    }
    var favoriteMeals: [HealthRow] {
        var seen = Set<String>()
        return meals.filter { $0.data["favorite"].boolValue == true }.sorted { ($0.data["date"].stringValue ?? "") > ($1.data["date"].stringValue ?? "") }.filter { meal in
            seen.insert(meal.data["name"].stringValue?.isEmpty == false ? meal.data["name"].stringValue! : meal.id).inserted
        }
    }
    // MARK: - Push notifications
    /// Tells the server which member this installation belongs to, so activity can be delivered through APNs.
    func registerPushToken(_ token: String) async {
        guard let owner = session?.owner, let member = session?.member, let backend else { return }
#if DEBUG
        if session?.accessToken == "ui-test" { return }
        let sandbox = true
#else
        let sandbox = false
#endif
        try? await backend.registerPushDevice(token: token, memberID: member, sandbox: sandbox, owner: owner)
    }
    func notificationPrefs() async -> [String: Bool] {
        var prefs: [String: Bool] = ["on_create": true, "on_complete": true, "on_assigned_me": true, "on_shopping": true, "on_delete": true, "on_broadcast": true, "muted": false]
        guard let owner = session?.owner, let member = session?.member, let backend, let row = try? await backend.notificationPrefs(memberID: member, owner: owner) else { return prefs }
        for key in prefs.keys { if let v = row[key].boolValue { prefs[key] = v } }
        return prefs
    }
    func saveNotificationPrefs(_ prefs: [String: Bool]) async -> Bool {
        guard let owner = session?.owner, let member = session?.member, let backend else { return false }
        do { try await backend.saveNotificationPrefs(memberID: member, prefs: prefs, owner: owner); return true } catch { self.error = "לא הצלחנו לשמור את הגדרות ההתראות."; return false }
    }
    // MARK: - Food library (personal foods and recipes)
    /// Remembers a scanned or label product so it can be logged again in one tap (the web app does this when a product is logged).
    func rememberFood(_ food: JSONValue) async {
        guard let barcode = food["barcode"].stringValue, !personalFoods.contains(where: { $0.data["barcode"].stringValue == barcode }) else { return }
        guard let owner = session?.owner, let backend else { return }
        if let row = try? await backend.save(table: "personal_foods", owner: owner, payload: food), session?.owner == owner { personalFoods.append(row) }
    }
    /// The saved product for this food: by barcode, else by the food's own id, else by name.
    func personalRow(for food: JSONValue) -> HealthRow? {
        if let barcode = food["barcode"].stringValue { return personalFoods.first { $0.data["barcode"].stringValue == barcode } }
        if let id = food["id"].stringValue, let row = personalFoods.first(where: { $0.data["id"].stringValue == id }) { return row }
        guard let name = food["name"].stringValue, !name.isEmpty else { return nil }
        return personalFoods.first { $0.data["name"].stringValue == name && $0.data["basis"].stringValue == food["basis"].stringValue }
    }
    func isFavoriteFood(_ food: JSONValue) -> Bool { personalRow(for: food)?.data["favorite"].boolValue == true }
    /// Favorite foods first (newest first), then the other saved products.
    var favoriteFoods: [HealthRow] { Array(personalFoods.filter { $0.data["favorite"].boolValue == true }.reversed()) }
    var savedProducts: [HealthRow] { Array(personalFoods.filter { $0.data["favorite"].boolValue != true }.reversed()) }
    /// The food as saved in the library (with its photo), or the food itself when it was never saved. Only a match by
    /// barcode or id takes the library's values; a food that only shares a name (another source's "chicken breast")
    /// keeps its own nutrition and gets just the photo and the star.
    func savedFood(_ food: JSONValue) -> JSONValue {
        guard let row = personalRow(for: food), case .object(var fields) = row.data else { return food }
        let sameItem = food["barcode"].stringValue != nil || (food["id"].stringValue != nil && row.data["id"].stringValue == food["id"].stringValue)
        guard sameItem else {
            guard case .object(var own) = food else { return food }
            for key in ["imagePath", "favorite"] where own[key] == nil { own[key] = fields[key] }
            return .object(own.filter { $0.value != .null })
        }
        if case .object(let fresh) = food { for (key, value) in fresh where fields[key] == nil { fields[key] = value } }
        return .object(fields)
    }
    /// Stars or unstars a food item. A starred food is kept in the personal library; unstarring a food that was saved
    /// only because it was starred (marked `savedBy: favorite`) removes it again. Anything else stays, without the star.
    func setFoodFavorite(_ food: JSONValue, _ on: Bool) async -> Bool {
        let existing = personalRow(for: food)
        if let existing, case .object(var fields) = existing.data {
            if !on, existing.data["savedBy"].stringValue == "favorite", existing.data["barcode"].stringValue == nil, existing.data["imagePath"].stringValue == nil { return await removePersonalFood(existing) }
            if on { fields["favorite"] = .bool(true) } else { fields.removeValue(forKey: "favorite") }
            let payload = JSONValue.object(fields)
            return await write("לא הצלחנו לעדכן את המועדפים.") { backend, owner in
                let saved = try await backend.save(table: "personal_foods", owner: owner, payload: payload, existing: existing)
                if session?.owner == owner, let i = personalFoods.firstIndex(where: { $0.id == existing.id }) { personalFoods[i] = saved }
            }
        }
        guard on, case .object(var fields) = food else { return !on }
        fields["favorite"] = .bool(true); fields["savedBy"] = .string("favorite")
        if fields["id"]?.stringValue == nil { fields["id"] = .string(UUID().uuidString.lowercased()) }
        let payload = JSONValue.object(fields)
        return await write("לא הצלחנו לשמור במועדפים.") { backend, owner in
            let row = try await backend.save(table: "personal_foods", owner: owner, payload: payload)
            if session?.owner == owner { personalFoods.append(row) }
        }
    }
    /// Saves a photo of a scanned product. It is kept with the product in the personal library, so the next scan of the
    /// same barcode shows it. Returns the food with its new `imagePath`.
    func setProductPhoto(_ food: JSONValue, jpeg: Data) async -> JSONValue? {
        guard food["barcode"].stringValue != nil, case .object(var fields) = savedFood(food) else { return nil }
        if fields["id"]?.stringValue == nil { fields["id"] = .string(UUID().uuidString.lowercased()) }
        guard let owner = session?.owner, let backend else { return nil }
        do {
            fields["imagePath"] = .string(try await backend.uploadImage(jpeg, owner: owner))
            let payload = JSONValue.object(fields), existing = personalRow(for: food)
            let saved = try await backend.save(table: "personal_foods", owner: owner, payload: payload, existing: existing)
            guard session?.owner == owner else { return nil }
            if let existing, let i = personalFoods.firstIndex(where: { $0.id == existing.id }) { personalFoods[i] = saved } else { personalFoods.append(saved) }
            return payload
        } catch { if session?.owner == owner { self.error = "לא הצלחנו לשמור את התמונה. נסה שוב." }; return nil }
    }
    func removePersonalFood(_ row: HealthRow) async -> Bool {
        await write("לא הצלחנו להסיר מהספרייה.") { backend, owner in
            try await backend.softDelete(table: "personal_foods", row: row, owner: owner)
            if session?.owner == owner { personalFoods.removeAll { $0.id == row.id } }
        }
    }
    /// Saves a meal's items as a recipe. Recipes are priced per gram, so every item must be measured in grams (as on the web).
    func saveRecipe(name: String, servings: Double, items: [JSONValue]) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 200, servings > 0, servings <= 1000, !items.isEmpty, items.count <= 100,
              items.allSatisfy({ ($0["food"]["basis"].stringValue ?? "g") == "g" }) else { error = "מתכון יכול להכיל רק מרכיבים שנמדדים בגרמים."; return false }
        guard !creatingRecipe else { return false }; creatingRecipe = true; defer { creatingRecipe = false } // a double tap must not save it twice
        let payload: JSONValue = .object(["name": .string(clean), "servings": .number(servings), "items": .array(items)])
        return await write("לא הצלחנו לשמור את המתכון.") { backend, owner in
            let row = try await backend.save(table: "recipes", owner: owner, payload: payload)
            if session?.owner == owner { recipes.append(row) }
        }
    }
    func updateRecipe(_ row: HealthRow, name: String, servings: Double, grams: [String: Double]) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .object(var fields) = row.data, !clean.isEmpty, clean.count <= 200, servings > 0, servings <= 1000, grams.values.allSatisfy({ $0 > 0 && $0 <= 10_000 }) else { error = "בדוק את שם המתכון, מספר המנות והכמויות (עד 10,000 גרם לרכיב)."; return false }
        let items = row.data["items"].arrayValue.map { item -> JSONValue in
            guard case .object(var f) = item, let id = f["id"]?.stringValue, let g = grams[id] else { return item }
            f["quantity"] = .number(g); return .object(f)
        }
        fields["name"] = .string(clean); fields["servings"] = .number(servings); fields["items"] = .array(items)
        let payload = JSONValue.object(fields)
        return await write("לא הצלחנו לשמור את המתכון.") { backend, owner in
            let saved = try await backend.save(table: "recipes", owner: owner, payload: payload, existing: row)
            if session?.owner == owner, let i = recipes.firstIndex(where: { $0.id == row.id }) { recipes[i] = saved }
        }
    }
    func removeRecipe(_ row: HealthRow) async -> Bool {
        await write("לא הצלחנו למחוק את המתכון.") { backend, owner in
            try await backend.softDelete(table: "recipes", row: row, owner: owner)
            if session?.owner == owner { recipes.removeAll { $0.id == row.id } }
        }
    }
    /// Logs one serving of a recipe as a meal (each item scaled by 1/servings).
    func logRecipe(_ row: HealthRow, kind: String) async -> Bool {
        guard !creatingMeal else { return false }; creatingMeal = true; defer { creatingMeal = false } // a double tap must not log the meal twice
        let servings = max(row.data["servings"].doubleValue ?? 1, 0.1)
        let items = row.data["items"].arrayValue.map { item -> JSONValue in
            guard case .object(var f) = item else { return item }
            f["id"] = .string(UUID().uuidString.lowercased()); f["quantity"] = .number(((f["quantity"]?.doubleValue ?? 0) / servings * 100).rounded() / 100); return .object(f)
        }
        guard !items.isEmpty else { return false }
        let payload: JSONValue = .object(["date": .string(dateKey), "kind": .string(kind), "name": .string(row.data["name"].stringValue ?? ""), "items": .array(items), "time": .string(Self.timeKey(Date(), zone: timeZone)), "imagePath": .null])
        return await write("לא הצלחנו להוסיף את הארוחה.") { backend, owner in
            let saved = try await backend.save(table: "meals", owner: owner, payload: payload)
            if session?.owner == owner { meals.append(saved) }
        }
    }
    // MARK: - AI trainer (wellness-ai: program / adjust / apply)
    struct TrainingPreferences: Equatable {
        var goal = "muscle", experience = "beginner", split = "auto", notes = ""
        var days: Set<Int> = [0, 2, 4]
        var minutes = 45
        var focus: [String] = []
        var equipment: Set<String> = ["bodyweight", "dumbbell", "machine", "cable"]
        /// The trainee's own split: which muscle groups each template (A, B, C…) trains. Empty = the coach decides.
        var dayMuscles: [[String]] = []
        /// Exercises the trainee wants in the program, and ones that do not suit them.
        var include: [String] = []
        var avoid: [String] = []
        /// Where they train: "gym" (all equipment), "home" (body weight plus what they have), or "custom".
        var location = "gym" { didSet { applyLocation() } }
        static let allEquipment: Set<String> = ["bodyweight", "dumbbell", "barbell", "machine", "cable", "pullup"]
        static let homeEquipment: [String] = ["dumbbell", "pullup", "barbell"]
        init() { equipment = Self.allEquipment }
        mutating func applyLocation() {
            switch location {
            case "gym": equipment = Self.allEquipment
            case "home": equipment = equipment.intersection(Self.homeEquipment).union(["bodyweight"])
            default: break
            }
        }
        /// The preferences saved in the profile last time, so the form opens with them.
        init(saved v: JSONValue) {
            guard case .object = v else { return }
            if let x = v["goal"].stringValue { goal = x }
            if let x = v["experience"].stringValue { experience = x }
            if let x = v["split"].stringValue, x != "custom" || !v["days"].arrayValue.isEmpty { split = x }
            notes = v["notes"].stringValue ?? ""
            let d = v["days"].arrayValue.compactMap { $0.doubleValue.map(Int.init) }; if !d.isEmpty { days = Set(d) }
            if let m = v["minutes"].doubleValue { minutes = Int(m) }
            focus = v["focus"].arrayValue.compactMap(\.stringValue)
            let e = v["equipment"].arrayValue.compactMap(\.stringValue); if !e.isEmpty { equipment = Set(e) }
            dayMuscles = v["dayMuscles"].arrayValue.map { $0.arrayValue.compactMap(\.stringValue) }
            include = v["include"].arrayValue.compactMap(\.stringValue)
            avoid = v["avoid"].arrayValue.compactMap(\.stringValue)
            let place = v["location"].stringValue ?? (equipment == Self.allEquipment ? "gym" : "custom")
            location = place
        }
        /// How many templates the split rotates through (the same rule as the server).
        var templateCount: Int {
            switch split {
            case "full_body": return 1
            case "ab": return 2
            case "abc": return 3
            case "custom": return days.count
            default: return days.count <= 3 ? 1 : days.count == 4 ? 2 : 3
            }
        }
        /// The day split is sent only when it is complete and matches the split; otherwise the coach decides.
        var usableDayMuscles: [[String]]? {
            guard ["ab", "abc", "custom"].contains(split), dayMuscles.count == templateCount, dayMuscles.allSatisfy({ !$0.isEmpty }) else { return nil }
            return dayMuscles
        }
        var json: JSONValue {
            var fields: [String: JSONValue] = ["goal": .string(goal), "experience": .string(experience), "days": .array(days.sorted().map { .number(Double($0)) }), "minutes": .number(Double(minutes)),
                     "split": .string(split), "focus": .array(focus.map { .string($0) }), "equipment": .array(equipment.sorted().map { .string($0) }),
                     "location": .string(location), "avoid": .array(avoid.map { .string($0) }), "include": .array(include.filter { !avoid.contains($0) }.map { .string($0) }), "notes": .string(String(notes.prefix(1000)))]
            if let usableDayMuscles { fields["dayMuscles"] = .array(usableDayMuscles.map { .array($0.map { .string($0) }) }) }
            return .object(fields)
        }
    }
    /// Stores the preferences in the profile first, exactly like the web app, so the server reads the same values.
    func saveTrainingPreferences(_ prefs: TrainingPreferences) async -> Bool {
        if backend == nil, session?.accessToken == "ui-test" { return true }
        guard let row = profileRow, case .object(var fields) = row.data else { self.error = "צריך להשלים פרופיל באפליקציה הרגילה לפני שימוש במאמן."; return false }
        fields["trainingPreferences"] = prefs.json
        return await write("לא הצלחנו לשמור את ההעדפות.") { backend, owner in
            let saved = try await backend.save(table: "health_profiles", owner: owner, payload: .object(fields), existing: row)
            if session?.owner == owner { profileRow = saved; profile = saved.data }
        }
    }

    // MARK: - Profile and nutrition targets
    /// Saves the profile (creating it on first use) and a nutrition goal effective from `goal.date`, like the web app's "profile and targets" flow.
    func saveProfileAndGoal(birthDate: String?, height: Double?, weight: Double?, physiology: String?, activity: String, objective: String, goal: (date: String, kcal: Int, protein: Int, carbs: Int, fat: Int, method: String)) async -> Bool {
        guard goal.kcal >= 500, goal.kcal <= 10_000, goal.protein >= 0, goal.protein <= 500, goal.carbs >= 0, goal.carbs <= 1500, goal.fat >= 0, goal.fat <= 500,
              ["manual", "calculated"].contains(goal.method), ["sedentary", "light", "moderate", "high"].contains(activity), ["lose", "maintain", "gain", "recomp"].contains(objective),
              height.map({ (80...250).contains($0) }) ?? true, weight.map({ (20...400).contains($0) }) ?? true else { error = "בדוק את הערכים שהוזנו."; return false }
        var fields: [String: JSONValue]
        if let row = profileRow, case .object(let f) = row.data { fields = f } else {
            fields = ["nutritionEnabled": .bool(true), "workoutsEnabled": .bool(true), "timezone": .string(TimeZone.current.identifier), "age": .null, "waterTarget": .number(2000), "aiConsent": .bool(false), "aiProviderConsent": .bool(UserDefaults.standard.bool(forKey: Self.pendingWellnessConsentKey)), "aiGoogleMealConsent": .bool(UserDefaults.standard.bool(forKey: Self.pendingGoogleMealConsentKey)), "aiGoogleCoachConsent": .bool(UserDefaults.standard.bool(forKey: Self.pendingGoogleCoachConsentKey))]
        }
        fields["nutritionEnabled"] = .bool(true)
        fields["birthDate"] = birthDate.map { .string($0) } ?? .null
        fields["height"] = height.map { .number($0) } ?? .null; fields["weight"] = weight.map { .number($0) } ?? .null
        fields["physiology"] = physiology.map { .string($0) } ?? .null; fields["activity"] = .string(activity); fields["objective"] = .string(objective)
        let goalPayload: JSONValue = .object(["date": .string(goal.date), "kcal": .number(Double(goal.kcal)), "protein": .number(Double(goal.protein)), "carbs": .number(Double(goal.carbs)), "fat": .number(Double(goal.fat)), "method": .string(goal.method)])
        let existingGoal = goals.first { $0.data["date"].stringValue == goal.date }
        let base = profileRow
        if backend == nil, session?.accessToken == "ui-test" { return true }
        return await write("לא הצלחנו לשמור את הפרופיל והיעדים.") { backend, owner in
            let savedProfile = try await backend.save(table: "health_profiles", owner: owner, payload: .object(fields), existing: base)
            if session?.owner == owner { profileRow = savedProfile; profile = savedProfile.data }
            let savedGoal = try await backend.save(table: "nutrition_goals", owner: owner, payload: goalPayload, existing: existingGoal)
            if session?.owner == owner { goals.removeAll { $0.id == savedGoal.id }; goals.append(savedGoal) }
        }
    }
    /// Saves a new calorie target from today (adaptive expenditure suggestion), macros by the objective rules.
    func applyCalorieTarget(_ kcal: Int) async -> Bool {
        guard (1000...6000).contains(kcal) else { return false }
        let current = goal
        let old = current["kcal"].doubleValue.map { _ in (Int(current["protein"].doubleValue ?? 0), Int(current["carbs"].doubleValue ?? 0), Int(current["fat"].doubleValue ?? 0)) }
        let m = GoalCalculator.macros(kcal: kcal, profile: goalProfile, current: old)
        let date = Self.dateKey(Date(), zone: timeZone)
        let payload: JSONValue = .object(["date": .string(date), "kcal": .number(Double(kcal)), "protein": .number(Double(m.protein)), "carbs": .number(Double(m.carbs)), "fat": .number(Double(m.fat)), "method": .string("calculated")])
        let existing = goals.first { $0.data["date"].stringValue == date }
        return await write("לא הצלחנו לעדכן את היעד.") { backend, owner in
            let saved = try await backend.save(table: "nutrition_goals", owner: owner, payload: payload, existing: existing)
            if session?.owner == owner { goals.removeAll { $0.id == saved.id }; goals.append(saved) }
        }
    }
    /// The last 28 full days (today is still being logged) for the adaptive expenditure estimate.
    func expenditureEstimate() -> Expenditure.Result {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let today = cal.startOfDay(for: Date())
        var intake: [String: Double] = [:]
        for meal in meals { if let d = meal.data["date"].stringValue { intake[d, default: 0] += nutrientTotal(meals: [meal], nutrient: "kcal") } }
        var weights: [String: Double] = [:]
        for row in weightLogs { if let d = row.data["date"].stringValue, let kg = row.data["weight"].doubleValue { weights[d] = kg } }
        let days: [Expenditure.Day] = (1...28).compactMap { offset in
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dateKey(day, zone: timeZone)
            return .init(date: key, intake: intake[key], weight: weights[key], credit: Double(activityCredit(on: day)))
        }
        let todayKey = Self.dateKey(today, zone: timeZone)
        let rule = GoalCalculator.objectiveRules[goalProfile.objective] ?? GoalCalculator.objectiveRules["maintain"]!
        let prior = GoalCalculator.maintenanceKcal(goalProfile, on: todayKey) ?? goal["kcal"].doubleValue.map { $0 / rule.kcal }
        return Expenditure.estimate(days: days, prior: prior, objective: goalProfile.objective)
    }
    var loggingStreak: Int {
        Expenditure.streak(loggedDates: Set(meals.compactMap { $0.data["date"].stringValue }), today: Self.dateKey(Date(), zone: timeZone))
    }
    var goalHistory: [HealthRow] { goals.sorted { ($0.data["date"].stringValue ?? "") > ($1.data["date"].stringValue ?? "") } }

    // MARK: - Workout plans
    struct PlanExercise: Identifiable, Equatable { var id = UUID(); var name = ""; var catalogId: String?; var muscle = ""; var equipment = ""; var sets = 3; var reps = 10; var weight = 0.0; var rest = 90 }
    func savePlan(name: String, days: Set<Int>, exercises: [PlanExercise]) async -> Bool {
        guard !creatingTraining else { return false }; creatingTraining = true; defer { creatingTraining = false } // a double tap must not create it twice
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = exercises.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !trimmed.isEmpty, trimmed.count <= 150, !valid.isEmpty, valid.count <= 100 else { return false }
        var list: [JSONValue] = []
        for e in valid {
            var fields: [String: JSONValue] = [:]
            fields["id"] = .string(e.id.uuidString.lowercased())
            fields["name"] = .string(String(e.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(150)))
            fields["muscle"] = .string(String(e.muscle.prefix(80)))
            fields["equipment"] = .string(String(e.equipment.prefix(80)))
            fields["kind"] = .string("strength")
            fields["sets"] = .number(Double(min(30, max(1, e.sets))))
            fields["reps"] = .number(Double(min(500, max(1, e.reps))))
            fields["weight"] = .number(min(1000, max(0, e.weight)))
            fields["rest"] = .number(Double(min(1800, max(0, e.rest))))
            fields["duration"] = .number(0)
            fields["distance"] = .number(0)
            fields["notes"] = .string("")
            if let catalogId = e.catalogId { fields["catalogId"] = .string(catalogId) }
            list.append(.object(fields))
        }
        let payload: JSONValue = .object(["name": .string(trimmed), "exercises": .array(list), "days": .array(days.sorted().map { .number(Double($0)) }), "archived": .bool(false)])
        return await write("לא הצלחנו לשמור את התוכנית.") { backend, owner in
            let row = try await backend.save(table: "workout_plans", owner: owner, payload: payload)
            if session?.owner == owner { plans.append(row) }
        }
    }
    /// Replaces one exercise of a saved plan with a catalog exercise, keeping its sets, reps and rest (the load starts open).
    func swapPlanExercise(_ stale: HealthRow, index: Int, with exercise: CatalogExercise) async -> Bool {
        let row = plans.first { $0.id == stale.id } ?? stale
        guard case .object(var fields) = row.data else { return false }
        var list = row.data["exercises"].arrayValue
        guard list.indices.contains(index), case .object(var e) = list[index] else { return false }
        let hold: [String: Double] = ["Plank": 30, "Side_Bridge": 30]
        e["catalogId"] = .string(exercise.id); e["name"] = .string(exercise.he); e["muscle"] = .string(exercise.muscle); e["equipment"] = .string(exercise.equipment)
        e["weight"] = .number(0); e["loadUnknown"] = .bool(true); e.removeValue(forKey: "demoId")
        if let seconds = hold[exercise.id] { e["holdSeconds"] = .number(seconds); e["reps"] = .number(1) }
        else if e["holdSeconds"] != nil { e.removeValue(forKey: "holdSeconds"); e["reps"] = .number(10) }
        list[index] = .object(e); fields["exercises"] = .array(list)
        return await write("לא הצלחנו להחליף את התרגיל.") { backend, owner in
            let saved = try await backend.save(table: "workout_plans", owner: owner, payload: .object(fields), existing: row)
            if session?.owner == owner, let i = plans.firstIndex(where: { $0.id == row.id }) { plans[i] = saved }
        }
    }
    func archivePlan(_ row: HealthRow) async -> Bool {
        guard case .object(var fields) = row.data else { return false }
        fields["archived"] = .bool(true)
        return await write("לא הצלחנו להעביר את התוכנית לארכיון.") { backend, owner in
            let saved = try await backend.save(table: "workout_plans", owner: owner, payload: .object(fields), existing: row)
            if session?.owner == owner, let index = plans.firstIndex(where: { $0.id == row.id }) { plans[index] = saved }
        }
    }

    // MARK: - Live workouts
    private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    /// Creates an active session from a plan: one unchecked set per planned set, same shape as the web app.
    func startWorkout(from plan: HealthRow) async -> HealthRow? {
        guard !creatingTraining else { return nil }; creatingTraining = true; defer { creatingTraining = false } // a double tap must not create it twice
        // Same row shape as the watch and the web app; sets start at the double-progression target.
        guard let payload = LiveWorkout.startPayload(plan: plan, history: workouts, date: dateKey, startedAt: Date()) else { error = "בתוכנית הזו אין תרגילים. הוסף תרגיל ונסה שוב."; return nil }
        var result: HealthRow?
        if backend == nil, session?.accessToken == "ui-test" {
            // Synthetic UI-test sessions never touch the network.
            let row = HealthRow(id: UUID().uuidString.lowercased(), owner_user_id: session?.owner ?? "", data: payload, version: 1)
            workouts.append(row); return row
        }
        _ = await write("לא הצלחנו להתחיל את האימון.") { backend, owner in
            let row = try await backend.save(table: "workout_sessions", owner: owner, payload: payload)
            if session?.owner == owner { workouts.append(row); result = row }
        }
        return result
    }
    /// The server copy of a session (the watch may have ticked sets or finished it).
    func latestWorkout(_ id: String) async -> HealthRow? {
        guard let owner = session?.owner, let backend else { return nil }
        guard let row = try? await backend.rows(table: "workout_sessions", owner: owner, extra: [.init(name: "id", value: "eq.\(id)")]).first,
              session?.owner == owner else { return nil }
        if let index = workouts.firstIndex(where: { $0.id == id }) { workouts[index] = row }
        return row
    }
    /// Persists a new payload for an existing session (autosave on every change) and returns the saved row.
    func saveWorkout(_ row: HealthRow, payload: JSONValue) async -> HealthRow? {
        var result: HealthRow?
        if backend == nil, session?.accessToken == "ui-test" { return HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: payload, version: row.version + 1) }
        _ = await write("לא הצלחנו לשמור את האימון. הנתונים האחרונים לא נשמרו.") { backend, owner in
            // The watch edits the same row: on a version clash, merge with the server copy (sets ticked on either
            // device stay ticked) and save again.
            var base = row, body = payload
            for attempt in 0..<3 {
                do {
                    let saved = try await backend.save(table: "workout_sessions", owner: owner, payload: body, existing: base)
                    if session?.owner == owner {
                        if let index = workouts.firstIndex(where: { $0.id == row.id }) { workouts[index] = saved }
                        result = saved
                    }
                    return
                } catch BackendError.conflict where attempt < 2 {
                    guard let server = try await backend.rows(table: "workout_sessions", owner: owner, extra: [.init(name: "id", value: "eq.\(row.id)")]).first else { throw BackendError.conflict }
                    base = server; body = LiveWorkout.merge(local: body, server: server.data)
                }
            }
        }
        return result
    }
    func finishedTimestamp() -> String { Self.iso(Date()) }
    func loadTrainingStatus() async {
        if isFixtureSession { return }
        guard let owner = session?.owner, let backend else { return }
        guard let result = try? await backend.invoke("wellness-training", body: .object(["action": .string("status")]), owner: owner), session?.owner == owner else { return }
        trainingEnabled = result["enabled"].boolValue == true
        trainingCount = Int(result["count"].doubleValue ?? 0)
    }
    /// Turning consent off also deletes every shared example (server side).
    func setTrainingConsent(_ on: Bool) async -> Bool {
        if isFixtureSession { trainingEnabled = on; if !on { trainingCount = 0; trainingShared = []; UserDefaults.standard.removeObject(forKey: "trainingSharedMeals") }; return true }
        guard let owner = session?.owner, let backend else { return false }
        do {
            _ = try await backend.invoke("wellness-training", body: .object(["action": .string("consent"), "enabled": .bool(on), "policy": .string("wellness-training-v1")]), owner: owner)
            guard session?.owner == owner else { return false }
            trainingEnabled = on
            if !on { trainingCount = 0; trainingShared = []; UserDefaults.standard.removeObject(forKey: "trainingSharedMeals") }
            await loadTrainingStatus()
            return true
        } catch { if session?.owner == owner { self.error = on ? "לא הצלחנו לאשר את ההשתתפות. נדרש פרופיל עם תאריך לידה (גיל 18 ומעלה)." : "לא הצלחנו לבטל את ההסכמה. נסה שוב." }; return false }
    }
    /// Shares one saved meal (photo + the items as the user corrected them) as a training example the user approved.
    func shareTrainingExample(_ meal: HealthRow) async -> Bool {
        guard trainingEnabled, meal.data["imagePath"].stringValue != nil else { return false }
        func remember() { trainingShared.insert(meal.id); trainingCount += 1; UserDefaults.standard.set(Array(trainingShared), forKey: "trainingSharedMeals") }
        if isFixtureSession { remember(); return true }
        guard let owner = session?.owner, let backend else { return false }
        do {
            _ = try await backend.invoke("wellness-training", body: .object(["action": .string("submit"), "task": .string("nutrition_photo"), "sourceId": .string(meal.id), "description": .string(""), "weighed": .bool(false), "confirmShare": .bool(true)]), owner: owner)
            guard session?.owner == owner else { return false }
            remember(); await loadTrainingStatus()
            return true
        } catch { if session?.owner == owner { self.error = "לא הצלחנו לשתף את הדוגמה. נסה שוב בעוד רגע." }; return false }
    }
    private var isFixtureSession: Bool { backend == nil && session?.accessToken == "ui-test" }
    /// Removes a meal from the screen at once (animated) and deletes it on the server in the background; it comes back if that fails.
    func removeMealWithUndo(_ row: HealthRow) async {
        guard let index = meals.firstIndex(where: { $0.id == row.id }) else { return }
        withAnimation(.snappy) { _ = meals.remove(at: index) }
        undoableMeal = row
        if isFixtureSession { return }
        deletingMeals.insert(row.id); defer { deletingMeals.remove(row.id) }
        let ok = await write("לא הצלחנו למחוק את הארוחה.") { backend, owner in try await backend.softDelete(table: "meals", row: row, owner: owner) }
        if !ok {
            withAnimation(.snappy) { meals.insert(row, at: min(index, meals.count)) }
            if undoableMeal?.id == row.id { undoableMeal = nil }
        }
    }
    /// Brings back the meal removed last, as a new row with the same content.
    func undoMealRemoval() async {
        guard let row = undoableMeal else { return }
        undoableMeal = nil
        if isFixtureSession { withAnimation(.snappy) { meals.append(row) }; return }
        // Undo tapped while the delete is still on its way: wait for it. If it failed, the meal is already back.
        while deletingMeals.contains(row.id) { try? await Task.sleep(for: .milliseconds(100)) }
        if meals.contains(where: { $0.id == row.id }) { return }
        _ = await write("לא הצלחנו לשחזר את הארוחה.") { backend, owner in
            let restored = try await backend.save(table: "meals", owner: owner, payload: row.data)
            if session?.owner == owner { withAnimation(.snappy) { meals.append(restored) } }
        }
    }
    func deleteMeal(_ row: HealthRow) async -> Bool {
        await write("לא הצלחנו למחוק את הארוחה.") { backend, owner in
            try await backend.softDelete(table: "meals", row: row, owner: owner)
            if session?.owner == owner { meals.removeAll { $0.id == row.id } }
        }
    }
    // MARK: - AI meal analysis (same gating and edge function as the web app)
    struct MealAnalysis {
        let items: [JSONValue]; let needsClarification: Bool; let question: String; let analysisId: String; let imagePath: String
        /// The meal's title, chosen by the AI that analysed it (empty for older answers).
        var mealName: String = ""
    }
    /// AI is for adults only; the web app derives this from the profile's birth date.
    var aiEligible: Bool {
        guard let birth = profile["birthDate"].stringValue else { return false }
        guard let date = FormatterCache.posix("yyyy-MM-dd", zone: timeZone).date(from: birth) else { return false }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        return (calendar.dateComponents([.year], from: date, to: Date()).year ?? 0) >= 18
    }
    /// All AI (meal analysis, corrections, the coach and its chat) runs on Google Gemini: it needs the AI consent and the
    /// consent to send the data to Google, which are always given and withdrawn together.
    var aiConsented: Bool { Self.consentFields.allSatisfy { profile[$0].boolValue == true } }
    /// Meal AI, Google for meals, and Google for the coach's diary and activity data: one switch for all three.
    static let consentFields = ["aiProviderConsent", "aiGoogleMealConsent", "aiGoogleCoachConsent"]
    /// The wellness answer given before a health profile exists; the profile takes it when it is created.
    static let pendingWellnessConsentKey = "ai.pendingWellnessConsent"
    static let pendingGoogleMealConsentKey = "ai.pendingGoogleMealConsent"
    static let pendingGoogleCoachConsentKey = "ai.pendingGoogleCoachConsent"
    /// Allows meal analysis and the coach, which send the data to Google.
    func grantAIConsent() async -> Bool { await setAIConsent(true) }
    /// Withdraws the wellness AI consent; nothing is sent to the AI provider until it is given again.
    func revokeAIConsent() async -> Bool { await setAIConsent(false) }
    private func setAIConsent(_ on: Bool) async -> Bool {
        if isFixtureSession, case .object(var fields) = profile {
            for key in Self.consentFields { fields[key] = .bool(on) }; profile = .object(fields); return true
        }
        UserDefaults.standard.set(on, forKey: Self.pendingWellnessConsentKey)
        UserDefaults.standard.set(on, forKey: Self.pendingGoogleMealConsentKey)
        UserDefaults.standard.set(on, forKey: Self.pendingGoogleCoachConsentKey)
        guard let row = profileRow, case .object(var fields) = row.data else { return false }
        for key in Self.consentFields { fields[key] = .bool(on) }
        return await write(on ? "לא הצלחנו לשמור את האישור." : "לא הצלחנו לשמור את הביטול.") { backend, owner in
            let saved = try await backend.save(table: "health_profiles", owner: owner, payload: .object(fields), existing: row)
            if session?.owner == owner { profileRow = saved; profile = saved.data }
        }
    }
    /// The household assistant's consent to send messages and household context to Google Gemini, kept per member on this device.
    /// The demo keeps it in memory only, so every demo run asks again.
    @Published private var demoAssistantConsent = false
    private var assistantConsentKey: String { "assistantAIConsent.\(session?.member ?? "none")" }
    var assistantConsented: Bool { isFixtureSession ? demoAssistantConsent : UserDefaults.standard.bool(forKey: assistantConsentKey) }
    func grantAssistantConsent() -> Bool { setAssistantConsent(true); return true }
    func setAssistantConsent(_ value: Bool) {
        objectWillChange.send()
        if isFixtureSession { demoAssistantConsent = value } else { UserDefaults.standard.set(value, forKey: assistantConsentKey) }
    }
    /// Calls an allow-listed edge function as the signed-in owner. Returns the server's error code on failure.
    func call(_ function: String, _ body: JSONValue) async -> Result<JSONValue, BackendError> {
        if backend == nil, session?.accessToken == "ui-test" {
            if function == "wellness-chat" { return .success(UITestFixtures.chatState) }
            if function == "assistant" { return .success(body["message"].stringValue?.contains("recipe") == true ? UITestFixtures.assistantRecipeReply : UITestFixtures.assistantReply) }
            if function == "wellness-ai" { return .success(body["action"].stringValue == "apply" ? .object(["ok": .bool(true)]) : UITestFixtures.trainerProposal) }
        }
        guard let owner = session?.owner, let backend else { return .failure(.sessionRequired) }
        do {
            let result = try await backend.invoke(function, body: body, owner: owner)
            return session?.owner == owner ? .success(result) : .failure(.sessionChanged)
        } catch let error as BackendError { return .failure(error) } catch { return .failure(.connection) }
    }
    /// `clarify`: the AI needs one more detail (for example the portion size) before it can estimate anything.
    enum AnalysisOutcome { case ready(MealAnalysis); case clarify(String); case failed(String) }
    var isFixture: Bool { isFixtureSession }
    func reportError(_ message: String) { error = message }
    /// Uploads the photo and analyzes it (used by the older "meal from photo" sheet).
    func analyzeMeal(jpeg: Data, description: String) async -> MealAnalysis? {
        guard aiEligible, aiConsented, let owner = session?.owner, let backend else { return nil }
        do {
            let path = try await backend.uploadImage(jpeg, owner: owner)
            switch await runMealAnalysis(imagePath: path, requestID: UUID().uuidString.lowercased(), description: description) {
            case .ready(let analysis): return analysis
            case .failed(let message): if !message.isEmpty, session?.owner == owner { self.error = message }; return nil
            case .clarify(let question): if session?.owner == owner { self.error = "צריך פרט נוסף: " + question }; return nil
            }
        } catch { if session?.owner == owner { self.error = "הניתוח לא הושלם. בדוק חיבור ונסה שוב." }; return nil }
    }
    /// Runs the AI estimate for an uploaded photo (or, with no image, a text description). The request id makes it safe to
    /// ask again after the app was interrupted: the server returns the stored result, or says it is still busy and we wait.
    func runMealAnalysis(imagePath: String?, requestID: String, description: String) async -> AnalysisOutcome {
        guard aiEligible, aiConsented else { return .failed("ה־AI לא זמין. בדוק את הגיל ואת ההסכמה בהגדרות.") }
        if isFixtureSession {
            try? await Task.sleep(for: .seconds(7))
            return .ready(Self.fixtureAnalysis(imagePath: imagePath ?? ""))
        }
        guard let owner = session?.owner, let backend else { return .failed("לא מחובר. התחבר מחדש ונסה שוב.") }
        var id = requestID, busyWaits = 0, connectionRetries = 0, aiRetries = 0
        while !Task.isCancelled {
            do {
                var body: [String: JSONValue] = ["requestId": .string(id), "mode": .string(imagePath == nil ? "text" : "meal"), "automatic": .bool(true), "description": .string(description)]
                if let imagePath { body["imagePath"] = .string(imagePath) }
                let raw = try await backend.invoke("nutrition-analyze", body: .object(body), owner: owner)
                guard session?.owner == owner else { return .failed("") }
                let items = raw["items"].arrayValue.compactMap { item -> JSONValue? in
                    guard let name = item["name"].stringValue, let quantity = item["quantity"].doubleValue, quantity > 0, item["per100"] != .null else { return nil }
                    var food: [String: JSONValue] = ["id": .string(UUID().uuidString.lowercased()), "name": .string(name), "basis": item["basis"].stringValue == "ml" ? .string("ml") : .string("g"), "source": item["source"].stringValue.map { .string($0) } ?? .string("ai"), "per100": item["per100"]]
                    if let sourceId = item["sourceId"].stringValue { food["sourceId"] = .string(sourceId) }
                    var fields: [String: JSONValue] = ["id": .string(UUID().uuidString.lowercased()), "food": .object(food), "quantity": .number(min(10_000, quantity))]
                    if let assumption = item["assumption"].stringValue { fields["assumption"] = .string(assumption) }
                    return .object(fields)
                }
                if imagePath != nil, items.isEmpty, raw["needsClarification"].boolValue == true, let question = raw["question"].stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty {
                    return .clarify(question)
                }
                guard let analysisId = raw["analysisId"].stringValue, !items.isEmpty else {
                    return .failed(imagePath == nil ? "לא הצלחנו לזהות מה אכלת מהתיאור. אפשר לפרט יותר (מה, כמה ואיך הוכן) או להוסיף ידנית." : "לא הצלחנו לזהות את הארוחה. אפשר לנסות תמונה אחרת או להוסיף ידנית.")
                }
                return .ready(MealAnalysis(items: items, needsClarification: imagePath != nil && raw["needsClarification"].boolValue == true, question: raw["question"].stringValue ?? "", analysisId: analysisId, imagePath: imagePath ?? "", mealName: String((raw["mealName"].stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))))
            } catch let error as BackendError {
                if case .server(409) = error, busyWaits < 40 { busyWaits += 1; try? await Task.sleep(for: .seconds(3)); continue }
                switch error {
                case .sessionRequired:
                    // The sign-in itself was lost (another device signed in): the analysis never reached the AI.
                    if await handleSessionLoss(error) { return .failed("") }
                    return .failed("צריך להתחבר מחדש.")
                case .sessionChanged:
                    return .failed("")
                case .rateLimited, .server(429):
                    return .failed("מכסת הניתוחים היומית של ה־AI נגמרה. אפשר להוסיף ידנית או לנסות מחר.")
                case .connection:
                    // A dropped connection may have reached the server: ask again with the SAME id so the job is not analysed (and counted) twice.
                    if connectionRetries < 2 { connectionRetries += 1; try? await Task.sleep(for: .seconds(2)); continue }
                    return .failed("אין חיבור יציב לשרת. בדוק את הרשת ונסה שוב.")
                case .server(let code) where code == 400 || code >= 500:
                    // The AI provider failed or returned something unusable: usually transient, so try again with a fresh job.
                    if aiRetries < (code == 400 ? 1 : 2) { aiRetries += 1; try? await Task.sleep(for: .seconds(Double(aiRetries) * 3)); id = UUID().uuidString.lowercased(); continue }
                    return .failed(code == 400 ? (imagePath == nil ? "ה־AI לא הצליח לנתח את התיאור. נסה לנסח אחרת או הוסף ידנית." : "ה־AI לא הצליח לנתח את התמונה הזו. נסה תמונה אחרת או הוסף ידנית.") : "שירות ה־AI איטי או לא זמין כרגע. נסה שוב בעוד רגע, או הוסף ידנית.")
                default:
                    return .failed("הניתוח לא הושלם. נסה שוב, או הוסף ידנית.")
                }
            } catch is CancellationError { return .failed("") }
            catch { return .failed("הניתוח לא הושלם. נסה שוב, או הוסף ידנית.") }
        }
        return .failed("")
    }
    static func fixtureAnalysis(imagePath: String) -> MealAnalysis {
        func item(_ name: String, _ grams: Double, _ per100: [String: Double], note: String? = nil) -> JSONValue {
            var fields: [String: JSONValue] = ["id": .string(UUID().uuidString.lowercased()), "quantity": .number(grams),
                "food": .object(["id": .string(UUID().uuidString.lowercased()), "name": .string(name), "basis": .string("g"), "source": .string("ai"), "per100": .object(per100.mapValues { .number($0) })])]
            if let note { fields["assumption"] = .string(note) }
            return .object(fields)
        }
        return MealAnalysis(items: [
            item("חזה עוף בגריל", 200, ["kcal": 153, "protein": 30, "carbs": 0, "fat": 3.5], note: "הנחה: חזה עוף. אפשר לתקן."),
            item("אורז לבן מבושל", 180, ["kcal": 126, "protein": 2.7, "carbs": 28, "fat": 0.3]),
            item("שמן בישול — הערכת מתכון", 8, ["kcal": 900, "protein": 0, "carbs": 0, "fat": 100], note: "שמן משוער למנה שנאכלה. ניתן לתקן.")],
            needsClarification: false, question: "", analysisId: "fixture-analysis", imagePath: imagePath, mealName: "חזה עוף עם אורז")
    }
    /// "Fix with AI": sends the user's correction ("this is rice, not pasta") to the server, which re-estimates the saved meal's items.
    enum CorrectionOutcome { case done, failed(String) }
    /// Runs one AI correction of a saved meal and stores the result. The request id makes it safe to ask again after the
    /// app was interrupted or left: the server returns the stored answer, or says it is still busy and we wait. A meal that
    /// already carries this correction (saved before the app was closed) counts as done.
    func runMealCorrection(mealID: String, expectedVersion: Int, requestID: String, text: String) async -> CorrectionOutcome {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return .failed("כתוב מה לתקן.") }
        guard aiEligible, aiConsented else { return .failed("ה־AI לא זמין. בדוק את הגיל ואת ההסכמה בהגדרות.") }
        if isFixtureSession { try? await Task.sleep(for: .seconds(2)); return .done }
        guard let owner = session?.owner, let backend else { return .failed("לא מחובר. התחבר מחדש ונסה שוב.") }
        /// The meal as it is now: from the loaded diary, else from the server (it may be on a day that is not loaded).
        func current() async throws -> HealthRow? {
            if let row = meals.first(where: { $0.id == mealID }) { return row }
            return try await backend.rows(table: "meals", owner: owner, extra: [URLQueryItem(name: "id", value: "eq.\(mealID)")]).first
        }
        func applied(_ row: HealthRow) -> Bool { row.data["aiEstimate"]["lastCorrectionId"].stringValue == requestID }
        let changed = "הארוחה השתנתה בינתיים. פתח אותה ונסה לתקן שוב."
        var busyWaits = 0, connectionRetries = 0
        while !Task.isCancelled {
            do {
                if let row = try await current(), applied(row) { return .done }
                let raw = try await backend.invoke("wellness-ai", body: .object(["action": .string("correct_meal"), "mealId": .string(mealID), "expectedVersion": .number(Double(expectedVersion)), "description": .string(String(note.prefix(2000))), "requestId": .string(requestID)]), owner: owner)
                guard session?.owner == owner else { return .failed("") }
                let items = raw["items"].arrayValue
                guard !items.isEmpty else { return .failed("לא הצלחנו לתקן את הארוחה. נסה לנסח אחרת.") }
                guard let row = try await current() else { return .failed("הארוחה נמחקה.") }
                if applied(row) { return .done }
                guard row.version == expectedVersion, case .object(var fields) = row.data else { return .failed(changed) }
                fields["items"] = .array(items)
                var estimate: [String: JSONValue] = [:]
                if case .object(let old) = row.data["aiEstimate"] { estimate = old }
                estimate["lastCorrectionId"] = .string(requestID)
                fields["aiEstimate"] = .object(estimate)
                let saved = try await backend.save(table: "meals", owner: owner, payload: .object(fields), existing: row)
                if session?.owner == owner, let index = meals.firstIndex(where: { $0.id == mealID }) { meals[index] = saved }
                if session?.owner == owner { publishToWatch() }
                return .done
            } catch let error as BackendError {
                guard session?.owner == owner else { return .failed("") }
                switch error {
                case .server(409), .conflict:
                    // 409 is either "still working on it" or "the meal changed": the meal's version tells which.
                    if let row = try? await current() {
                        if applied(row) { return .done }
                        if row.version != expectedVersion { return .failed(changed) }
                    }
                    if busyWaits < 40 { busyWaits += 1; try? await Task.sleep(for: .seconds(3)); continue }
                    return .failed("התיקון לוקח יותר מהרגיל. נסה שוב בעוד רגע.")
                case .connection:
                    if connectionRetries < 2 { connectionRetries += 1; try? await Task.sleep(for: .seconds(2)); continue }
                    return .failed("אין חיבור יציב לשרת. בדוק את הרשת ונסה שוב.")
                case .rateLimited, .server(429): return .failed("מכסת ה־AI היומית נגמרה. אפשר לערוך ידנית או לנסות מחר.")
                case .server(let code) where code == 400 || code == 502:
                    return .failed("ה־AI לא הצליח להבין את התיקון. נסה לנסח אחרת, למשל: ״הוסף רוטב טריאקי 15 גרם״ או ״זה היה חזה עוף״.")
                case .sessionRequired, .sessionChanged: return .failed("")
                default: return .failed("התיקון לא הושלם. נסה שוב.")
                }
            } catch is CancellationError { return .failed("") }
            catch { return .failed("התיקון לא הושלם. נסה שוב.") }
        }
        return .failed("")
    }
    static func timeKey(_ date: Date, zone: TimeZone) -> String {
        FormatterCache.posix("HH:mm", zone: zone).string(from: date)
    }
    static func mealKind(forTime time: String) -> String {
        let hour = Int(time.prefix(2)) ?? 12
        return hour < 11 ? "breakfast" : hour < 16 ? "lunch" : hour < 21 ? "dinner" : "snack"
    }
    func saveAnalyzedMeal(_ analysis: MealAnalysis, items: [JSONValue], kind: String) async -> Bool {
        await saveAnalyzedMealRow(analysis, items: items, kind: kind, date: nil, time: nil) != nil
    }
    /// Saves an analyzed meal and returns the stored row. `date`/`time` are when the meal was entered (default: the shown day, now).
    func saveAnalyzedMealRow(_ analysis: MealAnalysis, items: [JSONValue], kind: String, date: String?, time: String?) async -> HealthRow? {
        guard !items.isEmpty else { return nil }
        let name = analysis.mealName.isEmpty ? (items.first?["food"]["name"].stringValue ?? "") : analysis.mealName
        var fields: [String: JSONValue] = ["date": .string(date ?? dateKey), "kind": .string(kind), "name": .string(name), "time": .string(time ?? Self.timeKey(Date(), zone: timeZone)), "items": .array(items), "aiEstimate": .object(["analysisId": .string(analysis.analysisId)])]
        if !analysis.imagePath.isEmpty { fields["imagePath"] = .string(analysis.imagePath) }
        let payload: JSONValue = .object(fields)
        if isFixtureSession {
            let row = HealthRow(id: UUID().uuidString.lowercased(), owner_user_id: "ui-test", data: payload, version: 1)
            meals.append(row); return row
        }
        var saved: HealthRow?
        _ = await write("לא הצלחנו לשמור את הארוחה.") { backend, owner in
            let row = try await backend.save(table: "meals", owner: owner, payload: payload)
            if session?.owner == owner { meals.append(row); saved = row }
        }
        return saved
    }
    /// Changes the time the meal was eaten (shown on the card and used to order the day).
    func updateMealTime(_ staleRow: HealthRow, time: String) async -> Bool {
        let row = meals.first(where: { $0.id == staleRow.id }) ?? staleRow
        guard case .object(var fields) = row.data else { return false }
        fields["time"] = .string(time); fields["kind"] = .string(Self.mealKind(forTime: time))
        let payload = JSONValue.object(fields)
        if isFixtureSession, let index = meals.firstIndex(where: { $0.id == row.id }) { meals[index] = HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: payload, version: row.version + 1); return true }
        return await write("לא הצלחנו לעדכן את השעה.") { backend, owner in
            let saved = try await backend.save(table: "meals", owner: owner, payload: payload, existing: row)
            if session?.owner == owner, let index = meals.firstIndex(where: { $0.id == row.id }) { meals[index] = saved }
        }
    }
    func imageData(_ path: String) async -> Data? {
        guard let owner = session?.owner, let backend else { return nil }
        let data = try? await backend.imageData(path: path, owner: owner)
        guard session?.owner == owner else { return nil }
        return data
    }
    static func message(_ error: Error) -> String {
        switch error {
        case BackendError.invalidPIN: return "הקוד לא התקבל. בדוק את ארבע הספרות ונסה שוב."
        case BackendError.alreadySignedIn: return "הקוד הזה כבר מחובר באייפון אחר. כדי להתחבר כאן, בקש ממנהל הבית לנתק את החיבור הקודם."
        case BackendError.rateLimited: return "היו יותר מדי ניסיונות כניסה, והכניסה נחסמה זמנית. נסה שוב מאוחר יותר."
        case BackendError.sessionRequired, BackendError.sessionChanged: return "צריך להתחבר מחדש."
        case BackendError.connection: return "אין חיבור לשרת. נסה שוב בעוד רגע."
        default: return "לא הצלחנו להשלים את הפעולה. אפשר לנסות שוב."
        }
    }
}
