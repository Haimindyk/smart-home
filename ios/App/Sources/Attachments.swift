import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers
import VisionKit

/// Attachments of a task or chore: photos as thumbnails, files as rows; tapping one opens it inside the app
/// (Quick Look: zoom, swipe between them, share), and they can be added or deleted here.
struct AttachmentsSection: View {
    @EnvironmentObject private var home: HomeStore
    var taskID: String? = nil
    var choreID: String? = nil
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var scanning = false
    @State private var busy = false
    @State private var viewer = AttachmentViewerState()
    var body: some View {
        let items = home.attachments(task: taskID, chore: choreID)
        let images = items.filter { $0.kind == "image" }
        Section("קבצים מצורפים") {
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(images) { item in
                            Button { viewer.open(item) } label: { AttachmentThumbnail(item: item, size: 88) }
                                .buttonStyle(.plain).accessibilityLabel("פתיחת תמונה \(item.fileName)")
                                .contextMenu { Button(role: .destructive) { Task { await home.delete(item) } } label: { Label("מחיקה", systemImage: "trash") } }
                        }
                    }.padding(.vertical, 4)
                }
            }
            ForEach(items.filter { $0.kind != "image" }) { item in
                Button { viewer.open(item) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: AttachmentThumbnail.icon(item.kind)).font(.title3).foregroundStyle(Color.wellnessSecondary).frame(width: 40, height: 40).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.fileName).font(.hb(.body)).foregroundStyle(Color.wellnessInk).lineLimit(1)
                            if item.size > 0 { Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary) }
                        }
                        Spacer(minLength: 8)
                        if viewer.loadingID == item.id { ProgressView() } else { Image(systemName: "eye").foregroundStyle(Color.wellnessSecondary) }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("פתיחת \(item.fileName)")
                .swipeActions { Button(role: .destructive) { Task { await home.delete(item) } } label: { Label("מחיקה", systemImage: "trash") } }
            }
            HStack(spacing: 18) {
                PhotosPicker(selection: $photo, matching: .images) { Label("תמונה", systemImage: "photo") }.accessibilityIdentifier("attachment-photo")
                Button { importing = true } label: { Label("קובץ", systemImage: "paperclip") }.buttonStyle(.plain).accessibilityIdentifier("attachment-file")
                if VNDocumentCameraViewController.isSupported {
                    Button { scanning = true } label: { Label("סריקה", systemImage: "doc.viewfinder") }.buttonStyle(.plain).accessibilityIdentifier("attachment-scan")
                }
                if busy || (viewer.loadingID != nil && images.contains { $0.id == viewer.loadingID }) { ProgressView() }
            }.font(.hb(.subheadline, .semibold)).frame(minHeight: 44)
        }
        .onChange(of: photo) { _, item in Task { await addPhoto(item) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in Task { await addFile(result) } }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { pdf in
                scanning = false
                guard let pdf else { return }
                Task { busy = true; defer { busy = false }; await home.addAttachment(data: pdf, fileName: "scan-\(Int(Date().timeIntervalSince1970)).pdf", mimeType: "application/pdf", taskID: taskID, choreID: choreID) }
            }.ignoresSafeArea()
        }
        .attachmentViewer($viewer)
    }
    private func addPhoto(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
        busy = true; defer { busy = false; photo = nil }
        let jpeg = image.jpegData(compressionQuality: 0.85) ?? data
        await home.addAttachment(data: jpeg, fileName: "photo-\(Int(Date().timeIntervalSince1970)).jpg", mimeType: "image/jpeg", taskID: taskID, choreID: choreID)
    }
    private func addFile(_ result: Result<URL, Error>) async {
        guard case .success(let url) = result else { return }
        busy = true; defer { busy = false }
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        await home.addAttachment(data: data, fileName: url.lastPathComponent, mimeType: mime, taskID: taskID, choreID: choreID)
    }
}

/// A square preview of an attachment: the photo itself for images, an icon for other files.
struct AttachmentThumbnail: View {
    @EnvironmentObject private var home: HomeStore
    let item: HAttachment
    var size: CGFloat = 34
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Color.wellnessChip
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: Self.icon(item.kind)).font(size > 50 ? .title2 : .footnote).foregroundStyle(Color.wellnessSecondary) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size > 50 ? 14 : 8, style: .continuous))
        .task(id: item.id) {
            guard item.kind == "image", image == nil, let file = await home.localFile(for: item), let data = try? Data(contentsOf: file) else { return }
            image = await Task.detached { UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 240, height: 240)) }.value
        }
    }
    static func icon(_ kind: String) -> String { switch kind { case "image": "photo"; case "pdf": "doc.richtext"; case "audio": "waveform"; case "video": "film"; default: "doc" } }
}

/// Opens an attachment in Quick Look after copying it to the phone (zoom, play, share or save from there).
struct AttachmentViewerState {
    var current: URL?
    var loadingID: String?
    mutating func open(_ item: HAttachment) { loadingID = item.id }
}

private struct AttachmentViewerModifier: ViewModifier {
    @EnvironmentObject private var home: HomeStore
    @Binding var state: AttachmentViewerState
    func body(content: Content) -> some View {
        content
            .quickLookPreview($state.current)
            .task(id: state.loadingID) {
                guard let id = state.loadingID, let item = home.attachments.first(where: { $0.id == id }) else { return }
                let file = await home.localFile(for: item)
                guard state.loadingID == id else { return }
                state.loadingID = nil
                if let file { state.current = file } else { home.error = "לא הצלחנו לפתוח את הקובץ. בדקו חיבור ונסו שוב." }
            }
    }
}

extension View {
    func attachmentViewer(_ state: Binding<AttachmentViewerState>) -> some View { modifier(AttachmentViewerModifier(state: state)) }
}
