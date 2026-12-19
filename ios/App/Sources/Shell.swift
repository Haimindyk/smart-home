import SwiftUI

enum RootTab: String, CaseIterable {
    case home = "הבית", calendar = "לוח שנה", health = "בריאות"
    var icon: String { switch self { case .home: "house.fill"; case .calendar: "calendar"; case .health: "heart.text.square.fill" } }
}
enum HealthTab: String, CaseIterable {
    case today = "היום", workouts = "אימונים", health = "פעילות", insights = "תובנות", progress = "התקדמות"
}

/// Top-level navigation: household home, calendar, health. The add button adapts to the current tab.
struct RootShell: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var home: HomeStore
    @State private var tab: RootTab = .home
    @State private var started = false
    @State private var onboarding = false
    @State private var addMenu = false
    @State private var addChoice: HomeAddChoice?
    @State private var shellSheet: ShellSheet?
    @State private var nextChat: ChatTarget?
    @ObservedObject private var router = ChatRouter.shared
    /// Sheets opened from the home "+" menu or a message notification.
    private enum ShellSheet: Identifiable {
        case section, newChat, assistant, chat(ChatTarget)
        var id: String { switch self { case .section: "section"; case .newChat: "newChat"; case .assistant: "assistant"; case .chat(let t): "chat-" + t.id } }
    }
    @State private var addingMeal = false
    @State private var addingTask = false
    @State private var addingEvent = false
    @State private var aiPrompt = false
    @State private var healthSetup = false
    @State private var watchInstall = false
    @ObservedObject private var watch = PhoneConnectivity.shared
    @StateObject private var network = NetworkMonitor()
    @ObservedObject private var analysis = MealAnalysisCenter.shared
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        Group {
            switch tab {
            case .home: HomeScreen()
            case .calendar: CalendarScreen()
            case .health: HealthShell()
            }
        }
        .transition(.opacity)
        .sensoryFeedback(.selection, trigger: tab)
        // First launch: notifications and Apple Health, explained, once.
        // Then, once per install, whether personal data may go to the third-party AI services.
        .onAppear { if PermissionsOnboarding.shouldShow { onboarding = true } else if AIConsentPrompt.shouldShow { aiPrompt = true } }
        .sheet(isPresented: $onboarding, onDismiss: { Task { await PushManager.shared.refresh() }; if AIConsentPrompt.shouldShow { aiPrompt = true } }) { PermissionsOnboarding().environmentObject(store).presentationDetents([.large]) }
        .sheet(isPresented: $aiPrompt, onDismiss: { offerHealthSetup(); offerWatchInstall() }) { AIConsentPrompt().environmentObject(store).presentationDetents([.large]) }
        // The first visit to the health area, with no goals yet: a short goal setup, offered once.
        .onChange(of: tab) { _, _ in offerHealthSetup() }
        .onChange(of: store.diaryLoaded) { _, _ in offerHealthSetup() }
        .fullScreenCover(isPresented: $healthSetup, onDismiss: offerWatchInstall) { ProfileGoalsSheet(firstRun: true).environmentObject(store) }
        // An Apple Watch is paired but the app isn't on it: after each update, once, point to where it is installed
        // (until the person asks not to be reminded again).
        .onChange(of: watch.link) { _, _ in offerWatchInstall() }
        .alert("להתקין את K&H בשעון?", isPresented: $watchInstall) {
            Button("לאפליקציית Watch") { if let url = URL(string: "itms-watchs://") { UIApplication.shared.open(url) } }
            Button("אחר כך", role: .cancel) {}
            Button("אל תזכירו לי יותר") { UserDefaults.standard.set(true, forKey: Self.watchPromptNeverKey) }
        } message: {
            Text("האפליקציה בשעון מציגה את הרשימות, מים, ארוחות ואימונים, ועובדת גם בלי האייפון. באפליקציית Watch גוללים ל״אפליקציות זמינות״ ומקישים ״התקן״ ליד K&H. בשעון מקישים ״התחברות דרך האייפון״, בלי להקליד קוד.")
        }
        // Widgets and the workout Live Activity open the matching tab.
        .onOpenURL { url in
            guard url.scheme == "khome" else { return }
            switch url.host {
            case "health": tab = .health
            case "home": tab = .home
            // The shopping widget: that list on the home screen.
            case "shopping":
                tab = .home
                if let id = url.pathComponents.dropFirst().first, home.sections.contains(where: { $0.id == id }) { home.selectedSectionID = id }
            default: break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, started { home.startRealtime(); Task { await home.refreshIfLive(); await PushManager.shared.refresh() }; analysis.resumeIfNeeded(store: store) }
            if phase == .background { home.stopRealtime() }
        }
        // Other household members' changes arrive over the realtime channel (like the web app). This poll is the
        // fallback: every 25 s while the channel is down, every 2 minutes while it is up.
        .task(id: tab) { guard tab != .health else { return }; while !Task.isCancelled { try? await Task.sleep(for: .seconds(home.realtimeConnected ? 120 : 25)); if !Task.isCancelled, scenePhase == .active { await home.refreshIfLive() } } }
        .onChange(of: home.openHealthRequested) { _, requested in if requested { home.openHealthRequested = false; withAnimation(.snappy) { tab = .health } } }
        .task { home.bind(store); if !started { started = true; offerWatchInstall(); tab = store.startsOnHealth ? .health : .home; analysis.resumeIfNeeded(store: store); await home.refresh(); home.startRealtime(); await PushManager.shared.refresh(); await PushManager.shared.uploadIfPossible() } }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if !network.online { OfflineBanner(pending: home.pendingWrites.count).transition(.move(edge: .top).combined(with: .opacity)) }
                if !home.refusedWrites.isEmpty { RefusedWritesBanner() }
                NotificationsOffBanner()
            }
        }
        .animation(.snappy, value: network.online)
        .onChange(of: network.online) { _, online in if online, started { Task { await home.refreshIfLive() } } }
        .onChange(of: store.addMealRequested) { _, requested in if requested { store.addMealRequested = false; addingMeal = true } }
        .fullScreenCover(isPresented: $addingMeal) { MealCameraScreen().environmentObject(store).environmentObject(home) }
        .sheet(item: Binding(get: { analysis.presentingMealID.flatMap { id in store.meals.first { $0.id == id } } }, set: { if $0 == nil { analysis.presentingMealID = nil } })) { meal in
            NavigationStack { MealDetailScreen(initial: meal) }.environmentObject(store).presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $analysis.presenting) { MealReviewSheet(center: analysis).environmentObject(store).presentationDragIndicator(.visible) }
        // The AI asked a question while the camera screen was closed: answer from the banner.
        .sheet(isPresented: Binding(get: { analysis.answering && !addingMeal }, set: { analysis.answering = $0 })) { MealQuestionSheet(center: analysis).environmentObject(store).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
        .overlay(alignment: .bottom) { MealAnalysisBanner(center: analysis).padding(.bottom, 104).animation(.snappy, value: analysis.phase) }
        // The home "+": four tiles; the chosen one opens once the menu has closed.
        .sheet(isPresented: $addMenu, onDismiss: openChoice) {
            HomeAddMenu { addChoice = $0 }.environmentObject(home).presentationDetents([.height(560), .large]).presentationDragIndicator(.visible)
                .presentationCornerRadius(32).presentationBackground(Color.wellnessCanvas)
        }
        .sheet(item: $shellSheet, onDismiss: { if let target = nextChat { nextChat = nil; shellSheet = .chat(target) } }) { which in
            switch which {
            case .section: SectionEditorSheet(section: nil).environmentObject(home)
            case .newChat: NewChatSheet { nextChat = $0 }.environmentObject(home).presentationDragIndicator(.visible)
            case .assistant: AssistantSheet().environmentObject(store).environmentObject(home)
            case .chat(let target): ChatSheet(target: target).environmentObject(home).presentationDragIndicator(.visible)
            }
        }
        // A message notification was tapped: open its conversation once the household data has it.
        .onChange(of: router.route) { _, _ in openRoutedChat() }
        .onChange(of: home.tasks.count) { _, _ in openRoutedChat() }
        .sheet(isPresented: $addingTask) { QuickAddSheet().environmentObject(home).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
        .sheet(isPresented: $addingEvent) { EventEditorSheet(event: nil).environmentObject(home).presentationDragIndicator(.visible) }
    }
    private func openChoice() {
        guard let choice = addChoice else { return }
        addChoice = nil
        switch choice {
        case .task(let sectionID): if let sectionID { home.selectedSectionID = sectionID }; addingTask = true
        case .section: shellSheet = .section
        case .chat: shellSheet = .newChat
        case .assistant: shellSheet = .assistant
        }
    }
    private func openRoutedChat() {
        guard let route = router.route else { return }
        let target: ChatTarget?
        switch route {
        case .task(let id): target = home.tasks.first { $0.id == id }.map { .task($0) }
        case .section(let id): target = home.sections.first { $0.id == id }.map { .section($0) }
        }
        guard let target else { return }      // not loaded yet: tried again when the tasks arrive
        router.route = nil
        tab = .home
        shellSheet = .chat(target)
    }
    private static let watchPromptKey = "watchInstallPromptVersion"
    private static let watchPromptNeverKey = "watchInstallPromptNever"
    private func offerWatchInstall() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        guard watch.link == .paired, !onboarding, !aiPrompt, !healthSetup, !watchInstall,
              UserDefaults.standard.string(forKey: Self.watchPromptKey) != version, !UserDefaults.standard.bool(forKey: Self.watchPromptNeverKey),
              !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-test") }) else { return }
        UserDefaults.standard.set(version, forKey: Self.watchPromptKey)
        watchInstall = true
    }
    private func offerHealthSetup() {
        guard tab == .health, !onboarding, !aiPrompt, !healthSetup, store.needsHealthSetup else { return }
        store.markHealthSetupOffered(); healthSetup = true
    }
    private var bar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(RootTab.allCases, id: \.self) { item in
                    Button { withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.8)) { tab = item } } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.icon).font(.hb(.title3)).symbolEffect(.bounce, value: tab == item)
                            if !typeSize.isAccessibilitySize { Text(item.rawValue).font(.hb(.caption, .semibold)).lineLimit(1) }
                        }
                        .foregroundStyle(tab == item ? Color.wellnessInk : Color.wellnessInk.opacity(0.8))
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                        .background { if tab == item { Capsule().fill(Color.primary.opacity(0.08)).matchedGeometryEffect(id: "pill", in: pill) } }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityLabel(item.rawValue).accessibilityAddTraits(tab == item ? [.isSelected] : [])
                    .accessibilityIdentifier("root-\(String(describing: item))")
                }
            }
            .padding(6).background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.wellnessHairline))
            .shadow(color: .black.opacity(0.08), radius: 18, y: 6)
            Button {
                switch tab { case .home: addMenu = true; case .calendar: addingEvent = true; case .health: addingMeal = true }
            } label: {
                Image(systemName: "plus").font(.hb(.title2, .bold)).foregroundStyle(Color.wellnessOnPrimary)
                    .frame(width: 66, height: 66).background(Color.wellnessPrimary, in: Circle()).shadow(color: .black.opacity(0.18), radius: 12, y: 5)
            }.buttonStyle(PressableStyle())
                .accessibilityLabel(tab == .home ? "הוספה" : tab == .calendar ? "הוספת אירוע" : "הוספת ארוחה").accessibilityIdentifier("add-meal")
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 5)
        .background(alignment: .bottom) {
            LinearGradient(colors: [Color.wellnessCanvas.opacity(0), Color.wellnessCanvas.opacity(0.96), Color.wellnessCanvas], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
    }
}

/// Shared selection for the health module's top tabs.
final class HealthNav: ObservableObject { @Published var tab: HealthTab = .today }

/// The health module: nutrition day, workouts, Apple Health activity, progress.
struct HealthShell: View {
    @StateObject private var nav = HealthNav()
    var body: some View {
        Group {
            switch nav.tab {
            case .today: TodayScreen()
            case .workouts: WorkoutsScreen()
            case .health: ActivityScreen()
            case .insights: InsightsScreen()
            case .progress: ProgressScreen()
            }
        }
        .environmentObject(nav)
        .sensoryFeedback(.selection, trigger: nav.tab)
    }
}

/// Pill tabs shown at the top of each health root screen. Attached inside each screen's navigation stack,
/// so pushed detail screens (meal, plan) cover it instead of hiding their navigation bar behind it.
struct HealthTabBar: View {
    @EnvironmentObject private var nav: HealthNav
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(HealthTab.allCases, id: \.self) { item in
                    Button { withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82)) { nav.tab = item } } label: {
                        Text(item.rawValue).font(.hb(.subheadline, .semibold)).padding(.horizontal, 11).frame(minHeight: 36)
                            .foregroundStyle(nav.tab == item ? Color.wellnessInk : Color.wellnessSecondary)
                            .background { if nav.tab == item { Capsule().fill(Color.wellnessCard).overlay(Capsule().strokeBorder(Color.wellnessInk, lineWidth: 1.5)).matchedGeometryEffect(id: "seg", in: pill) } else { Capsule().strokeBorder(Color.wellnessHairline) } }
                    }.buttonStyle(.plain).accessibilityAddTraits(nav.tab == item ? [.isSelected] : [])
                        .accessibilityIdentifier("tab-\(String(describing: item))")
                }
            }.padding(.horizontal, 16).padding(.vertical, 4)
        }.frame(height: 48).background(Color.wellnessCanvas)
    }
}
