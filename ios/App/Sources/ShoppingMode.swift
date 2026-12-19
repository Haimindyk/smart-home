import SwiftUI
import UIKit
import WellnessCore

/// Supermarket mode: the shopping list full screen, grouped by department in the order this phone has learned the
/// store is walked, with big rows that tick with one tap of the thumb. Ticked items drop into the cart at the
/// bottom (tap to put back). The screen stays awake while it is open.
struct ShoppingModeScreen: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let section: HSection
    @State private var memory = ShoppingAisles.Memory()
    /// Departments of the items ticked on this trip, in order (what the walking order is learned from).
    @State private var trip: [String] = []
    @State private var draft = ""
    @State private var ticks = 0
    @State private var openedAt = Date()
    @State private var confirmClear = false
    @FocusState private var adding: Bool

    private var items: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil && !$0.isNote } }
    private var open: [HTask] { items.filter { !$0.isCompleted } }
    /// Bought on this trip (or in the last few hours): older bought items are not in today's cart.
    private var cart: [HTask] {
        let since = openedAt.addingTimeInterval(-3 * 3600)
        return items.filter { $0.isCompleted && ($0.completedAt ?? .distantPast) >= since }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }
    private var total: Double? {
        let priced = cart.compactMap { t in t.price.map { $0 * (t.unit == nil ? (t.quantity ?? 1) : 1) } }
        return priced.isEmpty ? nil : priced.reduce(0, +)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                    progress
                    addField
                    if open.isEmpty { finished }
                    ForEach(memory.group(open, title: { $0.title })) { group in
                        Section {
                            VStack(spacing: 8) { ForEach(group.items) { row($0) } }
                        } header: {
                            HStack(spacing: 8) {
                                Text(group.aisle.emoji)
                                Text(group.aisle.name).font(.hb(.headline, .bold)).foregroundStyle(Color.wellnessInk)
                                Text("\(group.items.count)").font(.hb(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Color.wellnessSecondary)
                                Spacer()
                            }
                            .padding(.vertical, 6).frame(maxWidth: .infinity).background(Color.wellnessCanvas)
                            .accessibilityAddTraits(.isHeader)
                        }
                    }
                    if !cart.isEmpty { cartSection }
                }
                .padding(.horizontal, 16).padding(.bottom, 32)
            }
            .background(Color.wellnessCanvas.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(section.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("סיום") { dismiss() }.font(.hb(.body, .semibold)).accessibilityIdentifier("shopping-mode-done")
                }
            }
            .sensoryFeedback(.success, trigger: ticks)
        }
        .onAppear {
            openedAt = Date()
            memory = ShoppingMemoryStore.load(section.id)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            memory.record(trip: trip)
            ShoppingMemoryStore.save(memory, for: section.id)
        }
    }

    private var progress: some View {
        let done = cart.count, all = open.count + cart.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(open.isEmpty ? "הכול בעגלה" : "נשארו \(open.count)").font(.hb(.title2, .bold)).foregroundStyle(Color.wellnessInk)
                Spacer()
                if let total { Text("≈ ₪\(total.formatted(.number.precision(.fractionLength(0...2))))").font(.hb(.headline, .semibold)).monospacedDigit().foregroundStyle(Color.wellnessSecondary) }
            }
            ProgressBar(value: all == 0 ? 0 : Double(done) / Double(all), tint: Color.kindShopping)
        }
        .padding(.top, 8)
    }

    private var addField: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.wellnessOnPrimary)
                .frame(width: 28, height: 28).background(Color.wellnessPrimary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            TextField("שכחת משהו?", text: $draft).font(.hb(.body)).submitLabel(.done).focused($adding)
                .onSubmit {
                    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines); draft = ""
                    guard !text.isEmpty else { return }
                    Task { await home.addTask(title: text, section: section) }
                }
                .accessibilityIdentifier("shopping-mode-add")
        }
        .padding(.horizontal, 12).frame(minHeight: 50)
        .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.wellnessHairline))
    }

    private var finished: some View {
        VStack(spacing: 10) {
            Text("🎉").font(.system(size: 44))
            Text(cart.isEmpty ? "הרשימה ריקה" : "סיימת את הרשימה").font(.hb(.title3, .bold)).foregroundStyle(Color.wellnessInk)
            if !cart.isEmpty {
                Button { confirmClear = true } label: {
                    Text("ניקוי מה שנקנה").font(.hb(.body, .semibold)).frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(Color.wellnessOnPrimary).background(Color.wellnessPrimary, in: Capsule())
                }
                .buttonStyle(PressableStyle()).accessibilityIdentifier("shopping-mode-clear")
                .confirmationDialog("לנקות את הפריטים שנקנו מהרשימה?", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("ניקוי") { Task { await home.clearCompleted(in: section); dismiss() } }
                } message: { Text("פריטים קבועים נשארים, ואפשר להחזיר אותם בלחיצה.") }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    private func row(_ task: HTask) -> some View {
        Button { tick(task) } label: {
            HStack(spacing: 14) {
                Image(systemName: "circle").font(.system(size: 28, weight: .regular)).foregroundStyle(Color.kindShopping)
                VStack(alignment: .leading, spacing: 3) {
                    Text([task.emoji, task.title].compactMap { $0 }.joined(separator: " "))
                        .font(.hb(.title3, .semibold)).foregroundStyle(Color.wellnessInk).multilineTextAlignment(.leading)
                    let details = [task.quantity.map { "×\($0.formatted())" + (task.unit.map { " \($0)" } ?? "") },
                                   task.price.map { "₪\($0.formatted())" }, task.notes?.isEmpty == false ? task.notes : nil].compactMap { $0 }
                    if !details.isEmpty { Text(details.joined(separator: " · ")).font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(minHeight: 66).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.wellnessHairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(task.title), סימון כנקנה").accessibilityIdentifier("shopping-mode-item-\(task.id)")
        .contextMenu {
            Text("העברה למחלקה")
            ForEach(ShoppingAisles.all) { aisle in
                Button("\(aisle.emoji) \(aisle.name)") {
                    withAnimation(.snappy) { memory.assign(task.title, to: aisle) }
                    ShoppingMemoryStore.save(memory, for: section.id)
                }
            }
        }
    }

    private var cartSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "cart.fill").foregroundStyle(Color.kindShopping)
                Text("בעגלה").font(.hb(.headline, .bold)).foregroundStyle(Color.wellnessInk)
                Text("\(cart.count)").font(.hb(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Color.wellnessSecondary)
                Spacer()
                Text("לחיצה מחזירה לרשימה").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
            }.padding(.top, 10)
            ForEach(cart) { task in
                Button { untick(task) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(Color.kindShopping)
                        Text(task.title).font(.hb(.body)).strikethrough().foregroundStyle(Color.wellnessSecondary)
                        Spacer(minLength: 0)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(task.title), בעגלה. החזרה לרשימה")
            }
        }
    }

    private func tick(_ task: HTask) {
        trip.append(memory.aisle(for: task.title).id)
        ticks += 1
        Task { await home.toggle(task) }
    }
    private func untick(_ task: HTask) {
        let id = memory.aisle(for: task.title).id
        if let last = trip.lastIndex(of: id) { trip.remove(at: last) }
        Task { await home.toggle(task) }
    }
}

/// What supermarket mode learned for each list, kept on this phone.
enum ShoppingMemoryStore {
    private static func key(_ sectionID: String) -> String { "shopping-aisles.\(sectionID)" }
    static func load(_ sectionID: String) -> ShoppingAisles.Memory {
        guard let data = UserDefaults.standard.data(forKey: key(sectionID)),
              let memory = try? JSONDecoder().decode(ShoppingAisles.Memory.self, from: data) else { return .init() }
        return memory
    }
    static func save(_ memory: ShoppingAisles.Memory, for sectionID: String) {
        if let data = try? JSONEncoder().encode(memory) { UserDefaults.standard.set(data, forKey: key(sectionID)) }
    }
}
