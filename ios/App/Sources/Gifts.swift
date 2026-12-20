import SwiftUI
import WellnessCore

/// Gift ideas for a birthday (or for any member): everyone in the household sees and adds them, except the person
/// they are for — the server never sends them those rows. "אני קונה" marks an idea as taken so nobody buys it twice.
struct GiftListView: View {
    @EnvironmentObject private var home: HomeStore
    /// The birthday the list belongs to (nil: every idea, grouped by who it is for).
    var event: HEvent? = nil
    @State private var title = ""
    @State private var price = ""
    @State private var link = ""
    @State private var forMember: String?
    @State private var saving = false

    /// The birthday person when they are a member (the first participant of the event).
    private var birthdayMember: HMember? {
        guard let id = event?.participantIDs.first else { return nil }
        return home.members.first { $0.id == id }
    }
    private var isMine: Bool { birthdayMember != nil && birthdayMember?.id == home.me?.id }
    private var shown: [HGift] {
        guard let event else { return home.gifts }
        return home.gifts.filter { $0.eventID == event.id || ($0.eventID == nil && $0.forMemberID != nil && $0.forMemberID == birthdayMember?.id) }
    }
    private func name(_ gift: HGift) -> String {
        if let id = gift.forMemberID, let m = home.members.first(where: { $0.id == id }) { return m.name }
        return gift.forName ?? "אחר"
    }

    var body: some View {
        List {
            if isMine {
                Section {
                    Label("הרשימה הזו מוסתרת ממך – שלא תדע/י מה מכינים לך 🎁", systemImage: "eye.slash")
                        .font(.hb(.callout)).foregroundStyle(Color.wellnessSecondary)
                }
            } else {
                Section {
                    TextField("רעיון למתנה", text: $title).accessibilityIdentifier("gift-title")
                    TextField("מחיר משוער", text: $price).keyboardType(.decimalPad)
                    TextField("קישור (לא חובה)", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if event == nil {
                        Picker("בשביל", selection: $forMember) {
                            Text("בחרו").tag(String?.none)
                            ForEach(home.members.filter { $0.id != home.me?.id }) { m in Text(m.name).tag(Optional(m.id)) }
                        }
                    }
                    Button { add() } label: { Label("הוספה", systemImage: "plus.circle.fill") }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || saving || (event == nil && forMember == nil))
                        .accessibilityIdentifier("gift-add")
                } footer: {
                    Text(birthdayMember.map { "\($0.name) לא יראה את הרשימה." } ?? "מי שהמתנה בשבילו לא רואה את הרשימה.")
                }
                let groups = Dictionary(grouping: shown, by: name).sorted { $0.key < $1.key }
                if shown.isEmpty {
                    Section { Text("עוד אין רעיונות.").foregroundStyle(Color.wellnessSecondary) }
                }
                ForEach(groups, id: \.key) { group in
                    Section(event == nil ? "🎁 \(group.key)" : "רעיונות") {
                        ForEach(group.value) { gift in row(gift) }
                    }
                }
            }
        }
        .wellnessList()
        .navigationTitle(event.map { "מתנות · \($0.title)" } ?? "רשימת מתנות")
        .navigationBarTitleDisplayMode(.inline)
        .task { await home.loadGifts() }
        .refreshable { await home.loadGifts() }
    }

    private func row(_ gift: HGift) -> some View {
        let taken = gift.takenBy != nil
        let takenByMe = gift.takenBy == home.me?.id
        let buyer = gift.takenBy.flatMap { id in home.members.first { $0.id == id }?.name }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(gift.title).font(.hb(.body, .semibold)).strikethrough(taken && !takenByMe)
                let detail = [gift.price.map { "₪\(Int($0.rounded()))" }, taken ? "🛍️ " + (takenByMe ? "אני קונה" : "\(buyer ?? "מישהו") קונה") : nil].compactMap { $0 }
                if !detail.isEmpty { Text(detail.joined(separator: " · ")).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
            }
            Spacer()
            if let url = gift.url { Link(destination: url) { Image(systemName: "link") }.accessibilityLabel("פתיחת הקישור") }
            if !taken || takenByMe {
                Button(takenByMe ? "ביטול" : "אני קונה") { Task { await home.setGiftTaken(gift, !takenByMe) } }
                    .font(.hb(.caption, .semibold)).buttonStyle(.bordered).accessibilityIdentifier("gift-take-\(gift.id)")
            }
        }
        .accessibilityElement(children: .combine)
        .swipeActions { Button("מחיקה", role: .destructive) { Task { await home.deleteGift(gift) } } }
    }

    private func add() {
        let text = title.trimmingCharacters(in: .whitespaces)
        let amount = Double(price.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) })
        let member = event == nil ? forMember : birthdayMember?.id
        let forName = member == nil ? event?.title : nil
        saving = true
        Task {
            if await home.addGift(title: text, forMember: member, forName: forName, eventID: event?.id, price: amount, url: link.trimmingCharacters(in: .whitespaces)) {
                title = ""; price = ""; link = ""
            }
            saving = false
        }
    }
}
