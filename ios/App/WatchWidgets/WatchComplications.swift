import SwiftUI
import WidgetKit

@main
struct WatchComplicationsBundle: WidgetBundle {
    var body: some Widget { GlanceComplication() }
}

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: WatchGlance
}

struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: Date(), glance: .preview) }
    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: Date(), glance: context.isPreview ? .preview : (WatchGlanceStore.load() ?? .signedOut).current()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date()
        let glance = WatchGlanceStore.load() ?? .signedOut
        var entries = [GlanceEntry(date: now, glance: glance.current(now: now))]
        // A new day starts empty at midnight, even when the app has not run since.
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400 + 60)
        entries.append(GlanceEntry(date: midnight, glance: glance.current(now: midnight)))
        completion(Timeline(entries: entries, policy: .after(min(midnight, now.addingTimeInterval(30 * 60)))))
    }
}

struct GlanceComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchGlance.kind, provider: GlanceProvider()) { entry in
            GlanceView(glance: entry.glance)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he_IL"))
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("K&H")
        .description("קלוריות שנשארו היום ופריטים לקנות.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct GlanceView: View {
    @Environment(\.widgetFamily) private var family
    let glance: WatchGlance

    private var kcalText: String {
        guard let left = glance.kcalRemaining else { return "\(Int(glance.kcalConsumed.rounded()))" }
        return "\(Int(left.rounded()))"
    }

    var body: some View {
        if !glance.signedIn {
            Image(systemName: "house.fill").accessibilityLabel("K&H – לא מחובר")
        } else {
            switch family {
            case .accessoryCircular:
                Gauge(value: glance.kcalProgress) {
                    Image(systemName: "flame.fill")
                } currentValueLabel: {
                    Text(kcalText).minimumScaleFactor(0.5)
                }
                .gaugeStyle(.accessoryCircular)
                .accessibilityLabel(kcalLabel)
            case .accessoryCorner:
                Image(systemName: "cart.fill")
                    .widgetLabel { Text(shoppingLine) }
                    .accessibilityLabel(shoppingLine)
            case .accessoryInline:
                Text(glance.kcalTarget == nil ? shoppingLine : "🔥 \(kcalText) · 🛒 \(glance.shoppingCount)")
                    .accessibilityLabel("\(kcalLabel), \(shoppingLine)")
            default:
                VStack(alignment: .leading, spacing: 2) {
                    Label(kcalLabel, systemImage: "flame.fill").font(.headline).widgetAccentable()
                    Label(shoppingLine, systemImage: "cart")
                    if glance.tasksToday > 0 { Label("\(glance.tasksToday) משימות להיום", systemImage: "checklist") }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var kcalLabel: String {
        guard let left = glance.kcalRemaining else { return "\(kcalText) קק״ל היום" }
        return left >= 0 ? "נשארו \(kcalText) קק״ל" : "\(Int((-left).rounded())) קק״ל מעל היעד"
    }
    private var shoppingLine: String { glance.shoppingCount == 0 ? "אין מה לקנות" : "\(glance.shoppingCount) לקנות" }
}
