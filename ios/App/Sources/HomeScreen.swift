import SwiftUI
import WellnessCore

struct MemberAvatar: View {
    let member: HMember?
    var size: CGFloat = 36
    var body: some View {
        let tint = Color(hex: member?.color ?? "#888888")
        ZStack {
            Text(member?.emoji ?? String(member?.name.prefix(1) ?? "?")).font(.system(size: size * 0.5))
            if let url = member?.photoURL {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
                }
            }
        }
        .frame(width: size, height: size).background(tint.opacity(0.22), in: Circle()).clipShape(Circle())
        .overlay(Circle().strokeBorder(tint.opacity(0.5), lineWidth: 1.5))
        .accessibilityLabel(member?.name ?? "")
    }
}

/// Avatar button that opens a dropdown list of household members (photo + name) to choose who is responsible.
struct AssigneeButton: View {
    @EnvironmentObject private var home: HomeStore
    let currentID: String?
    var size: CGFloat = 36
    /// Everyone responsible (tasks can have several); the first one is the "current" pick in the dropdown.
    var ids: [String] = []
    /// Tinted capsule with the person's photo and name (the web app's assignee badge) instead of a bare avatar.
    var badge = false
    let onPick: (String?) -> Void
    @State private var open = false
    private var people: [HMember] { (ids.isEmpty ? [currentID].compactMap { $0 } : ids).compactMap { home.member($0) } }
    var body: some View {
        Button { open = true } label: {
            Group {
                if badge, people.count == 1, let m = people.first {
                    HStack(spacing: 6) {
                        MemberAvatar(member: m, size: 24)
                        Text(m.name).font(.hb(.caption, .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(1)
                    }.padding(.leading, 3).padding(.trailing, 10).frame(height: 30)
                        .background(Color(hex: m.color).opacity(0.16), in: Capsule())
                } else if badge, people.count > 1 {
                    HStack(spacing: -8) {
                        ForEach(people.prefix(3)) { m in MemberAvatar(member: m, size: 26).overlay(Circle().strokeBorder(Color.wellnessCard, lineWidth: 2)) }
                        if people.count > 3 { Text("+\(people.count - 3)").font(.hb(.caption2, .bold)).frame(width: 26, height: 26).background(Color.wellnessChip, in: Circle()).overlay(Circle().strokeBorder(Color.wellnessCard, lineWidth: 2)) }
                    }
                } else if let m = home.member(currentID) { MemberAvatar(member: m, size: size) }
                else { Image(systemName: "person.badge.plus").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(Color.wellnessSecondary).frame(width: size, height: size).background(Color.wellnessChip, in: Circle()).overlay(Circle().strokeBorder(Color.wellnessHairline, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))) }
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle()).accessibilityLabel(people.isEmpty ? "הגדרת אחראי" : "אחראי: " + people.map(\.name).joined(separator: ", ") + ". לחיצה לשינוי")
        .popover(isPresented: $open) {
            VStack(spacing: 0) {
                ForEach(home.members) { m in row(m.id, name: m.name, member: m) }
                Divider()
                row(nil, name: "ללא אחראי", member: nil)
            }.padding(.vertical, 6).frame(minWidth: 240).presentationCompactAdaptation(.popover)
        }
    }
    private func row(_ id: String?, name: String, member: HMember?) -> some View {
        Button { open = false; onPick(id) } label: {
            HStack(spacing: 12) {
                if let member { MemberAvatar(member: member, size: 34) } else { Image(systemName: "person.slash").frame(width: 34, height: 34).foregroundStyle(Color.wellnessSecondary) }
                Text(name).font(.hb(.body)).foregroundStyle(Color.wellnessInk)
                Spacer(minLength: 16)
                if id == currentID { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Color.wellnessInk) }
            }.padding(.horizontal, 16).frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("assignee-option-\(id ?? "none")")
    }
}
extension Color {
    init(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")); if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        var v: UInt64 = 0; Scanner(string: h).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
}

enum HomeSheet: Identifiable {
    case search, newSection, history, members, arrange
    var id: String { switch self { case .search: "search"; case .newSection: "new"; case .history: "history"; case .members: "members"; case .arrange: "arrange" } }
}

private struct PanelOffsetKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { $1 } }
}

extension HSection {
    var kindColor: Color { switch kind { case "shopping": .kindShopping; case "chores": .kindChores; case "info": .kindInfo; case "medical": .kindMedical; case "documents": .kindDocuments; case "renewals": .kindRenewals; default: .kindTasks } }
    var kindIcon: String { switch kind { case "shopping": "cart.fill"; case "chores": "arrow.triangle.2.circlepath"; case "info": "note.text"; case "medical": "cross.case.fill"; case "documents": "doc.text.fill"; case "renewals": "arrow.clockwise.circle.fill"; default: "checklist" } }
}

/// The household dashboard: one scrolling page of section panels (like the web app), with a glass header and a pill of section tabs.
struct HomeScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var home: HomeStore
    @State private var showSettings = false
    @State private var showAssistant = false
    @State private var inbox = false
    @State private var showProfile = false
    @State private var broadcasting = false
    @State private var broadcastText = ""
    @State private var sheet: HomeSheet?
    @State private var jumping = false
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 5 ? "לילה טוב" : hour < 12 ? "בוקר טוב" : hour < 18 ? "צהריים טובים" : hour < 22 ? "ערב טוב" : "לילה טוב"
    }
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 16) {
                        hero
                        AssistantCards()
                        ReminderProposalsCard()
                        if home.sections.isEmpty && !home.loading { ContentUnavailableView { Label("אין עדיין קטגוריות", systemImage: "square.grid.2x2") } description: { Text("קטגוריות מארגנות את הבית: קניות, משימות, תחזוקה ועוד.") } actions: { Button { sheet = .newSection } label: { Label("קטגוריה חדשה", systemImage: "plus") }.buttonStyle(.borderedProminent).tint(Color.wellnessPrimary) } }
                        ForEach(home.displaySections) { SectionPanel(section: $0).id($0.id) }
                        Color.clear.frame(height: 110)
                    }.padding(.horizontal, 16).padding(.top, 6).shimmer(home.loading && home.sections.isEmpty)
                }
                .scrollDismissesKeyboard(.interactively)
                .coordinateSpace(name: "home-scroll")
                .onPreferenceChange(PanelOffsetKey.self) { offsets in
                    guard !jumping, let best = offsets.filter({ $0.value <= 160 }).max(by: { $0.value < $1.value }) ?? offsets.min(by: { $0.value < $1.value }) else { return }
                    if home.selectedSectionID != best.key { home.selectedSectionID = best.key }
                }
                .safeAreaInset(edge: .top, spacing: 0) { chrome(proxy) }
                .refreshable { await Task { await home.refresh(userInitiated: true) }.value }
            }
            .wellnessScreen().toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottom) { listToast }
            .animation(.snappy, value: home.lastDeleted)
            .animation(.snappy, value: home.notice)
            .sheet(isPresented: $showSettings) { SettingsScreen(isSheet: true).environmentObject(store) }
            .alert("הודעה לכל הבית", isPresented: $broadcasting) {
                TextField("מה לכתוב?", text: $broadcastText)
                Button("שליחה") { let text = broadcastText; broadcastText = ""; Task { _ = await home.sendBroadcast(text) } }
                Button("ביטול", role: .cancel) { broadcastText = "" }
            } message: { Text("ההודעה תופיע בהיסטוריה ותישלח כהתראה לבני הבית.") }
            .sheet(isPresented: $showProfile) { ProfileEditorSheet().environmentObject(home) }
            .sheet(isPresented: $showAssistant) { AssistantSheet().environmentObject(store).environmentObject(home) }
            .sheet(isPresented: $inbox) { ChatInboxSheet().environmentObject(home).presentationDragIndicator(.visible) }
            .sheet(item: $sheet) { which in
                switch which {
                case .search: SearchSheet().environmentObject(home)
                case .newSection: SectionEditorSheet(section: nil).environmentObject(home)
                case .history: HistorySheet().environmentObject(home)
                case .members: MembersSheet().environmentObject(home)
                case .arrange: ArrangeSectionsSheet().environmentObject(home)
                }
            }
            .errorBanner($home.error)
        }
    }

    // MARK: Hero
    private var hero: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("הבית").font(.hb(.caption2, .semibold)).tracking(2.2).foregroundStyle(Color.wellnessPrimary)
                (Text("\(greeting)").foregroundStyle(Color.wellnessInk) + Text(home.me.map { ", " + $0.name } ?? "").foregroundStyle(Color.brandInk))
                    .font(.hb(.title2, .bold)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.8)
                Text(Date(), format: .dateTime.weekday(.wide).day().month(.wide)).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { sheet = .newSection } label: {
                Label("קטגוריה", systemImage: "plus").font(.hb(.subheadline, .semibold)).padding(.horizontal, 14).frame(minHeight: 40)
                    .foregroundStyle(Color.wellnessOnPrimary).background(Color.wellnessPrimary, in: Capsule())
            }.buttonStyle(PressableStyle()).accessibilityLabel("קטגוריה חדשה").accessibilityIdentifier("hero-new-section")
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.wellnessCard)
                .overlay(RadialGradient(colors: [Color.wellnessPrimary.opacity(0.09), .clear], center: UnitPoint(x: 1, y: -0.1), startRadius: 0, endRadius: 260).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.wellnessHairline))
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1).shadow(color: .black.opacity(0.08), radius: 10, y: 5)
        }
    }

    // MARK: Undo and notes after list changes
    private static let undoSeconds: Double = ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-test") }) ? 150 : 6
    /// "Deleted · Undo" for six seconds after a deletion; otherwise a short note (an item already on the list).
    @ViewBuilder private var listToast: some View {
        if let batch = home.lastDeleted {
            HStack(spacing: 12) {
                Text(batch.label).font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessOnPrimary).lineLimit(1)
                Spacer(minLength: 8)
                Button { Task { await home.undoLastDelete() } } label: {
                    Text("ביטול").font(.hb(.subheadline, .bold)).foregroundStyle(Color.wellnessOnPrimary).padding(.horizontal, 14).frame(minHeight: 36).background(.white.opacity(0.18), in: Capsule())
                }.accessibilityIdentifier("undo-delete")
            }
            .padding(.horizontal, 18).padding(.vertical, 8).background(Color.wellnessPrimary, in: Capsule())
            .shadow(color: .black.opacity(0.2), radius: 12, y: 4).padding(.horizontal, 16).padding(.bottom, 112)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            // Six seconds for people; UI tests keep it longer, since XCUITest may wait up to a minute for the
            // context menu's animations to settle before it looks for the button.
            .task(id: batch.id) { try? await Task.sleep(for: .seconds(Self.undoSeconds)); home.dismissUndo(batch) }
        } else if let notice = home.notice {
            Text(notice).font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessOnPrimary).lineLimit(2)
                .padding(.horizontal, 18).padding(.vertical, 12).background(Color.wellnessPrimary, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4).padding(.horizontal, 16).padding(.bottom, 112)
                .transition(.move(edge: .bottom).combined(with: .opacity)).accessibilityIdentifier("list-notice")
                .task(id: notice) { try? await Task.sleep(for: .seconds(2.5)); if home.notice == notice { home.notice = nil } }
        }
    }

    // MARK: Sticky chrome (header + section pill)
    private func chrome(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                Image(systemName: "house.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.brandInk).frame(width: 36, height: 36)
                    .background(Color.brandTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
                Text("הבית").font(.hb(.title3, .bold)).padding(.leading, 6)
                Spacer()
                Menu {
                    Button { showProfile = true } label: { Label("הפרופיל שלי", systemImage: "person.crop.circle") }
                    Button { sheet = .members } label: { Label("בני הבית", systemImage: "person.2") }
                    Button { sheet = .history } label: { Label("היסטוריה", systemImage: "clock.arrow.circlepath") }
                    Button { sheet = .arrange } label: { Label("סידור הקטגוריות", systemImage: "arrow.up.arrow.down") }.disabled(home.sections.count < 2)
                    if home.isAdmin { Button { broadcasting = true } label: { Label("הודעה לכל הבית", systemImage: "megaphone") } }
                    Divider()
                    Button { showSettings = true } label: { Label("הגדרות", systemImage: "gearshape") }
                } label: {
                    HStack(spacing: 4) { MemberAvatar(member: home.me, size: 32); Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.wellnessSecondary) }
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("החשבון שלי").accessibilityIdentifier("home-account")
                iconButton("magnifyingglass", label: "חיפוש", id: "home-search") { sheet = .search }
                Button { inbox = true } label: {
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.wellnessInk).frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if home.unreadChats > 0 {
                                Text("\(home.unreadChats)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                                    .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(Color.fatCoral, in: Capsule()).offset(x: 2, y: 4)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(PressableStyle())
                    .accessibilityLabel(home.unreadChats > 0 ? "שיחות, \(home.unreadChats) חדשות" : "שיחות").accessibilityIdentifier("home-chats")
                iconButton("sparkles", label: "העוזר של הבית", id: "assistant-button") { showAssistant = true }
            }.padding(.horizontal, 16).padding(.top, 4)
            if !home.sections.isEmpty { tabsPill(proxy).padding(.horizontal, 16) }
        }
        .padding(.bottom, 10)
        .background { UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous).fill(.regularMaterial).ignoresSafeArea(edges: .top) }
        .overlay(alignment: .bottom) { UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous).strokeBorder(Color.wellnessHairline, lineWidth: 0.7) }
        .shadow(color: .black.opacity(0.06), radius: 14, y: 6)
    }
    private func iconButton(_ icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(icon == "sparkles" ? AnyShapeStyle(.brand) : AnyShapeStyle(Color.wellnessInk)).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(PressableStyle()).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private func tabsPill(_ proxy: ScrollViewProxy) -> some View {
        ScrollViewReader { tabs in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(home.displaySections) { section in
                        let selected = section.id == home.currentSection?.id
                        Button {
                            jumping = true; home.selectedSectionID = section.id
                            withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(section.id, anchor: .top) }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { jumping = false }
                        } label: {
                            HStack(spacing: 6) { if let e = section.emoji { Text(e) }; Text(section.name).font(.hb(.subheadline, .semibold)); if section.isPersonal { Image(systemName: "lock.fill").font(.caption2).accessibilityLabel("אישי") } }
                                .padding(.horizontal, 14).frame(minHeight: 40)
                                .foregroundStyle(selected ? Color.wellnessOnPrimary : Color.wellnessSecondary)
                                .background { if selected { Capsule().fill(Color.wellnessPrimary).shadow(color: .black.opacity(0.15), radius: 4, y: 2) } }
                                .scaleEffect(selected ? 1.04 : 1)
                        }.buttonStyle(.plain).accessibilityLabel(section.name).accessibilityAddTraits(selected ? [.isSelected] : []).accessibilityIdentifier("section-\(section.id)").id(section.id)
                        // Long-press a tab and drag it onto another to change the order of the categories.
                        .draggable("section:" + section.id) { Text(section.name).font(.hb(.subheadline, .semibold)).padding(10).background(Color.wellnessCard, in: Capsule()) }
                        .dropDestination(for: String.self) { ids, _ in
                            guard let dragged = ids.first, dragged.hasPrefix("section:") else { return false }
                            let id = String(dragged.dropFirst("section:".count))
                            Task { await home.reorderSection(id, onto: section.id) }; return true
                        }
                    }
                }.padding(.horizontal, 6).padding(.vertical, 6).animation(.snappy, value: home.selectedSectionID)
            }
            .background(Capsule().fill(Color.wellnessCard.opacity(0.85))).overlay(Capsule().strokeBorder(Color.wellnessHairline))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
            .onChange(of: home.selectedSectionID) { _, id in if let id { withAnimation(.snappy) { tabs.scrollTo(id, anchor: .center) } } }
            .sensoryFeedback(.selection, trigger: home.selectedSectionID)
        }
    }
}

// MARK: - Section panel

struct SectionPanel: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    @State private var scanning = false
    @State private var comparing = false
    @State private var scanned: String?
    @State private var lookingUp = false
    @State private var unknownCode: String?
    @State private var typedName = ""
    @State private var editing = false
    @State private var chatting = false
    @State private var guestSharing = false
    @State private var arranging = false
    @State private var shopping = false
    private var openTop: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil && !$0.isCompleted } }
    private var doneTop: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil && $0.isCompleted } }
    private var dueChores: Int { home.chores(in: section.id).filter { ($0.nextDue ?? .distantFuture) <= Date() }.count }
    private var progress: Double {
        switch section.kind {
        case "info", "medical", "documents", "renewals": return 0
        case "chores": let all = home.chores(in: section.id); return all.isEmpty ? 0 : Double(all.count - dueChores) / Double(all.count)
        default: let total = openTop.count + doneTop.count; return total == 0 ? 0 : Double(doneTop.count) / Double(total)
        }
    }
    private var countText: String {
        switch section.kind {
        case "info": return "\(home.tasks(in: section.id).count) הערות"
        case "medical": let next = openTop.filter { ($0.dueAt ?? .distantFuture) >= Calendar.current.startOfDay(for: Date()) }.count; return next == 0 ? "אין תורים קרובים" : "\(next) תורים קרובים"
        case "documents": return "\(home.tasks(in: section.id).filter { $0.parentID == nil }.count) מסמכים"
        case "renewals": return RenewalsPanelBody.countText(home.tasks(in: section.id).filter { $0.parentID == nil })
        case "chores": return dueChores == 0 ? "הכול בוצע" : "\(dueChores) לביצוע"
        default: return "\(doneTop.count)/\(openTop.count + doneTop.count)"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !section.toolSet.isEmpty || section.kind == "shopping" { shoppingActions }
            if !["info", "medical", "documents", "renewals"].contains(section.kind) { ProgressBar(value: progress, tint: section.kindColor) }
            switch section.kind {
            case "chores": ChorePanelBody(section: section)
            case "info": TaskPanelBody(section: section, notesStyle: true)
            case "medical": AppointmentsPanelBody(section: section)
            case "documents": DocumentsPanelBody(section: section)
            case "renewals": RenewalsPanelBody(section: section)
            default: TaskPanelBody(section: section, notesStyle: false)
            }
        }
        .padding(.horizontal, 14).padding(.top, 20).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color.wellnessCard)
                .overlay(LinearGradient(colors: [section.kindColor.opacity(0.13), section.kindColor.opacity(0.0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)).clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous)))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.wellnessHairline))
                .shadow(color: .black.opacity(0.05), radius: 1, y: 1).shadow(color: .black.opacity(0.10), radius: 12, y: 6)
        }
                .background(GeometryReader { geo in Color.clear.preference(key: PanelOffsetKey.self, value: [section.id: geo.frame(in: .named("home-scroll")).minY]) })
        .accessibilityElement(children: .contain).accessibilityLabel(section.name)
        // Dropping a task on a category (not on one of its tasks) moves it there, to the end of the list.
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, section.kind == "tasks" || section.kind == "shopping" else { return false }
            Task { await home.moveToSection(id, section: section) }; return true
        }
        .sheet(isPresented: $comparing) { PriceComparisonSheet(section: section).environmentObject(home) }
        .sheet(isPresented: $editing) { SectionEditorSheet(section: section).environmentObject(home) }
        .sheet(isPresented: $chatting) { ChatSheet(target: .section(section)).environmentObject(home).presentationDragIndicator(.visible) }
        .sheet(isPresented: $guestSharing) { GuestLinkSheet(section: section).environmentObject(home).presentationDragIndicator(.visible) }
        .sheet(isPresented: $arranging) { ArrangeSectionsSheet().environmentObject(home) }
        .fullScreenCover(isPresented: $shopping) { ShoppingModeScreen(section: section).environmentObject(home) }
        .fullScreenCover(isPresented: $scanning) {
            ZStack(alignment: .topLeading) {
                BarcodeScanner { code in scanning = false; Task { await handle(code) } }.ignoresSafeArea()
                Button { scanning = false } label: { Image(systemName: "xmark").font(.headline).padding(14).background(.ultraThinMaterial, in: Circle()) }.padding(20).accessibilityLabel("סגור")
                VStack { Spacer(); Text("כוון את הברקוד למרכז המסגרת").font(.hb(.headline)).padding(14).background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 60) }.frame(maxWidth: .infinity)
            }
        }
        .overlay {
            if lookingUp {
                Label { Text("מחפש את המוצר…") } icon: { ProgressView() }
                    .font(.hb(.subheadline, .semibold)).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).accessibilityIdentifier("barcode-looking-up")
            }
        }
        .alert("מוצר לא מוכר", isPresented: Binding(get: { unknownCode != nil }, set: { if !$0 { unknownCode = nil } })) {
            TextField("שם המוצר", text: $typedName)
            Button("הוספה") { let name = typedName; typedName = ""; unknownCode = nil; Task { await home.addTask(title: name, section: section) } }
            Button("ביטול", role: .cancel) { unknownCode = nil }
        } message: { Text("לא מצאנו את הברקוד \(unknownCode ?? ""). אפשר להוסיף אותו בשם ידני.") }
    }
    @MainActor private func handle(_ code: String) async {
        lookingUp = true; defer { lookingUp = false }
        if let product = await home.lookupBarcode(code) { await home.addShoppingItem(title: product.name, price: product.price, section: section) } else { unknownCode = code }
    }
    /// Tapping the category's icon or name opens its settings (name, emoji, kind, sharing, tools); the ⋯ button
    /// holds the rest. Nothing about a category is hidden in the app-wide menus.
    private var header: some View {
        HStack(spacing: 8) {
            Button { editing = true } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(section.kindColor.opacity(0.15))
                        Circle().strokeBorder(section.kindColor.opacity(0.4), lineWidth: 1.5)
                        if let e = section.emoji, !e.isEmpty { Text(e).font(.system(size: 21)) } else { Image(systemName: section.kindIcon).font(.system(size: 17, weight: .semibold)).foregroundStyle(section.kindColor) }
                    }.frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(section.name).font(.hb(.title3, .bold)).tracking(-0.3).foregroundStyle(Color.wellnessInk).lineLimit(2).multilineTextAlignment(.leading)
                            if section.isPersonal { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.wellnessSecondary).accessibilityLabel("קטגוריה אישית — רק את/ה רואים") }
                        }
                        Text(countText).font(.hb(.caption2, .semibold)).monospacedDigit().foregroundStyle(Color.wellnessInk).padding(.horizontal, 8).frame(height: 20)
                            .background(section.kindColor.opacity(0.14), in: Capsule())
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle()).accessibilityElement(children: .combine)
            .accessibilityHint("עריכת הקטגוריה").accessibilityIdentifier("section-header-\(section.id)")
            Menu {
                Button { editing = true } label: { Label("עריכת הקטגוריה", systemImage: "pencil") }
                Button { chatting = true } label: { Label("שיחה על הקטגוריה", systemImage: "bubble.left.and.bubble.right") }
                if !section.isPersonal { Button { guestSharing = true } label: { Label("קישור צפייה לאורח", systemImage: "link") } }
                if home.sections.count > 1 { Button { arranging = true } label: { Label("סידור הקטגוריות", systemImage: "arrow.up.arrow.down") } }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.wellnessSecondary)
                    .frame(width: 36, height: 36).background(Color.wellnessChip, in: Circle()).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("אפשרויות הקטגוריה").accessibilityIdentifier("section-menu-\(section.id)")
        }
    }
    private var shoppingActions: some View {
        // Scrolls sideways on narrow phones when all four buttons are on.
        ScrollView(.horizontal, showsIndicators: false) { shoppingButtons }.scrollBounceBehavior(.basedOnSize)
    }
    private var shoppingButtons: some View {
        HStack(spacing: 6) {
            let tools = section.toolSet
            if section.kind == "shopping" && !openTop.isEmpty {
                Button { shopping = true } label: { Label("בסופר", systemImage: "cart.fill").font(.hb(.footnote, .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(minHeight: 36).foregroundStyle(Color.wellnessOnPrimary).background(Color.kindShopping, in: Capsule()) }
                    .buttonStyle(PressableStyle()).accessibilityLabel("מצב סופר: הרשימה לפי מחלקות, עם סימון בלחיצה").accessibilityIdentifier("shopping-mode")
            }
            if tools.contains("scan") {
                Button { scanning = true } label: { Label("סריקה", systemImage: "barcode.viewfinder").font(.hb(.footnote, .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(minHeight: 36).foregroundStyle(Color.wellnessOnPrimary).background(Color.wellnessPrimary, in: Capsule()) }
                    .buttonStyle(PressableStyle()).accessibilityLabel("סריקת ברקוד").accessibilityIdentifier("scan-barcode")
            }
            if tools.contains("share") {
                ShareLink(item: home.shareText(for: section)) { Label("שיתוף", systemImage: "square.and.arrow.up").font(.hb(.footnote, .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(minHeight: 36).foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule()) }
                    .accessibilityLabel("שיתוף הרשימה").accessibilityIdentifier("share-list")
            }
            if section.kind == "shopping" { ReceiptScanChip(section: section) }
            if tools.contains("prices") {
                Button { comparing = true } label: { Label("מחירים", systemImage: "chart.line.downtrend.xyaxis").font(.hb(.footnote, .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(minHeight: 36).foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule()) }
                    .buttonStyle(PressableStyle()).accessibilityLabel("השוואת מחירים").accessibilityIdentifier("compare-prices")
            }
            Spacer(minLength: 0)
        }
    }
}

struct ProgressBar: View {
    let value: Double
    let tint: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule().fill(tint).frame(width: max(0, geo.size.width * min(1, max(0, value))))
            }.environment(\.layoutDirection, .rightToLeft)
        }.frame(height: 6).animation(.spring(response: 0.5, dampingFraction: 0.85), value: value).accessibilityHidden(true)
    }
}

/// A sideways swipe on a row must not also count as a tap on it: the row's buttons (open, tick, chat) still receive the
/// touch when the finger lifts. Swipe gestures mark the time here, and those buttons ignore a tap that ends a swipe.
enum SwipeGuard {
    private static var last = Date.distantPast
    static func mark() { last = Date() }
    static var justSwiped: Bool { Date().timeIntervalSince(last) < 0.5 }
    /// Runs `action` only if it isn't the end of a swipe.
    static func tap(_ action: @escaping () -> Void) -> () -> Void { { if !justSwiped { action() } } }
}

/// Swipe a row sideways to delete it (the web app's gesture). The row also exposes an accessibility action.
struct SwipeToDelete: ViewModifier {
    let onDelete: () -> Void
    @State private var dx: CGFloat = 0
    /// The drag reports screen direction, but in right-to-left layout SwiftUI mirrors `offset`; undo that so the row follows the finger.
    @Environment(\.layoutDirection) private var direction
    func body(content: Content) -> some View {
        ZStack(alignment: .leading) {
            HStack { if dx < 0 { Spacer() }; Image(systemName: "trash").font(.headline).foregroundStyle(.white).padding(dx < 0 ? .trailing : .leading, 20); if dx >= 0 { Spacer() } }
                .frame(maxHeight: .infinity).background(Color.fatCoral, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .environment(\.layoutDirection, .leftToRight).opacity(abs(dx) > 6 ? 1 : 0)
            content.background(Color.wellnessCard).offset(x: direction == .rightToLeft ? -dx : dx)
                .simultaneousGesture(DragGesture(minimumDistance: 28).onChanged { v in
                    guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    SwipeGuard.mark()
                    dx = max(-170, min(170, v.translation.width))
                }.onEnded { v in
                    if dx != 0 { SwipeGuard.mark() }
                    if abs(v.translation.width) > 110 { UINotificationFeedbackGenerator().notificationOccurred(.warning); withAnimation(.easeIn(duration: 0.18)) { dx = v.translation.width > 0 ? 500 : -500 }; DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onDelete() } }
                    else { withAnimation(.snappy) { dx = 0 } }
                })
        }.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityAction(named: "מחיקה", onDelete)
    }
}
extension View { func swipeToDelete(_ action: @escaping () -> Void) -> some View { modifier(SwipeToDelete(onDelete: action)) } }

// MARK: - Tasks, shopping, notes (panel body)

struct TaskPanelBody: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    let notesStyle: Bool
    @State private var draft = ""
    @FocusState private var addFocused: Bool
    @State private var editing: HTask?
    @State private var chatTask: HTask?
    @AppStorage("tip.taskChat.v1") private var chatTipSeen = false
    @State private var showDone = false
    @State private var collapsed: Set<String> = []
    @State private var addingSubFor: String?
    @State private var subDraft = ""
    @State private var groupTick = 0
    private var open: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil && !$0.isCompleted } }
    @State private var addedCount = 0
    private var done: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil && $0.isCompleted } }
    private func children(_ t: HTask) -> [HTask] { home.tasks(in: section.id).filter { $0.parentID == t.id } }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.wellnessOnPrimary).frame(width: 26, height: 26).background(Color.wellnessPrimary.opacity(0.9), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                // On a shopping list the keyboard stays open after each item, so a whole list can be typed in a row;
                // "return" on an empty field closes it.
                TextField(section.kind == "shopping" ? "מה צריך לקנות?" : notesStyle ? "הערה חדשה…" : "משימה חדשה…", text: $draft).font(.hb(.subheadline))
                    .submitLabel(section.kind == "shopping" ? .next : .done).focused($addFocused)
                    .onSubmit {
                        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines); draft = ""
                        guard !text.isEmpty else { addFocused = false; return }
                        addedCount += 1
                        if section.kind == "shopping" { addFocused = true }
                        Task { await home.addTask(title: text, section: section, isNote: notesStyle, parseDates: true) }
                    }
                    .sensoryFeedback(.impact(weight: .light), trigger: addedCount)
                    .accessibilityIdentifier("quick-add-field-\(section.id)")
            }.padding(.horizontal, 10).frame(minHeight: 44).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.wellnessHairline))
            let suggestions = home.shoppingSuggestions(for: draft, in: section)
            if !suggestions.isEmpty {
                // Past items that match what is being typed: one tap adds it and the keyboard stays open.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions, id: \.self) { title in
                            Button {
                                draft = ""; addedCount += 1; addFocused = true
                                Task { await home.addTask(title: title, section: section) }
                            } label: {
                                Label(title, systemImage: "arrow.counterclockwise").font(.hb(.subheadline, .semibold)).lineLimit(1)
                                    .padding(.horizontal, 12).frame(minHeight: 36).foregroundStyle(Color.wellnessPrimary)
                                    .background(Color.wellnessPrimary.opacity(0.12), in: Capsule())
                            }.buttonStyle(PressableStyle()).accessibilityIdentifier("shopping-suggestion-\(title)")
                        }
                    }.padding(.vertical, 2)
                }.transition(.opacity)
            }
            if !chatTipSeen, !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-test") }), !notesStyle, section.kind != "shopping", !open.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bubble.left.and.bubble.right.fill").foregroundStyle(Color.proteinBlue).font(.system(size: 18))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("אפשר לדבר על כל משימה").font(.hb(.subheadline, .bold)).foregroundStyle(Color.wellnessInk)
                        Text("לחצו על הבועה ליד משימה כדי לכתוב לבני הבית. מי שמשויך למשימה מקבל התראה מיד.").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                    }
                    Spacer(minLength: 4)
                    Button { withAnimation(.snappy) { chatTipSeen = true } } label: { Text("הבנתי").font(.hb(.footnote, .semibold)) }.buttonStyle(.bordered)
                        .accessibilityIdentifier("chat-tip-dismiss")
                }.padding(12).background(Color.proteinBlue.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if open.isEmpty && done.isEmpty {
                Text(section.kind == "shopping" ? "הרשימה ריקה" : "אין כאן כלום עדיין").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).frame(maxWidth: .infinity).padding(.vertical, 22)
            }
            if section.kind == "shopping" && open.count >= 4 {
                Toggle(isOn: Binding(get: { byAisle }, set: { on in withAnimation(.snappy) { byAisle = on } })) {
                    Label("לפי מחלקות בסופר", systemImage: "square.grid.2x2").font(.hb(.footnote, .semibold)).foregroundStyle(Color.wellnessSecondary)
                }.toggleStyle(.button).buttonStyle(.plain).tint(Color.kindShopping).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("group-by-aisle-\(section.id)")
            }
            if section.kind == "shopping" && byAisle {
                ForEach(home.aisleMemory(for: section.id).group(open, title: { $0.title })) { group in
                    Text("\(group.aisle.emoji) \(group.aisle.name)").font(.hb(.caption, .semibold)).foregroundStyle(Color.wellnessSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).accessibilityAddTraits(.isHeader)
                    ForEach(group.items) { openRow($0) }
                }
            } else {
                ForEach(open) { openRow($0) }
            }
            if section.kind == "shopping", !home.boughtStaples(in: section).isEmpty {
                Button { Task { await home.restockStaples(in: section) } } label: {
                    Label("הוספת הקבועים לרשימה (\(home.boughtStaples(in: section).count))", systemImage: "arrow.counterclockwise.circle.fill").font(.hb(.subheadline, .semibold))
                        .frame(maxWidth: .infinity, minHeight: 40).foregroundStyle(Color.wellnessPrimary).background(Color.wellnessPrimary.opacity(0.12), in: Capsule())
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("restock-staples-\(section.id)")
            }
            if !done.isEmpty {
                Button { withAnimation(.snappy) { showDone.toggle() } } label: {
                    HStack { Text("הושלמו (\(done.count))").font(.hb(.subheadline, .semibold)); Spacer()
                        if section.kind == "shopping" { Button("נקה הכול") { Task { await home.clearCompleted(in: section) } }.font(.hb(.footnote)) }
                        Image(systemName: showDone ? "chevron.up" : "chevron.down").font(.footnote) }
                        .foregroundStyle(Color.wellnessSecondary).frame(minHeight: 44)
                }.buttonStyle(.plain)
                if showDone { ForEach(done) { row($0, depth: 0) } }
            }
        }.animation(.snappy, value: draft.isEmpty)
        .task(id: section.id) { await home.loadShoppingHistory(for: section) }
        .sheet(item: $editing) { TaskEditorSheet(task: $0, section: section).environmentObject(home) }
        .sheet(item: $chatTask) { ChatSheet(target: .task($0)).environmentObject(home).presentationDragIndicator(.visible) }
    }
    @ViewBuilder private func openRow(_ task: HTask) -> some View {
        let kids = children(task)
        row(task, depth: 0, kids: kids.count)
        if addingSubFor == task.id { subtaskField(task) }
        if !kids.isEmpty && !collapsed.contains(task.id) {
            VStack(spacing: 0) { ForEach(kids) { row($0, depth: 1, kids: 0) } }
                .padding(.leading, 22).overlay(alignment: .leading) { Rectangle().fill(Color.wellnessHairline).frame(width: 1).padding(.leading, 12).padding(.vertical, 4) }
        }
    }
    /// The list grouped by supermarket department (the same grouping as supermarket mode), remembered per list.
    private var byAisle: Bool {
        get { UserDefaults.standard.bool(forKey: "shopping-group.\(section.id)") && groupTick >= 0 }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "shopping-group.\(section.id)"); groupTick += 1 }
    }
    private func subtaskField(_ parent: HTask) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.left").font(.footnote).foregroundStyle(Color.wellnessSecondary)
            TextField("תת-משימה חדשה", text: $subDraft).font(.hb(.subheadline)).submitLabel(.done)
                .onSubmit { let text = subDraft; subDraft = ""; addingSubFor = nil; if !text.trimmingCharacters(in: .whitespaces).isEmpty { Task { await home.addTask(title: text, section: section, parent: parent) } } }
                .accessibilityIdentifier("inline-subtask-\(parent.id)")
        }.padding(.horizontal, 12).frame(minHeight: 40).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).padding(.leading, 34).padding(.bottom, 4)
    }
    private func row(_ task: HTask, depth: Int, kids: Int = 0) -> some View {
        TaskRow(task: task, depth: depth, notesStyle: notesStyle, childCount: kids, expanded: !collapsed.contains(task.id),
                onToggleExpand: { withAnimation(.snappy) { if collapsed.contains(task.id) { collapsed.remove(task.id) } else { collapsed.insert(task.id) } } },
                onAddSubtask: { withAnimation(.snappy) { addingSubFor = addingSubFor == task.id ? nil : task.id; subDraft = "" } },
                quiet: section.kind == "shopping", onChat: notesStyle ? nil : SwipeGuard.tap { chatTask = task }, onOpen: SwipeGuard.tap { editing = task })
            .swipeToDelete { Task { await home.delete(task) } }
            .modifier(ReorderDrag(task: task, enabled: depth == 0 && !task.isCompleted))
            .contextMenu {
                if !notesStyle { Button { Task { await home.toggle(task) } } label: { Label(task.isCompleted ? "בטל סימון" : "סמן כבוצע", systemImage: "checkmark.circle") } }
                Button { editing = task } label: { Label("עריכה", systemImage: "pencil") }
                if section.kind == "shopping" && depth == 0 {
                    Button { Task { await home.setStaple(task, !task.isStaple) } } label: {
                        Label(task.isStaple ? "הסרה מהפריטים הקבועים" : "פריט קבוע (חוזר לרשימה בלחיצה)", systemImage: task.isStaple ? "pin.slash" : "pin")
                    }
                }
                if !notesStyle { Button { chatTask = task } label: { Label("שיחה על המשימה", systemImage: "bubble.left.and.bubble.right") } }
                if depth == 0 && !task.isCompleted {
                    Button { Task { await home.move(task, in: section, by: -1) } } label: { Label("הזז למעלה", systemImage: "arrow.up") }
                    Button { Task { await home.move(task, in: section, by: 1) } } label: { Label("הזז למטה", systemImage: "arrow.down") }
                }
                if depth == 0 && !notesStyle {
                    let targets = home.sections.filter { ($0.kind == "tasks" || $0.kind == "shopping") && $0.id != section.id }
                    if !targets.isEmpty {
                        Menu {
                            ForEach(targets) { target in Button((target.emoji.map { $0 + " " } ?? "") + target.name) { Task { await home.moveToSection(task.id, section: target) } } }
                        } label: { Label("העברה לקטגוריה…", systemImage: "arrow.right.doc.on.clipboard") }
                    }
                }
                Button(role: .destructive) { Task { await home.delete(task) } } label: { Label("מחיקה", systemImage: "trash") }
            }
    }
}

/// Long-press and drag a task onto another to reorder the list (the web app's drag handles).
private struct ReorderDrag: ViewModifier {
    @EnvironmentObject private var home: HomeStore
    let task: HTask
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.draggable(task.id) { Text(task.title).font(.hb(.body)).padding(10).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                .dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first else { return false }
                    Task { await home.drop(id, onto: task.id) }; return true
                }
        } else { content }
    }
}

struct TaskRow: View {
    @EnvironmentObject private var home: HomeStore
    let task: HTask
    let depth: Int
    let notesStyle: Bool
    var childCount = 0
    var expanded = true
    var onToggleExpand: (() -> Void)? = nil
    var onAddSubtask: (() -> Void)? = nil
    /// Shopping lists stay quiet: no assignee placeholder or subtask button unless they are used.
    var quiet = false
    var onChat: (() -> Void)? = nil
    let onOpen: () -> Void
    private static let dayMonth: DateFormatter = { let f = DateFormatter(); f.dateFormat = "d/M"; return f }()
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            if !notesStyle {
                if depth == 0 {
                    if childCount > 0 {
                        Button { onToggleExpand?() } label: { Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.wellnessSecondary).rotationEffect(.degrees(expanded ? 0 : 90)).frame(width: 24, height: 40).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel(expanded ? "כיווץ תתי־משימות" : "הרחבת תתי־משימות")
                    } else { Color.clear.frame(width: 6, height: 1) }
                }
                Button { guard !SwipeGuard.justSwiped else { return }; Task { await home.toggle(task) } } label: { checkbox.frame(width: 40, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel(task.isCompleted ? "בטל סימון \(task.title)" : "סמן \(task.title) כבוצע").accessibilityIdentifier("task-toggle-\(task.id)")
                    .sensoryFeedback(.success, trigger: task.isCompleted) { _, done in done }
            }
            VStack(alignment: .leading, spacing: 4) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let p = task.priority, p > 0 { Circle().fill(p == 3 ? Color.kindChores : p == 2 ? Color.kcalAmber : Color.proteinBlue).frame(width: 7, height: 7).accessibilityLabel(p == 3 ? "דחוף" : p == 2 ? "חשוב" : "רגיל") }
                        if let e = task.emoji { Text(e).font(.hb(.subheadline)) }
                        Text(task.title).font(.hb(.callout, notesStyle ? .semibold : .regular)).strikethrough(task.isCompleted).foregroundStyle(task.isCompleted ? Color.wellnessSecondary : Color.wellnessInk).multilineTextAlignment(.leading)
                    }
                    if notesStyle, let n = task.notes, !n.isEmpty { Text(Links.attributed(n)).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).lineLimit(4).multilineTextAlignment(.leading) }
                    badges
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, notesStyle ? 8 : 4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("task-open-\(task.id)")
            TaskExtrasStrip(task: task)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let onChat, let thread = home.chatThread(forTask: task.id) {
                // A conversation on the task: visible on the row, with its size and a dot when something new arrived.
                Button(action: onChat) {
                    HStack(spacing: 3) {
                        Image(systemName: thread.unread ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right").font(.system(size: 12, weight: .semibold))
                        Text("\(thread.count)").font(.hb(.caption, .bold)).monospacedDigit()
                    }
                    .foregroundStyle(thread.unread ? Color.wellnessOnPrimary : Color.proteinBlue)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(thread.unread ? Color.fatCoral : Color.proteinBlue.opacity(0.12), in: Capsule())
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(thread.unread ? "שיחה, \(thread.count) הודעות, יש חדשות" : "שיחה, \(thread.count) הודעות")
                    .accessibilityIdentifier("task-chat-\(task.id)")
            } else if let onChat, depth == 0, !task.isCompleted {
                // No conversation yet: a quiet bubble on every open task and shopping item, so people find that they can talk about it.
                Button(action: onChat) {
                    Image(systemName: "bubble.left").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.proteinBlue.opacity(0.75))
                        .frame(width: 34, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(quiet ? "פתיחת שיחה על הפריט" : "פתיחת שיחה על המשימה").accessibilityIdentifier("task-chat-\(task.id)")
            }
            if !task.assigneeIDs.isEmpty || (!notesStyle && !quiet) {
                AssigneeButton(currentID: task.assigneeIDs.first, size: 30, ids: task.assigneeIDs, badge: true) { id in Task { await home.setAssignee(task, to: id) } }.accessibilityIdentifier("task-assignee-\(task.id)")
            }
            if depth == 0, !notesStyle, !quiet, !task.isCompleted, let onAddSubtask {
                Button(action: onAddSubtask) { Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.wellnessSecondary).frame(width: 30, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("הוספת תת־משימה").accessibilityIdentifier("task-add-sub-\(task.id)")
            }
        }
        .padding(.horizontal, notesStyle ? 12 : 4)
        .background(notesStyle ? Color.wellnessCard : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(notesStyle ? Color.wellnessHairline : .clear))
    }
    /// Round checkbox (the web app's 20pt circle): hollow ring, filled with a check when done.
    private var checkbox: some View {
        ZStack {
            Circle().strokeBorder(task.isCompleted ? Color.clear : Color.wellnessSecondary.opacity(0.7), lineWidth: 1.6)
            if task.isCompleted { Circle().fill(Color.wellnessPrimary); Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.wellnessOnPrimary) }
        }.frame(width: 22, height: 22).animation(.snappy(duration: 0.2), value: task.isCompleted)
    }
    @ViewBuilder private var badges: some View {
        let items = badgeItems
        if !items.isEmpty {
            HStack(spacing: 5) {
                ForEach(items, id: \.text) { b in
                    Text(b.text).font(.hb(.caption, .medium)).monospacedDigit().padding(.horizontal, 8).frame(height: 22)
                        .foregroundStyle(b.fg).background(b.bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(b.stroke))
                }
            }
        }
    }
    private struct Badge { let text: String; let fg: Color; let bg: Color; let stroke: Color }
    private var badgeItems: [Badge] {
        var list: [Badge] = []
        if let q = task.quantity { list.append(Badge(text: "×\(q.formatted()) \(task.unit ?? "")".trimmingCharacters(in: .whitespaces), fg: Color.wellnessInk, bg: Color.wellnessChip, stroke: .clear)) }
        if let due = task.dueAt {
            let cal = Calendar.current
            let overdue = !task.isCompleted && cal.startOfDay(for: due) < cal.startOfDay(for: Date())
            let today = !task.isCompleted && cal.isDateInToday(due)
            // "היום 18:30", "מחר", "3/12–9/12": the day in words when it is close, the time when one is set.
            var text = cal.isDateInToday(due) ? "היום" : cal.isDateInTomorrow(due) ? "מחר" : Self.dayMonth.string(from: due)
            if let end = task.dueEndAt, !cal.isDate(end, inSameDayAs: due) { text = Self.dayMonth.string(from: due) + "–" + Self.dayMonth.string(from: end) }
            else if TaskDates.hasTime(due) { text += " " + due.formatted(.dateTime.hour().minute().locale(TaskDates.locale)) }
            list.append(overdue ? Badge(text: text, fg: Color.fatCoralText, bg: Color.kindChores.opacity(0.12), stroke: Color.kindChores.opacity(0.35))
                : today ? Badge(text: text, fg: Color.amberInk, bg: Color.amberTint, stroke: Color.kcalAmber.opacity(0.5))
                : Badge(text: text, fg: Color.wellnessSecondary, bg: .clear, stroke: Color.wellnessHairline))
        }
        if let price = task.price { list.append(Badge(text: "₪\(price.formatted())", fg: Color.wellnessSecondary, bg: Color.wellnessChip, stroke: .clear)) }
        if let place = task.location, !place.isEmpty { list.append(Badge(text: "📍 " + (place.count > 22 ? String(place.prefix(21)) + "…" : place), fg: Color.wellnessSecondary, bg: Color.wellnessChip, stroke: .clear)) }
        if let rule = task.repeatRule { list.append(Badge(text: "🔁 " + TaskRepeat.name(rule), fg: Color.wellnessSecondary, bg: Color.wellnessChip, stroke: .clear)) }
        if task.isStaple { list.append(Badge(text: "קבוע", fg: Color.proteinBlue, bg: Color.proteinBlue.opacity(0.12), stroke: .clear)) }
        let myID = home.me?.id
        let reminders = (home.reminders[task.id] ?? []).filter { ($0.status == "active" && $0.memberID == myID) || ($0.proposedBy == myID && $0.memberID != myID) }.count
        if reminders > 0, !task.isCompleted { list.append(Badge(text: reminders > 1 ? "🔔 \(reminders)" : "🔔", fg: Color.wellnessSecondary, bg: Color.wellnessChip, stroke: .clear)) }
        return list
    }
}

/// Reminders other members suggested to me, waiting for my approval (top of the home screen).
struct ReminderProposalsCard: View {
    @EnvironmentObject private var home: HomeStore
    @State private var busy = false
    var body: some View {
        let proposals = home.incomingProposals.filter { p in home.tasks.contains { $0.id == p.taskID } }
        if !proposals.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("הצעות לתזכורות", systemImage: "bell.badge").font(.hb(.headline, .semibold))
                ForEach(proposals) { p in
                    let task = home.tasks.first { $0.id == p.taskID }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(home.member(p.proposedBy)?.name ?? "") · \(task?.title ?? "")").font(.hb(.subheadline, .semibold))
                        Text(p.beforeDueMinutes != nil ? "לפני המועד" : p.repeatRule == "daily" ? "כל יום" : p.repeatRule == "weekly" ? "כל שבוע" : p.remindAt.formatted(.dateTime.day().month().hour().minute()))
                            .font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                        HStack {
                            Button("אישור") { busy = true; Task { await home.approveReminder(p); busy = false } }.buttonStyle(.borderedProminent).tint(Color.wellnessPrimary)
                            Button("דחייה", role: .destructive) { busy = true; Task { await home.removeReminder(p); busy = false } }
                        }.disabled(busy).font(.hb(.subheadline))
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).wellnessCard().accessibilityIdentifier("reminder-proposals")
        }
    }
}

/// Proactive assistant cards: open suggestions (apply or dismiss) and private notes for me (dismiss = mark read).
struct AssistantCards: View {
    @EnvironmentObject private var home: HomeStore
    @State private var applying: String?
    var body: some View {
        VStack(spacing: 8) {
            ForEach(home.suggestions) { s in
                card(emoji: s.emoji ?? "💡", text: s.summary, ring: Color.wellnessPrimary.opacity(0.3), id: s.id) {
                    HStack(spacing: 6) {
                        if s.isApplicable {
                            Button { applying = s.id; Task { await home.apply(s); applying = nil } } label: { Text("הוספה").font(.hb(.subheadline, .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 14).frame(minHeight: 40).foregroundStyle(Color.wellnessOnPrimary).background(Color.wellnessPrimary, in: Capsule()) }
                                .buttonStyle(PressableStyle()).disabled(applying == s.id).accessibilityIdentifier("suggestion-apply-\(s.id)")
                        }
                        dismissButton { Task { await home.dismiss(s) } }
                    }
                }
            }
            ForEach(home.notes) { n in
                card(emoji: "💜", text: n.summary, ring: Color(red: 0.85, green: 0.27, blue: 0.94).opacity(0.3), id: n.id) { dismissButton { Task { await home.markRead(n) } } }
            }
        }
    }
    private func card<Trailing: View>(emoji: String, text: String, ring: Color, id: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            Text(emoji).font(.system(size: 22)).accessibilityHidden(true)
            Text(text).font(.hb(.subheadline)).foregroundStyle(Color.wellnessInk).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(0)
            trailing().layoutPriority(1)
        }
        .padding(10)
        .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(ring, lineWidth: 1.2))
        .shadow(color: .black.opacity(0.05), radius: 1, y: 1).shadow(color: .black.opacity(0.08), radius: 10, y: 5)
        .transition(.scale.combined(with: .opacity)).accessibilityElement(children: .contain)
    }
    private func dismissButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.wellnessSecondary).frame(width: 40, height: 40).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("סגירה")
    }
}

/// Under a task's title: chips for the links in its notes and previews of its attachments, each opening directly.
struct TaskExtrasStrip: View {
    @EnvironmentObject private var home: HomeStore
    let task: HTask
    @State private var viewer = AttachmentViewerState()
    var body: some View {
        let links = Links.urls(in: task.notes ?? "")
        let files = home.attachments(task: task.id)
        if !links.isEmpty || !files.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(files.prefix(6)) { item in
                        Button { viewer.open(item) } label: {
                            if item.kind == "image" { AttachmentThumbnail(item: item, size: 34) }
                            else {
                                Label(item.fileName, systemImage: AttachmentThumbnail.icon(item.kind)).font(.hb(.caption, .semibold)).lineLimit(1).frame(maxWidth: 140)
                                    .padding(.horizontal, 10).frame(height: 28).foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule())
                            }
                        }.buttonStyle(.plain).accessibilityLabel("פתיחת \(item.fileName)").accessibilityIdentifier("task-attachment-\(item.id)")
                    }
                    if files.count > 6 { Text("+\(files.count - 6)").font(.hb(.caption, .semibold)).foregroundStyle(Color.wellnessSecondary) }
                    if viewer.loadingID != nil { ProgressView().controlSize(.small) }
                    ForEach(links.prefix(3), id: \.self) { NoteLinkChip(url: $0) }
                }
            }
            .attachmentViewer($viewer)
        }
    }
}
