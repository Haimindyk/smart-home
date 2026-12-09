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
    @State private var personal = false
    @State private var tools: Set<String>? = nil
    private let toolNames = [("scan", "סריקת ברקוד", "barcode.viewfinder"), ("share", "שיתוף הרשימה", "square.and.arrow.up"), ("prices", "השוואת מחירים", "chart.line.downtrend.xyaxis")]
    private var shownTools: Set<String> { tools ?? (section?.toolSet ?? (kind == "shopping" ? ["scan", "share", "prices"] : [])) }
    @State private var confirmDelete = false
    private let kinds = [("tasks", "משימות"), ("shopping", "קניות"), ("chores", "מטלות"), ("info", "מידע")]
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("שם המדור", text: $name).accessibilityIdentifier("section-name"); TextField("אימוג׳י (לא חובה)", text: $emoji) }
                if section == nil {
                    Section("סוג") { Picker("סוג", selection: $kind) { ForEach(kinds, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented) }
                    if kind == "tasks" || kind == "shopping" { toolsSection }
                    Section {
                        Toggle(isOn: $personal) { Label("קטגוריה אישית", systemImage: "lock.fill") }.tint(Color.wellnessPrimary).accessibilityIdentifier("section-personal")
                    } footer: { Text("רק את/ה תראו אותה ואת מה שבתוכה. בלי התראות לאחרים ובלי היסטוריה משותפת.") }
                } else {
                    if let section, section.kind == "tasks" || section.kind == "shopping" { toolsSection }
                    if section?.isPersonal == true { Section { Label("קטגוריה אישית — רק את/ה רואים אותה", systemImage: "lock.fill").foregroundStyle(Color.wellnessSecondary) } }
                    Section { Button("מחיקת המדור", role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity) } footer: { Text("המשימות והמטלות שבמדור יימחקו איתו.") }
                }
            }
            .wellnessList().navigationTitle(section == nil ? "מדור חדש" : "עריכת מדור").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("שמירה") { Task {
                        if let section {
                            await home.rename(section, name: name, emoji: emoji)
                            if let tools, tools != section.toolSet { await home.setTools(section, toolNames.map { $0.0 }.filter { tools.contains($0) }) }
                        } else { await home.addSection(name: name, emoji: emoji, kind: kind, personal: personal, tools: toolNames.map { $0.0 }.filter { shownTools.contains($0) }) }
                        dismiss() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("section-save")
                }
            }
            .confirmationDialog("למחוק את המדור?", isPresented: $confirmDelete, titleVisibility: .visible) { Button("מחיקה", role: .destructive) { if let section { Task { await home.delete(section); dismiss() } } } }
            .onAppear { if let section { name = section.name; emoji = section.emoji ?? ""; kind = section.kind } }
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
        } header: { Text("כלים במדור") } footer: { Text("אפשר לשנות בכל עת בעריכת המדור.") }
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
            .wellnessList().navigationTitle("סידור מדורים").navigationBarTitleDisplayMode(.inline)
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
    var body: some View {
        NavigationStack {
            List {
                Section("בני הבית") {
                    ForEach(home.members) { m in
                        HStack(spacing: 14) {
                            MemberAvatar(member: m, size: 44)
                            Text(m.name).font(.hb(.headline, .semibold))
                            Spacer()
                            if m.id == home.me?.id { Text("זה אתה").font(.hb(.caption, .semibold)).padding(.horizontal, 10).padding(.vertical, 4).background(Color.wellnessChip, in: Capsule()) }
                        }.frame(minHeight: 52).accessibilityElement(children: .combine)
                    }
                    Button { adding = true } label: { Label("הוספת בן בית", systemImage: "person.badge.plus").font(.hb(.headline, .semibold)) }.frame(minHeight: 48).accessibilityIdentifier("add-member")
                }
            }
            .wellnessList().navigationTitle("בני הבית").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
            .sheet(isPresented: $adding) { AddMemberSheet().environmentObject(home) }
        }
    }
}

// MARK: - Search

struct SearchSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private struct Hit: Identifiable { let id: String; let icon: String; let title: String; let subtitle: String; let sectionID: String?; let tab: Int }
    private var hits: [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 1 else { return [] }
        var list: [Hit] = []
        for t in home.tasks where t.title.lowercased().contains(q) || (t.notes ?? "").lowercased().contains(q) {
            list.append(Hit(id: "t" + t.id, icon: t.isCompleted ? "checkmark.circle" : "circle", title: t.title, subtitle: home.sections.first { $0.id == t.sectionID }?.name ?? "", sectionID: t.sectionID, tab: 0))
        }
        for c in home.chores where c.title.lowercased().contains(q) {
            list.append(Hit(id: "c" + c.id, icon: "arrow.triangle.2.circlepath", title: c.title, subtitle: home.sections.first { $0.id == c.sectionID }?.name ?? "", sectionID: c.sectionID, tab: 0))
        }
        for e in home.events where e.title.lowercased().contains(q) || (e.notes ?? "").lowercased().contains(q) {
            list.append(Hit(id: "e" + e.id, icon: "calendar", title: e.title, subtitle: e.eventDate, sectionID: nil, tab: 1))
        }
        return list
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
            .wellnessList().searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "חיפוש משימות, מטלות ואירועים")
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
