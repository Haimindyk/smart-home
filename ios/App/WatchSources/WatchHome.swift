import SwiftUI
import WatchKit
import WellnessCore

/// Sign-in first; then three pages, swiped sideways: the household lists (view, tick, add), health today (calories
/// left, water, meals) and workouts.
struct WatchRoot: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Group {
            switch model.phase {
            case .starting: ProgressView()
            case .signedOut: WatchSignIn()
            case .signedIn: WatchHome()
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.refreshIfStale() } } }
    }
}

struct WatchHome: View {
    var body: some View {
        TabView {
            WatchListsPage().tag(0)
            WatchHealthPage().tag(1)
            WatchWorkoutsPage().tag(2)
        }
        .tabViewStyle(.page)
    }
}

/// Sign-in. The easy way first: the iPhone app, already signed in, gets the watch a sign-in of its own with one tap.
/// The member's 4-digit code still works without the iPhone.
private struct WatchSignIn: View {
    @EnvironmentObject private var model: WatchModel
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: "house.fill").font(.title2).foregroundStyle(.purple).accessibilityHidden(true)
                    Text("ברוכים הבאים").font(.headline)
                    Button { fromPhone() } label: {
                        Label("התחברות דרך האייפון", systemImage: "iphone").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.purple).disabled(busy)
                    .accessibilityIdentifier("watch-sign-in-phone")
                    if busy { ProgressView().frame(height: 22) }
                    if let message {
                        Text(message).font(.caption2).foregroundStyle(.orange).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                    NavigationLink { WatchPinPad() } label: { Label("הקלדת קוד", systemImage: "circle.grid.3x3.fill").frame(maxWidth: .infinity) }
                        .disabled(busy).accessibilityIdentifier("watch-sign-in-code")
                    Text("באייפון צריך להיות מחוברים לאפליקציה. השעון מקבל חיבור משלו, ונשאר מחובר גם בלי האייפון.")
                        .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private func fromPhone() {
        busy = true; message = nil
        Task {
            let result = await model.signInFromPhone()
            busy = false; message = result
            if result != nil { WKInterfaceDevice.current().play(.failure) }
        }
    }
}

/// The member's 4-digit code on a keypad that fills the screen. It signs in by itself after the fourth digit.
private struct WatchPinPad: View {
    @EnvironmentObject private var model: WatchModel
    @State private var pin = ""
    @State private var message: String?
    @State private var busy = false
    @State private var shake = 0
    private let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["⌫", "0", "✓"]]
    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 3
            let keyHeight = max(24, (geo.size.height - 26 - spacing * 4) / 4)
            VStack(spacing: spacing) {
                Group {
                    if busy { ProgressView() }
                    else if let message { Text(message).font(.caption2).foregroundStyle(.orange).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center) }
                    else {
                        HStack(spacing: 10) {
                            ForEach(0..<max(4, pin.count), id: \.self) { i in
                                Circle().fill(i < pin.count ? Color.primary : Color.secondary.opacity(0.35)).frame(width: 9, height: 9)
                            }
                        }
                        .modifier(Shake(amount: CGFloat(shake)))
                        .accessibilityElement().accessibilityLabel("הוקלדו \(pin.count) ספרות")
                    }
                }.frame(height: 26)
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: spacing) { ForEach(row, id: \.self) { key($0, height: keyHeight) } }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
        .disabled(busy)
        .navigationTitle("קוד אישי")
    }
    @ViewBuilder private func key(_ label: String, height: CGFloat) -> some View {
        switch label {
        case "⌫":
            Button { if !pin.isEmpty { pin.removeLast() }; message = nil } label: { Image(systemName: "delete.left").frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(.bordered).frame(height: height).accessibilityLabel("מחיקה")
        case "✓":
            // Only needed for the 8-digit App Review demo code; family codes sign in after 4 digits.
            Button { submit() } label: { Image(systemName: "checkmark").frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(.borderedProminent).tint(.purple).frame(height: height)
                .disabled(!(pin.count == 4 || pin == WatchModel.demoCode))
                .accessibilityLabel("כניסה").accessibilityIdentifier("watch-sign-in")
        default:
            Button {
                guard pin.count < 8 else { return }
                pin += label; message = nil
                WKInterfaceDevice.current().play(.click)
                // The demo code starts with 3141; any other four digits go straight in.
                if pin.count == 4 && !WatchModel.demoCode.hasPrefix(pin) { submit() }
                if pin == WatchModel.demoCode { submit() }
            } label: { Text(label).font(.title3.monospacedDigit().weight(.semibold)).frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(.bordered).frame(height: height)
                .accessibilityIdentifier("watch-pin-\(label)")
        }
    }
    private func submit() {
        busy = true
        let typed = pin
        Task {
            let result = await model.signIn(pin: typed)
            busy = false; pin = ""; message = result
            if result != nil { WKInterfaceDevice.current().play(.failure); withAnimation(.default) { shake += 1 } }
        }
    }
}

/// A short side-to-side shake for a wrong code.
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(amount * .pi * 4), y: 0))
    }
}

/// Shown while the first load is on its way, or why it failed.
private struct WatchWaiting: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        VStack(spacing: 8) {
            if let error = model.error {
                Image(systemName: "wifi.exclamationmark").font(.title2).foregroundStyle(.secondary)
                Text(error).multilineTextAlignment(.center).font(.footnote)
                Button("נסו שוב") { Task { await model.refresh() } }
            } else { ProgressView() }
        }.padding()
    }
}

// MARK: - Lists

private struct WatchListsPage: View {
    @EnvironmentObject private var model: WatchModel
    @State private var confirmSignOut = false
    var body: some View {
        NavigationStack {
            Group {
                if let household = model.household {
                    List {
                        if let error = model.error { Text(error).font(.caption2).foregroundStyle(.orange) }
                        // What needs doing today, from every list, before the lists themselves.
                        let today = model.dueToday()
                        if !today.isEmpty {
                            NavigationLink(value: WatchModel.todayID) {
                                row(title: "להיום", icon: "sun.max.fill", tint: .orange, count: today.count, highlight: today.contains { ($0.due ?? .distantFuture) < Date() })
                            }.accessibilityIdentifier("watch-today")
                        }
                        if household.sections.isEmpty { Text("אין רשימות").foregroundStyle(.secondary) }
                        ForEach(household.sections) { section in
                            NavigationLink(value: section.id) {
                                row(title: section.name, emoji: section.emoji, icon: Self.icon(section.kind), tint: Self.tint(section.kind), count: model.openItems(in: section.id).count)
                            }
                        }
                        Section {
                            Button("התנתקות", role: .destructive) { confirmSignOut = true }.font(.footnote)
                        }
                    }
                    .refreshable { await model.refresh() }
                    .confirmationDialog("להתנתק מהשעון?", isPresented: $confirmSignOut) {
                        Button("התנתקות", role: .destructive) { Task { await model.signOut() } }
                    }
                    .navigationDestination(for: String.self) { id in
                        if id == WatchModel.todayID {
                            WatchItemsScreen(title: "להיום", sectionID: nil, kind: "tasks") { model.dueToday() }
                        } else if let section = household.sections.first(where: { $0.id == id }) {
                            WatchItemsScreen(title: section.name, sectionID: section.id, kind: section.kind) { model.openItems(in: section.id) }
                        }
                    }
                } else { WatchWaiting() }
            }.navigationTitle("הבית")
        }
    }
    private func row(title: String, emoji: String? = nil, icon: String, tint: Color, count: Int, highlight: Bool = false) -> some View {
        HStack(spacing: 8) {
            if let emoji, !emoji.isEmpty { Text(emoji).font(.title3) } else { Image(systemName: icon).foregroundStyle(tint).frame(width: 24) }
            Text(title).lineLimit(2)
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)").font(.footnote.monospacedDigit().weight(.bold)).foregroundStyle(highlight ? .white : .secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(highlight ? Color.red : Color.secondary.opacity(0.2), in: Capsule())
            }
        }.padding(.vertical, 2)
    }
    static func icon(_ kind: String) -> String { switch kind { case "shopping": "cart.fill"; case "medical": "cross.case.fill"; default: "checklist" } }
    static func tint(_ kind: String) -> Color { switch kind { case "shopping": .green; case "medical": .pink; default: .purple } }
}

/// One list (or "today" across lists): add by voice or scribble, tap a row to tick it. The tick shows for a moment
/// before the row goes, and the last one can be undone.
private struct WatchItemsScreen: View {
    @EnvironmentObject private var model: WatchModel
    let title: String
    let sectionID: String?
    let kind: String
    let items: () -> [WatchHousehold.Item]
    @State private var draft = ""
    @State private var lastTicked: WatchHousehold.Item?
    @State private var ticking: Set<String> = []
    var body: some View {
        List {
            if let sectionID {
                // Dictation, scribble or the keyboard: the system text input on the watch.
                TextField(kind == "shopping" ? "מה לקנות?" : kind == "medical" ? "תור חדש" : "משימה חדשה", text: $draft)
                    .onSubmit { model.add(draft, to: sectionID); draft = "" }
                    .accessibilityIdentifier("watch-add")
                let suggested = (model.household?.suggestions?[sectionID] ?? []).filter { title in !items().contains { $0.title == title } }
                if !suggested.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggested.prefix(6), id: \.self) { title in
                                Button { model.add(title, to: sectionID); WKInterfaceDevice.current().play(.click) } label: {
                                    Label(title, systemImage: "plus").font(.caption2).lineLimit(1)
                                }.buttonStyle(.bordered).tint(WatchListsPage.tint(kind)).accessibilityLabel("הוספת \(title)")
                            }
                        }
                    }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
            }
            if let lastTicked {
                Button { model.undoTick(lastTicked); self.lastTicked = nil } label: { Label("ביטול: \(lastTicked.title)", systemImage: "arrow.uturn.backward").lineLimit(1) }
                    .font(.footnote).foregroundStyle(.orange)
            }
            let list = items()
            if list.isEmpty { Text(kind == "shopping" ? "הרשימה ריקה" : "הכול בוצע 🎉").foregroundStyle(.secondary) }
            ForEach(list) { item in
                let on = ticking.contains(item.id)
                Button { tick(item) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(on ? .green : item.mine ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text([item.emoji, item.title].compactMap { $0 }.joined(separator: " ")).lineLimit(3).strikethrough(on)
                            if let q = item.quantity { Text(q).font(.caption2).foregroundStyle(.secondary) }
                            if let due = item.due { Text(Self.dueText(due)).font(.caption2).foregroundStyle(due < Date() ? .red : .secondary) }
                        }
                    }.padding(.vertical, 3)
                }
                .disabled(on)
                .accessibilityLabel("סמן \(item.title) כבוצע")
            }
        }
        .navigationTitle(title)
        .sensoryFeedback(.success, trigger: model.feedback)
        .animation(.snappy, value: ticking)
    }
    private func tick(_ item: WatchHousehold.Item) {
        ticking.insert(item.id)
        WKInterfaceDevice.current().play(.click)
        Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            model.tick(item); lastTicked = item; ticking.remove(item.id)
        }
    }
    static func dueText(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        let hasTime = cal.component(.hour, from: date) != 0 || cal.component(.minute, from: date) != 0
        let day = cal.isDateInToday(date) ? "היום" : cal.isDateInTomorrow(date) ? "מחר" : cal.isDateInYesterday(date) ? "אתמול"
            : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return hasTime ? "\(day) · \(time)" : day
    }
}

// MARK: - Health

private struct WatchHealthPage: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        NavigationStack {
            ScrollView {
                if let s = model.summary?.current() {
                    VStack(spacing: 14) {
                        calories(s)
                        if let h = model.household, let protein = h.protein, let target = h.proteinTarget, target > 0 {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text("חלבון").font(.footnote); Spacer(); Text("\(Int(protein))/\(Int(target)) ג׳").font(.footnote.monospacedDigit()) }
                                ProgressView(value: min(1, protein / target)).tint(.pink)
                            }
                        }
                        water(s)
                        meals
                        if let steps = s.steps { Label("\(Int(steps)) צעדים", systemImage: "figure.walk").font(.footnote).foregroundStyle(.secondary) }
                        Text("עודכן " + s.updatedAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.secondary)
                    }.padding(.horizontal, 4)
                } else { WatchWaiting() }
            }
            .refreshable { await model.refresh() }
            .navigationTitle("בריאות")
        }
    }
    private func calories(_ s: WatchSummary) -> some View {
        let remaining = s.kcalRemaining
        return HStack(spacing: 12) {
            ZStack {
                Circle().stroke(Color.orange.opacity(0.2), lineWidth: 8)
                Circle().trim(from: 0, to: s.kcalProgress).stroke(Color.orange, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                Image(systemName: "flame.fill").foregroundStyle(.orange)
            }.frame(width: 54, height: 54).environment(\.layoutDirection, .leftToRight)
            VStack(alignment: .leading, spacing: 2) {
                Text(Int(max(0, remaining ?? s.kcalConsumed)), format: .number).font(.title2.weight(.bold).monospacedDigit())
                Text(remaining == nil ? "קלוריות נאכלו" : (remaining! < 0 ? "מעל היעד" : "קלוריות נותרו")).font(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }
    private func water(_ s: WatchSummary) -> some View {
        let total = s.waterML + Double(model.pendingWater)
        return VStack(spacing: 8) {
            HStack {
                Image(systemName: "drop.fill").foregroundStyle(.blue)
                Text("\(Int(total)) מתוך \(Int(s.waterTarget)) מ״ל").font(.footnote.monospacedDigit())
                Spacer()
            }
            ProgressView(value: min(1, total / max(1, s.waterTarget))).tint(.blue)
            HStack(spacing: 6) {
                Button { model.addWater(250) } label: { Text("+250").font(.footnote.weight(.semibold)).frame(maxWidth: .infinity) }
                    .accessibilityLabel("הוספת 250 מ״ל")
                Button { model.addWater(500) } label: { Text("+500").font(.footnote.weight(.semibold)).frame(maxWidth: .infinity) }
                    .accessibilityLabel("הוספת 500 מ״ל")
            }
            .tint(.blue)
            .sensoryFeedback(.success, trigger: model.feedback)
        }
    }
    @ViewBuilder private var meals: some View {
        if let list = model.household?.meals {
            VStack(alignment: .leading, spacing: 6) {
                Text("מה אכלתי היום").font(.footnote.weight(.semibold))
                if list.isEmpty { Text("עוד לא נרשמו ארוחות").font(.caption2).foregroundStyle(.secondary) }
                ForEach(list) { meal in
                    HStack(alignment: .firstTextBaseline) {
                        Text(Self.kindName(meal.kind)).font(.caption2).foregroundStyle(.secondary).frame(width: 42, alignment: .leading)
                        Text(meal.name.isEmpty ? "ארוחה" : meal.name).font(.caption).lineLimit(2)
                        Spacer(minLength: 4)
                        Text("\(Int(meal.kcal))").font(.caption.monospacedDigit().weight(.semibold))
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    static func kindName(_ kind: String) -> String {
        switch kind { case "breakfast": "בוקר"; case "lunch": "צהריים"; case "dinner": "ערב"; default: "נשנוש" }
    }
}

// MARK: - Workouts

private struct WatchWorkoutsPage: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        NavigationStack {
            Group {
                if let workouts = model.household?.workouts {
                    List {
                        if let live = model.activeSession {
                            NavigationLink { WatchLiveWorkout(id: live.id) } label: {
                                Label { VStack(alignment: .leading) { Text("המשך אימון").font(.headline); Text(live.data["name"].stringValue ?? "").font(.caption2).foregroundStyle(.secondary).lineLimit(1) } }
                                    icon: { Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(.green) }
                            }.accessibilityIdentifier("watch-live-workout")
                        } else if !model.plans.isEmpty {
                            Section("התחלת אימון") {
                                ForEach(model.plans) { plan in
                                    Button { Task { if let row = await model.startWorkout(plan) { started = row.id } } } label: {
                                        Label(plan.data["name"].stringValue ?? "אימון", systemImage: "play.fill")
                                    }
                                }
                            }
                        }
                        if workouts.isEmpty { Text("עוד אין אימונים").foregroundStyle(.secondary) }
                        ForEach(workouts) { w in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    if w.active { Circle().fill(.green).frame(width: 7, height: 7) }
                                    Text(w.name).font(.headline).lineLimit(2)
                                }
                                Text(line(w)).font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 2)
                        }
                    }
                    .refreshable { await model.refresh() }
                } else { WatchWaiting() }
            }.navigationTitle("אימונים")
            .navigationDestination(item: $started) { WatchLiveWorkout(id: $0) }
        }
    }
    @State private var started: String?
    private func line(_ w: WatchHousehold.Workout) -> String {
        var parts: [String] = []
        if w.active { parts.append("פעיל עכשיו") } else if let date = Self.parse(w.date) { parts.append(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
        if let m = w.minutes { parts.append("\(m) דק׳") }
        if w.sets > 0 { parts.append("\(w.sets) סטים") }
        return parts.joined(separator: " · ")
    }
    private static func parse(_ key: String) -> Date? {
        FormatterCache.posix("yyyy-MM-dd").date(from: key)
    }
}

// MARK: - Live workout from the wrist

/// Ticks sets of the session the iPhone logger shows (the same row): works while Apple's Workout app records
/// the heart rate and calories; that workout is attached to this session on the iPhone afterwards.
private struct WatchLiveWorkout: View {
    @EnvironmentObject private var model: WatchModel
    let id: String
    @State private var saving = false
    @State private var restEnd: Date?
    @State private var editing: SetRef?

    struct SetRef: Identifiable, Hashable { let exercise: Int; let set: Int; var id: String { "\(exercise)-\(set)" } }
    private var row: HealthRow? { model.sessions.first { $0.id == id } }

    var body: some View {
        Group {
            if let row {
                List {
                    if let restEnd, restEnd > Date() {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            let left = max(0, Int(restEnd.timeIntervalSince(ctx.date).rounded()))
                            VStack(spacing: 4) {
                                Text("\(left / 60):\(String(format: "%02d", left % 60))").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(.orange)
                                HStack {
                                    Button("+15") { self.restEnd = restEnd.addingTimeInterval(15) }
                                    Button("דלג") { self.restEnd = nil }
                                }.font(.caption2)
                            }.frame(maxWidth: .infinity).accessibilityLabel("מנוחה, נשארו \(left) שניות")
                        }
                    }
                    let exercises = row.data["exercises"].arrayValue
                    ForEach(exercises.indices, id: \.self) { i in
                        let ex = exercises[i]
                        Section {
                            let sets = ex["performed"].arrayValue
                            ForEach(sets.indices, id: \.self) { j in
                                let s = sets[j], done = s["done"].boolValue == true
                                // The whole row ticks the set; swipe it to change reps and weight.
                                Button { toggle(row, exercise: i, set: j, done: !done) } label: {
                                    HStack {
                                        Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? .green : .secondary).font(.title3)
                                        Text("\(j + 1)").font(.caption2).foregroundStyle(.secondary)
                                        Text(setLine(s)).monospacedDigit().foregroundStyle(done ? .secondary : .primary)
                                        Spacer(minLength: 0)
                                    }.contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("watch-set-\(i)-\(j)")
                                .swipeActions { Button { editing = SetRef(exercise: i, set: j) } label: { Label("עריכה", systemImage: "pencil") }.tint(.blue) }
                            }
                        } header: {
                            Text(ex["name"].stringValue ?? "").lineLimit(2)
                        }
                    }
                    Section {
                        Button { finish(row) } label: { Label("סיום אימון", systemImage: "flag.checkered") }.tint(.green)
                    }
                }
                .disabled(saving)
                .sheet(item: $editing) { ref in WatchSetEditor(id: id, ref: ref) }
            } else { ProgressView() }
        }
        .navigationTitle(row?.data["name"].stringValue ?? "אימון")
        .task(id: id) {
            // Sets ticked on the iPhone show up here.
            while !Task.isCancelled {
                if !saving, editing == nil { _ = await model.latestWorkout(id) }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .task(id: restEnd) {
            guard let restEnd else { return }
            let wait = restEnd.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, self.restEnd == restEnd else { return }
            WKInterfaceDevice.current().play(.notification)
            self.restEnd = nil
        }
    }

    private func setLine(_ s: JSONValue) -> String {
        let reps = Int(s["reps"].doubleValue ?? 0), weight = s["weight"].doubleValue ?? 0
        return weight > 0 ? "\(reps) × \(weight.formatted(.number.precision(.fractionLength(0...1)))) ק״ג" : "\(reps) חזרות"
    }
    private func toggle(_ row: HealthRow, exercise: Int, set: Int, done: Bool) {
        guard let data = LiveWorkout.updatingSet(row.data, exercise: exercise, set: set, done: done) else { return }
        WKInterfaceDevice.current().play(.click)
        let ex = row.data["exercises"].arrayValue[exercise]
        if done, ex["supersetNext"].boolValue != true, let rest = ex["rest"].doubleValue, rest > 0 { restEnd = Date().addingTimeInterval(rest) }
        save(row, data)
    }
    private func finish(_ row: HealthRow) {
        save(row, LiveWorkout.finishing(row.data, at: Date())) { Task { await model.refresh() } }
    }
    private func save(_ row: HealthRow, _ data: JSONValue, then: (() -> Void)? = nil) {
        saving = true
        Task {
            if await model.saveWorkout(row, data: data) != nil { then?() } else { WKInterfaceDevice.current().play(.failure) }
            saving = false
        }
    }
}

/// Reps and weight of one set, turned with the Digital Crown.
private struct WatchSetEditor: View {
    @EnvironmentObject private var model: WatchModel
    @Environment(\.dismiss) private var dismiss
    let id: String
    let ref: WatchLiveWorkout.SetRef
    @State private var reps = 0.0
    @State private var weight = 0.0
    @State private var field = 0
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button("חזרות") { field = 0 }.tint(field == 0 ? .green : .gray)
                Button("ק״ג") { field = 1 }.tint(field == 1 ? .green : .gray)
            }.font(.caption2)
            Text(field == 0 ? "\(Int(reps))" : weight.formatted(.number.precision(.fractionLength(0...1))))
                .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                .focusable()
                .digitalCrownRotation(field == 0 ? $reps : $weight, from: 0, through: field == 0 ? 100 : 500, by: field == 0 ? 1 : 2.5, sensitivity: .medium)
            HStack {
                Button { adjust(-1) } label: { Image(systemName: "minus") }
                Button { adjust(1) } label: { Image(systemName: "plus") }
            }
            Button("שמירה") { save() }.tint(.green)
        }
        .onAppear {
            guard !loaded, let s = set else { return }
            reps = s["reps"].doubleValue ?? 0; weight = s["weight"].doubleValue ?? 0; loaded = true
        }
    }
    private var set: JSONValue? {
        guard let row = model.sessions.first(where: { $0.id == id }) else { return nil }
        let ex = row.data["exercises"].arrayValue
        guard ex.indices.contains(ref.exercise) else { return nil }
        let sets = ex[ref.exercise]["performed"].arrayValue
        return sets.indices.contains(ref.set) ? sets[ref.set] : nil
    }
    private func adjust(_ d: Double) {
        if field == 0 { reps = max(0, reps + d) } else { weight = max(0, weight + d * 2.5) }
    }
    private func save() {
        guard let row = model.sessions.first(where: { $0.id == id }),
              let data = LiveWorkout.updatingSet(row.data, exercise: ref.exercise, set: ref.set, reps: reps.rounded(), weight: weight) else { dismiss(); return }
        Task { _ = await model.saveWorkout(row, data: data); dismiss() }
    }
}
