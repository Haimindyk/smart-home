import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct KHWidgetBundle: WidgetBundle {
    var body: some Widget {
        TasksWidget()
        ShoppingWidget()
        NutritionWidget()
        WorkoutLiveActivity()
    }
}

// MARK: - Shared look

private extension Color {
    static let khAccent = Color(red: 0.482, green: 0.380, blue: 0.910)
    static let khBlue = Color(red: 0.25, green: 0.47, blue: 0.95)
    static let khAmber = Color(red: 0.96, green: 0.62, blue: 0.13)
    static let khGreen = Color(red: 0.16, green: 0.62, blue: 0.42)
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: .preview) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? .preview : (WidgetStore.load() ?? .signedOut)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // The app reloads the widgets whenever its data changes; the midnight entry only rolls "today" over.
        let entry = SnapshotEntry(date: Date(), snapshot: WidgetStore.load() ?? .signedOut)
        let midnight = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 1), matchingPolicy: .nextTime) ?? Date().addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(midnight)))
    }
}

private struct SignedOutView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "house.fill").font(.title2).foregroundStyle(Color.khAccent)
            Text("פתח את K&H כדי להתחבר").font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Tasks

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.tasksKind, provider: SnapshotProvider()) { entry in
            TasksWidgetView(entry: entry)
                .environment(\.layoutDirection, .rightToLeft)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "khome://home"))
        }
        .configurationDisplayName("המשימות שלי")
        .description("המשימות הפתוחות שלך, עם סימון \"בוצע\" ישר מהמסך.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

struct TasksWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family
    private var snapshot: WidgetSnapshot { entry.snapshot }
    private var limit: Int { switch family { case .systemSmall: 3; case .systemMedium: 3; case .systemLarge: 8; default: 1 } }

    var body: some View {
        if !snapshot.signedIn { SignedOutView() }
        else {
            switch family {
            case .accessoryInline:
                Text(snapshot.tasks.first.map { "☐ \($0.display)" } ?? "אין משימות פתוחות")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Text("משימות · \(snapshot.openCount)").font(.caption2.weight(.semibold))
                    ForEach(snapshot.tasks.prefix(2)) { Text($0.display).font(.caption).lineLimit(1) }
                    if snapshot.tasks.isEmpty { Text("הכול בוצע 🎉").font(.caption) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            default:
                list
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 8) {
            HStack {
                Label("המשימות שלי", systemImage: "checklist").font(.caption.weight(.bold)).foregroundStyle(Color.khAccent)
                Spacer()
                if snapshot.openCount > 0 { Text("\(snapshot.openCount)").font(.caption.weight(.bold)).foregroundStyle(.secondary) }
            }
            if snapshot.tasks.isEmpty {
                Spacer()
                Text("אין משימות פתוחות 🎉").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(snapshot.tasks.prefix(limit)) { task in row(task) }
                Spacer(minLength: 0)
            }
        }
    }

    private func row(_ task: WidgetTask) -> some View {
        HStack(spacing: 8) {
            Button(intent: CompleteTaskIntent(taskID: task.id)) {
                Image(systemName: "circle").font(.body).foregroundStyle(Color.khAccent)
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 0) {
                Text(task.display).font(family == .systemSmall ? .caption : .subheadline).lineLimit(1)
                if family != .systemSmall, let due = task.due {
                    Text(due, format: .dateTime.day().month().hour().minute())
                        .font(.caption2).foregroundStyle(due < Date() ? Color.khAccent : .secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Shopping

/// A shopping list the widget can be set to (from the lists the app last published).
struct ShoppingListEntity: AppEntity {
    let id: String
    let name: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "רשימת קניות" }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static var defaultQuery = ShoppingListQuery()
}
struct ShoppingListQuery: EntityQuery {
    private var all: [ShoppingListEntity] { (WidgetStore.load()?.shoppingLists ?? []).map { ShoppingListEntity(id: $0.id, name: $0.name) } }
    func entities(for identifiers: [String]) async throws -> [ShoppingListEntity] { all.filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [ShoppingListEntity] { all }
    func defaultResult() async -> ShoppingListEntity? { nil }
}
struct ShoppingListIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "רשימת קניות"
    static var description = IntentDescription("איזו רשימה הווידג׳ט מציג. בלי בחירה: הראשונה שיש בה מה לקנות.")
    @Parameter(title: "רשימה") var list: ShoppingListEntity?
    init() {}
}
struct ShoppingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let listID: String?
}
struct ShoppingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShoppingEntry { ShoppingEntry(date: Date(), snapshot: .preview, listID: nil) }
    func snapshot(for configuration: ShoppingListIntent, in context: Context) async -> ShoppingEntry {
        ShoppingEntry(date: Date(), snapshot: context.isPreview ? .preview : (WidgetStore.load() ?? .signedOut), listID: configuration.list?.id)
    }
    func timeline(for configuration: ShoppingListIntent, in context: Context) async -> Timeline<ShoppingEntry> {
        Timeline(entries: [ShoppingEntry(date: Date(), snapshot: WidgetStore.load() ?? .signedOut, listID: configuration.list?.id)], policy: .never)
    }
}

struct ShoppingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetShared.shoppingKind, intent: ShoppingListIntent.self, provider: ShoppingProvider()) { entry in
            let list = entry.snapshot.shoppingList(id: entry.listID)
            ShoppingWidgetView(signedIn: entry.snapshot.signedIn, list: list)
                .environment(\.layoutDirection, .rightToLeft)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: list.map { $0.id.isEmpty ? "khome://home" : "khome://shopping/\($0.id)" } ?? "khome://home"))
        }
        .configurationDisplayName("רשימת קניות")
        .description("מה צריך לקנות, עם סימון \"נקנה\" ישר מהמסך.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

struct ShoppingWidgetView: View {
    let signedIn: Bool
    let list: WidgetShoppingList?
    @Environment(\.widgetFamily) private var family
    private var items: [WidgetTask] { list?.items ?? [] }
    private var count: Int { list?.count ?? items.count }
    private var title: String { list?.name ?? "קניות" }

    var body: some View {
        if !signedIn { SignedOutView() }
        else {
            switch family {
            case .accessoryInline:
                Text(count == 0 ? "🛒 הרשימה ריקה" : "🛒 \(count) לקנות: \(items.prefix(2).map(\.title).joined(separator: ", "))")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Text("🛒 \(title) · \(count)").font(.caption2.weight(.semibold))
                    if items.isEmpty { Text("הרשימה ריקה").font(.caption) }
                    else { Text(items.prefix(4).map(\.title).joined(separator: ", ")).font(.caption).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            case .systemMedium:
                VStack(alignment: .leading, spacing: 6) {
                    header
                    if items.isEmpty { empty } else {
                        // Two columns: a whole short list fits at a glance.
                        let shown = Array(items.prefix(8))
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) { ForEach(shown.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)) { row($0) } }
                            VStack(alignment: .leading, spacing: 5) { ForEach(shown.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)) { row($0) } }
                        }
                        Spacer(minLength: 0)
                    }
                }
            default:
                VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 7) {
                    header
                    if items.isEmpty { empty } else {
                        ForEach(items.prefix(family == .systemSmall ? 4 : 11)) { row($0) }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Label(title, systemImage: "cart.fill").font(.caption.weight(.bold)).foregroundStyle(Color.khGreen).lineLimit(1)
            Spacer()
            if count > 0 { Text("\(count)").font(.caption.weight(.bold)).foregroundStyle(.secondary) }
        }
    }
    private var empty: some View {
        VStack { Spacer(); Text("הרשימה ריקה 🎉").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity); Spacer() }
    }
    private func row(_ item: WidgetTask) -> some View {
        HStack(spacing: 6) {
            Button(intent: CompleteTaskIntent(taskID: item.id)) {
                Image(systemName: "circle").font(.body).foregroundStyle(Color.khGreen)
            }.buttonStyle(.plain).accessibilityLabel("סימון \(item.title) כנקנה")
            Text(item.display).font(family == .systemSmall ? .caption : .subheadline).lineLimit(1)
            if family == .systemLarge, let detail = item.detail { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Nutrition

struct NutritionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.nutritionKind, provider: SnapshotProvider()) { entry in
            NutritionWidgetView(entry: entry)
                .environment(\.layoutDirection, .rightToLeft)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "khome://health"))
        }
        .configurationDisplayName("תזונה היום")
        .description("כמה קלוריות וחלבון נשארו להיום.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct NutritionWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family
    private var s: WidgetSnapshot { entry.snapshot }
    /// The numbers are for the day they were published; after midnight, until the app runs again, today starts at zero.
    private var isToday: Bool {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return s.date == f.string(from: entry.date)
    }
    private var kcal: Double { isToday ? s.kcal : 0 }
    private var protein: Double { isToday ? s.protein : 0 }
    private var progress: Double { guard let t = s.kcalTarget, t > 0 else { return 0 }; return min(1, kcal / t) }
    private var left: Int? { s.kcalTarget.map { Int(($0 - kcal).rounded()) } }

    var body: some View {
        if !s.signedIn { SignedOutView() }
        else {
            switch family {
            case .accessoryCircular:
                Gauge(value: progress) { Image(systemName: "flame.fill") } currentValueLabel: { Text(left.map { "\($0)" } ?? "\(Int(kcal))").font(.caption2) }
                    .gaugeStyle(.accessoryCircularCapacity)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Text(left.map { $0 >= 0 ? "נשארו \($0) קק״ל" : "\(-$0) קק״ל מעל היעד" } ?? "\(Int(kcal)) קק״ל").font(.headline)
                    Text("חלבון \(Int(protein))" + (s.proteinTarget.map { "/\(Int($0)) ג׳" } ?? " ג׳")).font(.caption)
                    ProgressView(value: progress)
                }
            default:
                VStack(alignment: .leading, spacing: 10) {
                    Label("היום", systemImage: "fork.knife").font(.caption.weight(.bold)).foregroundStyle(Color.khAmber)
                    ZStack {
                        Circle().stroke(Color.khAmber.opacity(0.2), lineWidth: 9)
                        Circle().trim(from: 0, to: progress).stroke(Color.khAmber, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text(left.map { "\(abs($0))" } ?? "\(Int(kcal))").font(.title3.weight(.bold)).minimumScaleFactor(0.6)
                            Text(left.map { $0 >= 0 ? "נשארו" : "מעל" } ?? "קק״ל").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity)
                    HStack {
                        Text("חלבון").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(protein))" + (s.proteinTarget.map { "/\(Int($0))" } ?? "")).font(.caption.weight(.semibold)).foregroundStyle(Color.khBlue)
                    }
                }
            }
        }
    }
}

// MARK: - Workout Live Activity

struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreenView(context: context)
                .environment(\.layoutDirection, .rightToLeft)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "khome://health"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.doneSets)/\(context.state.totalSets)", systemImage: "dumbbell.fill").font(.headline).foregroundStyle(Color.khAccent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WorkoutClock(state: context.state, startedAt: context.attributes.startedAt).font(.title3.weight(.semibold)).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(context.state.exercise) · \(context.state.setText)").font(.subheadline).lineLimit(1)
                        ProgressView(value: context.state.progress).tint(Color.khAccent)
                    }.environment(\.layoutDirection, .rightToLeft)
                }
            } compactLeading: {
                Image(systemName: context.state.restEnd == nil ? "dumbbell.fill" : "timer").foregroundStyle(context.state.restEnd == nil ? Color.khAccent : Color.khAmber)
            } compactTrailing: {
                WorkoutClock(state: context.state, startedAt: context.attributes.startedAt).monospacedDigit().frame(maxWidth: 52)
            } minimal: {
                Image(systemName: context.state.restEnd == nil ? "dumbbell.fill" : "timer").foregroundStyle(Color.khAccent)
            }
            .widgetURL(URL(string: "khome://health"))
        }
    }
}

/// Counts the rest down while resting, otherwise shows the time since the workout began. Updates by itself.
private struct WorkoutClock: View {
    let state: WorkoutActivityAttributes.ContentState
    let startedAt: Date
    var body: some View {
        if let end = state.restEnd, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true).foregroundStyle(Color.khAmber)
        } else {
            Text(startedAt, style: .timer)
        }
    }
}

private struct WorkoutLockScreenView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(context.attributes.name, systemImage: "dumbbell.fill").font(.headline).foregroundStyle(.white).lineLimit(1)
                Spacer()
                WorkoutClock(state: context.state, startedAt: context.attributes.startedAt).font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(.white)
            }
            HStack {
                Text(context.state.restEnd == nil ? "\(context.state.exercise) · \(context.state.setText)" : "מנוחה · הבא: \(context.state.exercise)")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                Spacer()
                Text("\(context.state.doneSets) מתוך \(context.state.totalSets) סטים").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            ProgressView(value: context.state.progress).tint(Color.khAccent)
        }
    }
}
