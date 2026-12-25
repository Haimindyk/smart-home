import Combine
import SwiftUI

@main
struct WellnessApp: App {
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate
    @StateObject private var store = AppStore()
    @StateObject private var home = HomeStore()
    init() {}
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            AppRoot()
                .task { PhoneConnectivity.shared.start(store: store, home: home); PushManager.shared.bind(store) }
                .environmentObject(store)
                .environmentObject(home)
                .task { home.bind(store); WidgetBridge.home = home; WidgetBridge.store = store }
                // Widgets show what the app last saw; ticks made on a widget or a notification are sent from here.
                .onReceive(home.objectWillChange.merge(with: store.objectWillChange).debounce(for: .seconds(1), scheduler: RunLoop.main)) { _ in
                    WidgetBridge.publish()
                    PhoneConnectivity.shared.publishHousehold(home: home, store: store)
                    Task { await WidgetBridge.drainInbox() }
                }
                // Meal and weigh-in reminders depend on health data only, not on every household change.
                .onReceive(store.objectWillChange.debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in
                    HealthReminders.reschedule(store: store)
                }
                // "Time to leave": events and tasks with a place and a time (worked out on the phone, at most every 15 minutes).
                .onReceive(home.objectWillChange.debounce(for: .seconds(5), scheduler: RunLoop.main)) { _ in
                    Task { await LeaveNow.shared.reschedule(home: home) }
                }
                .onChange(of: store.phase) { _, phase in if phase != .signedIn { home.reset() } }
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he_IL"))
                .tint(Color.wellnessPrimary)
                .overlay {
                    // Keep meals and Health data out of the app-switcher snapshot.
                    if scenePhase != .active { Color.wellnessCanvas.ignoresSafeArea().overlay(Image(systemName: "heart.fill").font(.hb(.largeTitle))) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, store.phase == .signedIn, !store.refreshedRecently { Task { await store.refresh(); await home.refresh(); await store.autoImportIfNeeded() } }
                }
        }
    }
}

private struct AppRoot: View {
    @EnvironmentObject private var store: AppStore
    private var showAlert: Binding<Bool> {
        Binding(get: { store.error != nil && store.phase != .retry }, set: { if !$0 { store.error = nil } })
    }
    @ViewBuilder private var content: some View {
        switch store.phase {
        case .starting, .signingOut:
            ProgressView("פותחים את היום שלך…").frame(maxWidth: .infinity, maxHeight: .infinity).wellnessScreen()
        case .signedOut: LoginScreen()
        case .signedIn: RootShell()
        case .retry:
            ContentUnavailableView {
                Label("החיבור לא הושלם", systemImage: "wifi.exclamationmark")
            } description: { Text(store.error ?? "אפשר לנסות שוב") }
            actions: { Button("נסה שוב") { Task { await store.start() } }.buttonStyle(PrimaryButton()) }
        }
    }
    var body: some View {
        content
            .task { await store.start() }
            .sensoryFeedback(.success, trigger: store.phase) { old, new in old == .signedOut && new == .signedIn }
            .alert("לא הצלחנו להשלים", isPresented: showAlert) {
                Button("סגור", role: .cancel) { store.error = nil }
            } message: { Text(store.error ?? "") }
    }
}

private struct LoginScreen: View {
    @EnvironmentObject private var store: AppStore
    @State private var pin = ""
    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            Image(systemName: "heart.fill").font(.hb(.largeTitle, .semibold)).imageScale(.large).foregroundStyle(.brand).padding(30).background(Color.wellnessCard, in: Circle()).shadow(color: .black.opacity(0.06), radius: 18, y: 8)
            VStack(spacing: 8) {
                Text("טוב שחזרת").font(.hb(.largeTitle, .bold))
                Text("אותו קוד, אותם נתונים").foregroundStyle(Color.wellnessSecondary)
            }
            HStack(spacing: 14) {
                // 4 dots for a family code; past the 4th digit they grow to 8, so the 8-digit demo code visibly fits.
                ForEach(0..<(pin.count > 4 ? 8 : 4), id: \.self) { index in
                    Circle().fill(index < pin.count ? Color.wellnessInk : Color.primary.opacity(0.15)).frame(width: 14, height: 14)
                        .scaleEffect(index < pin.count ? 1.15 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: pin.count)
                }
            }.environment(\.layoutDirection, .leftToRight).animation(.spring(response: 0.3, dampingFraction: 0.8), value: pin.count > 4).accessibilityHidden(true).sensoryFeedback(.selection, trigger: pin.count)
            SecureField("הקוד האישי שלך", text: $pin)
                .keyboardType(.numberPad).textContentType(.password)
                .multilineTextAlignment(.center).font(.hb(.title2)).monospacedDigit()
                .padding(22).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous)).shadow(color: .black.opacity(0.04), radius: 12, y: 4)
                .privacySensitive()
                // 4 digits for a family member; the 8-digit demo code opens sample data (App Review).
                .onChange(of: pin) { _, value in pin = String(value.filter { $0.isASCII && $0.isNumber }.prefix(8)) }
            Button { Task { let code = pin; pin = ""; await store.login(code) } } label: {
                if store.busy { ProgressView().tint(Color.wellnessOnPrimary) } else { Text("כניסה") }
            }.buttonStyle(PrimaryButton()).disabled(!(pin.count == 4 || pin == AppStore.demoCode) || store.busy)
            Spacer(); Spacer()
        }.padding(28).frame(maxWidth: 480).frame(maxWidth: .infinity).wellnessScreen()
    }
}
