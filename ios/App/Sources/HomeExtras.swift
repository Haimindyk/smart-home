import SwiftUI
import WellnessCore

// MARK: - Section editor

struct SectionEditorSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let section: HSection?
    @State private var name = ""
    @State private var emoji = ""
    @State private var kind = "tasks"
    @State private var audience = Audience.household
    @State private var sharedWith: Set<String> = []
    @State private var tools: Set<String>? = nil
    private let toolNames = [("scan", "סריקת ברקוד", "barcode.viewfinder"), ("share", "שיתוף הרשימה", "square.and.arrow.up"), ("prices", "השוואת מחירים", "chart.line.downtrend.xyaxis")]
    private var shownTools: Set<String> { tools ?? (section?.toolSet ?? (kind == "shopping" ? ["scan", "share", "prices"] : [])) }
    @State private var confirmDelete = false
    enum Audience: String, CaseIterable { case household, personal, shared }
    private static let kinds: [(id: String, name: String, icon: String)] = [
        ("tasks", "משימות", "checklist"), ("shopping", "קניות", "cart.fill"), ("chores", "מטלות", "arrow.triangle.2.circlepath"),
        ("info", "מידע", "note.text"), ("medical", "תורים וטיפולים", "cross.case.fill"), ("documents", "מסמכים", "doc.text.fill"),
        ("renewals", "חידושים ותשלומים", "arrow.clockwise.circle.fill"),
    ]
    private var others: [HMember] { home.members.filter { $0.id != home.me?.id } }
    private var existingSharing: HSharing? { section.map { home.sharing(of: $0) } }
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("שם הקטגוריה", text: $name).accessibilityIdentifier("section-name"); TextField("אימוג׳י (לא חובה)", text: $emoji) }
                if section == nil {
                    Section("סוג") { kindGrid }
                    if kind == "tasks" || kind == "shopping" { toolsSection }
                    audienceSection
                } else {
                    if let section, section.kind == "tasks" || section.kind == "shopping" { toolsSection }
                    switch existingSharing {
                    case .personal?: Section { Label("קטגוריה אישית — רק את/ה רואים אותה", systemImage: "lock.fill").foregroundStyle(Color.wellnessSecondary) }
                    case .shared?: Section { memberPicker } header: { Text("משותפת עם") } footer: { Text("רק מי שבחרת רואה את הקטגוריה ואת מה שבתוכה, כולל קבצים מצורפים.") }
                    default: EmptyView()
                    }
                    Section { Button("מחיקת הקטגוריה", role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity) } footer: { Text("המשימות והמטלות שבקטגוריה יימחקו איתה.") }
                }
            }
            .wellnessList().navigationTitle(section == nil ? "קטגוריה חדשה" : "עריכת קטגוריה").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("שמירה") { Task { await save(); dismiss() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (section == nil && audience == .shared && sharedWith.isEmpty)).accessibilityIdentifier("section-save")
                }
            }
            .confirmationDialog("למחוק את הקטגוריה?", isPresented: $confirmDelete, titleVisibility: .visible) { Button("מחיקה", role: .destructive) { if let section { Task { await home.delete(section); dismiss() } } } }
            .onAppear {
                if let section {
                    name = section.name; emoji = section.emoji ?? ""; kind = section.kind
                    if case .shared(let ids) = home.sharing(of: section) { sharedWith = Set(ids.filter { $0 != home.me?.id }) }
                }
            }
        }
    }
    private func save() async {
        if let section {
            await home.rename(section, name: name, emoji: emoji)
            if let tools, tools != section.toolSet { await home.setTools(section, toolNames.map { $0.0 }.filter { tools.contains($0) }) }
            if case .shared(let ids) = home.sharing(of: section), Set(ids.filter { $0 != home.me?.id }) != sharedWith {
                await home.setSharedMembers(section, memberIDs: home.members.map(\.id).filter { sharedWith.contains($0) })
            }
        } else {
            let sharing: HSharing = switch audience {
            case .household: .household
            case .personal: .personal
            case .shared: .shared(home.members.map(\.id).filter { sharedWith.contains($0) })
            }
            await home.addSection(name: name, emoji: emoji, kind: kind, sharing: sharing, tools: toolNames.map { $0.0 }.filter { shownTools.contains($0) })
        }
    }
    private var kindGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(Self.kinds, id: \.id) { option in
                let on = kind == option.id
                Button { withAnimation(.snappy) { kind = option.id; if name.trimmingCharacters(in: .whitespaces).isEmpty, ["medical", "documents", "renewals"].contains(option.id) { name = option.name } } } label: {
                    VStack(spacing: 6) {
                        Image(systemName: option.icon).font(.system(size: 18, weight: .semibold))
                        Text(option.name).font(.hb(.caption, .semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64).padding(.horizontal, 4)
                    .foregroundStyle(on ? Color.wellnessOnPrimary : Color.wellnessInk)
                    .background(on ? Color.wellnessPrimary : Color.wellnessChip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected] : []).accessibilityIdentifier("section-kind-\(option.id)")
            }
        }.padding(.vertical, 4)
    }
    private var audienceSection: some View {
        Section {
            Picker("מי רואה", selection: $audience.animation()) {
                Text("כל הבית").tag(Audience.household)
                Text("רק אני").tag(Audience.personal)
                Text("חלק מהבית").tag(Audience.shared)
            }.pickerStyle(.segmented).accessibilityIdentifier("section-audience")
            if audience == .shared { memberPicker }
        } header: { Text("מי רואה את הקטגוריה") } footer: {
            switch audience {
            case .household: Text("כל בני הבית רואים ומקבלים עדכונים.")
            case .personal: Text("רק את/ה תראו אותה ואת מה שבתוכה. בלי התראות לאחרים ובלי היסטוריה משותפת.")
            case .shared: Text("רק מי שבחרת יראה אותה ואת מה שבתוכה, כולל קבצים מצורפים. אפשר לשנות בכל עת.")
            }
        }
    }
    private var memberPicker: some View {
        ForEach(others) { m in
            let on = sharedWith.contains(m.id)
            Button { if on { sharedWith.remove(m.id) } else { sharedWith.insert(m.id) } } label: {
                HStack(spacing: 12) {
                    MemberAvatar(member: m, size: 32)
                    Text(m.name).foregroundStyle(Color.wellnessInk)
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Color.wellnessPrimary : Color.wellnessSecondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected] : []).accessibilityIdentifier("section-share-\(m.id)")
        }
    }
}

extension SectionEditorSheet {
    var toolsSection: some View {
        Section {
            ForEach(toolNames.indices, id: \.self) { i in
                let tool = toolNames[i]
                Toggle(isOn: Binding(get: { shownTools.contains(tool.0) }, set: { on in var next = shownTools; if on { next.insert(tool.0) } else { next.remove(tool.0) }; tools = next })) {
                    Label(tool.1, systemImage: tool.2)
                }.tint(Color.wellnessPrimary).accessibilityIdentifier("section-tool-\(tool.0)")
            }
        } header: { Text("כלים בקטגוריה") } footer: { Text("אפשר לשנות בכל עת בעריכת הקטגוריה.") }
    }
}

// MARK: - Category order

/// Drag the handles to change the order of the categories (also possible by long-pressing a tab and dropping it on another).
struct ArrangeSectionsSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(home.sections) { section in
                    HStack(spacing: 10) {
                        Text(section.emoji ?? "•")
                        Text(section.name).font(.hb(.body)).foregroundStyle(Color.wellnessInk)
                        if section.isPersonal { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.wellnessSecondary) }
                    }.accessibilityIdentifier("arrange-\(section.id)")
                }
                .onMove { source, destination in Task { await home.moveSections(from: source, to: destination) } }
            }
            .environment(\.editMode, .constant(.active))
            .wellnessList().navigationTitle("סידור הקטגוריות").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סיום") { dismiss() } } }
        }
    }
}

// MARK: - History

struct HistorySheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var busy: String?
    var body: some View {
        NavigationStack {
            List {
                if !home.recentlyDeleted.isEmpty {
                    Section {
                        ForEach(home.recentlyDeleted) { item in
                            HStack(spacing: 12) {
                                Image(systemName: item.kind == .section ? "folder" : "checklist").foregroundStyle(Color.wellnessSecondary).frame(width: 28)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text([item.emoji, item.title].compactMap { $0 }.joined(separator: " ")).font(.hb(.body)).foregroundStyle(Color.wellnessInk).lineLimit(2)
                                    Text("נמחק " + item.deletedAt.formatted(.relative(presentation: .named))).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                                }
                                Spacer(minLength: 8)
                                Button { Task { busy = item.id; await home.restore(item); busy = nil } } label: {
                                    if busy == item.id { ProgressView() } else { Label("שחזור", systemImage: "arrow.uturn.backward").font(.hb(.footnote, .semibold)) }
                                }.buttonStyle(.bordered).disabled(busy != nil).accessibilityIdentifier("history-restore-\(item.id)")
                            }
                        }
                    } header: { Text("נמחקו לאחרונה") } footer: { Text("פריטים שנמחקו נשמרים 30 יום ואפשר לשחזר אותם.") }
                }
                Section {
                    if home.activity.isEmpty { ContentUnavailableView("אין עדיין פעילות", systemImage: "clock.arrow.circlepath", description: Text("שינויים שמבצעים בבית יופיעו כאן.")).listRowBackground(Color.clear) }
                    ForEach(home.activity) { item in
                        HStack(alignment: .top, spacing: 12) {
                            MemberAvatar(member: item.actorID.flatMap { home.member($0) }, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.summary.isEmpty ? "\(item.entityType) · \(item.action)" : item.summary).font(.hb(.body)).foregroundStyle(Color.wellnessInk)
                                if let when = item.createdAt { Text(when, format: .relative(presentation: .named)).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
                            }
                            Spacer(minLength: 8)
                            if let undo = HistoryUndo.for(item, tasks: home.tasks, deleted: home.recentlyDeleted) {
                                Button { Task { busy = item.id; await home.undo(undo); busy = nil } } label: {
                                    if busy == item.id { ProgressView() } else { Image(systemName: "arrow.uturn.backward") }
                                }.buttonStyle(.borderless).disabled(busy != nil).accessibilityLabel("ביטול הפעולה").accessibilityIdentifier("history-undo-\(item.id)")
                            }
                        }
                    }
                } header: { if !home.recentlyDeleted.isEmpty { Text("פעילות") } }
            }
            .wellnessList().navigationTitle("היסטוריה").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
            .task { await home.loadActivity() }
        }
    }
}

// MARK: - Members

struct MembersSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var disconnecting: HMember?
    /// Where a member is signed in, as the admin sees it.
    private func signInPlace(_ m: HMember) -> String? {
        guard let signIns = home.signIns else { return nil }
        let places = signIns[m.id] ?? []
        if places.isEmpty { return "לא מחובר" }
        let names = [("ios", "באייפון"), ("watch", "בשעון"), ("web", "באתר")].filter { places.contains($0.0) }.map(\.1)
        guard let last = names.last else { return "לא מחובר" }
        return "מחובר " + (names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " ו" + last)
    }
    var body: some View {
        NavigationStack {
            List {
                Section("בני הבית") {
                    ForEach(home.members) { m in
                        HStack(spacing: 14) {
                            MemberAvatar(member: m, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name).font(.hb(.headline, .semibold))
                                if let place = signInPlace(m) { Text(place).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
                            }
                            Spacer()
                            if m.id == home.me?.id { Text("זה אתה").font(.hb(.caption, .semibold)).padding(.horizontal, 10).padding(.vertical, 4).background(Color.wellnessChip, in: Capsule()) }
                            if !(home.signIns?[m.id] ?? []).isEmpty {
                                Button("ניתוק") { disconnecting = m }.font(.hb(.subheadline, .semibold)).buttonStyle(.bordered).tint(Color.fatCoralText)
                                    .accessibilityLabel("ניתוק \(m.name) מכל המכשירים").accessibilityIdentifier("disconnect-\(m.id)")
                            }
                        }.frame(minHeight: 52).accessibilityElement(children: .contain)
                    }
                    Button { adding = true } label: { Label("הוספת בן בית", systemImage: "person.badge.plus").font(.hb(.headline, .semibold)) }.frame(minHeight: 48).accessibilityIdentifier("add-member")
                }
            }
            .wellnessList().navigationTitle("בני הבית").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
            .sheet(isPresented: $adding) { AddMemberSheet().environmentObject(home) }
            .task { await home.loadSignIns() }
            .refreshable { await home.loadSignIns() }
            .confirmationDialog(disconnecting.map { "לנתק את \($0.name) מכל המכשירים?" } ?? "", isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }), titleVisibility: .visible) {
                if let member = disconnecting {
                    Button("ניתוק", role: .destructive) { Task { _ = await home.disconnect(member); disconnecting = nil } }
                }
            } message: {
                Text(disconnecting?.id == home.me?.id ? "גם המכשיר הזה יתנתק. אחר כך אפשר להתחבר עם הקוד במכשיר אחד." : "החיבור באייפון ובאתר יסתיים, ואפשר יהיה להתחבר עם הקוד במכשיר חדש.")
            }
        }
    }
}

// MARK: - Search

struct SearchSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private struct Hit: Identifiable { let id: String; let icon: String; let title: String; let subtitle: String; let sectionID: String?; let tab: Int }
    /// Everything in the household by name: lists, tasks and items (with their notes, tags, provider and place),
    /// chores, events, attached files and gift ideas. Case and accents do not matter.
    private var hits: [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        func has(_ texts: String?...) -> Bool { texts.contains { $0?.localizedStandardContains(q) == true } }
        func sectionName(_ id: String?) -> String { home.sections.first { $0.id == id }?.name ?? "" }
        var list: [Hit] = []
        for s in home.sections where has(s.name) {
            list.append(Hit(id: "s" + s.id, icon: s.kindIcon, title: [s.emoji, s.name].compactMap { $0 }.joined(separator: " "), subtitle: "קטגוריה", sectionID: s.id, tab: 0))
        }
        for t in home.tasks where has(t.title, t.notes, t.provider, t.location) || t.tags.contains(where: { has($0) }) {
            let detail = [sectionName(t.sectionID), t.provider, t.location].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            list.append(Hit(id: "t" + t.id, icon: t.isCompleted ? "checkmark.circle" : "circle", title: [t.emoji, t.title].compactMap { $0 }.joined(separator: " "), subtitle: detail, sectionID: t.sectionID, tab: 0))
        }
        for c in home.chores where has(c.title) {
            list.append(Hit(id: "c" + c.id, icon: "arrow.triangle.2.circlepath", title: c.title, subtitle: sectionName(c.sectionID), sectionID: c.sectionID, tab: 0))
        }
        for e in home.events where has(e.title, e.notes, e.location) {
            list.append(Hit(id: "e" + e.id, icon: "calendar", title: e.title, subtitle: e.eventDate, sectionID: nil, tab: 1))
        }
        for a in home.attachments where has(a.fileName) {
            guard let task = home.tasks.first(where: { $0.id == a.taskID }) else { continue }
            list.append(Hit(id: "a" + a.id, icon: "paperclip", title: a.fileName, subtitle: task.title, sectionID: task.sectionID, tab: 0))
        }
        for g in home.gifts where has(g.title, g.notes) {
            let who = g.forMemberID.flatMap { id in home.members.first { $0.id == id }?.name } ?? g.forName ?? ""
            list.append(Hit(id: "g" + g.id, icon: "gift", title: g.title, subtitle: "מתנה · " + who, sectionID: nil, tab: 1))
        }
        return Array(list.prefix(80))
    }
    var body: some View {
        NavigationStack {
            List {
                if !query.isEmpty && hits.isEmpty { ContentUnavailableView.search(text: query).listRowBackground(Color.clear) }
                ForEach(hits) { hit in
                    Button { if let id = hit.sectionID { home.selectedSectionID = id }; dismiss() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: hit.icon).foregroundStyle(Color.wellnessSecondary).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) { Text(hit.title).foregroundStyle(Color.wellnessInk); Text(hit.subtitle).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
                        }.frame(minHeight: 44)
                    }.accessibilityElement(children: .combine)
                }
            }
            .wellnessList().searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "חיפוש בכל הבית")
            .navigationTitle("חיפוש").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
        }
    }
}

/// Adds a household member with a personal 4-digit PIN, then offers to share the invitation (the web app's "add member").
struct AddMemberSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "🙂"
    @State private var color = "#6366f1"
    @State private var pin = ""
    @State private var saving = false
    @State private var error: String?
    @State private var created: (name: String, pin: String)?
    var body: some View {
        NavigationStack {
            if let created { shareView(created) } else { form }
        }
    }
    private var form: some View {
        List {
            Section("שם") { TextField("שם בן הבית", text: $name).accessibilityIdentifier("member-name") }
            Section("אימוג׳י") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    ForEach(AvatarOptions.emojis, id: \.self) { e in
                        Button { emoji = e } label: { Text(e).font(.system(size: 26)).frame(maxWidth: .infinity, minHeight: 48).background(emoji == e ? Color.wellnessChip : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(emoji == e ? Color.wellnessInk : Color.wellnessHairline, lineWidth: emoji == e ? 2 : 1)) }.buttonStyle(.plain)
                    }
                }.padding(.vertical, 4)
            }
            Section("צבע") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
                    ForEach(AvatarOptions.colors, id: \.self) { c in Button { color = c } label: { Circle().fill(Color(hex: c)).frame(height: 32).overlay(Circle().strokeBorder(Color.wellnessInk, lineWidth: color == c ? 3 : 0).padding(-3)) }.buttonStyle(.plain).accessibilityLabel("צבע") }
                }.padding(.vertical, 6)
            }
            Section { SecureField("קוד אישי בן 4 ספרות", text: $pin).keyboardType(.numberPad).accessibilityIdentifier("member-pin").onChange(of: pin) { _, v in pin = String(v.filter(\.isASCII).filter(\.isNumber).prefix(4)); error = nil } }
                footer: { Text(error ?? "הקוד האישי משמש להתחברות. הוא חייב להיות שונה משל שאר בני הבית.").foregroundStyle(error == nil ? Color.wellnessSecondary : Color.fatCoralText) }
        }
        .wellnessList().navigationTitle("הוספת בן בית").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("הוספה") { Task { await submit() } }.disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty || pin.count != 4).accessibilityIdentifier("member-save") }
        }
    }
    private func shareView(_ c: (name: String, pin: String)) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(Color.kindShopping)
            Text("\(c.name) נוסף/ה לבית").font(.hb(.title2, .bold))
            Text("הקוד האישי: \(c.pin)").font(.hb(.title3, .semibold)).monospacedDigit().padding(.horizontal, 18).padding(.vertical, 10).background(Color.wellnessChip, in: Capsule())
            ShareLink(item: "היי \(c.name)! הצטרפ/ת ל-K&H 💙\nהקוד האישי שלך: \(c.pin)") { Label("שיתוף הזמנה", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(PrimaryButton())
            Button("סיום") { dismiss() }.font(.hb(.headline)).foregroundStyle(Color.wellnessSecondary)
            Spacer()
        }.padding(24).wellnessScreen().navigationBarBackButtonHidden()
    }
    private func submit() async {
        saving = true; defer { saving = false }
        switch await home.addMember(name: name, pin: pin, emoji: emoji, color: color) {
        case .added(let m): created = (m.name, pin)
        case .pinTaken: error = "הקוד הזה כבר בשימוש. בחרו קוד אחר."
        case .adminOnly: error = "רק מנהל הבית יכול להוסיף בני בית."
        case .failed: error = "לא הצלחנו להוסיף. נסו שוב."
        }
    }
}
