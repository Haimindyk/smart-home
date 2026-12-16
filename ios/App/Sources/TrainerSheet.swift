import SwiftUI
import WellnessCore

/// AI trainer: a new program, a rebuild of an existing one in the trainee's own words, or progression from performance.
/// Nothing is saved until the user approves the proposal, and a proposal can be revised as many times as needed.
struct TrainerSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var prefs = AppStore.TrainingPreferences()
    @State private var loaded = false
    @State private var mode = "program"
    @State private var planId = ""
    @State private var programId = ""
    @State private var question = ""
    @State private var revision = ""
    @State private var ownSplit = false
    @State private var busy = false
    @State private var error: String?
    @State private var proposal: JSONValue?
    @State private var requestID = ""
    @State private var choosingExercises = false
    @State private var swapping: SwapTarget?
    private struct SwapTarget: Identifiable { let changeId: String; let exerciseId: String; let catalogId: String?; let muscle: String; let exclude: Set<String>; var id: String { changeId + exerciseId } }
    private let dayNames = ["א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳"]
    private let letters = ["A", "B", "C", "D", "E", "F"]
    private let muscles = ExerciseCatalog.muscleOrder
    private let equipment = ["bodyweight", "dumbbell", "barbell", "machine", "cable", "pullup"]
    /// Ready-made day splits for the common structures; every day can still be edited.
    private var presets: [(String, [[String]])] {
        switch prefs.templateCount {
        case 2: return [("עליון / תחתון", [["chest", "back", "shoulders", "biceps", "triceps"], ["legs", "hamstrings", "glutes", "calves", "core"]]),
                        ("חזה, כתפיים, יד אחורית / גב, יד קדמית, רגליים", [["chest", "shoulders", "triceps"], ["back", "biceps", "legs", "hamstrings"]]),
                        ("דחיפה / משיכה", [["chest", "shoulders", "triceps", "legs"], ["back", "biceps", "hamstrings", "glutes"]])]
        case 3: return [("דחיפה / משיכה / רגליים", [["chest", "shoulders", "triceps"], ["back", "biceps"], ["legs", "hamstrings", "glutes", "calves"]]),
                        ("חזה וכתפיים / גב וידיים / רגליים", [["chest", "shoulders"], ["back", "biceps", "triceps"], ["legs", "hamstrings", "glutes", "calves", "core"]]),
                        ("חזה ויד אחורית / גב ויד קדמית / רגליים וכתפיים", [["chest", "triceps"], ["back", "biceps"], ["legs", "hamstrings", "shoulders"]])]
        default: return []
        }
    }
    /// Programs the coach made (their templates share a programId), for "rebuild".
    private struct Program: Identifiable { let id: String; let name: String }
    private var programs: [Program] {
        var seen = Set<String>(), result: [Program] = []
        for plan in store.activePlans {
            guard let id = plan.data["programId"].stringValue, seen.insert(id).inserted else { continue }
            let names = store.activePlans.filter { $0.data["programId"].stringValue == id }.compactMap { $0.data["name"].stringValue }
            result.append(Program(id: id, name: names.joined(separator: " · ")))
        }
        return result
    }
    var body: some View {
        NavigationStack {
            Group {
                if !store.aiEligible { ContentUnavailableView("המאמן זמין מגיל 18", systemImage: "person.crop.circle.badge.exclamationmark", description: Text("השלם תאריך לידה בפרופיל באפליקציה הרגילה כדי להפעיל את המאמן.")) }
                else if !store.aiConsented { AIConsentView() }
                else if let proposal { review(proposal) }
                else { form }
            }
            .wellnessScreen().navigationTitle("מאמן AI").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
            .sheet(isPresented: $choosingExercises) { ExerciseWishesSheet(prefs: $prefs).presentationDragIndicator(.visible) }
            .sheet(item: $swapping) { target in
                SwapExerciseSheet(muscle: target.muscle, current: target.catalogId, exclude: target.exclude, equipment: prefs.equipment) { picked in Task { await swap(target, to: picked) } }.presentationDragIndicator(.visible)
            }
            .onAppear {
                guard !loaded else { return }; loaded = true
                prefs = AppStore.TrainingPreferences(saved: store.profile["trainingPreferences"])
                // No coach goal chosen yet: start from the nutrition objective (gain/recomp → muscle, lose → strength to keep muscle).
                if store.profile["trainingPreferences"]["goal"].stringValue == nil {
                    switch store.profile["objective"].stringValue { case "gain", "recomp": prefs.goal = "muscle"; case "lose": prefs.goal = "strength"; default: break }
                }
                ownSplit = prefs.usableDayMuscles != nil
            }
            .onChange(of: prefs.split) { _, _ in fitDays() }
            .onChange(of: prefs.days) { _, _ in fitDays() }
            .onChange(of: ownSplit) { _, _ in fitDays() }
        }
    }

    // MARK: Form

    private var form: some View {
        List {
            Section {
                Picker("סוג בקשה", selection: $mode) { Text("תוכנית חדשה").tag("program"); Text("שינוי תוכנית").tag("rebuild"); Text("התקדמות").tag("adjust") }.pickerStyle(.segmented)
            } footer: {
                Text(mode == "program" ? "המאמן בונה תוכנית אישית לפי הבחירות והבקשות שלך." : mode == "rebuild" ? "כתוב במילים שלך מה לשנות, והמאמן יבנה מחדש את התוכנית הקיימת." : "המאמן מציע עומסים, סטים וחזרות לפי האימונים שביצעת.")
            }
            if mode == "rebuild" {
                Section("איזו תוכנית?") {
                    if programs.isEmpty { Text("עוד אין תוכנית שהמאמן בנה. אפשר להתחיל ב״תוכנית חדשה״.").foregroundStyle(Color.wellnessSecondary) }
                    else {
                        Picker("תוכנית", selection: $programId) { Text("בחר").tag(""); ForEach(programs) { Text($0.name).tag($0.id) } }
                        TextField("מה לשנות? (למשל: לא חזה וגב באותו יום, להוסיף דדליפט, פחות זמן מנוחה)", text: $question, axis: .vertical).lineLimit(2...6).accessibilityIdentifier("trainer-rebuild-text")
                    }
                }
            }
            if mode == "adjust" {
                Section("איזו תוכנית לשפר?") {
                    Picker("תוכנית", selection: $planId) { Text("בחר").tag(""); ForEach(store.activePlans) { Text($0.data["name"].stringValue ?? "תוכנית").tag($0.id) } }
                    TextField("מה לשפר? (למשל: להעלות משקל בסקוואט)", text: $question, axis: .vertical).lineLimit(1...4)
                }
            }
            Section("מטרה וניסיון") {
                Picker("מטרה", selection: $prefs.goal) { Text("כוח").tag("strength"); Text("בניית שריר").tag("muscle"); Text("כושר").tag("fitness") }
                Picker("ניסיון", selection: $prefs.experience) { Text("מתחיל").tag("beginner"); Text("בינוני").tag("intermediate"); Text("מתקדם").tag("advanced") }
                Stepper("משך אימון: \(prefs.minutes) דקות", value: $prefs.minutes, in: 20...120, step: 5)
            }
            Section("ימי אימון") {
                chips(0..<7, selected: { prefs.days.contains($0) }, label: { dayNames[$0] }) { day in if prefs.days.contains(day) { prefs.days.remove(day) } else if prefs.days.count < 6 { prefs.days.insert(day) } }
            }
            Section {
                Picker("חלוקה", selection: $prefs.split) { Text("אוטומטי").tag("auto"); Text("כל הגוף").tag("full_body"); Text("AB").tag("ab"); Text("ABC").tag("abc"); Text("כל יום אחר").tag("custom") }
                if ["ab", "abc", "custom"].contains(prefs.split) {
                    Toggle("אני בוחר אילו שרירים בכל יום", isOn: $ownSplit.animation(.snappy)).accessibilityIdentifier("trainer-own-split")
                }
            } header: { Text("מבנה") } footer: {
                Text(prefs.split == "custom" ? "אימון שונה לכל יום אימון (\(prefs.days.count) אימונים)." : ownSplit ? "המאמן ישים בכל יום רק את השרירים שבחרת, ואת כולם." : "המאמן יחליט על החלוקה. אפשר גם לכתוב בבקשות, למשל ״לא חזה וגב ביחד״.")
            }
            if ownSplit, ["ab", "abc", "custom"].contains(prefs.split) { daySplitSection }
            Section { FlowChips(items: muscles, selected: { prefs.focus.contains($0) }, label: { ExerciseCatalog.muscleLabels[$0] ?? $0 }) { m in
                if let i = prefs.focus.firstIndex(of: m) { prefs.focus.remove(at: i) } else if prefs.focus.count < 3 { prefs.focus.append(m) } } } header: { Text("דגש (עד 3)") }
            Section {
                Picker("איפה מתאמנים", selection: $prefs.location) { Text("חדר כושר").tag("gym"); Text("בבית").tag("home"); Text("בחירה ידנית").tag("custom") }.pickerStyle(.segmented).accessibilityIdentifier("trainer-location")
                if prefs.location == "home" {
                    Text("מה יש לך בבית? (משקל גוף תמיד כלול)").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                    FlowChips(items: AppStore.TrainingPreferences.homeEquipment, selected: { prefs.equipment.contains($0) }, label: { ExerciseCatalog.equipmentLabels[$0] ?? $0 }) { e in
                        if prefs.equipment.contains(e) { prefs.equipment.remove(e) } else { prefs.equipment.insert(e) } }
                } else if prefs.location == "custom" {
                    FlowChips(items: equipment, selected: { prefs.equipment.contains($0) }, label: { ExerciseCatalog.equipmentLabels[$0] ?? $0 }) { e in
                        if prefs.equipment.contains(e) { prefs.equipment.remove(e) } else { prefs.equipment.insert(e) } }
                }
            } header: { Text("איפה מתאמנים") } footer: { Text(prefs.location == "gym" ? "המאמן יכול להשתמש בכל הציוד של חדר כושר." : prefs.location == "home" ? "המאמן ישתמש רק במשקל הגוף ובמה שסימנת." : "סמן את הציוד שזמין לך.") }
            Section {
                Button { choosingExercises = true } label: {
                    HStack {
                        Label("תרגילים שאני רוצה או לא רוצה", systemImage: "list.star").foregroundStyle(Color.wellnessInk)
                        Spacer()
                        if !prefs.include.isEmpty { Text("\(prefs.include.count) ✓").foregroundStyle(Color.wellnessPrimary) }
                        if !prefs.avoid.isEmpty { Text("\(prefs.avoid.count) ✕").foregroundStyle(Color.fatCoralText) }
                    }
                }.accessibilityIdentifier("trainer-exercises")
            } footer: { Text("תרגיל שסימנת ״רוצה״ ייכנס לתוכנית. במקום תרגיל שסימנת ״לא מתאים״ המאמן יבחר חלופה לאותו שריר.") }
            Section { TextField("למשל: ברך רגישה, אוהב דדליפט, בלי ריצה, מנוחות קצרות", text: $prefs.notes, axis: .vertical).lineLimit(2...6).accessibilityIdentifier("trainer-notes") }
                header: { Text("בקשות למאמן") } footer: { Text("המאמן מתייחס לכל בקשה כאן כדרישה, ואם משהו לא אפשרי הוא יגיד.") }
            if let error { Section { Text(error).foregroundStyle(Color.fatCoralText) } }
            Section {
                Button { Task { await generate() } } label: { if busy { HStack(spacing: 10) { ProgressView().tint(Color.wellnessOnPrimary); Text("המאמן בונה הצעה… עד דקה") } } else { Label(mode == "program" ? "יצירת תוכנית" : mode == "rebuild" ? "בניית התוכנית מחדש" : "הצעת שיפור", systemImage: "sparkles") } }
                    .buttonStyle(PrimaryButton()).listRowBackground(Color.clear).listRowInsets(EdgeInsets()).disabled(!canSubmit).accessibilityIdentifier("trainer-generate")
            } footer: { Text("ההצעה מוצגת לבדיקה. אפשר לבקש בה שינויים, ושום דבר לא נשמר עד שתאשר.") }
        }.wellnessList()
    }
    private var daySplitSection: some View {
        Section {
            if !presets.isEmpty {
                Menu {
                    ForEach(presets.indices, id: \.self) { i in Button(presets[i].0) { withAnimation(.snappy) { prefs.dayMuscles = presets[i].1 } } }
                } label: { Label("חלוקה מוכנה", systemImage: "square.grid.2x2").font(.hb(.subheadline, .semibold)) }
            }
            ForEach(0..<prefs.templateCount, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                    Text("אימון \(letters[min(index, letters.count - 1)])").font(.hb(.subheadline, .semibold))
                    FlowChips(items: muscles, selected: { prefs.dayMuscles.indices.contains(index) && prefs.dayMuscles[index].contains($0) }, label: { ExerciseCatalog.muscleLabels[$0] ?? $0 }) { m in toggle(m, day: index) }
                }.padding(.vertical, 4).accessibilityIdentifier("trainer-day-\(index)")
            }
        } header: { Text("שרירים בכל יום") } footer: {
            if let missing = missingDayText { Text(missing).foregroundStyle(Color.fatCoralText) } else { Text("שריר יכול להופיע ביותר מיום אחד.") }
        }
    }
    private var missingDayText: String? {
        guard ownSplit else { return nil }
        let empty = (0..<prefs.templateCount).filter { !prefs.dayMuscles.indices.contains($0) || prefs.dayMuscles[$0].isEmpty }
        return empty.isEmpty ? nil : "בחר לפחות שריר אחד לאימון " + empty.map { letters[min($0, letters.count - 1)] }.joined(separator: ", ")
    }
    private func toggle(_ muscle: String, day: Int) {
        fitDays()
        guard prefs.dayMuscles.indices.contains(day) else { return }
        if let i = prefs.dayMuscles[day].firstIndex(of: muscle) { prefs.dayMuscles[day].remove(at: i) } else { prefs.dayMuscles[day].append(muscle) }
    }
    /// Keeps one muscle list per template when the split or the number of days changes.
    private func fitDays() {
        let count = min(6, prefs.templateCount)
        if prefs.dayMuscles.count > count { prefs.dayMuscles.removeLast(prefs.dayMuscles.count - count) }
        while prefs.dayMuscles.count < count { prefs.dayMuscles.append([]) }
    }
    private var canSubmit: Bool {
        guard !busy, !prefs.days.isEmpty, !prefs.equipment.isEmpty else { return false }
        if ownSplit, ["ab", "abc", "custom"].contains(prefs.split), missingDayText != nil { return false }
        switch mode {
        case "rebuild": return !programId.isEmpty && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case "adjust": return !planId.isEmpty
        default: return true
        }
    }

    // MARK: Review and revision

    private func review(_ proposal: JSONValue) -> some View {
        List {
            Section { Text(proposal["message"].stringValue ?? "").font(.hb(.headline, .semibold)) }
            reasonsSection(proposal["reasons"].arrayValue.compactMap(\.stringValue))
            ForEach(Array(proposal["changes"].arrayValue.enumerated()), id: \.offset) { _, change in changeSection(change) }
            if proposal["kind"].stringValue == "program" {
                Section {
                    TextField("למשל: להחליף לחיצת חזה בדאמבלים, להוסיף בטן ביום B, פחות סטים", text: $revision, axis: .vertical).lineLimit(2...5).accessibilityIdentifier("trainer-revision")
                    Button { Task { await revise() } } label: { if busy { HStack(spacing: 10) { ProgressView(); Text("מעדכן את ההצעה…") } } else { Label("עדכן את ההצעה", systemImage: "arrow.triangle.2.circlepath") } }
                        .disabled(busy || revision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("trainer-revise")
                } header: { Text("רוצה לשנות משהו?") }
            }
            if let error { Section { Text(error).foregroundStyle(Color.fatCoralText) } }
            approvalSection
        }.wellnessList()
    }
    @ViewBuilder private func reasonsSection(_ reasons: [String]) -> some View {
        if !reasons.isEmpty { Section("איך זה מותאם לך") { ForEach(reasons, id: \.self) { Label($0, systemImage: "checkmark.circle") } } }
    }
    @ViewBuilder private func changeSection(_ change: JSONValue) -> some View {
        if change["data"]["archived"].boolValue == true {
            Section { Label("\(change["data"]["name"].stringValue ?? "אימון") יוסר מהתוכנית (נשמר בהיסטוריה)", systemImage: "archivebox").foregroundStyle(Color.wellnessSecondary) }
        } else {
            Section {
                ForEach(Array(change["data"]["exercises"].arrayValue.enumerated()), id: \.offset) { _, e in
                    HStack(spacing: 8) {
                        exerciseRow(e).frame(maxWidth: .infinity, alignment: .leading)
                        if proposal?["kind"].stringValue == "program", let changeId = change["id"].stringValue, let exerciseId = e["id"].stringValue {
                            Button { swapping = SwapTarget(changeId: changeId, exerciseId: exerciseId, catalogId: e["catalogId"].stringValue, muscle: e["muscle"].stringValue ?? "", exclude: Set(change["data"]["exercises"].arrayValue.compactMap { $0["catalogId"].stringValue })) } label: {
                                Image(systemName: "arrow.left.arrow.right").font(.hb(.subheadline, .semibold)).frame(width: 40, height: 40).background(Color.wellnessChip, in: Circle())
                            }.buttonStyle(.plain).disabled(busy).accessibilityLabel("החלפת \(e["name"].stringValue ?? "תרגיל")").accessibilityIdentifier("trainer-swap")
                        }
                    }
                }
            } header: { Text(change["data"]["name"].stringValue ?? "תוכנית") } footer: {
                if let notes = change["data"]["notes"].stringValue, !notes.isEmpty { Text(notes) }
            }
        }
    }
    private func exerciseRow(_ e: JSONValue) -> some View {
        let sets = Int(e["sets"].doubleValue ?? 0), reps = Int(e["reps"].doubleValue ?? 0), weight = e["weight"].doubleValue ?? 0
        let hold = Int(e["holdSeconds"].doubleValue ?? 0)
        let rest = Int(e["rest"].doubleValue ?? 0)
        let muscle = e["muscle"].stringValue.map { ExerciseCatalog.muscleLabels[$0] ?? $0 }
        let detail = "\(sets) סטים · " + (hold > 0 ? "\(hold) שניות החזקה" : "\(reps) חזרות") + (weight > 0 ? " · \(weight.formatted()) ק״ג" : "") + (rest > 0 ? " · מנוחה \(rest) שנ׳" : "")
        return VStack(alignment: .leading, spacing: 3) {
            Text(e["name"].stringValue ?? "תרגיל").font(.hb(.headline, .semibold))
            Text([muscle, detail].compactMap { $0 }.joined(separator: " · ")).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
        }.accessibilityElement(children: .combine)
    }
    private var approvalSection: some View {
        Section {
            Button { Task { await apply() } } label: { if busy { ProgressView().tint(Color.wellnessOnPrimary) } else { Text("אשר ושמור") } }
                .buttonStyle(PrimaryButton()).listRowBackground(Color.clear).listRowInsets(EdgeInsets()).disabled(busy).accessibilityIdentifier("trainer-apply")
            Button("חזרה לשינוי הבקשה") { proposal = nil; revision = "" }.frame(maxWidth: .infinity).disabled(busy).listRowBackground(Color.clear)
        } footer: { Text("הגרסה הקודמת של התוכנית נשמרת בהיסטוריה. זה מידע כללי ולא תחליף למאמן מוסמך.") }
    }

    // MARK: Requests

    private func requestBody(revision: JSONValue?) -> [String: JSONValue] {
        var prefsToSend = prefs
        if !ownSplit { prefsToSend.dayMuscles = [] }
        requestID = UUID().uuidString.lowercased()
        let action = mode == "adjust" ? "adjust" : "program"
        var body: [String: JSONValue] = ["action": .string(action), "requestId": .string(requestID), "preferences": prefsToSend.json, "date": .string(store.dateKey),
            "description": .string(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "סקור/י את התוכנית לפי הביצועים והמשוב שלי." : String(question.prefix(1500)))]
        if mode == "adjust" { body["planId"] = .string(planId) }
        if mode == "rebuild" { body["programId"] = .string(programId) }
        if let revision { body["revision"] = revision }
        else if mode == "rebuild" { body["revision"] = .object(["feedback": .string(String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500)))]) }
        return body
    }
    @MainActor private func generate() async {
        busy = true; error = nil; defer { busy = false }
        var saved = prefs; if !ownSplit { saved.dayMuscles = [] }
        guard await store.saveTrainingPreferences(saved) else { return }
        await send(requestBody(revision: nil))
    }
    /// Sends the current proposal back with what the trainee wants changed; everything else is kept.
    @MainActor private func revise() async {
        guard let proposal else { return }
        busy = true; error = nil; defer { busy = false }
        let plans: [JSONValue] = proposal["changes"].arrayValue.filter { $0["data"]["archived"].boolValue != true }.map { change in
            .object(["name": change["data"]["name"], "exercises": .array(change["data"]["exercises"].arrayValue.map { e in
                .object(["catalogId": e["catalogId"], "sets": e["sets"], "reps": e["reps"], "rest": e["rest"]]) })])
        }
        let feedback = String(revision.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500))
        if await send(requestBody(revision: .object(["feedback": .string(feedback), "plans": .array(plans)]))) { revision = "" }
    }
    @discardableResult @MainActor private func send(_ body: [String: JSONValue]) async -> Bool {
        switch await store.call("wellness-ai", .object(body)) {
        case .success(let result):
            if result["changes"].arrayValue.isEmpty { error = result["message"].stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "לא התקבלה הצעה. אפשר לנסות שוב."; return false }
            proposal = result; return true
        case .failure(let e):
            error = e == .connection ? "אין חיבור לשרת." : e == .server(400) ? "המאמן לא הצליח לבנות תוכנית שעומדת בכל הבקשות. נסה לשחרר אחת מהן (למשל פחות שרירים ביום, או יותר זמן לאימון)." : "המאמן לא זמין כרגע. אפשר לנסות שוב מאוחר יותר."
            return false
        }
    }
    /// Replaces one exercise in the proposal (no AI call); the server keeps the proposal that will be saved on approval.
    @MainActor private func swap(_ target: SwapTarget, to exercise: CatalogExercise) async {
        guard let id = proposal?["requestId"].stringValue else { return }
        busy = true; error = nil; defer { busy = false }
        switch await store.call("wellness-ai", .object(["action": .string("swap"), "requestId": .string(id), "changeId": .string(target.changeId), "exerciseId": .string(target.exerciseId), "catalogId": .string(exercise.id)])) {
        case .success(let result): if !result["changes"].arrayValue.isEmpty { proposal = result }
        case .failure: error = "לא הצלחנו להחליף את התרגיל. אפשר לנסות שוב."
        }
    }
    @MainActor private func apply() async {
        busy = true; error = nil; defer { busy = false }
        let id = proposal?["requestId"].stringValue ?? requestID
        switch await store.call("wellness-ai", .object(["action": .string("apply"), "requestId": .string(id)])) {
        case .success: await store.refresh(); dismiss()
        case .failure(let e): error = e == .conflict || e == .server(409) ? "התוכנית השתנתה במקום אחר. בקש הצעה חדשה." : "השמירה לא הושלמה. אפשר לנסות שוב."
        }
    }
    private func chips(_ range: Range<Int>, selected: @escaping (Int) -> Bool, label: @escaping (Int) -> String, toggle: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(range), id: \.self) { i in
                Button { toggle(i) } label: { Text(label(i)).font(.hb(.subheadline, .semibold)).frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(selected(i) ? Color.wellnessOnPrimary : Color.wellnessInk).background(selected(i) ? Color.wellnessInk : Color.wellnessChip, in: Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(selected(i) ? [.isSelected] : [])
            }
        }
    }
}

/// The trainee's exercise wishes: tap once for "want it", again for "doesn't suit me", again to clear.
struct ExerciseWishesSheet: View {
    @Binding var prefs: AppStore.TrainingPreferences
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private func exercises(_ muscle: String) -> [CatalogExercise] {
        ExerciseCatalog.all.filter { $0.muscle == muscle && prefs.equipment.contains($0.equipment) && (query.isEmpty || $0.he.contains(query) || $0.en.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section { Text("הקש פעם אחת: רוצה בתוכנית. פעם שנייה: לא מתאים לי. פעם שלישית: ניקוי.").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary) }
                ForEach(ExerciseCatalog.muscleOrder, id: \.self) { muscle in
                    let list = exercises(muscle)
                    if !list.isEmpty {
                        Section(ExerciseCatalog.muscleLabels[muscle] ?? muscle) {
                            ForEach(list) { exercise in row(exercise) }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "חיפוש תרגיל")
            .wellnessList().navigationTitle("תרגילים").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("סיום") { dismiss() } }
                if !prefs.include.isEmpty || !prefs.avoid.isEmpty { ToolbarItem(placement: .cancellationAction) { Button("ניקוי") { prefs.include = []; prefs.avoid = [] } } }
            }
        }
    }
    private func row(_ exercise: CatalogExercise) -> some View {
        let wanted = prefs.include.contains(exercise.id), avoided = prefs.avoid.contains(exercise.id)
        return Button { cycle(exercise.id) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.he).font(.hb(.body, .semibold)).foregroundStyle(Color.wellnessInk)
                    Text(exercise.equipmentHe).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if wanted { Label("רוצה", systemImage: "checkmark.circle.fill").font(.hb(.caption, .semibold)).foregroundStyle(Color.wellnessPrimary) }
                else if avoided { Label("לא מתאים", systemImage: "xmark.circle.fill").font(.hb(.caption, .semibold)).foregroundStyle(Color.fatCoralText) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityValue(wanted ? "רוצה בתוכנית" : avoided ? "לא מתאים לי" : "")
    }
    private func cycle(_ id: String) {
        if let i = prefs.include.firstIndex(of: id) { prefs.include.remove(at: i); prefs.avoid.append(id) }
        else if let i = prefs.avoid.firstIndex(of: id) { prefs.avoid.remove(at: i) }
        else if prefs.include.count < 12 { prefs.include.append(id) }
        else { prefs.avoid.append(id) }
    }
}

/// Pick a replacement: exercises for the same muscle first (with the trainee's equipment), then everything else.
struct SwapExerciseSheet: View {
    let muscle: String
    let current: String?
    let exclude: Set<String>
    var equipment: Set<String>? = nil
    let onPick: (CatalogExercise) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showAll = false
    private func usable(_ e: CatalogExercise) -> Bool { e.id != current && !exclude.contains(e.id) && (equipment?.contains(e.equipment) ?? true) }
    private var sameMuscle: [CatalogExercise] { ExerciseCatalog.all.filter { $0.muscle == muscle && usable($0) } }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if sameMuscle.isEmpty { Text("אין עוד תרגיל לשריר הזה עם הציוד שלך.").foregroundStyle(Color.wellnessSecondary) }
                    ForEach(sameMuscle) { row($0) }
                } header: { Text("חלופות ל\(ExerciseCatalog.muscleLabels[muscle] ?? "אותו שריר")") }
                if showAll {
                    ForEach(ExerciseCatalog.muscleOrder.filter { $0 != muscle }, id: \.self) { m in
                        let list = ExerciseCatalog.all.filter { $0.muscle == m && usable($0) }
                        if !list.isEmpty { Section(ExerciseCatalog.muscleLabels[m] ?? m) { ForEach(list) { row($0) } } }
                    }
                } else {
                    Section { Button("הצג תרגילים לשרירים אחרים") { withAnimation { showAll = true } } }
                }
            }
            .wellnessList().navigationTitle("החלפת תרגיל").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
        }
    }
    private func row(_ e: CatalogExercise) -> some View {
        Button { onPick(e); dismiss() } label: {
            HStack(spacing: 12) {
                if let d = ExerciseDemos.resolve(name: e.he, catalogId: e.id) { ExerciseThumb(demo: d, size: 44) }
                VStack(alignment: .leading, spacing: 3) { Text(e.he).font(.hb(.headline, .semibold)).foregroundStyle(Color.wellnessInk); Text(e.equipmentHe).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
                Spacer()
                Image(systemName: "arrow.left.arrow.right.circle").foregroundStyle(Color.wellnessSecondary)
            }
        }.accessibilityElement(children: .combine).accessibilityIdentifier("swap-\(e.id)")
    }
}

/// Wrapping toggle chips.
struct FlowChips: View {
    let items: [String]; let selected: (String) -> Bool; let label: (String) -> String; let toggle: (String) -> Void
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(items)
            VStack(alignment: .leading, spacing: 8) { row(Array(items.prefix(items.count / 2))); row(Array(items.dropFirst(items.count / 2))) }
        }
    }
    private func row(_ list: [String]) -> some View {
        HStack(spacing: 6) { ForEach(list, id: \.self) { item in
            Button { toggle(item) } label: { Text(label(item)).font(.hb(.footnote, .semibold)).padding(.horizontal, 10).frame(minHeight: 40).foregroundStyle(selected(item) ? Color.wellnessOnPrimary : Color.wellnessInk).background(selected(item) ? Color.wellnessInk : Color.wellnessChip, in: Capsule()) }.buttonStyle(.plain).accessibilityAddTraits(selected(item) ? [.isSelected] : [])
        } }
    }
}
