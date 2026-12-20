import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import VisionKit
import WellnessCore

// MARK: - Appointments ("medical" categories)

/// Treatments and doctor's appointments: upcoming ones first, by date, then the ones that already passed.
/// Each appointment is a task (when = due date, for whom = assignees, with whom = provider, where = location).
struct AppointmentsPanelBody: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    @State private var adding = false
    @State private var editing: HTask?
    @State private var chatTask: HTask?
    @State private var showPast = false
    private var all: [HTask] { home.tasks(in: section.id).filter { $0.parentID == nil } }
    private var startOfToday: Date { Calendar.current.startOfDay(for: Date()) }
    private var upcoming: [HTask] {
        all.filter { !$0.isCompleted && ($0.dueAt ?? .distantFuture) >= startOfToday }.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }
    }
    private var past: [HTask] {
        all.filter { $0.isCompleted || ($0.dueAt ?? .distantFuture) < startOfToday }.sorted { ($0.dueAt ?? .distantPast) > ($1.dueAt ?? .distantPast) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { adding = true } label: {
                Label("תור או טיפול חדש", systemImage: "plus.circle.fill").font(.hb(.subheadline, .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(Color.wellnessOnPrimary).background(Color.kindMedical, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }.buttonStyle(PressableStyle()).accessibilityIdentifier("appointment-add-\(section.id)")
            if upcoming.isEmpty {
                Text(past.isEmpty ? "עוד אין תורים. הוסיפו תור, ונזכיר לכם לפניו." : "אין תורים קרובים").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            ForEach(upcoming) { card($0) }
            if !past.isEmpty {
                Button { withAnimation(.snappy) { showPast.toggle() } } label: {
                    HStack { Text("עברו (\(past.count))").font(.hb(.subheadline, .semibold)); Spacer(); Image(systemName: showPast ? "chevron.up" : "chevron.down").font(.footnote) }
                        .foregroundStyle(Color.wellnessSecondary).frame(minHeight: 44)
                }.buttonStyle(.plain)
                if showPast { ForEach(past) { card($0) } }
            }
        }
        .sheet(isPresented: $adding) { AppointmentSheet(section: section).environmentObject(home) }
        .sheet(item: $editing) { TaskEditorSheet(task: $0, section: section).environmentObject(home) }
        .sheet(item: $chatTask) { ChatSheet(target: .task($0)).environmentObject(home).presentationDragIndicator(.visible) }
    }
    private func card(_ task: HTask) -> some View {
        AppointmentCard(task: task, onChat: SwipeGuard.tap { chatTask = task }, onOpen: SwipeGuard.tap { editing = task })
            .swipeToDelete { Task { await home.delete(task) } }
            .contextMenu {
                Button { Task { await home.toggle(task) } } label: { Label(task.isCompleted ? "סימון כלא בוצע" : "סימון כבוצע", systemImage: "checkmark.circle") }
                Button { editing = task } label: { Label("עריכה", systemImage: "pencil") }
                Button { chatTask = task } label: { Label("שיחה על התור", systemImage: "bubble.left.and.bubble.right") }
                Button(role: .destructive) { Task { await home.delete(task) } } label: { Label("מחיקה", systemImage: "trash") }
            }
    }
}

/// One appointment: the day and time in a tile, what and for whom, with whom and where (tap the place for directions).
struct AppointmentCard: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.openURL) private var openURL
    let task: HTask
    let onChat: () -> Void
    let onOpen: () -> Void
    private static let locale = Locale(identifier: "he_IL")
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            dateTile
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    Text([task.emoji, task.title].compactMap { $0 }.joined(separator: " ")).font(.hb(.callout, .semibold)).foregroundStyle(task.isCompleted ? Color.wellnessSecondary : Color.wellnessInk)
                        .strikethrough(task.isCompleted).multilineTextAlignment(.leading)
                    if let provider = task.provider, !provider.isEmpty { Label(provider, systemImage: "stethoscope").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary) }
                    if let place = task.location, !place.isEmpty { Label(place, systemImage: "mappin.and.ellipse").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).lineLimit(1) }
                    if !task.assigneeIDs.isEmpty {
                        HStack(spacing: -6) { ForEach(task.assigneeIDs.prefix(4), id: \.self) { MemberAvatar(member: home.member($0), size: 22) } }
                            .accessibilityLabel("בשביל " + task.assigneeIDs.compactMap { home.member($0)?.name }.joined(separator: ", "))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("appointment-open-\(task.id)")
            VStack(spacing: 2) {
                if let place = task.location, !place.isEmpty, let url = PlaceLinks.waze(place) {
                    Button { openURL(url) } label: { Image(systemName: "car.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.proteinBlue).frame(width: 36, height: 36) }
                        .buttonStyle(.plain).accessibilityLabel("ניווט ב־Waze אל \(place)")
                        .contextMenu {
                            Button { openURL(url) } label: { Label("ניווט ב־Waze", systemImage: "car.fill") }
                            if let maps = PlaceLinks.appleMaps(place) { Button { openURL(maps) } label: { Label("פתיחה במפות", systemImage: "map") } }
                        }
                }
                Button(action: onChat) {
                    Image(systemName: home.chatThread(forTask: task.id)?.unread == true ? "bubble.left.and.bubble.right.fill" : "bubble.left").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(home.chatThread(forTask: task.id)?.unread == true ? Color.fatCoral : Color.proteinBlue.opacity(0.75)).frame(width: 36, height: 36)
                }.buttonStyle(.plain).accessibilityLabel("שיחה על התור").accessibilityIdentifier("task-chat-\(task.id)")
            }
        }
        .padding(10)
        .background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private var dateTile: some View {
        VStack(spacing: 0) {
            if let due = task.dueAt {
                Text(due.formatted(.dateTime.weekday(.abbreviated).locale(Self.locale))).font(.hb(.caption2, .semibold)).foregroundStyle(Color.kindMedical)
                Text(due.formatted(.dateTime.day().locale(Self.locale))).font(.hb(.title3, .bold)).monospacedDigit().foregroundStyle(Color.wellnessInk)
                Text(TaskDates.hasTime(due) ? due.formatted(.dateTime.hour().minute().locale(Self.locale)) : due.formatted(.dateTime.month(.abbreviated).locale(Self.locale)))
                    .font(.hb(.caption2)).monospacedDigit().foregroundStyle(Color.wellnessSecondary)
            } else {
                Image(systemName: "calendar.badge.questionmark").font(.title3).foregroundStyle(Color.wellnessSecondary)
                Text("ללא מועד").font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
            }
        }.frame(width: 58, height: 64).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}

/// A new appointment in one screen: what, for whom, when, with whom, where, and reminders before it.
struct AppointmentSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let section: HSection
    @State private var title = ""
    @State private var forWhom: Set<String> = []
    @State private var when = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date().addingTimeInterval(86400)) ?? Date()
    @State private var provider = ""
    @State private var location = ""
    @State private var pickingPlace = false
    @State private var notes = ""
    @State private var dayBefore = true
    @State private var hourBefore = true
    @State private var saving = false
    private static let suggestions = ["רופא משפחה", "רופא שיניים", "בדיקת דם", "רופא עיניים", "פיזיותרפיה", "חיסון"]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("מה (למשל: רופא שיניים)", text: $title).font(.hb(.title3, .semibold)).accessibilityIdentifier("appointment-title")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.suggestions, id: \.self) { s in
                                Button(s) { title = s }.font(.hb(.footnote, .semibold)).padding(.horizontal, 12).frame(minHeight: 32)
                                    .foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule()).buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section("בשביל מי") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(home.members) { m in
                                let on = forWhom.contains(m.id)
                                Button { if on { forWhom.remove(m.id) } else { forWhom.insert(m.id) } } label: {
                                    VStack(spacing: 4) {
                                        MemberAvatar(member: m, size: 40).overlay(Circle().strokeBorder(on ? Color.kindMedical : .clear, lineWidth: 2.5).padding(-3)).opacity(on || forWhom.isEmpty ? 1 : 0.45)
                                        Text(m.name).font(.hb(.caption2, on ? .bold : .regular)).foregroundStyle(on ? Color.wellnessInk : Color.wellnessSecondary).lineLimit(1)
                                    }.frame(minWidth: 52)
                                }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isSelected] : [])
                            }
                        }.padding(.vertical, 4)
                    }
                }
                Section("מתי") {
                    DatePicker("תאריך ושעה", selection: $when, displayedComponents: [.date, .hourAndMinute]).environment(\.locale, Locale(identifier: "he_IL"))
                }
                Section {
                    TextField("אצל מי (רופא, מטפל, מרפאה)", text: $provider).accessibilityIdentifier("appointment-provider")
                    HStack {
                        TextField("איפה (כתובת או שם המקום)", text: $location).textContentType(.fullStreetAddress).accessibilityIdentifier("appointment-location")
                        Button { pickingPlace = true } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless).accessibilityLabel("חיפוש מקום במפות").accessibilityIdentifier("appointment-place-search")
                    }
                    TextField("הכנה או הערות (צום, הפניה, מה להביא…)", text: $notes, axis: .vertical).lineLimit(1...4)
                }
                Section {
                    Toggle("יום לפני", isOn: $dayBefore).tint(Color.kindMedical)
                    Toggle("שעה לפני", isOn: $hourBefore).tint(Color.kindMedical)
                } header: { Text("תזכורת אליי") } footer: { Text("אפשר להוסיף תזכורות נוספות, גם לבני בית אחרים, מתוך התור.") }
            }
            .wellnessList().navigationTitle("תור חדש").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $pickingPlace) { PlacePickerSheet(place: $location) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("שמירה") { Task { await save() } }.bold().disabled(saving || title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("appointment-save")
                }
            }
            .onAppear { if forWhom.isEmpty, let me = home.me { forWhom = [me.id] } }
        }
    }
    @MainActor private func save() async {
        saving = true; defer { saving = false }
        let ids = home.members.map(\.id).filter { forWhom.contains($0) }
        var extra: [String: JSONValue] = [
            "due_at": .string(DateParsing.iso(when)),
            "assignee_kind": .string(ids.isEmpty ? "unassigned" : "member"), "assignee_member_ids": .array(ids.map { .string($0) }), "assignee_member_id": ids.first.map { .string($0) } ?? .null,
        ]
        let cleanProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines), cleanPlace = location.trimmingCharacters(in: .whitespacesAndNewlines), cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanProvider.isEmpty { extra["provider"] = .string(String(cleanProvider.prefix(120))) }
        if !cleanPlace.isEmpty { extra["location"] = .string(String(cleanPlace.prefix(200))) }
        if !cleanNotes.isEmpty { extra["notes"] = .string(String(cleanNotes.prefix(4000))) }
        guard let id = await home.addTask(title: title, section: section, extra: extra), let task = home.tasks.first(where: { $0.id == id }) else { return }
        for (on, minutes) in [(dayBefore, 1440), (hourBefore, 60)] where on {
            let at = when.addingTimeInterval(-Double(minutes) * 60)
            if at > Date() { _ = await home.addReminder(task, at: at, beforeDueMinutes: minutes) }
        }
        dismiss()
    }
}

// MARK: - Documents ("documents" categories)

/// Receipts, warranties and important papers: each document is an item with its files, viewable and shareable
/// (save to Files, print, send) from the viewer. Who sees them is the category's sharing (personal, some, everyone).
struct DocumentsPanelBody: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    @State private var editing: HTask?
    @State private var naming: PendingDocument?
    @State private var scanning = false
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var query = ""
    @State private var viewer = AttachmentViewerState()
    private var documents: [HTask] {
        let all = home.tasks(in: section.id).filter { $0.parentID == nil }.sorted { ($0.title) < ($1.title) }
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(q) || ($0.notes ?? "").localizedCaseInsensitiveContains(q) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if VNDocumentCameraViewController.isSupported {
                    addButton("סריקה", "doc.viewfinder") { scanning = true }.accessibilityIdentifier("document-scan-\(section.id)")
                }
                PhotosPicker(selection: $photo, matching: .images) { addLabel("תמונה", "photo") }.buttonStyle(PressableStyle())
                addButton("קובץ", "folder") { importing = true }.accessibilityIdentifier("document-file-\(section.id)")
            }
            if home.tasks(in: section.id).count > 6 {
                HStack { Image(systemName: "magnifyingglass").foregroundStyle(Color.wellnessSecondary); TextField("חיפוש מסמך", text: $query) }
                    .padding(.horizontal, 12).frame(minHeight: 40).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if documents.isEmpty {
                Text(query.isEmpty ? "סרקו קבלה, אחריות או מסמך חשוב, והוא יישמר כאן." : "לא נמצאו מסמכים").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            ForEach(documents) { doc in
                DocumentRow(task: doc, onView: SwipeGuard.tap { if let first = home.attachments(task: doc.id).first { viewer.open(first) } }, onOpen: SwipeGuard.tap { editing = doc })
                    .swipeToDelete { Task { await home.delete(doc) } }
                    .contextMenu {
                        Button { editing = doc } label: { Label("פרטים וקבצים", systemImage: "doc.text.magnifyingglass") }
                        Button(role: .destructive) { Task { await home.delete(doc) } } label: { Label("מחיקה", systemImage: "trash") }
                    }
            }
        }
        .sheet(item: $editing) { TaskEditorSheet(task: $0, section: section).environmentObject(home) }
        .sheet(item: $naming) { DocumentNameSheet(pending: $0, section: section).environmentObject(home) }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { pdf in scanning = false; if let pdf { naming = PendingDocument(data: pdf, fileName: "סריקה.pdf", mimeType: "application/pdf") } }.ignoresSafeArea()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { home.error = "לא הצלחנו לקרוא את הקובץ."; return }
            naming = PendingDocument(data: data, fileName: url.lastPathComponent, mimeType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                                     suggestedTitle: url.deletingPathExtension().lastPathComponent)
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                defer { photo = nil }
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.8) else { return }
                naming = PendingDocument(data: jpeg, fileName: "תמונה.jpg", mimeType: "image/jpeg")
            }
        }
        .attachmentViewer($viewer)
    }
    private func addLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).font(.hb(.footnote, .semibold)).frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Color.wellnessOnPrimary).background(Color.kindDocuments, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private func addButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { addLabel(title, icon) }.buttonStyle(PressableStyle())
    }
}

/// A file that was just scanned, photographed or picked, waiting for a name before it is saved.
struct PendingDocument: Identifiable {
    let id = UUID()
    let data: Data; let fileName: String; let mimeType: String
    var suggestedTitle = ""
}

struct DocumentRow: View {
    @EnvironmentObject private var home: HomeStore
    let task: HTask
    let onView: () -> Void
    let onOpen: () -> Void
    private var files: [HAttachment] { home.attachments(task: task.id) }
    var body: some View {
        HStack(spacing: 12) {
            Button(action: onView) {
                Group {
                    if let first = files.first { AttachmentThumbnail(item: first, size: 46) } else { Image(systemName: "doc.text").font(.title3).foregroundStyle(Color.kindDocuments) }
                }.frame(width: 46, height: 46).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.buttonStyle(.plain).disabled(files.isEmpty).accessibilityLabel("צפייה ב\(task.title)")
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    Text([task.emoji, task.title].compactMap { $0 }.joined(separator: " ")).font(.hb(.callout, .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        Text(files.count == 1 ? "קובץ אחד" : "\(files.count) קבצים").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                        if let due = task.dueAt {
                            let soon = due < Date().addingTimeInterval(30 * 86400)
                            Label("בתוקף עד " + due.formatted(.dateTime.day().month().year().locale(Locale(identifier: "he_IL"))), systemImage: "hourglass")
                                .font(.hb(.caption)).foregroundStyle(soon ? Color.fatCoral : Color.wellnessSecondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("document-open-\(task.id)")
        }.padding(8).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Names a new document (and optionally when it expires), then saves it with its file.
struct DocumentNameSheet: View {
    @EnvironmentObject private var home: HomeStore
    @Environment(\.dismiss) private var dismiss
    let pending: PendingDocument
    let section: HSection
    @State private var title = ""
    @State private var hasExpiry = false
    @State private var expiry = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
    @State private var saving = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("שם המסמך (למשל: קבלה – מקרר)", text: $title).font(.hb(.title3, .semibold)).accessibilityIdentifier("document-title")
                } footer: { Text("\(pending.fileName) · \(ByteCountFormatter.string(fromByteCount: Int64(pending.data.count), countStyle: .file))") }
                Section {
                    Toggle("יש תאריך תפוגה או סוף אחריות", isOn: $hasExpiry.animation()).tint(Color.kindDocuments)
                    if hasExpiry { DatePicker("עד", selection: $expiry, displayedComponents: .date).environment(\.locale, Locale(identifier: "he_IL")) }
                }
            }
            .wellnessList().navigationTitle("מסמך חדש").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("שמירה") { Task { await save() } }.bold().disabled(saving || title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("document-save")
                }
            }
            .onAppear { if title.isEmpty { title = pending.suggestedTitle } }
        }
    }
    @MainActor private func save() async {
        saving = true; defer { saving = false }
        var extra: [String: JSONValue] = ["assignee_kind": .string("unassigned"), "assignee_member_ids": .array([]), "assignee_member_id": .null]
        if hasExpiry { extra["due_at"] = .string(DateParsing.iso(Calendar.current.startOfDay(for: expiry))) }
        guard let id = await home.addTask(title: title, section: section, extra: extra) else { return }
        await home.addAttachment(data: pending.data, fileName: pending.fileName, mimeType: pending.mimeType, taskID: id)
        dismiss()
    }
}

/// The system document scanner (edge detection, perspective fix); the pages come back as one PDF.
struct DocumentScanner: UIViewControllerRepresentable {
    let done: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController(); controller.delegate = context.coordinator; return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { done(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let data = NSMutableData()
            guard scan.pageCount > 0 else { done(nil); return }
            let first = scan.imageOfPage(at: 0)
            UIGraphicsBeginPDFContextToData(data, CGRect(origin: .zero, size: first.size), nil)
            for page in 0..<scan.pageCount {
                let image = scan.imageOfPage(at: page)
                UIGraphicsBeginPDFPageWithInfo(CGRect(origin: .zero, size: image.size), nil)
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
            UIGraphicsEndPDFContext()
            done(data as Data)
        }
    }
}
