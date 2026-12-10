import SwiftUI
import WellnessCore

/// What a conversation is about: one task, or a whole category.
enum ChatTarget: Identifiable, Equatable {
    case task(HTask), section(HSection)
    var id: String { switch self { case .task(let t): "t-" + t.id; case .section(let s): "s-" + s.id } }
    var subject: Backend.ChatSubject { switch self { case .task(let t): .task(t.id); case .section(let s): .section(s.id) } }
    var title: String {
        switch self {
        case .task(let t): [t.emoji, t.title].compactMap { $0 }.joined(separator: " ")
        case .section(let s): [s.emoji, s.name].compactMap { $0 }.joined(separator: " ")
        }
    }
    var kindLabel: String { if case .task = self { return "משימה" }; return "קטגוריה" }
}

/// A conversation to open from a notification tap (ids only; resolved once the household data is loaded).
enum ChatRoute: Equatable { case task(String), section(String) }

@MainActor
final class ChatRouter: ObservableObject {
    static let shared = ChatRouter()
    @Published var route: ChatRoute?
}

// MARK: - A conversation

/// A conversation, like a messages thread. Recipients picked when it started got a push; anyone on it can answer.
struct ChatSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let target: ChatTarget
    /// Members to notify with the next message (only for a conversation just started from the "+" menu).
    var mentions: [String] = []
    @State private var comments: [Backend.TaskComment] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var loaded = false
    @State private var reporting: Backend.TaskComment?
    @State private var blocking: String?
    @State private var notice: String?
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if loaded && comments.isEmpty {
                            ContentUnavailableView("אין עדיין הודעות", systemImage: "bubble.left.and.bubble.right",
                                                   description: Text("כתבו שאלה או עדכון. מי שקשור ל\(target.kindLabel) יקבל התראה מיד."))
                                .padding(.top, 40)
                        }
                        ForEach(comments) { c in bubble(c).id(c.id) }
                    }.padding(16)
                }
                .onChange(of: comments.count) { _, _ in if let last = comments.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
            }
            .safeAreaInset(edge: .bottom) { composer }
            .wellnessScreen().navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(target.title).font(.hb(.headline, .semibold)).lineLimit(1)
                        Text("שיחה על ה\(target.kindLabel)").font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("סגירה") { dismiss() } }
            }
            .task(id: home.liveChanges) { if let list = await home.comments(about: target) { comments = list }; loaded = true; home.markSeen(target) }
            .onDisappear { home.markSeen(target) }
            .confirmationDialog("למה לדווח על ההודעה?", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }), titleVisibility: .visible, presenting: reporting) { c in
                ForEach(["תוכן פוגעני או מטריד", "ספאם", "תוכן לא הולם", "אחר"], id: \.self) { reason in
                    Button(reason) { Task { if await home.report(c, reason: reason) { notice = "תודה. הדיווח התקבל ויטופל תוך 24 שעות." } } }
                }
            } message: { _ in Text("הדיווח נשלח לצוות האפליקציה בלבד. מי שכתב לא יידע מי דיווח.") }
            .confirmationDialog("לחסום את \(home.member(blocking)?.name ?? "המשתמש")?", isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }), titleVisibility: .visible, presenting: blocking) { id in
                Button("חסימה", role: .destructive) { Task { await home.setBlocked(id, true); comments.removeAll { $0.authorID == id }; notice = "נחסם. ההודעות שלו לא יוצגו לך ולא תקבל/י ממנו התראות. אפשר לבטל בהגדרות." } }
            } message: { _ in Text("ההודעות שלו יוסתרו ולא תקבל/י ממנו התראות. אפשר לבטל בכל רגע בהגדרות > משתמשים חסומים.") }
            .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("אישור", role: .cancel) {} }
        }
    }
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("הודעה…", text: $draft, axis: .vertical).lineLimit(1...4)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.wellnessHairline))
                .accessibilityIdentifier("task-chat-field")
            Button { send() } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(Color.wellnessOnPrimary).frame(width: 40, height: 40).background(Color.wellnessPrimary, in: Circle())
            }.disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityLabel("שליחה").accessibilityIdentifier("task-chat-send")
        }.padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
    }
    private func bubble(_ c: Backend.TaskComment) -> some View {
        let mine = c.authorID == home.me?.id
        return HStack(alignment: .bottom, spacing: 8) {
            if mine { Spacer(minLength: 40) } else { MemberAvatar(member: home.member(c.authorID), size: 28) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if !mine { Text(home.member(c.authorID)?.name ?? "?").font(.hb(.caption2, .semibold)).foregroundStyle(Color.wellnessSecondary) }
                Text(Links.attributed(c.body)).font(.hb(.body)).foregroundStyle(mine ? Color.wellnessOnPrimary : Color.wellnessInk).tint(mine ? Color.wellnessOnPrimary : Color.wellnessPrimary)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(mine ? Color.wellnessPrimary : Color.wellnessCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text(c.createdAt.formatted(.relative(presentation: .named))).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
            }
            if !mine { Spacer(minLength: 40) }
        }
        .contextMenu {
            if mine { Button(role: .destructive) { Task { if await home.deleteComment(c) { comments.removeAll { $0.id == c.id } } } } label: { Label("מחיקה", systemImage: "trash") } }
            else {
                Button { reporting = c } label: { Label("דיווח על ההודעה", systemImage: "exclamationmark.bubble") }
                Button(role: .destructive) { blocking = c.authorID } label: { Label("חסימת \(home.member(c.authorID)?.name ?? "המשתמש")", systemImage: "hand.raised") }
            }
        }
    }
    private func send() {
        let text = draft
        sending = true
        Task {
            if await home.postComment(text, about: target, mentions: mentions) {
                draft = ""
                if let list = await home.comments(about: target) { comments = list }
            }
            sending = false
        }
    }
}

// MARK: - Inbox

/// Every conversation, newest first, with what is new. Opened from the bubble icon at the top of the home screen.
struct ChatInboxSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var open: ChatTarget?
    @State private var starting = false
    @State private var nextChat: ChatTarget?
    private func target(_ thread: HomeStore.ChatThread) -> ChatTarget? {
        if let id = thread.taskID { return home.tasks.first { $0.id == id }.map { .task($0) } }
        if let id = thread.sectionID { return home.sections.first { $0.id == id }.map { .section($0) } }
        return nil
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { starting = true } label: {
                        Label("שיחה חדשה", systemImage: "square.and.pencil").font(.hb(.body, .semibold)).foregroundStyle(Color.wellnessPrimary)
                    }.accessibilityIdentifier("inbox-new-chat")
                }
                let threads = home.chatThreads.filter { target($0) != nil }
                if threads.isEmpty {
                    Section {
                        ContentUnavailableView("אין עדיין שיחות", systemImage: "bubble.left.and.bubble.right",
                                               description: Text("שואלים את בני הבית על משימה או קטגוריה, והם עונים כאן. הם מקבלים התראה מיד."))
                    }
                } else {
                    Section {
                        ForEach(threads) { thread in
                            if let t = target(thread) {
                                Button { open = t } label: { row(thread, t) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .wellnessList().navigationTitle("שיחות").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סגירה") { dismiss() } } }
            .refreshable { await home.loadRecentComments() }
            .task { await home.loadRecentComments() }
            .sheet(item: $open) { ChatSheet(target: $0).environmentObject(home).presentationDragIndicator(.visible) }
            .sheet(isPresented: $starting, onDismiss: { if let t = nextChat { nextChat = nil; open = t } }) {
                NewChatSheet { nextChat = $0 }.environmentObject(home).presentationDragIndicator(.visible)
            }
        }
    }
    private func row(_ thread: HomeStore.ChatThread, _ target: ChatTarget) -> some View {
        HStack(spacing: 12) {
            MemberAvatar(member: home.member(thread.last.authorID), size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(target.title).font(.hb(.subheadline, thread.unread ? .bold : .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(1)
                    Spacer()
                    Text(thread.last.createdAt.formatted(.relative(presentation: .named))).font(.hb(.caption2)).foregroundStyle(thread.unread ? Color.fatCoral : Color.wellnessSecondary)
                }
                HStack {
                    Text("\(home.member(thread.last.authorID)?.name ?? ""): \(thread.last.body)").font(.hb(.footnote)).foregroundStyle(thread.unread ? Color.wellnessInk : Color.wellnessSecondary).lineLimit(2)
                    Spacer()
                    if thread.unread { Circle().fill(Color.fatCoral).frame(width: 10, height: 10) }
                }
                Text(target.kindLabel).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
            }
        }.padding(.vertical, 4).contentShape(Rectangle())
    }
}

// MARK: - Starting a conversation

/// "+" → "שיחה": pick who to ask, tag a task or a category, write. The people picked get a push and can answer.
struct NewChatSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @State private var recipients: Set<String> = []
    @State private var target: ChatTarget?
    @State private var text = ""
    @State private var sending = false
    @State private var picking = false
    /// Called after sending, with the conversation to open.
    var onSent: (ChatTarget) -> Void = { _ in }

    private var others: [HMember] { home.members.filter { $0.id != home.me?.id } }
    private var subjectIcon: String {
        switch target { case .task?: "checklist"; case .section?: "folder"; case nil: "tag" }
    }
    private var canSend: Bool { target != nil && !recipients.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    step(1, "למי?") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(others) { m in
                                    let on = recipients.contains(m.id)
                                    Button { withAnimation(.snappy) { if on { recipients.remove(m.id) } else { recipients.insert(m.id) } } } label: {
                                        VStack(spacing: 6) {
                                            MemberAvatar(member: m, size: 52)
                                                .overlay(alignment: .bottomTrailing) { if on { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.white, Color.wellnessPrimary).offset(x: 4, y: 4) } }
                                                .overlay(Circle().strokeBorder(on ? Color.wellnessPrimary : .clear, lineWidth: 3).padding(-4))
                                            Text(m.name).font(.hb(.caption, on ? .bold : .regular)).foregroundStyle(Color.wellnessInk).lineLimit(1)
                                        }.frame(minWidth: 64)
                                    }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected] : []).sensoryFeedback(.selection, trigger: on)
                                }
                                if others.count > 1 {
                                    Button { withAnimation(.snappy) { recipients = recipients.count == others.count ? [] : Set(others.map(\.id)) } } label: {
                                        VStack(spacing: 6) {
                                            Image(systemName: "person.3.fill").font(.title3).foregroundStyle(Color.wellnessInk).frame(width: 52, height: 52).background(Color.wellnessCard, in: Circle())
                                            Text("כולם").font(.hb(.caption)).foregroundStyle(Color.wellnessInk)
                                        }.frame(minWidth: 64)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.vertical, 6).padding(.horizontal, 4)
                        }
                    }
                    step(2, "על מה?") {
                        Button { picking = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: subjectIcon)
                                    .font(.headline).foregroundStyle(Color.proteinBlue).frame(width: 40, height: 40).background(Color.proteinBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(target?.title ?? "תייגו משימה או קטגוריה").font(.hb(.body, target == nil ? .regular : .semibold)).foregroundStyle(target == nil ? Color.wellnessSecondary : Color.wellnessInk).lineLimit(1)
                                    if let target { Text(target.kindLabel).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
                                }
                                Spacer()
                                Image(systemName: "chevron.left").font(.caption.weight(.semibold)).foregroundStyle(Color.wellnessSecondary)
                            }.wellnessCard(padding: 12)
                        }.buttonStyle(PressableStyle()).accessibilityIdentifier("new-chat-subject")
                    }
                    step(3, "מה לכתוב?") {
                        TextField("למשל: מי לוקח את זה השבוע?", text: $text, axis: .vertical).lineLimit(3...8)
                            .padding(14).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.wellnessHairline))
                            .accessibilityIdentifier("new-chat-text")
                    }
                }.padding(20)
            }
            .wellnessScreen().navigationTitle("שיחה חדשה").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("שליחה") { send() }.bold().disabled(!canSend).accessibilityIdentifier("new-chat-send") }
            }
            .sheet(isPresented: $picking) { SubjectPicker(selection: $target).environmentObject(home).presentationDetents([.medium, .large]).presentationDragIndicator(.visible) }
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(number)").font(.hb(.caption, .bold)).foregroundStyle(Color.wellnessOnPrimary).frame(width: 22, height: 22).background(Color.wellnessPrimary, in: Circle())
                Text(title).font(.hb(.headline, .bold))
            }
            content()
        }
    }

    private func send() {
        guard let target, canSend else { return }
        sending = true
        Task {
            if await home.postComment(text, about: target, mentions: Array(recipients)) { dismiss(); onSent(target) }
            sending = false
        }
    }
}

/// Search and pick the task or category a conversation is about.
private struct SubjectPicker: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: ChatTarget?
    @State private var query = ""
    private var openTasks: [HTask] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return home.tasks.filter { !$0.isCompleted && $0.parentID == nil && (q.isEmpty || $0.title.localizedCaseInsensitiveContains(q)) }
            .sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }.prefix(40).map { $0 }
    }
    private var sections: [HSection] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return home.sections.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
    }
    var body: some View {
        NavigationStack {
            List {
                if !sections.isEmpty {
                    Section("קטגוריות") {
                        ForEach(sections) { s in
                            Button { selection = .section(s); dismiss() } label: {
                                Label { Text(s.name).foregroundStyle(Color.wellnessInk) } icon: { Text(s.emoji ?? "📁") }
                            }
                        }
                    }
                }
                if !openTasks.isEmpty {
                    Section("משימות פתוחות") {
                        ForEach(openTasks) { t in
                            Button { selection = .task(t); dismiss() } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text([t.emoji, t.title].compactMap { $0 }.joined(separator: " ")).foregroundStyle(Color.wellnessInk)
                                    Text(home.sections.first { $0.id == t.sectionID }?.name ?? "").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "חיפוש")
            .wellnessList().navigationTitle("על מה?").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } } }
        }
    }
}

// MARK: - The home "+" menu

enum HomeAddChoice: Identifiable, Hashable {
    /// A new task, optionally straight into one category.
    case task(String?), section, chat, assistant
    var id: Self { self }
}

/// The home "+": a new task first (with the categories one tap away), then the other things you can add.
struct HomeAddMenu: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let choose: (HomeAddChoice) -> Void
    /// Documents need a file, so they are added from their own category.
    private var quickSections: [HSection] { Array(home.displaySections.filter { $0.kind != "documents" }.prefix(10)) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("מה מוסיפים?").font(.hb(.title2, .bold)).foregroundStyle(Color.wellnessInk)
                    Text("משימה, פריט לקנייה, קטגוריה חדשה או שיחה.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                }.padding(.horizontal, 4)
                Button { pick(.task(nil)) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").font(.system(size: 20, weight: .bold)).foregroundStyle(Color.wellnessOnPrimary)
                            .frame(width: 50, height: 50).background(Color.wellnessPrimary, in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text("משימה חדשה").font(.hb(.headline, .bold)).foregroundStyle(Color.wellnessInk)
                            Text("משהו לעשות, לקנות או לזכור").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.left").font(.hb(.footnote, .semibold)).foregroundStyle(Color.wellnessSecondary)
                    }.wellnessCard()
                }.buttonStyle(PressableStyle()).accessibilityIdentifier("add-menu-task")
                if !quickSections.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ישר לקטגוריה").font(.hb(.footnote, .semibold)).foregroundStyle(Color.wellnessSecondary).padding(.horizontal, 4)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickSections) { section in
                                    Button { pick(.task(section.id)) } label: { SectionChip(section: section, selected: false) }
                                        .buttonStyle(PressableStyle()).accessibilityIdentifier("add-menu-section-\(section.id)")
                                }
                            }.padding(.horizontal, 4).padding(.vertical, 2)
                        }.scrollClipDisabled()
                    }
                }
                VStack(spacing: 0) {
                    row(.section, "קטגוריה חדשה", "רשימה לכל הבית, רק לך או לחלק מבני הבית", "square.grid.2x2.fill", .kindShopping, id: "add-menu-section")
                    Divider().padding(.leading, 66)
                    row(.chat, "שיחה", "לשאול מישהו על משימה או קטגוריה", "bubble.left.and.bubble.right.fill", .kindInfo, id: "add-menu-chat")
                    Divider().padding(.leading, 66)
                    row(.assistant, "ג׳סיקה", "לבקש במילים שלך: \u{201C}תוסיפי חלב לקניות\u{201D}", "sparkles", .brandViolet, id: "add-menu-assistant")
                }.wellnessCard(padding: 4)
            }.padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.wellnessCanvas.ignoresSafeArea())
    }
    private func pick(_ choice: HomeAddChoice) { choose(choice); dismiss() }
    private func row(_ choice: HomeAddChoice, _ title: String, _ subtitle: String, _ icon: String, _ color: Color, id: String) -> some View {
        Button { pick(choice) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 42, height: 42).background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.hb(.headline, .semibold)).foregroundStyle(Color.wellnessInk)
                    Text(subtitle).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.left").font(.hb(.footnote, .semibold)).foregroundStyle(Color.wellnessSecondary)
            }.padding(.horizontal, 12).padding(.vertical, 12).contentShape(Rectangle())
        }.buttonStyle(PressableStyle()).accessibilityIdentifier(id)
    }
}

/// A category as a capsule: its emoji or kind icon, tinted with its kind color (as on the home screen).
struct SectionChip: View {
    let section: HSection
    let selected: Bool
    var body: some View {
        HStack(spacing: 6) {
            if let e = section.emoji, !e.isEmpty { Text(e).font(.system(size: 15)) }
            else { Image(systemName: section.kindIcon).font(.system(size: 12, weight: .semibold)).foregroundStyle(section.kindColor) }
            Text(section.name).font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(1)
            if section.isPersonal { Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(Color.wellnessSecondary) }
        }
        .padding(.horizontal, 13).frame(minHeight: 40)
        .background(section.kindColor.opacity(selected ? 0.20 : 0.10), in: Capsule())
        .overlay(Capsule().strokeBorder(section.kindColor.opacity(selected ? 0.9 : 0.25), lineWidth: selected ? 1.5 : 1))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
