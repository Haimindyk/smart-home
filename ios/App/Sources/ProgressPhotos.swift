import PhotosUI
import SwiftUI
import UIKit
import UserNotifications

/// Progress photos, kept only on this phone (never sent to the server). Each photo is a JPEG in Application Support,
/// named by its day, so any two can be compared side by side or with a slider, next to the weight of those days.
struct ProgressPhoto: Identifiable, Hashable {
    let url: URL
    let date: Date
    var id: URL { url }
}

final class ProgressPhotoStore: ObservableObject {
    static let shared = ProgressPhotoStore()
    @Published private(set) var photos: [ProgressPhoto] = []
    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("progress-photos", isDirectory: true)
    }()
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"; return f
    }()

    init() { reload() }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        photos = files.filter { $0.pathExtension == "jpg" }.compactMap { url in
            Self.dayFormat.date(from: String(url.lastPathComponent.prefix(10))).map { ProgressPhoto(url: url, date: $0) }
        }.sorted { $0.date == $1.date ? $0.url.lastPathComponent < $1.url.lastPathComponent : $0.date < $1.date }
    }

    /// Saves the photo for a day (scaled down, as a JPEG with no location data). Returns false if it could not be saved.
    @discardableResult
    func add(_ image: UIImage, on day: Date = Date()) -> Bool {
        guard let data = Self.scaled(image, maxSide: 1600).jpegData(compressionQuality: 0.82) else { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = "\(Self.dayFormat.string(from: day))-\(UUID().uuidString.prefix(8)).jpg"
            try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
            reload(); scheduleNextReminder(); return true
        } catch { return false }
    }

    /// A gentle reminder a month after the latest photo (at 10:00), only when notifications are already allowed.
    /// Taking another photo moves it; deleting every photo cancels it.
    func scheduleNextReminder() {
        let center = UNUserNotificationCenter.current(), id = "progress-photo-reminder"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard let last = photos.last?.date,
              let due = Calendar.current.date(byAdding: .day, value: 30, to: Calendar.current.startOfDay(for: last)),
              let at = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: due), at > Date() else { return }
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = "תמונת התקדמות"
            content.body = "עבר חודש מהתמונה האחרונה. תמונה באותה תאורה ובאותה תנוחה תראה את השינוי הכי טוב."
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    func delete(_ photo: ProgressPhoto) {
        try? FileManager.default.removeItem(at: photo.url)
        reload(); scheduleNextReminder()
    }

    private static func scaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = max(image.size.width, image.size.height)
        guard side > maxSide else { return image }
        let scale = maxSide / side
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// The card on the progress screen: the first and latest photo, and buttons to take or pick one.
struct ProgressPhotosCard: View {
    @ObservedObject private var photos = ProgressPhotoStore.shared
    @State private var camera = false
    @State private var picked: PhotosPickerItem?
    @State private var opening = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("תמונות התקדמות").sectionTitle()
                Spacer()
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.wellnessSecondary).accessibilityLabel("נשמר רק בטלפון")
            }
            if photos.photos.isEmpty {
                Text("תמונה פעם בחודש באותה תאורה ובאותה תנוחה מראה שינוי שהמשקל לא תמיד מראה. התמונות נשמרות רק בטלפון הזה.")
                    .font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
            } else {
                Button { opening = true } label: {
                    HStack(spacing: 8) {
                        if let first = photos.photos.first { thumb(first) }
                        if photos.photos.count > 1, let last = photos.photos.last {
                            Image(systemName: "arrow.left").foregroundStyle(Color.wellnessSecondary)
                            thumb(last)
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(photos.photos.count) תמונות").font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk)
                            Text("השוואה").font(.hb(.footnote)).foregroundStyle(Color.wellnessPrimary)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("progress-photos-open")
                if let last = photos.photos.last, let days = Calendar.current.dateComponents([.day], from: last.date, to: Date()).day, days >= 28 {
                    Text("עברו \(days) ימים מהתמונה האחרונה. זמן לתמונה חדשה?").font(.hb(.footnote)).foregroundStyle(Color.amberInk)
                }
            }
            HStack(spacing: 8) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { camera = true } label: { Label("צילום", systemImage: "camera.fill").frame(maxWidth: .infinity, minHeight: 40) }
                        .buttonStyle(.borderedProminent).tint(Color.wellnessPrimary).accessibilityIdentifier("progress-photo-camera")
                }
                PhotosPicker(selection: $picked, matching: .images) { Label("מהתמונות", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity, minHeight: 40) }
                    .buttonStyle(.bordered).accessibilityIdentifier("progress-photo-library")
            }.font(.hb(.subheadline, .semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading).wellnessCard()
        .fullScreenCover(isPresented: $camera) { CameraPicker { image in _ = photos.add(image) }.ignoresSafeArea() }
        .sheet(isPresented: $opening) { ProgressPhotosScreen() }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { _ = photos.add(image) }
                picked = nil
            }
        }
    }
    private func thumb(_ photo: ProgressPhoto) -> some View {
        ProgressPhotoImage(photo: photo).frame(width: 64, height: 86).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Loads a saved photo off the main thread.
struct ProgressPhotoImage: View {
    let photo: ProgressPhoto
    var fit = false
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Color.wellnessChip
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill) }
        }
        .task(id: photo.url) {
            let url = photo.url
            image = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
        }
        .accessibilityLabel("תמונת התקדמות מ־\(photo.date.formatted(.dateTime.day().month().year()))")
    }
}

/// All the photos, and two of them compared: side by side, or one over the other with a slider.
struct ProgressPhotosScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var photos = ProgressPhotoStore.shared
    @State private var before: ProgressPhoto?
    @State private var after: ProgressPhoto?
    @State private var overlay = false
    @State private var split: CGFloat = 0.5
    @State private var choosing: Side?
    @State private var confirmDelete: ProgressPhoto?
    enum Side: Identifiable { case before, after; var id: Self { self } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let before, let after, before != after {
                        Picker("תצוגה", selection: $overlay) { Text("זו לצד זו").tag(false); Text("החלקה").tag(true) }.pickerStyle(.segmented)
                        if overlay { slider(before, after) } else {
                            HStack(spacing: 8) { column(before, side: .before); column(after, side: .after) }
                        }
                        if let change = weightChange(before, after) { Text(change).font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk) }
                    } else if photos.photos.count < 2 {
                        Text("אחרי שתי תמונות לפחות אפשר להשוות ביניהן.").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary)
                    }
                    Text("כל התמונות").sectionTitle()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(photos.photos.reversed()) { photo in
                            VStack(spacing: 4) {
                                ProgressPhotoImage(photo: photo).frame(height: 128).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(photo.date.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits).locale(Locale(identifier: "he_IL")))).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
                            }
                            .contextMenu {
                                Button { before = photo } label: { Label("השוואה: לפני", systemImage: "1.circle") }
                                Button { after = photo } label: { Label("השוואה: אחרי", systemImage: "2.circle") }
                                Button(role: .destructive) { confirmDelete = photo } label: { Label("מחיקה", systemImage: "trash") }
                            }
                        }
                    }
                    Text("התמונות נשמרות רק בטלפון הזה ולא נשלחות לשרת. לחיצה ארוכה על תמונה: בחירה להשוואה או מחיקה.")
                        .font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                }.padding(16)
            }
            .wellnessScreen()
            .navigationTitle("תמונות התקדמות").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("סגירה") { dismiss() } } }
            .onAppear { pickDefaults() }
            .onChange(of: photos.photos) { _, _ in pickDefaults() }
            .confirmationDialog("למחוק את התמונה?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
                Button("מחיקה", role: .destructive) { if let p = confirmDelete { photos.delete(p) }; confirmDelete = nil }
            }
            .sheet(item: $choosing) { side in chooser(side) }
        }
    }

    private func pickDefaults() {
        if let b = before, !photos.photos.contains(b) { before = nil }
        if let a = after, !photos.photos.contains(a) { after = nil }
        if before == nil { before = photos.photos.first }
        if after == nil || after == before { after = photos.photos.count > 1 ? photos.photos.last : nil }
    }

    private func column(_ photo: ProgressPhoto, side: Side) -> some View {
        VStack(spacing: 6) {
            Button { choosing = side } label: {
                ProgressPhotoImage(photo: photo, fit: true).frame(maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }.buttonStyle(.plain).accessibilityHint("בחירת תמונה אחרת")
            Text(caption(photo)).font(.hb(.caption, .semibold)).foregroundStyle(Color.wellnessInk).multilineTextAlignment(.center)
        }
    }

    /// The later photo over the earlier one; drag to reveal more of either.
    private func slider(_ before: ProgressPhoto, _ after: ProgressPhoto) -> some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    ProgressPhotoImage(photo: before, fit: true)
                    ProgressPhotoImage(photo: after, fit: true)
                        .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * split) }
                    Rectangle().fill(.white).frame(width: 2).shadow(radius: 2).offset(x: geo.size.width * split - 1)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { split = min(1, max(0, $0.location.x / geo.size.width)) })
                .environment(\.layoutDirection, .leftToRight)
            }
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("השוואה בהחלקה").accessibilityValue("\(Int(split * 100)) אחוז מהתמונה המאוחרת")
            .accessibilityAdjustableAction { direction in
                split = min(1, max(0, split + (direction == .increment ? 0.1 : -0.1)))
            }
            HStack {
                Text(caption(after)).font(.hb(.caption, .semibold))
                Spacer()
                Text(caption(before)).font(.hb(.caption, .semibold))
            }.environment(\.layoutDirection, .leftToRight).foregroundStyle(Color.wellnessInk)
        }
    }

    private func chooser(_ side: Side) -> some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(photos.photos.reversed()) { photo in
                        Button { if side == .before { before = photo } else { after = photo }; choosing = nil } label: {
                            VStack(spacing: 4) {
                                ProgressPhotoImage(photo: photo).frame(height: 128).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Text(photo.date.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits))).font(.hb(.caption2)).foregroundStyle(Color.wellnessSecondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
            .navigationTitle(side == .before ? "תמונת ״לפני״" : "תמונת ״אחרי״").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    /// "3 במרץ 2027 · 82.4 ק״ג" (the weight logged closest to that day, within a week).
    private func caption(_ photo: ProgressPhoto) -> String {
        let day = photo.date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "he_IL")))
        return weight(near: photo.date).map { "\(day) · \($0.formatted(.number.precision(.fractionLength(0...1)))) ק״ג" } ?? day
    }
    private func weight(near date: Date) -> Double? {
        let f = FormatterCache.posix("yyyy-MM-dd")
        let logs = store.weightLogs.compactMap { row -> (Date, Double)? in
            guard let d = row.data["date"].stringValue.flatMap({ f.date(from: String($0.prefix(10))) }), let kg = row.data["weight"].doubleValue else { return nil }
            return (d, kg)
        }
        guard let nearest = logs.min(by: { abs($0.0.timeIntervalSince(date)) < abs($1.0.timeIntervalSince(date)) }),
              abs(nearest.0.timeIntervalSince(date)) <= 7 * 86_400 else { return nil }
        return nearest.1
    }
    private func weightChange(_ before: ProgressPhoto, _ after: ProgressPhoto) -> String? {
        guard let a = weight(near: before.date), let b = weight(near: after.date) else { return nil }
        let days = Calendar.current.dateComponents([.day], from: before.date, to: after.date).day ?? 0
        let diff = b - a
        let change = abs(diff) < 0.05 ? "בלי שינוי במשקל" : "\(diff > 0 ? "+" : "−")\(abs(diff).formatted(.number.precision(.fractionLength(1)))) ק״ג"
        return "\(change) ב־\(days) ימים"
    }
}
