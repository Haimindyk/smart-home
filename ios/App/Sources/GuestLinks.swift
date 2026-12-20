import SwiftUI
import WellnessCore

/// A view-only link to one list for someone outside the household (a babysitter, a grandparent at the shop): it
/// opens on the web without signing in, shows the list as it is now, and stops working when it expires or is revoked.
struct GuestLinkSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let section: HSection
    @State private var days = 7
    @State private var links: [HGuestLink] = []
    @State private var creating = false
    @State private var created: URL?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("תוקף", selection: $days) {
                        Text("יום").tag(1); Text("שבוע").tag(7); Text("חודש").tag(30)
                    }.pickerStyle(.segmented).accessibilityIdentifier("guest-days")
                    Button { create() } label: {
                        HStack { Label("יצירת קישור", systemImage: "link.badge.plus"); if creating { Spacer(); ProgressView() } }
                    }.disabled(creating).accessibilityIdentifier("guest-create")
                    if let created {
                        ShareLink(item: created, message: Text("״\(section.name)״ – צפייה בלבד")) { Label("שליחת הקישור", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("guest-share")
                        Button { UIPasteboard.general.url = created; home.notice = "הקישור הועתק" } label: { Label("העתקה", systemImage: "doc.on.doc") }
                    }
                    if failed { Text("לא הצלחנו ליצור קישור. בדקו חיבור ונסו שוב.").font(.hb(.caption)).foregroundStyle(Color.fatCoral) }
                } footer: {
                    Text("מי שמקבל את הקישור רואה את הרשימה כמו שהיא עכשיו, בלי להתחבר ובלי אפשרות לשנות. אפשר לבטל בכל רגע.")
                }
                if !links.isEmpty {
                    Section("קישורים פעילים") {
                        ForEach(links) { link in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("עד \(link.expiresAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()))").font(.hb(.callout))
                                    Text("…" + link.token.suffix(6)).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary).monospaced()
                                }
                                Spacer()
                                if let url = link.url { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("שליחת הקישור").buttonStyle(.borderless) }
                                Button("ביטול", role: .destructive) { revoke(link) }.buttonStyle(.borderless).accessibilityIdentifier("guest-revoke-\(link.id)")
                            }
                            .accessibilityElement(children: .contain)
                        }
                    }
                }
            }
            .wellnessList()
            .navigationTitle("קישור לאורח").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
            .task { links = await home.guestLinks(for: section) }
        }
    }

    private func create() {
        creating = true; failed = false
        Task {
            if let url = await home.guestLink(for: section, days: days) { created = url; links = await home.guestLinks(for: section) }
            else { failed = true }
            creating = false
        }
    }
    private func revoke(_ link: HGuestLink) {
        Task {
            if await home.revokeGuestLink(link) {
                links.removeAll { $0.id == link.id }
                if created == link.url { created = nil }
            }
        }
    }
}
