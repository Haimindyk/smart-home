import SwiftUI

/// Members the signed-in member blocked, with a way to unblock (Settings > משתמשים חסומים).
struct BlockedMembersScreen: View {
    @EnvironmentObject private var home: HomeStore
    var body: some View {
        List {
            if home.blocked.isEmpty {
                ContentUnavailableView("אין משתמשים חסומים", systemImage: "hand.raised",
                                       description: Text("אפשר לחסום מישהו בלחיצה ארוכה על הודעה שלו בשיחה. ההודעות שלו יוסתרו ולא יגיעו ממנו התראות."))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(home.members.filter { home.blocked.contains($0.id) }) { member in
                        HStack(spacing: 12) {
                            MemberAvatar(member: member, size: 36)
                            Text(member.name).font(.hb(.body, .semibold))
                            Spacer()
                            Button("ביטול חסימה") { Task { await home.setBlocked(member.id, false) } }
                                .font(.hb(.subheadline, .semibold)).buttonStyle(.bordered).tint(Color.wellnessPrimary)
                        }
                    }
                } footer: { Text("הודעות ממשתמש חסום מוסתרות ולא נשלחות אליך עליהן התראות.") }
            }
        }
        .wellnessList().navigationTitle("משתמשים חסומים").navigationBarTitleDisplayMode(.inline)
        .task { await home.loadRecentComments() }
    }
}
