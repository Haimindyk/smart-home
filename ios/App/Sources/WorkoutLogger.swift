import Combine
import SwiftUI
import UserNotifications
import WellnessCore

/// Live workout: tick sets, adjust reps/weight, rest timer, autosave to the same `workout_sessions` row the web app uses.
struct ActiveWorkoutView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var row: HealthRow
    @State private var rest: Int?
    @State private var restEnd: Date?
    @State private var saving = false
    @State private var dirty = false
    @State private var confirmFinish = false
    @State private var demoItem: DemoRef?
    @State private var plates = false
    @State private var swapping: SwapRef?
    @State private var swapped: (exercise: Int, pick: CatalogExercise)?
    @State private var warmUp: WarmUpRef?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var exercises: [JSONValue] { row.data["exercises"].arrayValue }
    private var doneSets: Int { exercises.flatMap { $0["performed"].arrayValue }.filter { $0["done"].boolValue == true }.count }
    private var totalSets: Int { exercises.reduce(0) { $0 + $1["performed"].arrayValue.count } }
    private var isActive: Bool { row.data["status"].stringValue == "active" }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { Text("\(doneSets) מתוך \(totalSets) סטים").font(.hb(.headline, .semibold)); Spacer(); if let rest { Label("\(rest) ש׳", systemImage: "timer").font(.hb(.headline, .semibold)).monospacedDigit().foregroundStyle(Color.kcalAmber).contentTransition(.numericText(value: Double(rest))) } }
                        if rest != nil {
                            // Rest timer controls, like gym loggers: shorten, extend or skip.
                            HStack(spacing: 8) {
                                restButton("−15") { shiftRest(-15) }
                                restButton("+15") { shiftRest(15) }
                                restButton("דלג") { restEnd = nil; rest = nil }
                            }
                        }
                        ProgressView(value: Double(doneSets), total: Double(max(1, totalSets))).tint(Color.wellnessPrimary)
                    }.accessibilityElement(children: .combine)
                }
                ForEach(Array(exercises.enumerated()), id: \.offset) { exIndex, exercise in
                    exerciseSection(exIndex, exercise)
                }
                if isActive {
                    Section { Button { confirmFinish = true } label: { Text("סיום אימון").frame(maxWidth: .infinity) }.buttonStyle(PrimaryButton()).listRowBackground(Color.clear).listRowInsets(EdgeInsets()).disabled(saving) }
                }
            }
            .wellnessList().navigationTitle(row.data["name"].stringValue ?? "אימון").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(isActive ? "המשך אחר כך" : "סגור") { dismiss() } }
                // Always reachable, not only at the bottom of a long list of sets.
                if isActive { ToolbarItem(placement: .confirmationAction) { Button("סיום") { confirmFinish = true }.disabled(saving).accessibilityIdentifier("workout-finish") } }
                ToolbarItem(placement: .topBarLeading) { Button { plates = true } label: { Image(systemName: "scalemass") }.accessibilityLabel("מחשבון פלטות") }
            }
            .confirmationDialog("לסיים את האימון?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("סיום ושמירה ליומן") { Task { await finish() } }
            } message: { Text("\(doneSets) מתוך \(totalSets) סטים הושלמו. האימון יישמר ביומן האימונים.") }
            .task(id: row.id) {
                // Sets ticked (or the workout finished) on the watch show up here within a few seconds.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, isActive, !saving, !dirty, let server = await store.latestWorkout(row.id), !saving, !dirty, server.version > row.version else { continue }
                    row = server
                    if !isActive { WorkoutLiveActivityController.end() }
                }
            }
            .onReceive(tick) { _ in
                guard let restEnd else { return }
                let left = Int(restEnd.timeIntervalSinceNow.rounded(.up))
                if left <= 0 { self.restEnd = nil; rest = nil; UINotificationFeedbackGenerator().notificationOccurred(.success) } else { rest = left }
            }
            .sensoryFeedback(.success, trigger: doneSets) { old, new in new > old }
            // The workout stays on the Lock Screen and in the Dynamic Island, with the rest timer.
            .onAppear { publishLiveActivity() }
            .onChange(of: doneSets) { _, _ in publishLiveActivity() }
            .onChange(of: restEnd) { _, end in publishLiveActivity(); RestTimerNotification.schedule(at: end) }
            .modifier(SheetsModifier(build: workoutSheets))
        }
        .interactiveDismissDisabled(saving)
    }
    /// The logger's sheets and dialogs (kept out of `body` so it type-checks quickly).
    private func workoutSheets(_ content: AnyView) -> some View {
        content
        .sheet(item: $demoItem) { ExerciseDemoSheet(name: $0.name, demo: $0.demo) }
        .sheet(isPresented: $plates) { PlateCalculatorSheet().presentationDetents([.medium, .large]) }
        .sheet(item: $swapping) { ref in
            let exercise = exercises.indices.contains(ref.index) ? exercises[ref.index] : .null
            let catalogId = exercise["catalogId"].stringValue
            let muscle = ExerciseCatalog.all.first { $0.id == catalogId }?.muscle ?? (ExerciseCatalog.muscleLabels.first { $0.value == exercise["muscle"].stringValue }?.key ?? exercise["muscle"].stringValue ?? "")
            SwapExerciseSheet(muscle: muscle, current: catalogId, exclude: Set(exercises.compactMap { $0["catalogId"].stringValue })) { picked in
                swapExercise(ref.index, with: picked)
                swapped = (ref.index, picked)
            }.presentationDragIndicator(.visible)
        }
        .sheet(item: $warmUp) { ref in WarmUpSheet(name: ref.name, working: ref.working).presentationDetents([.medium]) }
        .confirmationDialog("להחליף גם בתוכנית?", isPresented: Binding(get: { swapped != nil }, set: { if !$0 { swapped = nil } }), titleVisibility: .visible) {
            Button("רק באימון הזה") { swapped = nil }
            Button("גם בתוכנית, מהאימון הבא") {
                if let s = swapped { Task { await swapInPlan(s.exercise, with: s.pick) } }
                swapped = nil
            }
        } message: { Text("למשל כשהמכשיר היה תפוס: אפשר להחליף רק הפעם, או לעדכן את התוכנית.") }
    }
    @ViewBuilder private func exerciseSection(_ exIndex: Int, _ exercise: JSONValue) -> some View {
        Section {
            ForEach(Array(exercise["performed"].arrayValue.enumerated()), id: \.offset) { setIndex, set in
                SetRow(index: setIndex, set: set, enabled: isActive) { reps, weight, done in
                    // In a superset the rest starts after the last exercise of the group, not between them.
                    update(exIndex, setIndex, reps: reps, weight: weight, done: done, rest: exercise["supersetNext"].boolValue == true ? 0 : Int(exercise["rest"].doubleValue ?? 90))
                }
            }
            if let notes = exercise["notes"].stringValue, !notes.isEmpty { Text(notes).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary) }
            if let last = previous(exercise) { Text("פעם קודמת: \(last)").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).accessibilityIdentifier("workout-previous") }
            if isActive { exerciseActions(exIndex, exercise) }
        } header: {
            exerciseHeader(exIndex, exercise)
        }
    }
    @ViewBuilder private func exerciseActions(_ exIndex: Int, _ exercise: JSONValue) -> some View {
        HStack(spacing: 14) {
            Button { swapping = SwapRef(index: exIndex) } label: { Label("החלפה", systemImage: "arrow.triangle.2.circlepath") }
                .accessibilityIdentifier("workout-swap-\(exIndex)")
            if let working = exercise["performed"].arrayValue.compactMap({ $0["weight"].doubleValue }).max(), !TrainingInsights.warmUp(working: working).isEmpty {
                Button { warmUp = WarmUpRef(name: exercise["name"].stringValue ?? "תרגיל", working: working) } label: { Label("חימום", systemImage: "flame") }
            }
            if exIndex < exercises.count - 1 {
                Button { toggleSuperset(exIndex) } label: {
                    Label(exercise["supersetNext"].boolValue == true ? "בטל סופרסט" : "סופרסט עם הבא", systemImage: "link")
                }
            }
        }.font(.hb(.footnote, .semibold)).buttonStyle(.borderless)
        HStack {
            Button { changeSets(exIndex, add: true) } label: { Label("הוספת סט", systemImage: "plus") }
            Spacer()
            if exercise["performed"].arrayValue.count > 1 { Button(role: .destructive) { changeSets(exIndex, add: false) } label: { Label("הסרת סט", systemImage: "minus") } }
        }.font(.hb(.footnote, .semibold)).buttonStyle(.borderless)
    }
    @ViewBuilder private func exerciseHeader(_ exIndex: Int, _ exercise: JSONValue) -> some View {
        HStack {
            if exIndex > 0, exercises[exIndex - 1]["supersetNext"].boolValue == true { Image(systemName: "link").accessibilityLabel("סופרסט עם הקודם") }
            Text(exercise["name"].stringValue ?? "תרגיל")
            Spacer()
            if let found = ExerciseDemos.resolve(name: exercise["name"].stringValue ?? "", catalogId: exercise["catalogId"].stringValue) {
                Button { demoItem = DemoRef(name: exercise["name"].stringValue ?? "תרגיל", demo: found) } label: { Label("הדגמה", systemImage: "play.rectangle").font(.hb(.footnote, .semibold)).frame(minHeight: 44) }.accessibilityIdentifier("workout-demo-\(found.id)")
            }
        }
    }
    /// Replaces an exercise in this workout (an occupied machine): same sets and reps, the new exercise's last
    /// weight if it was done before, else no weight.
    private func swapExercise(_ index: Int, with pick: CatalogExercise) {
        guard case .object(var payload) = row.data, var list = payload["exercises"]?.arrayValue, list.indices.contains(index), case .object(var e) = list[index] else { return }
        let original = e["name"]
        e["catalogId"] = .string(pick.id); e["name"] = .string(pick.he); e["muscle"] = .string(pick.muscle); e["equipment"] = .string(pick.equipment)
        e.removeValue(forKey: "demoId"); e.removeValue(forKey: "alternativeDemoId")
        let last = Progression.lastPerformance(of: .object(["catalogId": .string(pick.id)]), in: store.workouts, excluding: row.id)
        let weight = last?.exercise["performed"].arrayValue.filter { $0["done"].boolValue == true }.compactMap { $0["weight"].doubleValue }.max() ?? 0
        e["weight"] = .number(weight)
        if let note = original?.stringValue { e["notes"] = .string(String("הוחלף מ־\(note)".prefix(2000))) }
        e["performed"] = .array((e["performed"]?.arrayValue ?? []).map { set in
            guard case .object(var s) = set, s["done"]?.boolValue != true else { return set }
            s["weight"] = .number(weight); return .object(s)
        })
        list[index] = .object(e); payload["exercises"] = .array(list)
        row = HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: .object(payload), version: row.version, deleted_at: row.deleted_at)
        Task { await persist() }
    }
    private func swapInPlan(_ index: Int, with pick: CatalogExercise) async {
        guard let planId = row.data["planId"].stringValue, let plan = store.plans.first(where: { $0.id == planId }) else { return }
        // The plan's exercise in the same place (sessions keep the plan's order).
        let list = plan.data["exercises"].arrayValue
        guard list.indices.contains(index) else { return }
        _ = await store.swapPlanExercise(plan, index: index, with: pick)
    }
    private func toggleSuperset(_ index: Int) {
        guard case .object(var payload) = row.data, var list = payload["exercises"]?.arrayValue, list.indices.contains(index), case .object(var e) = list[index] else { return }
        if e["supersetNext"]?.boolValue == true { e.removeValue(forKey: "supersetNext") } else { e["supersetNext"] = .bool(true) }
        list[index] = .object(e); payload["exercises"] = .array(list)
        row = HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: .object(payload), version: row.version, deleted_at: row.deleted_at)
        Task { await persist() }
    }
    private func restButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.hb(.subheadline, .bold)).frame(maxWidth: .infinity, minHeight: 36) }
            .buttonStyle(.borderless).background(Color.wellnessChip, in: Capsule())
    }
    private func shiftRest(_ seconds: Int) {
        guard let end = restEnd else { return }
        let next = end.addingTimeInterval(Double(seconds))
        if next.timeIntervalSinceNow <= 0 { restEnd = nil; rest = nil } else { restEnd = next; rest = Int(next.timeIntervalSinceNow.rounded(.up)) }
    }
    /// What was done for this exercise last time (another finished session): "60 × 8, 60 × 8, 55 × 10", and the
    /// double-progression target for today.
    private func previous(_ exercise: JSONValue) -> String? {
        guard let last = Progression.lastPerformance(of: exercise, in: store.workouts, excluding: row.id) else { return nil }
        let sets = last.exercise["performed"].arrayValue.filter { $0["done"].boolValue == true }
        guard !sets.isEmpty else { return nil }
        let text = sets.prefix(5).map { s in
            let w = s["weight"].doubleValue ?? 0, r = Int(s["reps"].doubleValue ?? 0)
            return w > 0 ? "\(w.formatted(.number.precision(.fractionLength(0...2)))) × \(r)" : "\(r) חזרות"
        }.joined(separator: ", ")
        guard let next = Progression.suggestNext(plan: exercise, last: last.exercise, pain: last.pain) else { return text }
        let why: String
        switch next.reason {
        case .addWeight: why = "הגעת לראש טווח החזרות: מעלים משקל"
        case .addRep: why = "עוד חזרה באותו משקל"
        case .repeatTarget: why = "חוזרים על היעד עד שכל הסטים מגיעים אליו"
        case .holdPain: why = "דווח כאב: לא מעלים עומס"
        }
        return "\(text)\nהיום: \(next.weight.formatted(.number.precision(.fractionLength(0...2)))) × \(next.reps) · \(why)"
    }
    /// Adds a set (copying the last one, not done) or removes the last set.
    private func changeSets(_ exIndex: Int, add: Bool) {
        guard case .object(var payload) = row.data, var list = payload["exercises"]?.arrayValue, list.indices.contains(exIndex),
              case .object(var exercise) = list[exIndex], var sets = exercise["performed"]?.arrayValue else { return }
        if add {
            guard sets.count < 20 else { return }
            var copy: [String: JSONValue] = ["reps": .number(sets.last?["reps"].doubleValue ?? 10), "weight": .number(sets.last?["weight"].doubleValue ?? 0), "done": .bool(false)]
            if case .object(let last) = sets.last { for (k, v) in last where copy[k] == nil { copy[k] = v } }
            copy["id"] = .string(UUID().uuidString.lowercased())
            sets.append(.object(copy))
        } else {
            guard sets.count > 1 else { return }
            sets.removeLast()
        }
        exercise["performed"] = .array(sets); list[exIndex] = .object(exercise); payload["exercises"] = .array(list)
        row = HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: .object(payload), version: row.version, deleted_at: row.deleted_at)
        Task { await persist() }
    }
    private func update(_ exIndex: Int, _ setIndex: Int, reps: Double, weight: Double, done: Bool, rest seconds: Int) {
        guard case .object(var payload) = row.data, var list = payload["exercises"]?.arrayValue, list.indices.contains(exIndex),
              case .object(var exercise) = list[exIndex], var sets = exercise["performed"]?.arrayValue, sets.indices.contains(setIndex),
              case .object(var set) = sets[setIndex] else { return }
        let wasDone = set["done"]?.boolValue == true
        set["reps"] = .number(reps); set["weight"] = .number(weight); set["done"] = .bool(done)
        sets[setIndex] = .object(set); exercise["performed"] = .array(sets); list[exIndex] = .object(exercise); payload["exercises"] = .array(list)
        row = HealthRow(id: row.id, owner_user_id: row.owner_user_id, data: .object(payload), version: row.version, deleted_at: row.deleted_at)
        if done && !wasDone, seconds > 0 { restEnd = Date().addingTimeInterval(Double(seconds)); rest = seconds }
        Task { await persist() }
    }
    /// Saves are serialized: a tap while a save is in flight only marks the row dirty, and the loop saves the
    /// latest row with the freshly returned version. Parallel saves with one stale version would conflict and drop edits.
    @MainActor private func persist() async {
        if saving { dirty = true; return }
        saving = true; defer { saving = false }
        repeat {
            dirty = false
            let current = row
            guard let saved = await store.saveWorkout(current, payload: current.data) else { return }
            // The saved copy may include sets ticked on the watch (merged on a clash); keep any taps made meanwhile.
            let data = dirty ? LiveWorkout.merge(local: row.data, server: saved.data, base: current.data) : saved.data
            row = HealthRow(id: saved.id, owner_user_id: saved.owner_user_id, data: data, version: saved.version, deleted_at: saved.deleted_at)
        } while dirty
    }
    @MainActor private func finish() async {
        while saving { try? await Task.sleep(for: .milliseconds(50)) }
        guard case .object(var payload) = row.data else { return }
        payload["status"] = .string(doneSets == totalSets ? "completed" : "partial"); payload["endedAt"] = .string(store.finishedTimestamp())
        saving = true; defer { saving = false }
        if await store.saveWorkout(row, payload: .object(payload)) != nil { RestTimerNotification.schedule(at: nil); WorkoutLiveActivityController.end(); dismiss() }
    }
    private func publishLiveActivity() {
        guard isActive else { return }
        let started = row.data["startedAt"].stringValue.flatMap { DateParsing.timestamp($0) } ?? Date()
        WorkoutLiveActivityController.update(workoutID: row.id, name: row.data["name"].stringValue ?? "אימון", startedAt: started, exercises: exercises, restEnd: restEnd)
    }
}

private struct SetRow: View {
    let index: Int
    let set: JSONValue
    let enabled: Bool
    let onChange: (Double, Double, Bool) -> Void
    var body: some View {
        let reps = set["reps"].doubleValue ?? 0, weight = set["weight"].doubleValue ?? 0, done = set["done"].boolValue == true
        HStack(spacing: 8) {
            Text("\(index + 1)").font(.hb(.headline, .semibold)).monospacedDigit().foregroundStyle(Color.wellnessSecondary).frame(width: 22)
            control(value: weight, unit: "ק״ג", label: "משקל", step: 2.5) { onChange(reps, max(0, $0), done) }
            control(value: reps, unit: "חזרות", label: "חזרות", step: 1) { onChange(max(0, $0), weight, done) }
            Button { onChange(reps, weight, !done) } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.hb(.title)).foregroundStyle(done ? Color.wellnessInk : Color.wellnessSecondary)
                    .symbolEffect(.bounce, value: done).frame(width: 44, height: 44)
            }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(done ? "סט \(index + 1) הושלם" : "סמן סט \(index + 1) כהושלם")
        }.padding(.vertical, 4)
    }
    /// Value on top, large minus/plus below: stays readable at any Dynamic Type size.
    private func control(value: Double, unit: String, label: String, step: Double, set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 6) {
            VStack(spacing: 0) {
                Text(value, format: .number.precision(.fractionLength(0...1))).font(.hb(.title3, .bold)).monospacedDigit().contentTransition(.numericText(value: value))
                Text(unit).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
            }.accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                stepButton("minus") { set(value - step) }.accessibilityLabel("הפחת \(label)")
                stepButton("plus") { set(value + step) }.accessibilityLabel("הוסף \(label)")
            }
        }.frame(maxWidth: .infinity).animation(.snappy, value: value)
    }
    private func stepButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.hb(.footnote, .bold)).foregroundStyle(Color.wellnessInk).frame(width: 40, height: 36).background(Color.wellnessChip, in: Capsule())
        }.buttonStyle(.plain).disabled(!enabled)
    }
}

private struct DemoRef: Identifiable { let name: String; let demo: ExerciseDemo; var id: String { demo.id } }

/// Which plates to load on each side of the bar for a target weight.
struct PlateCalculatorSheet: View {
    @State private var target = 60.0
    @State private var bar = 20.0
    static let plates: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25]
    static func perSide(target: Double, bar: Double) -> (plates: [Double], leftover: Double) {
        var side = max(0, (target - bar) / 2), result: [Double] = []
        for plate in plates { while side + 0.0001 >= plate { result.append(plate); side -= plate } }
        return (result, (side * 2 * 100).rounded() / 100)
    }
    var body: some View {
        let r = Self.perSide(target: target, bar: bar)
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $target, in: 0...400, step: 2.5) { HStack { Text("משקל כולל"); Spacer(); Text("\(target.formatted(.number.precision(.fractionLength(0...2)))) ק״ג").monospacedDigit().bold() } }
                    Picker("מוט", selection: $bar) { Text("20 ק״ג").tag(20.0); Text("15 ק״ג").tag(15.0); Text("10 ק״ג").tag(10.0); Text("בלי מוט").tag(0.0) }.pickerStyle(.segmented)
                }
                Section("בכל צד") {
                    if target < bar { Text("המשקל קטן ממשקל המוט.").foregroundStyle(Color.wellnessSecondary) }
                    else if r.plates.isEmpty { Text("רק המוט.").foregroundStyle(Color.wellnessSecondary) }
                    else {
                        HStack(spacing: 6) {
                            ForEach(Array(r.plates.enumerated()), id: \.offset) { _, plate in
                                Text(plate.formatted(.number.precision(.fractionLength(0...2)))).font(.hb(.caption, .bold)).monospacedDigit()
                                    .frame(width: 34, height: CGFloat(40 + plate * 2.4)).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }.frame(maxWidth: .infinity)
                        Text(r.plates.map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " + ")).monospacedDigit()
                    }
                    if r.leftover > 0 { Text("אי אפשר להגיע בדיוק: חסרים \(r.leftover.formatted()) ק״ג.").font(.hb(.footnote)).foregroundStyle(Color.fatCoralText) }
                }
            }.navigationTitle("מחשבון פלטות").navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct SwapRef: Identifiable { let index: Int; var id: Int { index } }
private struct WarmUpRef: Identifiable { let name: String; let working: Double; var id: String { "\(name)-\(working)" } }

/// Suggested warm-up sets before the working weight (not logged as working sets).
private struct WarmUpSheet: View {
    let name: String
    let working: Double
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(TrainingInsights.warmUp(working: working).enumerated()), id: \.offset) { i, set in
                        HStack {
                            Text("חימום \(i + 1)")
                            Spacer()
                            Text("\(set.weight.formatted(.number.precision(.fractionLength(0...1)))) ק״ג × \(set.reps)").monospacedDigit().bold()
                        }
                    }
                } footer: { Text("סטים קלים לפני משקל העבודה (\(working.formatted(.number.precision(.fractionLength(0...1)))) ק״ג): מנוחה קצרה ביניהם, בלי להתעייף. הם לא נספרים כסטי עבודה.") }
            }.navigationTitle("חימום · \(name)").navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Applies a function's modifiers to a view (lets a large `body` hand its sheets to a separate function).
private struct SheetsModifier<Result: View>: ViewModifier {
    let build: (AnyView) -> Result
    func body(content: Content) -> some View { build(AnyView(content)) }
}

/// "The rest is over" when the phone is locked or in another app: the in-app timer only buzzes while it is on screen.
enum RestTimerNotification {
    static let id = "workout-rest-timer"
    static func schedule(at end: Date?) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard let end, end.timeIntervalSinceNow >= 5 else { return }
        let content = UNMutableNotificationContent()
        content.title = "המנוחה נגמרה"
        content.body = "זמן לסט הבא 💪"
        content.sound = .default
        content.threadIdentifier = id
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: end.timeIntervalSinceNow, repeats: false)))
    }
}
