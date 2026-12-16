import SwiftUI
import PhotosUI
import WellnessCore

/// A private photo from the health-images bucket (signed-in owner only), with a placeholder while it loads.
struct PrivateFoodPhoto: View {
    @EnvironmentObject private var store: AppStore
    @State private var image: UIImage?
    let path: String?
    var symbol = "barcode"
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Color.wellnessChip.overlay(Image(systemName: symbol).foregroundStyle(Color.wellnessSecondary)) }
        }
        .task(id: "\(store.session?.owner ?? "")/\(path ?? "")") {
            image = nil
            if let path, let data = await store.imageData(path), !Task.isCancelled { image = UIImage(data: data) }
        }
    }
}

/// Star button that adds a food item to (or removes it from) the personal favorites.
struct FoodFavoriteButton: View {
    @EnvironmentObject private var store: AppStore
    let food: JSONValue
    var onChange: ((Bool) -> Void)? = nil
    @State private var working = false
    var body: some View {
        let on = store.isFavoriteFood(food)
        Button {
            guard !working else { return }
            working = true
            Task { if await store.setFoodFavorite(food, !on) { onChange?(!on) }; working = false }
        } label: {
            Image(systemName: on ? "star.fill" : "star").font(.hb(.title3, .semibold)).foregroundStyle(on ? Color.kcalAmber : Color.wellnessSecondary)
                .frame(width: 44, height: 44).background(Color.wellnessChip, in: Circle()).contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableStyle()).disabled(working)
        .accessibilityLabel(on ? "הסרה מהמועדפים" : "הוספה למועדפים").accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("food-favorite")
        .sensoryFeedback(.selection, trigger: on)
    }
}

/// The product's own photo, or a button to add one (camera or library). Saved with the barcode, so the next scan shows it.
struct ProductPhotoCard: View {
    @EnvironmentObject private var store: AppStore
    @Binding var food: JSONValue
    @State private var item: PhotosPickerItem?
    @State private var picking = false
    @State private var camera = false
    @State private var saving = false
    private var path: String? { food["imagePath"].stringValue }
    var body: some View {
        Group {
            if let path {
                PrivateFoodPhoto(path: path).frame(height: 180).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { menu(Label("החלפת תמונה", systemImage: "camera").font(.hb(.caption, .semibold)).foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 6).background(.black.opacity(0.45), in: Capsule())).padding(10) }
                    .accessibilityElement(children: .contain).accessibilityLabel("תמונת המוצר")
            } else {
                menu(Label("הוספת תמונה למוצר", systemImage: "camera").font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk)
                    .frame(maxWidth: .infinity, minHeight: 48).background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
            }
        }
        .overlay { if saving { ProgressView().padding(14).background(.ultraThinMaterial, in: Circle()) } }
        .photosPicker(isPresented: $picking, selection: $item, matching: .images)
        .fullScreenCover(isPresented: $camera) { CameraPicker { image in Task { await save(image) } }.ignoresSafeArea() }
        .onChange(of: item) { _, next in
            guard let next else { return }
            Task {
                if let data = try? await next.loadTransferable(type: Data.self), let image = UIImage(data: data) { await save(image) }
                item = nil
            }
        }
    }
    private func menu<L: View>(_ label: L) -> some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { camera = true } label: { SwiftUI.Label("צילום", systemImage: "camera") } }
            Button { picking = true } label: { SwiftUI.Label("בחירה מהתמונות", systemImage: "photo.on.rectangle") }
        } label: { label }
        .disabled(saving).accessibilityIdentifier("product-photo")
    }
    private func save(_ image: UIImage) async {
        guard !saving, let jpeg = MealPhoto.jpeg(from: image) else { return }
        saving = true; defer { saving = false }
        if let next = await store.setProductPhoto(food, jpeg: jpeg) { food = next }
    }
}
