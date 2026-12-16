import SwiftUI
import Charts
import WellnessCore

struct WorkoutsScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var creating = false
    @State private var trainer = false
    @State private var planToArchive: HealthRow?
    @State private var resuming: HealthRow?
    @State private var toRemove: HealthRow?
    private var history: [HealthRow] { store.workouts.filter { $0.data["status"].stringValue != "active" }.sorted { ($0.data["startedAt"].stringValue ?? "") > ($1.data["startedAt"].stringValue ?? "") } }
    /// A workout left with "continue later": it stays here until it is finished.
    private var active: [HealthRow] { store.workouts.filter { $0.data["status"].stringValue == "active" }.sorted { ($0.data["startedAt"].stringValue ?? "") > ($1.data["startedAt"].stringValue ?? "") } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("האימונים שלך").font(.hb(.title, .bold))
                    WorkoutWeekSummary()
                    ForEach(active) { workout in
                        Button { resuming = workout } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "figure.strengthtraining.traditional").font(.hb(.title2)).foregroundStyle(Color.wellnessOnPrimary).padding(12).background(Color.wellnessPrimary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("אימון פעיל: " + (workout.data["name"].stringValue ?? "אימון")).font(.hb(.headline, .semibold)).foregroundStyle(Color.wellnessInk)
                                    Text("\(WorkoutSummary(workout).doneSets) מתוך \(WorkoutSummary(workout).totalSets) סטים · המשך או סיים ושמור ליומן").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "play.fill").foregroundStyle(Color.wellnessInk)
                            }.wellnessCard()
                        }.buttonStyle(PressableStyle()).accessibilityIdentifier("resume-\(workout.id)")
                    }
                    HStack {
                        Text("התוכניות שלי").sectionTitle()
                        Spacer()
                        Button { trainer = true } label: { Image(systemName: "sparkles").font(.hb(.subheadline, .bold)).foregroundStyle(.brand).frame(width: 40, height: 40).background(Color.wellnessCard, in: Circle()).overlay(Circle().strokeBorder(Color.wellnessHairline)) }
                            .buttonStyle(PressableStyle()).accessibilityLabel("מאמן AI").accessibilityIdentifier("trainer-button")
                        Button { creating = true } label: { Label("תוכנית חדשה", systemImage: "plus").font(.hb(.subheadline, .semibold)).padding(.horizontal, 14).frame(height: 40).background(Color.wellnessPrimary, in: Capsule()).foregroundStyle(Color.wellnessOnPrimary) }
                            .buttonStyle(PressableStyle()).accessibilityIdentifier("new-plan")
                    }
                    if store.activePlans.isEmpty {
                        ContentUnavailableView {
                            Label("עוד אין תוכנית", systemImage: "dumbbell")
                        } description: {
                            Text("צור תוכנית משלך, או בקש מהמאמן ה־AI להרכיב אחת.")
                        } actions: {
                            Button { creating = true } label: { Label("תוכנית חדשה", systemImage: "plus") }.buttonStyle(.borderedProminent).tint(Color.wellnessPrimary)
                        }
                    }
                    ForEach(store.activePlans) { plan in
                        NavigationLink { PlanDetail(plan: plan) } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "dumbbell.fill").font(.hb(.title2)).padding(14).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(plan.data["name"].stringValue ?? "תוכנית אימון").font(.hb(.headline, .semibold))
                                    Text("\(plan.data["exercises"].arrayValue.count) תרגילים").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.left").foregroundStyle(Color.wellnessSecondary).font(.hb(.caption))
                            }.wellnessCard()
                        }.buttonStyle(PressableStyle()).accessibilityIdentifier("plan-\(plan.id)")
                        .contextMenu { Button(role: .destructive) { planToArchive = plan } label: { Label("העבר לארכיון", systemImage: "archivebox") } }
                    }
                    Text("יומן האימונים").sectionTitle()
                    if history.isEmpty { ContentUnavailableView("עוד אין אימונים ביומן", systemImage: "calendar", description: Text("אימון שתתחיל מתוכנית יירשם כאן.")) }
                    ForEach(history) { workout in
                        NavigationLink { WorkoutDetail(workout: workout) } label: {
                            HStack(spacing: 12) {
                                let style = WorkoutKind.style(workout.data["appleHealth"]["activityType"].doubleValue)
                                Image(systemName: style.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(style.tint).frame(width: 40, height: 40)
                                    .background(style.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(workout.data["name"].stringValue ?? "אימון").font(.hb(.headline, .semibold))
                                    Text([workout.data["date"].stringValue ?? "", WorkoutSummary(workout).line].filter { !$0.isEmpty }.joined(separator: " · ")).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                if workout.data["appleHealth"] != .null { Image(systemName: "heart.fill").foregroundStyle(.pink).accessibilityLabel("Apple Health") }
                                Text(statusName(workout.data["status"].stringValue)).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                            }.wellnessCard()
                        }.buttonStyle(PressableStyle()).accessibilityIdentifier("workout-\(workout.id)")
                        .contextMenu { if workout.data["appleHealth"] != .null && workout.data["exercises"].arrayValue.isEmpty { Button(role: .destructive) { toRemove = workout } label: { Label("הסרה מהיומן", systemImage: "trash") } } }
                    }
                }.padding(16).padding(.bottom, 110)  // clear of the floating tab bar and add button
            }.wellnessScreen().safeAreaInset(edge: .top, spacing: 0) { HealthTabBar() }.toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $trainer) { TrainerSheet().environmentObject(store) }
            .sheet(isPresented: $creating) { PlanEditorSheet().environmentObject(store) }
            .fullScreenCover(item: $resuming) { ActiveWorkoutView(row: $0).environmentObject(store) }
            .confirmationDialog("להעביר את התוכנית לארכיון?", isPresented: Binding(get: { planToArchive != nil }, set: { if !$0 { planToArchive = nil } }), titleVisibility: .visible) {
                Button("העבר לארכיון", role: .destructive) { if let plan = planToArchive { Task { _ = await store.archivePlan(plan) } }; planToArchive = nil }
            } message: { Text("האימונים שכבר נרשמו נשארים ביומן.") }
            .confirmationDialog("להסיר את האימון מהיומן?", isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }), titleVisibility: .visible) {
                Button("הסרה", role: .destructive) { if let row = toRemove { Task { _ = await store.removeImportedWorkout(row) } }; toRemove = nil }
            } message: { Text("האימון יישאר ב־Apple Health ולא ייובא שוב אוטומטית.") }
            .refreshable { await Task { await store.refresh() }.value }
        }
    }
}

private struct PlanDetail: View {
    @EnvironmentObject private var store: AppStore
    let initial: HealthRow
    init(plan: HealthRow) { initial = plan }
    private var plan: HealthRow { store.plans.first { $0.id == initial.id } ?? initial }
    @State private var started: HealthRow?
    @State private var demo: (name: String, demo: ExerciseDemo)?
    @State private var swapIndex: Int?
    var body: some View {
        List {
            Section { Button { Task { started = await store.startWorkout(from: plan) } } label: { Label("התחל אימון", systemImage: "play.fill").frame(maxWidth: .infinity) }.buttonStyle(PrimaryButton()).listRowBackground(Color.clear).listRowInsets(EdgeInsets()).disabled(store.busy).accessibilityIdentifier("start-workout") }
            ForEach(Array(plan.data["exercises"].arrayValue.enumerated()), id: \.offset) { index, exercise in
                let found = ExerciseDemos.resolve(name: exercise["name"].stringValue ?? "", catalogId: exercise["catalogId"].stringValue)
                Button { if let found { demo = (exercise["name"].stringValue ?? "תרגיל", found) } } label: {
                    HStack(spacing: 12) {
                        if let found { ExerciseThumb(demo: found) }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(exercise["name"].stringValue ?? "תרגיל").font(.hb(.headline, .semibold)).foregroundStyle(Color.wellnessInk)
                            Text("\(Int(exercise["sets"].doubleValue ?? 0)) סטים · \(Int(exercise["reps"].doubleValue ?? 0)) חזרות").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                            if exercise["loadUnknown"].boolValue != true, let weight = exercise["weight"].doubleValue, weight > 0 {
                                Text("\(weight, specifier: "%g") ק״ג").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                            }
                            if let notes = exercise["notes"].stringValue, !notes.isEmpty { Text(notes).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if found != nil { Image(systemName: "play.rectangle").foregroundStyle(Color.wellnessSecondary) }
                    }.padding(.vertical, 6)
                }.buttonStyle(.plain).accessibilityHint(found == nil ? "" : "מציג הדגמה").accessibilityIdentifier(found == nil ? "" : "demo-\(found!.id)")
                .swipeActions(edge: .leading) { Button { swapIndex = index } label: { Label("החלפה", systemImage: "arrow.left.arrow.right") }.tint(Color.wellnessPrimary) }
                .contextMenu { Button { swapIndex = index } label: { Label("החלפת תרגיל", systemImage: "arrow.left.arrow.right") } }
            }
        }.listStyle(.insetGrouped).wellnessList().navigationTitle(plan.data["name"].stringValue ?? "תוכנית").navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $started) { ActiveWorkoutView(row: $0).environmentObject(store) }
            .sheet(isPresented: Binding(get: { swapIndex != nil }, set: { if !$0 { swapIndex = nil } })) {
                if let index = swapIndex {
                    let list = plan.data["exercises"].arrayValue, e = list.indices.contains(index) ? list[index] : .null
                    let catalogId = e["catalogId"].stringValue
                    let muscle = ExerciseCatalog.all.first { $0.id == catalogId }?.muscle ?? (ExerciseCatalog.muscleLabels.first { $0.value == e["muscle"].stringValue }?.key ?? e["muscle"].stringValue ?? "")
                    SwapExerciseSheet(muscle: muscle, current: catalogId, exclude: Set(list.compactMap { $0["catalogId"].stringValue })) { picked in Task { _ = await store.swapPlanExercise(plan, index: index, with: picked) } }.presentationDragIndicator(.visible)
                }
            }
            .sheet(item: Binding(get: { demo.map { DemoItem(name: $0.name, demo: $0.demo) } }, set: { if $0 == nil { demo = nil } })) { ExerciseDemoSheet(name: $0.name, demo: $0.demo) }
    }
}

private struct WorkoutDetail: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    let workout: HealthRow
    var body: some View {
        List {
            Section {
                let summary = WorkoutSummary(workout)
                LabeledContent("תאריך", value: workout.data["date"].stringValue ?? "")
                LabeledContent("מצב", value: statusName(workout.data["status"].stringValue))
                if let minutes = summary.minutes { LabeledContent("משך", value: "\(minutes) דקות") }
                if summary.totalSets > 0 { LabeledContent("סטים", value: "\(summary.doneSets) מתוך \(summary.totalSets)") }
                if summary.volume > 0 { LabeledContent("נפח (חזרות × משקל)", value: "\(Int(summary.volume.rounded())) ק״ג") }
            }
            if workout.data["appleHealth"] != .null {
                Section("Apple Health") {
                    LabeledContent("מקור", value: workout.data["appleHealth"]["sourceName"].stringValue ?? "")
                    if let duration = workout.data["appleHealth"]["durationSeconds"].doubleValue { LabeledContent("משך", value: "\(Int((duration / 60).rounded())) דקות") }
                    if let energy = workout.data["appleHealth"]["energyKcal"].doubleValue { LabeledContent("קלוריות פעילות", value: "\(Int(energy.rounded())) קק״ל") }
                    if let distance = workout.data["appleHealth"]["distanceMeters"].doubleValue { LabeledContent("מרחק", value: String(format: "%.2f ק״מ", distance / 1000)) }
                }
            }
            ForEach(Array(workout.data["exercises"].arrayValue.enumerated()), id: \.offset) { _, exercise in
                Section(exercise["name"].stringValue ?? "תרגיל") {
                    ForEach(Array(exercise["performed"].arrayValue.enumerated()), id: \.offset) { index, set in
                        HStack {
                            Text("סט \(index + 1)")
                            Spacer()
                            Text("\(Int(set["reps"].doubleValue ?? 0)) חזרות · \(set["weight"].doubleValue ?? 0, specifier: "%g") ק״ג").foregroundStyle(Color.wellnessSecondary)
                            Image(systemName: set["done"].boolValue == true ? "checkmark.circle.fill" : "circle").foregroundStyle(Color.wellnessSecondary)
                        }
                    }
                }
            }
            // Only a workout that came from Apple Health alone can be removed; one with logged sets keeps them.
            if workout.data["appleHealth"] != .null && workout.data["exercises"].arrayValue.isEmpty {
                Section {
                    Button("הסרת האימון מהיומן", role: .destructive) { confirmDelete = true }.disabled(store.busy)
                } footer: { Text("האימון המקורי ב־Apple Health יישאר במכשיר, ולא ייובא שוב אוטומטית.") }
            }
        }.wellnessList().navigationTitle(workout.data["name"].stringValue ?? "אימון").navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("למחוק את האימון המיובא?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("מחיקה", role: .destructive) { Task { if await store.removeImportedWorkout(workout) { dismiss() } } }
            }
    }
}

/// Totals shown in the workout log: sets done, duration and lifted volume.
struct WorkoutSummary {
    let doneSets: Int, totalSets: Int, volume: Double, minutes: Int?
    init(_ workout: HealthRow) {
        let sets = workout.data["exercises"].arrayValue.filter { $0["skipped"].boolValue != true }.flatMap { $0["performed"].arrayValue }
        let done = sets.filter { $0["done"].boolValue == true }
        doneSets = done.count; totalSets = sets.count
        volume = done.reduce(0) { $0 + ($1["reps"].doubleValue ?? 0) * ($1["weight"].doubleValue ?? 0) }
        let parse = { (s: String?) -> Date? in s.flatMap { ISO8601DateFormatter.withFraction.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } }
        if let start = parse(workout.data["startedAt"].stringValue), let end = parse(workout.data["endedAt"].stringValue), end > start {
            minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        } else if let seconds = workout.data["appleHealth"]["durationSeconds"].doubleValue { minutes = Int((seconds / 60).rounded()) }
        else { minutes = nil }
    }
    var line: String {
        var parts: [String] = []
        if totalSets > 0 { parts.append("\(doneSets)/\(totalSets) סטים") }
        if let minutes { parts.append("\(minutes) דק׳") }
        return parts.joined(separator: " · ")
    }
}

private extension ISO8601DateFormatter {
    static let withFraction: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
}

private func statusName(_ status: String?) -> String {
    switch status { case "completed": "הושלם"; case "partial": "חלקי"; case "active": "פעיל"; case "cancelled": "בוטל"; default: "" }
}

private struct DemoItem: Identifiable { let name: String; let demo: ExerciseDemo; var id: String { demo.id } }

/// This week at a glance, and eight weeks of training minutes.
private struct WorkoutWeekSummary: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        let weeks = store.weeklyWorkoutMinutes(weeks: 8)
        let current = weeks.last
        let calendar = store.insightCalendar, start = calendar.startOfDay(for: Date())
        let keys = Set((0...6).compactMap { calendar.date(byAdding: .day, value: -$0, to: start).map { HealthDaily.dayKey($0, calendar: calendar) } })
        let kcal = store.workouts.filter { keys.contains($0.data["date"].stringValue ?? "") }.compactMap { $0.data["appleHealth"]["energyKcal"].doubleValue }.reduce(0, +)
        if weeks.contains(where: { $0.count > 0 }) {
            VStack(alignment: .leading, spacing: 12) {
                Text("7 הימים האחרונים").font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessSecondary)
                HStack(spacing: 0) {
                    stat("\(current?.count ?? 0)", "אימונים")
                    stat("\(Int(current?.minutes ?? 0))", "דקות")
                    stat(kcal > 0 ? "\(Int(kcal.rounded()))" : "—", "קק״ל")
                }
                Chart {
                    ForEach(weeks, id: \.start) { week in
                        BarMark(x: .value("שבוע", week.start, unit: .weekOfYear), y: .value("דקות", week.minutes))
                            .foregroundStyle(week.start == current?.start ? Color.wellnessInk : Color.wellnessSecondary.opacity(0.35)).cornerRadius(4)
                    }
                }.chartYAxis(.hidden).chartXAxis { AxisMarks(values: weeks.map(\.start)) { _ in AxisValueLabel(format: .dateTime.day().month(.defaultDigits)) } }
                    .frame(height: 90).environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel("דקות אימון בשמונת השבועות האחרונים")
            }.wellnessCard()
        }
    }
    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.hb(.title2, .heavy)).monospacedDigit()
            Text(label).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}
