import SwiftUI
import Charts
import WellnessCore

/// Weight trend and the last seven days of calories, mirroring the web app's progress tab.
struct ProgressScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var addingWeight = false
    @State private var addingMeasurements = false
    @State private var measureKind = "waist"
    @State private var applyingTarget = false
    @AppStorage("expenditureCheckInSkipped") private var checkInSkipped = ""
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = store.timeZone; return c }
    private func parse(_ key: String?) -> Date? {
        guard let key else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = store.timeZone; f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }
    private var weights: [(date: Date, kg: Double)] {
        store.weightLogs.compactMap { row in
            guard let date = parse(row.data["date"].stringValue), let kg = row.data["weight"].doubleValue else { return nil }
            return (date, kg)
        }.sorted { $0.date < $1.date }.suffix(60).map { $0 }
    }
    private var week: [(date: Date, kcal: Double)] {
        let end = calendar.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: end) else { return nil }
            let key = AppStore.dateKey(day, zone: store.timeZone)
            return (day, nutrientTotal(meals: store.meals.filter { $0.data["date"].stringValue == key }, nutrient: "kcal"))
        }
    }
    private var target: Double? { store.goal["kcal"].doubleValue }
    private var loggedDays: Int { week.filter { $0.kcal > 0 }.count }
    private var average: Double { let logged = week.filter { $0.kcal > 0 }; return logged.isEmpty ? 0 : logged.reduce(0) { $0 + $1.kcal } / Double(logged.count) }
    private var delta: Double? { guard let first = weights.first?.kg, let last = weights.last?.kg, weights.count > 1 else { return nil }; return last - first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("ההתקדמות שלך").font(.hb(.title, .bold))
                        Spacer()
                        if store.loggingStreak > 0 {
                            Label(store.loggingStreak == 1 ? "יום ראשון ברצף" : store.loggingStreak == 2 ? "יומיים ברצף" : "\(store.loggingStreak) ימים ברצף", systemImage: "flame.fill").font(.hb(.subheadline, .bold)).foregroundStyle(Color.kcalAmberText)
                                .padding(.horizontal, 12).padding(.vertical, 6).background(Color.kcalAmber.opacity(0.15), in: Capsule())
                                .accessibilityLabel("רצף תיעוד: \(store.loggingStreak) ימים")
                        }
                    }
                    HStack(spacing: 12) {
                        stat("ממוצע יומי", average > 0 ? "\(Int(average.rounded()))" : "—", "קק״ל", .kcalAmberText)
                        stat("ימים עם תיעוד", "\(loggedDays)", "מתוך 7", .proteinBlueText)
                        stat("משקל", store.latestWeight.map { String(format: "%.1f", $0) } ?? "—", "ק״ג", .fatCoralText)
                    }
                    card("קלוריות ב־7 הימים האחרונים") {
                        Chart {
                            ForEach(week, id: \.date) { day in
                                BarMark(x: .value("יום", day.date, unit: .day), y: .value("קק״ל", day.kcal))
                                    .foregroundStyle(day.kcal > (target ?? .infinity) ? Color.carbsGold : Color.kcalAmber).cornerRadius(6)
                            }
                            if let target { RuleMark(y: .value("יעד", target)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4])).foregroundStyle(Color.wellnessSecondary)
                                .annotation(position: .bottom, alignment: .leading) { Text("יעד \(Int(target))").font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary) } }
                        }
                        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                        .frame(height: 180)
                    }
                    card("משקל", action: ("הוספת שקילה", { addingWeight = true })) {
                        if weights.count < 2 {
                            ContentUnavailableView("עוד אין מספיק נתונים", systemImage: "scalemass", description: Text("הוסף שקילה בכפתור + כדי לראות מגמה."))
                                .frame(height: 180)
                        } else {
                            if let delta { Text(String(format: "%+.1f ק״ג מאז %@", delta, weights.first!.date.formatted(.dateTime.day().month(.abbreviated)))).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary) }
                            if let latest = trend.last?.kg { Text(String(format: "משקל מגמה: %.1f ק״ג (הקו המקווקו מחליק תנודות יומיות של מים ומלח)", latest)).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).environment(\.layoutDirection, .rightToLeft) }
                            let low = (weights.map(\.kg).min() ?? 0) - 1, high = (weights.map(\.kg).max() ?? 0) + 1
                            Chart(weights, id: \.date) { point in
                                AreaMark(x: .value("תאריך", point.date), yStart: .value("בסיס", low), yEnd: .value("ק״ג", point.kg)).foregroundStyle(LinearGradient(colors: [Color.fatCoral.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom)).interpolationMethod(.catmullRom)
                                LineMark(x: .value("תאריך", point.date), y: .value("ק״ג", point.kg), series: .value("סדרה", "משקל")).foregroundStyle(Color.fatCoral).interpolationMethod(.catmullRom).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                PointMark(x: .value("תאריך", point.date), y: .value("ק״ג", point.kg)).foregroundStyle(Color.fatCoral.opacity(0.5)).symbolSize(25)
                                if let t = trendByDate[point.date] {
                                    LineMark(x: .value("תאריך", point.date), y: .value("ק״ג", t), series: .value("סדרה", "מגמה")).foregroundStyle(Color.wellnessInk).lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                }
                            }
                            .chartYScale(domain: low...high).frame(height: 180)
                        }
                    }
                    expenditureCard
                    muscleVolumeCard
                    recoveryCard
                    measurementsCard
                    ProgressPhotosCard()
                }.padding(16).padding(.bottom, 110)  // clear of the floating tab bar and add button
            }.wellnessScreen().safeAreaInset(edge: .top, spacing: 0) { HealthTabBar() }.toolbar(.hidden, for: .navigationBar).refreshable { await Task { await store.refresh() }.value }
            .sheet(isPresented: $addingWeight) { WeightSheet().presentationDetents([.medium]) }
            .sheet(isPresented: $addingMeasurements) { MeasurementsSheet(date: store.dateKey).presentationDetents([.large]) }
        }
    }
    private var trend: [(date: String, kg: Double)] {
        Expenditure.trend(store.weightLogs.compactMap { r in r.data["date"].stringValue.flatMap { d in r.data["weight"].doubleValue.map { (date: d, kg: $0) } } })
    }
    private var trendByDate: [Date: Double] {
        Dictionary(trend.compactMap { p in parse(p.date).map { ($0, p.kg) } }, uniquingKeysWith: { a, _ in a })
    }
    /// Measured expenditure (intake vs weight trend), like adaptive coaching apps: suggests a calorie target from real data.
    private var expenditureCard: some View {
        card("חילוף החומרים שלך") {
            Group {
                switch store.expenditureEstimate() {
                case .collecting(let days, let weighIns, let neededDays, let neededWeighIns):
                    VStack(alignment: .leading, spacing: 10) {
                        Text("אוספים נתונים כדי למדוד כמה אתה באמת שורף, לפי מה שאכלת ואיך המשקל זז. אחרי כן היעד יתאים את עצמו אליך.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                        progressRow("ימים עם תיעוד מלא (28 האחרונים)", days, neededDays)
                        progressRow("שקילות", weighIns, neededWeighIns)
                    }
                case .ready(let e):
                    let current = Int(store.goal["kcal"].doubleValue ?? 0)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(e.tdee)").font(.hb(.largeTitle, .heavy)).monospacedDigit().foregroundStyle(Color.kcalAmberText)
                            Text("קק״ל ביום").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                        }
                        Text(String(format: "ממוצע אכילה %d קק״ל · מגמת משקל %+.2f ק״ג בשבוע · %d ימים, %d שקילות", e.averageIntake, e.weeklyChange, e.loggedDays, e.weighIns)).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                        ProgressView(value: e.confidence) { Text("דיוק המדידה: \(Int((e.confidence * 100).rounded()))%").font(.hb(.caption)) }.tint(Color.wellnessPrimary)
                        let today = AppStore.dateKey(Date(), zone: store.timeZone)
                        // Weekly check-in: part of the way, once a week, and it can be declined for the week.
                        let skipped = (Expenditure.daysBetween(checkInSkipped, today) ?? 99) < 7
                        if current > 0, !skipped, let next = Expenditure.checkIn(current: current, suggested: e.suggestedKcal, lastChange: store.goal["date"].stringValue, today: today) {
                            Text("צ׳ק־אין שבועי: הנתונים מצביעים על יעד של \(e.suggestedKcal) קק״ל. כדי שהתוכנית תישאר יציבה מזיזים חלק מהדרך השבוע: \(current) ← \(next).").font(.hb(.subheadline))
                            HStack(spacing: 10) {
                                Button {
                                    applyingTarget = true
                                    Task { _ = await store.applyCalorieTarget(next); applyingTarget = false }
                                } label: { Text("עדכון ל־\(next)").frame(maxWidth: .infinity) }
                                    .buttonStyle(PrimaryButton()).disabled(applyingTarget)
                                Button("להשאיר השבוע") { checkInSkipped = today }.font(.hb(.subheadline, .semibold)).buttonStyle(.borderless)
                            }
                        } else if current > 0, abs(e.suggestedKcal - current) >= 50 {
                            Text("הנתונים מצביעים על יעד של \(e.suggestedKcal) קק״ל. הצ׳ק־אין הבא יוצע בעוד כמה ימים, כשיהיה שבוע מאז השינוי האחרון.").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                        } else if current > 0 {
                            Label("היעד שלך תואם את הנתונים. ממשיכים ככה.", systemImage: "checkmark.seal.fill").font(.hb(.subheadline)).foregroundStyle(Color.proteinBlueText)
                        }
                    }
                }
            }.environment(\.layoutDirection, .rightToLeft)
        }
    }
    /// Completed sets per muscle in the last 7 days. About 10-20 hard sets a week per muscle is the range most
    /// hypertrophy research supports; fewer than 10 is shown as low.
    private var weeklySets: [(key: String, sets: Int)] {
        let start = AppStore.dateKey(calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: Date())) ?? Date(), zone: store.timeZone)
        var counts: [String: Int] = [:]
        for session in store.workouts where (session.data["date"].stringValue ?? "") >= start && session.data["status"].stringValue != "cancelled" {
            for e in session.data["exercises"].arrayValue {
                let raw = e["muscle"].stringValue ?? ""
                guard let muscle = ExerciseCatalog.all.first(where: { $0.id == e["catalogId"].stringValue })?.muscle
                        ?? (ExerciseCatalog.muscleLabels[raw] != nil ? raw : ExerciseCatalog.muscleLabels.first { $0.value == raw }?.key) else { continue }
                counts[muscle, default: 0] += e["performed"].arrayValue.filter { $0["done"].boolValue == true }.count
            }
        }
        return ExerciseCatalog.muscleOrder.compactMap { key in counts[key].map { (key, $0) } }.filter { $0.sets > 0 }
    }
    private var muscleVolumeCard: some View {
        card("סטים לכל שריר ב־7 הימים האחרונים") {
            let rows = weeklySets
            VStack(alignment: .leading, spacing: 8) {
                if rows.isEmpty {
                    Text("אחרי אימון ראשון השבוע תראה כאן כמה סטים קיבל כל שריר.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                } else {
                    ForEach(rows, id: \.key) { row in
                        HStack(spacing: 10) {
                            Text(ExerciseCatalog.muscleLabels[row.key] ?? row.key).font(.hb(.subheadline)).frame(width: 84, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.wellnessChip)
                                    Capsule().fill(row.sets < 10 ? Color.kcalAmber : row.sets > 20 ? Color.fatCoral : Color.proteinBlue)
                                        .frame(width: geo.size.width * min(1, Double(row.sets) / 24))
                                }
                            }.frame(height: 12)
                            Text("\(row.sets)").font(.hb(.subheadline, .bold)).monospacedDigit().frame(width: 28, alignment: .trailing)
                        }.accessibilityElement(children: .combine).accessibilityLabel("\(ExerciseCatalog.muscleLabels[row.key] ?? row.key): \(row.sets) סטים")
                    }
                    Text("טווח מומלץ לבניית שריר: 10–20 סטים בשבוע לכל שריר. כתום = מעט, כחול = בטווח, אדום = הרבה.").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                }
            }.environment(\.layoutDirection, .rightToLeft)
        }
    }
    /// How recovered each muscle trained in the last 5 days is (like Fitbod's recovery map), from done sets.
    private var recovery: [TrainingInsights.Recovery] {
        let since = Date().addingTimeInterval(-5 * 86_400)
        var trained: [TrainingInsights.Trained] = []
        for session in store.workouts where session.data["status"].stringValue != "cancelled" {
            guard let end = LiveWorkout.parse(session.data["endedAt"].stringValue) ?? LiveWorkout.parse(session.data["startedAt"].stringValue), end >= since else { continue }
            for e in session.data["exercises"].arrayValue {
                let raw = e["muscle"].stringValue ?? ""
                guard let muscle = ExerciseCatalog.all.first(where: { $0.id == e["catalogId"].stringValue })?.muscle
                        ?? (ExerciseCatalog.muscleLabels[raw] != nil ? raw : ExerciseCatalog.muscleLabels.first { $0.value == raw }?.key) else { continue }
                let sets = e["performed"].arrayValue.filter { $0["done"].boolValue == true }.count
                if sets > 0 { trained.append(.init(muscle: muscle, end: end, sets: sets)) }
            }
        }
        return TrainingInsights.recovery(trained)
    }
    private var recoveryCard: some View {
        card("התאוששות שרירים") {
            let rows = recovery
            VStack(alignment: .leading, spacing: 8) {
                if rows.isEmpty {
                    Text("כל השרירים מוכנים. אחרי אימון תראה כאן מתי כל שריר מוכן שוב לעבודה קשה.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                } else {
                    ForEach(rows, id: \.muscle) { row in
                        HStack(spacing: 10) {
                            Text(ExerciseCatalog.muscleLabels[row.muscle] ?? row.muscle).font(.hb(.subheadline)).frame(width: 84, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.wellnessChip)
                                    Capsule().fill(row.ready >= 1 ? Color.proteinBlue : row.ready >= 0.6 ? Color.kcalAmber : Color.fatCoral)
                                        .frame(width: geo.size.width * max(0.04, row.ready))
                                }
                            }.frame(height: 12)
                            Text(recoveryText(row)).font(.hb(.caption, .bold)).monospacedDigit().frame(width: 72, alignment: .trailing)
                        }.accessibilityElement(children: .combine).accessibilityLabel("\(ExerciseCatalog.muscleLabels[row.muscle] ?? row.muscle): \(recoveryText(row))")
                    }
                    Text("הערכה לפי מספר הסטים והזמן שעבר: שריר שעבד קשה צריך 2–3 ימים. כחול = מוכן.").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                }
            }.environment(\.layoutDirection, .rightToLeft)
        }
    }
    private func recoveryText(_ row: TrainingInsights.Recovery) -> String {
        if row.ready >= 1 { return "מוכן" }
        let hours = Int(ceil(row.readyAt.timeIntervalSinceNow / 3600))
        let days = Int((Double(hours) / 24).rounded())
        return hours >= 24 ? (days == 1 ? "עוד יום" : days == 2 ? "עוד יומיים" : "עוד \(days) ימים") : "עוד \(max(1, hours)) ש׳"
    }
    private func progressRow(_ title: String, _ value: Int, _ needed: Int) -> some View {
        ProgressView(value: Double(min(value, needed)), total: Double(needed)) {
            HStack { Text(title); Spacer(); Text("\(min(value, needed))/\(needed)").monospacedDigit() }.font(.hb(.caption))
        }.tint(Color.kcalAmber)
    }
    private func value(_ row: HealthRow, _ key: String) -> Double? { row.data[key].doubleValue }
    private var measurementRows: [(date: Date, row: HealthRow)] {
        store.bodyMeasurements.compactMap { row in parse(row.data["date"].stringValue).map { ($0, row) } }.sorted { $0.date < $1.date }
    }
    /// Latest value of each measurement and its change since the first time it was measured.
    private var measurementSummary: [(key: String, title: String, unit: String, latest: Double, change: Double?)] {
        AppStore.measurementKinds.compactMap { kind in
            let points = measurementRows.compactMap { value($0.row, kind.key) }
            guard let last = points.last else { return nil }
            return (kind.key, kind.title, kind.unit, last, points.count > 1 ? last - points[0] : nil)
        }
    }
    private var measureSeries: [(date: Date, value: Double)] { measurementRows.compactMap { p in value(p.row, measureKind).map { (p.date, $0) } }.suffix(60).map { $0 } }
    private var measurementsCard: some View {
        card("מדידות גוף", action: ("הוספת מדידות", { addingMeasurements = true })) {
            if measurementSummary.isEmpty {
                ContentUnavailableView("עוד אין מדידות", systemImage: "ruler", description: Text("מדוד בטן, חזה, ירכיים ועוד, כדי לראות שינוי גם כשהמשקל לא זז."))
                    .frame(height: 170)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(measurementSummary, id: \.key) { item in
                        Button { measureKind = item.key } label: {
                            VStack(spacing: 3) {
                                Text(String(format: "%.1f", item.latest)).font(.hb(.headline, .heavy)).monospacedDigit().foregroundStyle(Color.wellnessInk)
                                Text("\(item.title) · \(item.unit)").font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
                                if let change = item.change { Text(String(format: "%+.1f", change)).font(.hb(.caption2, .bold)).monospacedDigit().foregroundStyle(change <= 0 ? Color.proteinBlueText : Color.fatCoralText) }
                            }.frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(measureKind == item.key ? Color.wellnessChip : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }.buttonStyle(.plain).accessibilityAddTraits(measureKind == item.key ? [.isSelected] : [])
                    }
                }.environment(\.layoutDirection, .rightToLeft)
                if measureSeries.count > 1 {
                    let low = (measureSeries.map(\.value).min() ?? 0) - 1, high = (measureSeries.map(\.value).max() ?? 0) + 1
                    Chart(measureSeries, id: \.date) { point in
                        LineMark(x: .value("תאריך", point.date), y: .value("ערך", point.value)).foregroundStyle(Color.proteinBlue).interpolationMethod(.catmullRom).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                        PointMark(x: .value("תאריך", point.date), y: .value("ערך", point.value)).foregroundStyle(Color.proteinBlue)
                    }.chartYScale(domain: low...high).frame(height: 160)
                }
                if let last = measurementRows.last {
                    HStack {
                        Text("מדידה אחרונה: \(last.date.formatted(.dateTime.day().month(.abbreviated)))").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                        Spacer()
                        Button("מחיקה", role: .destructive) { Task { await store.deleteMeasurement(last.row) } }.font(.hb(.caption))
                    }.environment(\.layoutDirection, .rightToLeft)
                }
            }
        }.onAppear { if let first = measurementSummary.first, !measurementSummary.contains(where: { $0.key == measureKind }) { measureKind = first.key } }
    }
    private func stat(_ title: String, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.hb(.title2, .heavy)).monospacedDigit().foregroundStyle(color)
            Text(unit).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
            Text(title).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 4)
            .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.wellnessHairline))
            .accessibilityElement(children: .combine)
    }
    private func card<Content: View>(_ title: String, action: (label: String, run: () -> Void)? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).sectionTitle()
                Spacer()
                if let action {
                    Button(action: action.run) { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Color.wellnessPrimary) }
                        .accessibilityLabel(action.label)
                }
            }
            content().environment(\.layoutDirection, .leftToRight)
        }.frame(maxWidth: .infinity, alignment: .leading).wellnessCard()
    }
}

/// Quick weigh-in from the progress screen (a second one on the same day replaces the first).
private struct WeightSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        // The field starts empty (the last weight is only a hint), so typing never lands after an old value.
        VStack(alignment: .leading, spacing: 16) {
            Text("שקילה של היום").font(.hb(.title3, .bold))
            TextField(store.latestWeight.map { "קודם: \(String(format: "%.1f", $0)) ק״ג" } ?? "משקל בק״ג", text: $text)
                .keyboardType(.decimalPad).focused($focused).font(.hb(.title2, .bold)).monospacedDigit()
                .decimalInput($text, integer: 3, fraction: 1)
                .padding(14).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("weight-input")
            Button {
                guard let kg = Double(text.replacingOccurrences(of: ",", with: ".")) else { return }
                Task { if await store.logWeight(kg) { dismiss() } }
            } label: { Text("שמירה").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(Double(text.replacingOccurrences(of: ",", with: ".")) == nil)
            Spacer(minLength: 0)
        }.padding(20).onAppear { focused = true }
    }
}

/// Body measurements for one day; empty fields are left as they were.
private struct MeasurementsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let date: String
    @State private var values: [String: String] = [:]
    @State private var saving = false
    private func number(_ key: String) -> Double? { values[key].flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } }
    private var filled: [String: Double] { Dictionary(uniqueKeysWithValues: AppStore.measurementKinds.compactMap { k in number(k.key).map { (k.key, $0) } }) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AppStore.measurementKinds, id: \.key) { kind in
                        HStack {
                            Text(kind.title).font(.hb(.body))
                            Spacer()
                            TextField("—", text: Binding(get: { values[kind.key] ?? "" }, set: { values[kind.key] = $0 }))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 90)
                                .decimalInput(Binding(get: { values[kind.key] ?? "" }, set: { values[kind.key] = $0 }), integer: 3, fraction: 1)
                            Text(kind.unit).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).frame(width: 34, alignment: .leading)
                        }
                    }
                } footer: {
                    Text("מודדים בבוקר, לפני אוכל, עם סרט מדידה צמוד אך לא לוחץ: בטן בגובה הטבור, חזה בקו הפטמות, ירכיים/אגן בנקודה הרחבה, זרוע וירך באמצע. אפשר למלא רק חלק.").font(.hb(.caption))
                }
            }
            .navigationTitle("מדידות גוף").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("שמירה") {
                        saving = true
                        Task { if await store.saveMeasurements(date: date, values: filled) { dismiss() }; saving = false }
                    }.disabled(filled.isEmpty || saving)
                }
            }
            .onAppear {
                // Today's measurements (if any) are shown so they can be corrected.
                if let today = store.bodyMeasurements.first(where: { $0.data["date"].stringValue == date }) {
                    for kind in AppStore.measurementKinds { if let v = today.data[kind.key].doubleValue { values[kind.key] = String(format: "%.1f", v) } }
                }
            }
        }
    }
}
