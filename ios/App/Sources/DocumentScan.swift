import SwiftUI
import PhotosUI
import WellnessCore

/// Photographed documents read by the household assistant (free Gemini tier): a renewal document fills the renewal
/// form, a supermarket receipt updates the prices on a shopping list. Nothing is saved until the person confirms.
extension HomeStore {
    struct RenewalScan { var title: String; var provider: String; var due: Date?; var amount: Double?; var months: Int? }

    private func scan(_ kind: String, image: UIImage) async -> JSONValue? {
        guard let app, let owner = app.session?.owner, let backend = app.backend else { return nil }
        let longest = max(image.size.width, image.size.height), scale = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = small.jpegData(compressionQuality: 0.8) else { return nil }
        let body: JSONValue = .object(["intent": .string("scan"), "scan": .string(kind), "imageBase64": .string(jpeg.base64EncodedString()), "imageMimeType": .string("image/jpeg")])
        let result = try? await backend.invoke("assistant", body: body, owner: owner)
        return result?["result"]
    }

    func scanRenewal(_ image: UIImage) async -> RenewalScan? {
        guard let r = await scan("renewal", image: image) else { return nil }
        let due = r["dueDate"].stringValue.flatMap { DateParsing.day($0, zone: timeZone) }
        let amount = r["amount"].doubleValue.flatMap { $0 > 0 ? $0 : nil }
        let months = r["repeatMonths"].doubleValue.map(Int.init).flatMap { $0 > 0 ? $0 : nil }
        return RenewalScan(title: r["title"].stringValue ?? "", provider: r["provider"].stringValue ?? "", due: due, amount: amount, months: months)
    }

    /// Updates the prices of the list's items found on the receipt. Returns how many were updated (nil: not read).
    func applyReceipt(_ image: UIImage, to section: HSection) async -> Int? {
        guard let r = await scan("receipt", image: image) else { return nil }
        let lines = r["items"].arrayValue.compactMap { line -> ReceiptMatch.Line? in
            guard let name = line["name"].stringValue, let price = line["unitPrice"].doubleValue else { return nil }
            return ReceiptMatch.Line(name: name, unitPrice: price)
        }
        // Items on the list now and the ones bought in the last two weeks (the receipt usually follows the trip).
        let recent = Date().addingTimeInterval(-14 * 86_400)
        let candidates = tasks(in: section.id).filter { !$0.isNote && (!$0.isCompleted || ($0.completedAt ?? .distantPast) > recent) }
        let prices = ReceiptMatch.match(items: candidates.map { ($0.id, $0.title) }, lines: lines)
        for task in candidates { if let price = prices[task.id], price != task.price {
            await update(task, fields: ["price": .number(price), "currency": .string("ILS")]) { $0.price = price }
        } }
        return prices.count
    }
}

/// A button that takes a photo (or picks one) and hands it over.
struct ScanPhotoButton<L: View>: View {
    let title: String
    let onImage: (UIImage) -> Void
    @ViewBuilder let label: () -> L
    @State private var camera = false
    @State private var library = false
    @State private var picked: PhotosPickerItem?
    @State private var choosing = false
    var body: some View {
        Button { choosing = true } label: { label() }
            .confirmationDialog(title, isPresented: $choosing, titleVisibility: .visible) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("צילום") { camera = true } }
                Button("מהתמונות") { library = true }
            }
            .photosPicker(isPresented: $library, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                Task { if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { onImage(image) }; picked = nil }
            }
            .fullScreenCover(isPresented: $camera) { CameraPicker { onImage($0) }.ignoresSafeArea() }
    }
}
extension ScanPhotoButton where L == Label<Text, Image> {
    init(title: String, systemImage: String = "doc.viewfinder", onImage: @escaping (UIImage) -> Void) {
        self.init(title: title, onImage: onImage) { Label(title, systemImage: systemImage) }
    }
}

/// "קבלה" on a shopping list: photograph the receipt and the list's prices follow it.
struct ReceiptScanChip: View {
    @EnvironmentObject private var home: HomeStore
    let section: HSection
    @State private var reading = false
    var body: some View {
        ScanPhotoButton(title: "סריקת קבלה: המחירים ברשימה יתעדכנו", onImage: { image in Task { await read(image) } }) {
            Label(reading ? "קורא…" : "קבלה", systemImage: reading ? "hourglass" : "doc.text.viewfinder")
                .font(.hb(.footnote, .semibold)).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(minHeight: 36)
                .foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule())
        }
        .buttonStyle(PressableStyle()).disabled(reading)
        .accessibilityLabel("סריקת קבלה לעדכון מחירים").accessibilityIdentifier("scan-receipt")
    }
    @MainActor private func read(_ image: UIImage) async {
        reading = true; defer { reading = false }
        switch await home.applyReceipt(image, to: section) {
        case nil: home.notice = "לא הצלחנו לקרוא את הקבלה. נסו צילום ישר ומואר יותר."
        case 0: home.notice = "לא מצאנו בקבלה פריטים מהרשימה"
        case let n?: home.notice = "עודכנו מחירים ל־\(n) פריטים"
        }
    }
}
