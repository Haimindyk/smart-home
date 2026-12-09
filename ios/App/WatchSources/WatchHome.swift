import SwiftUI

/// Three pages, swiped sideways: the household lists (view, tick, add), health today (calories left, water, meals)
/// and workouts.
struct WatchHome: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        TabView {
            WatchListsPage().tag(0)
            WatchHealthPage().tag(1)
            WatchWorkoutsPage().tag(2)
        }
        .tabViewStyle(.page)
    }
}

/// Shown until the iPhone has sent its first update.
private struct WatchWaiting: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "iphone").font(.largeTitle).foregroundStyle(.secondary)
            Text("פתח את האפליקציה באייפון כדי לסנכרן").multilineTextAlignment(.center).font(.footnote)
        }.padding()
    }
}

// MARK: - Lists

private struct WatchListsPage: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        NavigationStack {
            Group {
                if let household = model.household {
                    List {
                        if household.sections.isEmpty { Text("אין רשימות").foregroundStyle(.secondary) }
                        ForEach(household.sections) { section in
                            NavigationLink(value: section.id) {
                                HStack {
                                    Text([section.emoji, section.name].compactMap { $0 }.joined(separator: " ")).lineLimit(2)
                                    Spacer()
                                    let count = model.openItems(in: section.id).count
                                    if count > 0 { Text("\(count)").font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                    .navigationDestination(for: String.self) { id in
                        if let section = household.sections.first(where: { $0.id == id }) { WatchSectionScreen(section: section) }
                    }
                } else { WatchWaiting() }
            }.navigationTitle("הבית")
        }
    }
}

private struct WatchSectionScreen: View {
    @EnvironmentObject private var model: WatchModel
    let section: WatchHousehold.Section
    @State private var draft = ""
    @State private var lastTicked: WatchHousehold.Item?
    var body: some View {
        List {
            // Dictation, scribble or the keyboard: the system text input on the watch.
            TextField(section.kind == "shopping" ? "מה לקנות?" : section.kind == "medical" ? "תור חדש" : "משימה חדשה", text: $draft)
                .onSubmit { model.add(draft, to: section.id); draft = "" }
            if let lastTicked {
                Button { model.undoTick(lastTicked); self.lastTicked = nil } label: { Label("ביטול: \(lastTicked.title)", systemImage: "arrow.uturn.backward") }
                    .font(.footnote).foregroundStyle(.orange)
            }
            let items = model.openItems(in: section.id)
            if items.isEmpty { Text(section.kind == "shopping" ? "הרשימה ריקה" : "הכול בוצע 🎉").foregroundStyle(.secondary) }
            ForEach(items) { item in
                Button { model.tick(item); lastTicked = item } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "circle").foregroundStyle(item.mine ? .orange : .secondary).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text([item.emoji, item.title].compactMap { $0 }.joined(separator: " ")).lineLimit(3)
                            if let q = item.quantity { Text(q).font(.caption2).foregroundStyle(.secondary) }
                            if let due = item.due { Text(dueText(due)).font(.caption2).foregroundStyle(due < Date() ? .red : .secondary) }
                        }
                    }
                }
                .accessibilityLabel("סמן \(item.title) כבוצע")
            }
        }
        .navigationTitle(section.name)
        .sensoryFeedback(.success, trigger: model.feedback)
    }
    private func dueText(_ date: Date) -> String {
        let cal = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        let hasTime = cal.component(.hour, from: date) != 0 || cal.component(.minute, from: date) != 0
        let day = cal.isDateInToday(date) ? "היום" : cal.isDateInTomorrow(date) ? "מחר" : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return hasTime ? "\(day) · \(time)" : day
    }
}

// MARK: - Health

private struct WatchHealthPage: View {
    @EnvironmentObject private var model: WatchModel
    var body: some View {
        NavigationStack {
            ScrollView {
                if let s = model.summary {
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
            }.navigationTitle("בריאות")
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
            Button { model.addWater(250) } label: { Label("250 מ״ל", systemImage: "plus") }.tint(.blue)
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
                } else { WatchWaiting() }
            }.navigationTitle("אימונים")
        }
    }
    private func line(_ w: WatchHousehold.Workout) -> String {
        var parts: [String] = []
        if w.active { parts.append("פעיל עכשיו") } else if let date = Self.parse(w.date) { parts.append(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
        if let m = w.minutes { parts.append("\(m) דק׳") }
        if w.sets > 0 { parts.append("\(w.sets) סטים") }
        return parts.joined(separator: " · ")
    }
    private static func parse(_ key: String) -> Date? {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"; return f.date(from: key)
    }
}
