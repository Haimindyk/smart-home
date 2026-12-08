import SwiftUI
import PhotosUI
import WellnessCore

/// Photo -> AI estimate -> review quantities -> save. Gated exactly like the web app (adult + explicit consent).
struct AIMealSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let onSaved: () -> Void
    @State private var photo: PhotosPickerItem?
    @State private var showCamera = false
    @State private var imageData: Data?
    @State private var note = ""
    @State private var analyzing = false
    @State private var analysis: AppStore.MealAnalysis?
    var body: some View {
        NavigationStack {
            Group {
                if !store.aiEligible { unavailable }
                else if !store.aiConsented { consent }
                else if let analysis { MealReviewView(analysis: analysis) { dismiss(); onSaved() } }
                else { capture }
            }
            .wellnessScreen().navigationTitle("ארוחה מתמונה").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
        }
    }
    private var unavailable: some View {
        ContentUnavailableView("ה־AI זמין מגיל 18", systemImage: "person.crop.circle.badge.exclamationmark",
            description: Text("השלם תאריך לידה בפרופיל באפליקציה הרגילה כדי להפעיל המלצות AI. אפשר להמשיך להוסיף ארוחות ידנית."))
    }
    private var consent: some View { AIConsentView() }
    private var capture: some View {
        VStack(spacing: 18) {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image).resizable().scaledToFill().frame(height: 260).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).accessibilityLabel("תמונת הארוחה")
            } else {
                VStack(spacing: 12) {
                    VStack(spacing: 8) {
                        Image(systemName: "camera.viewfinder").font(.system(size: 44)).foregroundStyle(Color.wellnessSecondary)
                        Text("צלם או בחר תמונה של הארוחה").font(.hb(.headline, .semibold))
                        Text("לתוצאה מדויקת יותר צלם מלמעלה באור טוב.").font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity, minHeight: 130)
                    HStack(spacing: 10) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { showCamera = true } label: { Label("צלם ארוחה", systemImage: "camera.fill").frame(maxWidth: .infinity) }
                                .buttonStyle(PrimaryButton()).accessibilityIdentifier("meal-camera")
                        }
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("מהגלריה", systemImage: "photo.on.rectangle").font(.hb(.body, .semibold)).frame(maxWidth: .infinity, minHeight: 48)
                                .background(Color.wellnessCard, in: Capsule()).overlay(Capsule().strokeBorder(Color.wellnessHairline))
                        }.buttonStyle(PressableStyle())
                    }
                }
                .padding().frame(maxWidth: .infinity)
                .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.wellnessHairline, style: StrokeStyle(lineWidth: 1.5, dash: [6])))
            }
            TextField("הערה לשיפור הדיוק (לא חובה)", text: $note, axis: .vertical).lineLimit(1...3).padding(14)
                .background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.wellnessHairline))
            Spacer()
            Button { Task { await analyze() } } label: {
                if analyzing { HStack(spacing: 10) { ProgressView().tint(Color.wellnessOnPrimary); Text("מנתח… זה יכול לקחת עד דקה") } } else { Label("נתח ארוחה", systemImage: "sparkles") }
            }.buttonStyle(PrimaryButton()).disabled(imageData == nil || analyzing)
        }.padding(20)
        .onChange(of: photo) { _, item in Task { await load(item) } }
        .fullScreenCover(isPresented: $showCamera) { CameraPicker { process($0) }.ignoresSafeArea() }
    }
    private func load(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return }
        process(image)
    }
    private func process(_ image: UIImage) { imageData = MealPhoto.jpeg(from: image) }
    private func analyze() async {
        guard let imageData else { return }
        analyzing = true; defer { analyzing = false }
        if let result = await store.analyzeMeal(jpeg: imageData, description: note.trimmingCharacters(in: .whitespacesAndNewlines)) { analysis = result }
    }
}

/// Shared consent / eligibility gate (same wording and rules as the web app).
/// Asks before any personal data goes to a third-party AI service: says exactly what is sent, to whom, and how to stop (App Store 5.1.1/5.1.2).
struct AIConsentView: View {
    enum Kind { case wellness, assistant }
    var kind: Kind = .wellness
    /// Shown as its own sheet (close it after the answer) rather than in place of a screen's content (which then updates by itself).
    var presented = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "sparkles").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white).frame(width: 84, height: 84)
                    .background(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.25), Color(red: 1, green: 0.38, blue: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 27, style: .continuous))
                    .shadow(color: Color(red: 1, green: 0.45, blue: 0.3).opacity(0.35), radius: 16, y: 8)
                Text("לשתף מידע עם שירות AI חיצוני?").font(.hb(.title2, .bold)).multilineTextAlignment(.center)
                Text("התכונה הזאת עובדת רק אם המידע שלך נשלח לחברה חיצונית שמפעילה מודל AI. שום דבר לא נשלח לפני שתאשר.").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary).multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    point("building.2.fill", Color.proteinBlue, "למי נשלח", recipient)
                    point("doc.text.fill", Color.carbsGold, "מה נשלח", sent)
                    point("lock.shield.fill", Color.kindShopping, "מה לא נשלח ומה קורה איתו", kept)
                }
                Button { Task { if await allow(), presented { dismiss() } } } label: {
                    if store.busy { ProgressView().tint(Color.wellnessOnPrimary) } else { Text("מאשר/ת שליחה ל־\(provider)") }
                }.buttonStyle(PrimaryButton()).disabled(store.busy).accessibilityIdentifier("ai-consent-allow")
                Button("לא עכשיו") { dismiss() }.font(.hb(.body, .semibold)).foregroundStyle(Color.wellnessSecondary).frame(minHeight: 44).accessibilityIdentifier("ai-consent-decline")
            }.padding(24)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var provider: String { kind == .wellness ? "Cloudflare" : "Google" }
    private var recipient: String {
        kind == .wellness
            ? "Cloudflare, Inc. (שירות Cloudflare Workers AI), שמריץ את מודלי ה־AI שמנתחים ארוחות ומפעילים את המאמן האישי."
            : "Google LLC (שירות Gemini API), שמריץ את מודל ה־AI של העוזר של הבית."
    }
    private var sent: String {
        kind == .wellness
            ? "רק מה שנדרש לבקשה שאתה שולח: תמונה או תיאור של ארוחה לניתוח, ההודעות שלך למאמן, ולשאלות המאמן והתוכנית גם נתוני היומן הרלוונטיים: ארוחות, יעדים, אימונים, משקל, גיל, ונתוני פעילות מ־Apple Health (צעדים, קלוריות, דופק, שינה) אם חיברת אותם."
            : "ההודעה שאתה כותב לעוזר ותמונה אם צירפת, יחד עם מידע הבית שהעוזר צריך כדי לענות: שמות בני הבית, משימות, רשימות קניות, מטלות, אירועים בלוח השנה והערות משפחתיות."
    }
    private var kept: String {
        (kind == .wellness
            ? "לא נשלחים שם, קוד PIN, סיסמאות או פרטי חשבון. Cloudflare מעבדת את המידע כדי להחזיר תשובה ואינה משתמשת בו לאימון מודלים. "
            : "לא נשלחים קוד PIN, סיסמאות או פרטי חשבון. Google מעבדת את המידע לפי תנאי Gemini API, ובשירות החינמי עשויה להשתמש בו גם לשיפור המוצרים שלה. ")
        + "המידע לא משמש לפרסום. אפשר לבטל את האישור בכל עת בהגדרות, ואז שום דבר לא יישלח."
    }
    private func allow() async -> Bool { kind == .wellness ? await store.grantAIConsent() : store.grantAssistantConsent() }
    private func point(_ symbol: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(color).frame(width: 36, height: 36)
                .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.hb(.subheadline, .semibold)).foregroundStyle(Color.wellnessInk)
                Text(text).font(.hb(.subheadline)).foregroundStyle(Color.wellnessInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.wellnessCard(padding: 14)
    }
}

/// System camera (photo only). Hands back the captured image, or nothing when cancelled.
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController(); picker.sourceType = .camera; picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
