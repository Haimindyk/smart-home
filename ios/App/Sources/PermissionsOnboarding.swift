import SwiftUI
import UserNotifications

/// Shown once after the first sign-in: asks for notifications and Apple Health with a line on why each helps.
/// Both are optional; "אחר כך" closes it for good (both can be turned on later from Settings).
struct PermissionsOnboarding: View {
    static let seenKey = "onboarding.permissions.v1"
    static var shouldShow: Bool {
        !UserDefaults.standard.bool(forKey: seenKey) && !ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-test-") }
    }

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var push = PushManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var healthAsked = false
    @State private var asking = false

    private var notificationsOn: Bool { push.authorization == .authorized || push.authorization == .provisional }
    private var notificationsAsked: Bool { push.authorization != .notDetermined }

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 12)
            Image(systemName: "sparkles").font(.system(size: 44, weight: .semibold)).foregroundStyle(.flame)
                .frame(width: 96, height: 96).background(Color.wellnessCard, in: Circle()).shadow(color: .black.opacity(0.06), radius: 16, y: 6)
            VStack(spacing: 8) {
                Text("עוד שני דברים קטנים").font(.hb(.title, .bold))
                Text("כדי שהאפליקציה תעבוד בשבילך. אפשר לשנות בכל רגע בהגדרות.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary).multilineTextAlignment(.center)
            }
            VStack(spacing: 12) {
                card(icon: "bell.badge.fill", tint: .fatCoral, title: "התראות",
                     text: "תזכורות שביקשת, ועדכונים מבני הבית על משימות ושיחות.",
                     done: notificationsAsked, doneText: notificationsOn ? "פעיל" : "כבוי") {
                    asking = true; Task { await push.enable(); asking = false }
                }.accessibilityIdentifier("onboarding-notifications")
                card(icon: "heart.fill", tint: .kcalAmber, title: "Apple Health",
                     text: "צעדים, קלוריות שנשרפו, שינה ואימונים, להתקדמות ולתובנות המאמן. קריאה בלבד.",
                     done: healthAsked, doneText: "מחובר") {
                    asking = true
                    Task { try? await store.health.requestAccess(); await store.loadTodayActivity(); healthAsked = true; asking = false }
                }.accessibilityIdentifier("onboarding-health")
            }
            Spacer()
            Button { finish() } label: { Text(notificationsAsked && healthAsked ? "יאללה, מתחילים" : "אחר כך").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButton()).disabled(asking).accessibilityIdentifier("onboarding-done")
        }
        .padding(24)
        .wellnessScreen()
        .task { await push.refresh(); healthAsked = store.healthConnected }
        .interactiveDismissDisabled(asking)
        .onDisappear { UserDefaults.standard.set(true, forKey: Self.seenKey) }
    }

    private func card(icon: String, tint: Color, title: String, text: String, done: Bool, doneText: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.hb(.headline, .semibold))
                Text(text).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if done {
                Label(doneText, systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon).font(.hb(.footnote, .semibold)).foregroundStyle(Color.wellnessPrimary)
            } else {
                Button("אפשר", action: action).font(.hb(.subheadline, .bold)).buttonStyle(.borderedProminent).tint(Color.wellnessPrimary).disabled(asking)
            }
        }.wellnessCard(padding: 14)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        dismiss()
    }
}
