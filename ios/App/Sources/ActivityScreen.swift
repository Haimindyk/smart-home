import SwiftUI
import WellnessCore

struct ActivityScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var nav: HealthNav
    @State private var privacy = false
    @State private var showRemoved = false
    @State private var toRemove: HealthRow?
    /// Apple Health workouts already in the log, newest first.
    private var imported: [HealthRow] {
        store.workouts.filter { $0.data["appleHealth"] != .null }.sorted { ($0.data["startedAt"].stringValue ?? "") > ($1.data["startedAt"].stringValue ?? "") }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("הפעילות שלך").font(.hb(.title, .bold))
                            Text("Apple Watch ו־iPhone").foregroundStyle(Color.wellnessSecondary)
                        }
                        Spacer()
                        Image(systemName: "heart.fill").foregroundStyle(.pink).font(.hb(.title)).padding(15).background(Color.pink.opacity(0.07), in: Circle())
                    }
                    if !store.health.available {
                        ContentUnavailableView("Apple Health לא זמין במכשיר הזה", systemImage: "heart.slash")
                    } else if !store.healthLoaded && !store.healthConnected {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("האימונים שלך, במקום אחד").sectionTitle()
                            Text("חבר את בריאות: אימונים חדשים ייכנסו ליומן לבד, ותקבל תובנות על שינה, דופק ופעילות. אפשר לכבות את הייבוא האוטומטי ולהסיר כל אימון.").foregroundStyle(Color.wellnessSecondary)
                            Button { Task { await store.readHealth() } } label: {
                                if store.busy { ProgressView().tint(Color.wellnessOnPrimary) } else { Label("חיבור ל־Apple Health", systemImage: "heart") }
                            }.buttonStyle(PrimaryButton()).disabled(store.busy)
                        }.wellnessCard()
                    } else {
                        TodayRings()
                        if let top = store.insights.first {
                            VStack(alignment: .leading, spacing: 8) {
                                InsightCard(insight: top)
                                Button { nav.tab = .insights } label: { Label("כל התובנות", systemImage: "sparkles").font(.hb(.subheadline, .semibold)).frame(maxWidth: .infinity, minHeight: 40) }
                                    .buttonStyle(.plain).foregroundStyle(Color.brandInk).accessibilityIdentifier("open-insights")
                            }
                        }
                        autoImportCard
                        if !imported.isEmpty {
                            HStack { Text("אימונים מ־Apple Health").sectionTitle(); Spacer(); refreshButton }
                            ForEach(imported.prefix(6)) { workout in
                                ImportedWorkoutRow(workout: workout)
                                    .contextMenu { Button(role: .destructive) { toRemove = workout } label: { Label("הסרה מהיומן", systemImage: "trash") } }
                            }
                        }
                        if store.autoImportWorkouts {
                            if !store.candidates.isEmpty {
                                DisclosureGroup(isExpanded: $showRemoved) { manualList.padding(.top, 8) } label: {
                                    Text("אימונים שלא ביומן (\(store.candidates.count))").font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk)
                                }.tint(Color.wellnessSecondary).padding(.horizontal, 4).accessibilityIdentifier("removed-workouts")
                            }
                        } else {
                            HStack { Text("אימונים לייבוא").sectionTitle(); Spacer(); if imported.isEmpty { refreshButton } }
                            if store.candidates.isEmpty {
                                ContentUnavailableView("אין אימונים חדשים לייבוא", systemImage: "checkmark.circle", description: Text("ייתכן שכל האימונים כבר יובאו, שאין נתונים או שלא ניתנה הרשאת קריאה בבריאות."))
                            } else { manualList }
                        }
                        HealthMetricsCards(metrics: store.dailyMetrics, zone: store.timeZone)
                    }
                    if let message = store.importMessage { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green).sensoryFeedback(.success, trigger: message) }
                    Button { privacy = true } label: { Text("מה נשמר בחשבון?").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
                }.padding(16)
            .contentMargins(.bottom, 110, for: .scrollContent)  // clear of the floating tab bar and add button
            }.wellnessScreen().safeAreaInset(edge: .top, spacing: 0) { HealthTabBar() }.toolbar(.hidden, for: .navigationBar).refreshable { await Task { await store.readHealth() }.value }
                // Connected once: read again by itself (and import new workouts), no need to press "connect" on every visit.
                .task { if store.healthConnected && !store.healthLoaded { await store.readHealth() } else { await store.autoImportIfNeeded() } }
                .sheet(isPresented: $privacy) { HealthPrivacySheet() }
                .confirmationDialog("להסיר את האימון מהיומן?", isPresented: Binding(get: { toRemove != nil }, set: { if !$0 { toRemove = nil } }), titleVisibility: .visible) {
                    Button("הסרה", role: .destructive) { if let row = toRemove { Task { _ = await store.removeImportedWorkout(row) } }; toRemove = nil }
                } message: { Text("האימון יישאר ב־Apple Health ולא ייובא שוב אוטומטית.") }
        }
    }
    private var refreshButton: some View {
        Button { Task { await store.readHealth() } } label: {
            if store.busy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
        }.disabled(store.busy).accessibilityLabel("רענון פעילות")
    }
    private var autoImportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { store.autoImportWorkouts }, set: { on in Task { await store.setAutoImportWorkouts(on) } })) {
                Label("ייבוא אוטומטי של אימונים", systemImage: "arrow.triangle.2.circlepath").font(.hb(.headline, .semibold))
            }.tint(Color.kindShopping).accessibilityIdentifier("auto-import-toggle")
            Text(store.autoImportWorkouts
                 ? "כל אימון חדש ב־Apple Health (מהשעון, מהטלפון או מאפליקציות אחרות) נכנס ליומן לבד כשהאפליקציה נפתחת. אימון שתסיר לא ייובא שוב."
                 : "כבוי: בוחרים ידנית אילו אימונים לייבא.")
                .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).fixedSize(horizontal: false, vertical: true)
        }.wellnessCard()
    }
    @ViewBuilder private var manualList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("בחר אימונים מה־30 ימים האחרונים").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
            ForEach(store.candidates) { workout in
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { if store.selection.contains(workout.id) { store.selection.remove(workout.id) } else { store.selection.insert(workout.id) } } } label: {
                    HStack(spacing: 14) {
                        Image(systemName: store.selection.contains(workout.id) ? "checkmark.circle.fill" : "circle").font(.hb(.title2)).foregroundStyle(store.selection.contains(workout.id) ? Color.wellnessInk : Color.wellnessSecondary).symbolEffect(.bounce, value: store.selection.contains(workout.id))
                        let style = WorkoutKind.style(Double(workout.activityType))
                        Image(systemName: style.symbol).font(.hb(.title3)).foregroundStyle(style.tint).frame(width: 30)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(workout.name).font(.hb(.headline, .semibold))
                            Text(workout.start, format: .dateTime.day().month(.abbreviated).hour().minute()).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                            HStack(spacing: 10) {
                                Text("\(Int((workout.duration / 60).rounded())) דק׳")
                                if let energy = workout.energyKcal { Text("\(Int(energy.rounded())) קק״ל") }
                                if let distance = workout.distanceMeters { Text("\(distance / 1000, specifier: "%.1f") ק״מ") }
                            }.font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                            Text(workout.sourceName).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.wellnessCard()
                }.buttonStyle(PressableStyle()).disabled(store.busy)
                    .sensoryFeedback(.selection, trigger: store.selection)
                    .accessibilityAddTraits(store.selection.contains(workout.id) ? [.isSelected] : [])
            }
            Button { Task { await store.importSelected() } } label: {
                if store.busy { ProgressView().tint(Color.wellnessOnPrimary) }
                else { Text(store.selection.isEmpty ? "בחר אימונים לייבוא" : "ייבוא \(store.selection.count) אימונים") }
            }.buttonStyle(PrimaryButton()).disabled(store.selection.isEmpty || store.busy)
        }
    }
}

/// Steps, active calories and exercise minutes as three rings, like the Activity app.
private struct TodayRings: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        let today = store.metricSeries("steps", days: 1).first?.value
        let key = HealthDaily.dayKey(Date(), calendar: store.insightCalendar)
        let metrics = store.dailyMetrics[key] ?? [:]
        let steps = store.activity(on: Date()).steps ?? today
        let kcal = store.activity(on: Date()).activeKcal ?? metrics["activeKcal"]
        let minutes = metrics["exerciseMinutes"]
        HStack(spacing: 10) {
            ring("צעדים", steps, goal: 10_000, unit: "", color: .orange, symbol: "figure.walk")
            ring("קלוריות פעילות", kcal, goal: 500, unit: "קק״ל", color: Color.fatCoral, symbol: "flame.fill")
            ring("דקות אימון", minutes, goal: 30, unit: "דק׳", color: Color.kindShopping, symbol: "figure.run")
        }.wellnessCard(padding: 14)
    }
    private func ring(_ title: String, _ value: Double?, goal: Double, unit: String, color: Color, symbol: String) -> some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(color.opacity(0.16), lineWidth: 9)
                Circle().trim(from: 0, to: min(1, (value ?? 0) / goal)).stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.6, dampingFraction: 0.8), value: value)
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(color)
            }.frame(width: 66, height: 66)
            Text(value.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—").font(.hb(.headline, .bold)).monospacedDigit()
            Text(title).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            .accessibilityLabel("\(title): \(value.map { Int($0.rounded()).description } ?? "אין נתון") \(unit) מתוך \(Int(goal))")
    }
}

/// An Apple Health workout in the log: type icon, when, and its numbers.
struct ImportedWorkoutRow: View {
    let workout: HealthRow
    var body: some View {
        let health = workout.data["appleHealth"]
        let style = WorkoutKind.style(health["activityType"].doubleValue)
        HStack(spacing: 12) {
            Image(systemName: style.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(style.tint).frame(width: 42, height: 42)
                .background(style.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(workout.data["name"].stringValue ?? "אימון").font(.hb(.headline, .semibold))
                Text(parts.joined(separator: " · ")).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let source = health["sourceName"].stringValue { Text(source).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary).lineLimit(1) }
        }.wellnessCard(padding: 12).accessibilityElement(children: .combine)
    }
    private var parts: [String] {
        let health = workout.data["appleHealth"]
        var out: [String] = []
        if let started = workout.data["startedAt"].stringValue.flatMap({ DateParsing.timestamp($0) }) { out.append(started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) }
        else if let date = workout.data["date"].stringValue { out.append(date) }
        if let seconds = health["durationSeconds"].doubleValue { out.append("\(Int((seconds / 60).rounded())) דק׳") }
        if let kcal = health["energyKcal"].doubleValue { out.append("\(Int(kcal.rounded())) קק״ל") }
        if let meters = health["distanceMeters"].doubleValue, meters > 0 { out.append(String(format: "%.1f ק״מ", meters / 1000)) }
        return out
    }
}

private struct HealthPrivacySheet: View {
    @Environment(\.dismiss) private var dismiss
    private func block(_ symbol: String, _ color: Color, _ title: String, _ paragraphs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(color).frame(width: 34, height: 34)
                    .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title).font(.hb(.headline, .semibold))
            }
            ForEach(paragraphs, id: \.self) { Text($0).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading).wellnessCard(padding: 16)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    block("icloud.and.arrow.up.fill", Color.proteinBlue, "אימונים",
                          ["סוג אימון, תאריך, משך, מקור הנתונים, מרחק וקלוריות כשיש נתונים. האימונים נשמרים בחשבון הקיים בשרת האפליקציה.",
                           "בייבוא אוטומטי (אפשר לכבות במסך הפעילות) כל אימון חדש נשמר כשהאפליקציה נפתחת. כשהוא כבוי, נשמרים רק אימונים שבחרת."])
                    block("chart.bar.fill", Color.carbsGold, "סיכומים יומיים", ["צעדים, שינה, דופק וכדומה נשמרים כסיכום אחד ליום, כדי שהמאמן יוכל להתייחס אליהם. התובנות מחושבות במכשיר."])
                    block("hand.raised.fill", Color.fatCoral, "בשליטתך",
                          ["האפליקציה לא כותבת לבריאות ולא קוראת ברקע: הייבוא קורה רק כשהיא פתוחה. אפשר לשנות הרשאות ביישום בריאות. ביטול הרשאה אינו מוחק אימונים שכבר ייבאת; אפשר להסיר כל אימון, ואימון שהוסר לא ייובא שוב.",
                           "מוצגים עד 500 אימונים מ־30 הימים האחרונים. הרשאת קריאה שנדחתה עשויה להיראות כמו רשימה ריקה — כך Apple מגינה על הפרטיות."])
                    Color.clear.frame(height: 20)
                }.padding(.horizontal, 16).padding(.top, 8)
            }.background(Color.wellnessCanvas.ignoresSafeArea()).navigationTitle("הנתונים שלך").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סגור") { dismiss() } } }
        }
    }
}


/// Today, last night and the last 7 days from Apple Health. The same summaries go to the coach when the diary is shared with it.
struct HealthMetricsCards: View {
    let metrics: [String: [String: Double]]
    let zone: TimeZone
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }
    private var today: [String: Double] { metrics[HealthDaily.dayKey(Date(), calendar: calendar)] ?? [:] }
    private var lastWeek: [[String: Double]] {
        (0..<7).compactMap { offset in calendar.date(byAdding: .day, value: -offset, to: Date()).flatMap { metrics[HealthDaily.dayKey($0, calendar: calendar)] } }
    }
    private func average(_ key: String) -> Double? {
        let values = lastWeek.compactMap { $0[key] }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
    private func hours(_ minutes: Double?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        return "\(Int(minutes) / 60):\(String(format: "%02d", Int(minutes) % 60))"
    }
    var body: some View {
        if metrics.isEmpty {
            Text("עוד אין נתוני בריאות יומיים. אחרי אישור קריאה ביישום בריאות (שינה, דופק ועוד) הם יופיעו כאן.").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).wellnessCard()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                card("היום", icon: "flame.fill", tint: .orange, rows: [
                    ("קלוריות פעילות", today["activeKcal"].map { "\(Int($0.rounded())) קק״ל" }),
                    ("דקות אימון", today["exerciseMinutes"].map { "\(Int($0.rounded())) דק׳" }),
                    ("מרחק הליכה וריצה", today["distanceKm"].map { String(format: "%.1f ק״מ", $0) }),
                    ("קומות", today["flightsClimbed"].map { "\(Int($0.rounded()))" }),
                ])
                card("הלילה", icon: "bed.double.fill", tint: .indigo, rows: [
                    ("שינה", hours(today["sleepMinutes"])),
                    ("עמוקה", hours(today["deepSleepMinutes"])),
                    ("REM", hours(today["remSleepMinutes"])),
                    ("ערות", today["awakeMinutes"].map { "\(Int($0.rounded())) דק׳" }),
                ])
                card("לב ונשימה", icon: "heart.fill", tint: .pink, rows: [
                    ("דופק במנוחה", today["restingHeartRate"].map { "\(Int($0.rounded())) פעימות" }),
                    ("דופק ממוצע", today["avgHeartRate"].map { "\(Int($0.rounded())) פעימות" }),
                    ("דופק מקסימלי", today["maxHeartRate"].map { "\(Int($0.rounded())) פעימות" }),
                    ("HRV", today["hrvMs"].map { "\(Int($0.rounded())) ms" }),
                    ("קצב נשימה", today["respiratoryRate"].map { String(format: "%.1f לדקה", $0) }),
                    ("חמצן בדם", today["oxygenSaturation"].map { "\(Int($0.rounded()))%" }),
                    ("VO₂max", today["vo2Max"].map { String(format: "%.1f", $0) }),
                ])
                card("ממוצע 7 ימים", icon: "chart.line.uptrend.xyaxis", tint: .green, rows: [
                    ("צעדים", average("steps").map { "\(Int($0.rounded()))" }),
                    ("שינה", hours(average("sleepMinutes"))),
                    ("דופק במנוחה", average("restingHeartRate").map { "\(Int($0.rounded())) פעימות" }),
                    ("HRV", average("hrvMs").map { "\(Int($0.rounded())) ms" }),
                ])
                Text("המאמן ב־AI מקבל את הסיכומים האלה (14 ימים) כשמשתפים איתו את היומן, כדי לתת תובנות על שינה, התאוששות ואימונים. זה לא אבחון רפואי.")
                    .font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
            }
        }
    }
    @ViewBuilder private func card(_ title: String, icon: String, tint: Color, rows: [(String, String?)]) -> some View {
        let shown = rows.compactMap { label, value in value.map { (label, $0) } }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: icon).font(.hb(.headline, .semibold)).foregroundStyle(tint)
                ForEach(shown.indices, id: \.self) { i in
                    HStack { Text(shown[i].0).foregroundStyle(Color.wellnessSecondary); Spacer(); Text(shown[i].1).font(.hb(.body, .semibold)).monospacedDigit() }.font(.hb(.subheadline))
                }
            }.wellnessCard().accessibilityElement(children: .combine)
        }
    }
}
