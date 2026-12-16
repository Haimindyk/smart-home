import SwiftUI
import UIKit
import UserNotifications
import WellnessCore

/// Keeps one meal analysis alive and resumable.
///
/// The photo is uploaded once and the request carries a fixed id, so the server treats every repeat as the same job: it returns the
/// stored result, or says it is still busy and we wait. While the app is in the background iOS gives a short grace period (the
/// background task below); if that runs out the job is simply picked up again the next time the app becomes active.
@MainActor
final class MealAnalysisCenter: ObservableObject {
    static let shared = MealAnalysisCenter()
    /// `question`: the AI asked for one more detail; answering re-runs the analysis with it.
    enum Phase: Equatable { case analyzing, ready, question(String), failed(String) }
    private struct Pending: Codable { var id: String; var imagePath: String?; var note: String; var createdAt: Date; var entryDate: String? = nil; var entryTime: String? = nil; var mealID: String? = nil; var expectedVersion: Int? = nil }

    @Published private(set) var phase: Phase?
    @Published private(set) var preview: UIImage?
    @Published private(set) var analysis: AppStore.MealAnalysis?
    /// Set when the review sheet should be on screen.
    @Published var presenting = false
    /// The meal that was saved automatically from the finished analysis (nil when saving failed and the review is needed).
    @Published private(set) var savedMealID: String?
    /// Set when the saved meal should be opened for editing.
    @Published var presentingMealID: String?
    /// The job analyses a typed/spoken description, not a photo (the screen shows text, not the camera scan).
    @Published private(set) var isTextOnly = false
    /// The description (or photo note) the current job was started with.
    @Published private(set) var describedText = ""
    /// The meal being corrected by the AI (a correction job rather than a new meal).
    @Published private(set) var correctingMealID: String?
    var isCorrection: Bool { correctingMealID != nil }
    /// Set when the question sheet should be on screen (opened from the banner).
    @Published var answering = false
    private var lastPending: Pending?
    private var task: Task<Void, Never>?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private let defaultsKey = "pendingMealAnalysis"
    private var imageURL: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pending-meal.jpg") }
    var isBusy: Bool { phase == .analyzing }

    /// Starts analyzing a photo (already resized/compressed JPEG).
    func start(jpeg: Data, note: String, store: AppStore) {
        guard !isBusy else { return }
        try? jpeg.write(to: imageURL, options: .atomic)
        preview = UIImage(data: jpeg); analysis = nil; presenting = false; savedMealID = nil; isTextOnly = false; describedText = note; correctingMealID = nil
        let pending = Pending(id: UUID().uuidString.lowercased(), imagePath: nil, note: note, createdAt: Date(), entryDate: store.dateKey, entryTime: AppStore.timeKey(Date(), zone: store.timeZone))
        save(pending); run(pending, store: store)
    }
    /// Starts analyzing a spoken/typed description (no photo).
    func startText(description: String, store: AppStore) {
        guard !isBusy else { return }
        preview = nil; analysis = nil; presenting = false; savedMealID = nil; isTextOnly = true; describedText = description; correctingMealID = nil
        try? FileManager.default.removeItem(at: imageURL)
        let pending = Pending(id: UUID().uuidString.lowercased(), imagePath: nil, note: description, createdAt: Date(), entryDate: store.dateKey, entryTime: AppStore.timeKey(Date(), zone: store.timeZone))
        save(pending); run(pending, store: store, textOnly: true)
    }
    /// Starts an AI correction of a saved meal. It runs like an analysis: the sheet can close, the person can leave the
    /// screen or the app, and the job is picked up again with the same id. Returns false when another job is still running.
    @discardableResult
    func startCorrection(meal: HealthRow, text: String, store: AppStore) -> Bool {
        let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBusy, !note.isEmpty else { return false }
        if case .question = phase { return false }   // a photo analysis is waiting for an answer
        if phase == .ready, analysis != nil, savedMealID == nil, correctingMealID == nil { return false }   // an analysis waits to be checked and saved
        task?.cancel(); task = nil
        preview = nil; analysis = nil; presenting = false; savedMealID = nil; answering = false; isTextOnly = true; describedText = note; correctingMealID = meal.id
        try? FileManager.default.removeItem(at: imageURL)
        let pending = Pending(id: UUID().uuidString.lowercased(), imagePath: nil, note: note, createdAt: Date(), mealID: meal.id, expectedVersion: meal.version)
        save(pending); run(pending, store: store, textOnly: true)
        return true
    }
    /// Called when the app becomes active: an interrupted job is asked for again with the same id.
    func resumeIfNeeded(store: AppStore) {
        guard task == nil, !isBusy, phase != .ready, let pending = load() else { return }
        if store.isFixture { clear(); return }   // UI-test jobs never outlive the launch that made them
        if Date().timeIntervalSince(pending.createdAt) > 60 * 60 { clear(); return }
        if let data = try? Data(contentsOf: imageURL) { preview = UIImage(data: data) }
        isTextOnly = pending.imagePath == nil && preview == nil; describedText = pending.note; correctingMealID = pending.mealID
        run(pending, store: store, textOnly: isTextOnly)
    }
    /// Shows the outcome: the saved meal for editing, or the review when saving did not work.
    func openResult() {
        if let id = savedMealID { presentingMealID = id; clear() } else { presenting = true }
    }
    /// Answers the AI's question: the same meal is analysed again with the answer added to the description (and the same photo).
    func answer(_ text: String, store: AppStore) {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, case .question(let question) = phase, var pending = lastPending else { return }
        let note = [pending.note.trimmingCharacters(in: .whitespacesAndNewlines), "\(question) \(reply)"].filter { !$0.isEmpty }.joined(separator: "\n")
        pending.id = UUID().uuidString.lowercased(); pending.note = note
        describedText = note; answering = false
        save(pending); run(pending, store: store, textOnly: isTextOnly)
    }
    func clear() {
        task?.cancel(); task = nil
        phase = nil; analysis = nil; preview = nil; presenting = false; savedMealID = nil; answering = false; lastPending = nil; isTextOnly = false; describedText = ""; correctingMealID = nil
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        try? FileManager.default.removeItem(at: imageURL)
    }
    /// Hides the "saved" banner once it has been seen (the meal itself is already in the diary).
    func dismissSaved() { if phase == .ready, savedMealID != nil { clear() } }
    /// Forgets the finished job but keeps nothing on disk (after the meal was saved).
    func finish() { clear() }

    private func run(_ initial: Pending, store: AppStore, textOnly: Bool = false) {
        phase = .analyzing
        beginBackground()
        task = Task { [weak self] in
            guard let self else { return }
            defer { Task { @MainActor in self.endBackground(); self.task = nil } }
            var pending = initial
            defer { self.lastPending = pending }
            if let mealID = pending.mealID, let version = pending.expectedVersion {
                let outcome = await store.runMealCorrection(mealID: mealID, expectedVersion: version, requestID: pending.id, text: pending.note)
                guard !Task.isCancelled else { return }
                switch outcome {
                case .done:
                    UserDefaults.standard.removeObject(forKey: self.defaultsKey)
                    self.savedMealID = mealID; self.phase = .ready
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.notifyIfInBackground()
                case .failed(let message): self.finishWith(.failed(message))
                }
                return
            }
            if !textOnly, pending.imagePath == nil {
                if store.isFixture { pending.imagePath = "fixture/\(pending.id).jpg"; self.save(pending) }
                else {
                    guard let data = try? Data(contentsOf: self.imageURL), let owner = store.session?.owner, let backend = store.backend else { self.finishWith(.failed("לא הצלחנו לקרוא את התמונה. נסה לצלם שוב.")); return }
                    do { pending.imagePath = try await backend.uploadImage(data, owner: owner); self.save(pending) }
                    catch { self.finishWith(.failed("העלאת התמונה נכשלה. בדוק חיבור ונסה שוב.")); return }
                }
            }
            let outcome = await store.runMealAnalysis(imagePath: textOnly ? nil : pending.imagePath, requestID: pending.id, description: pending.note)
            guard !Task.isCancelled else { return }
            if case .ready(let result) = outcome {
                // Save right away at the time the meal was entered; the time and details can be edited afterwards.
                let time = pending.entryTime ?? AppStore.timeKey(pending.createdAt, zone: store.timeZone)
                let row = await store.saveAnalyzedMealRow(result, items: result.items, kind: AppStore.mealKind(forTime: time), date: pending.entryDate, time: time)
                self.savedMealID = row?.id
                // Saved: the interrupted-job record must go, or the next launch would analyze and save the same meal again.
                if row != nil { UserDefaults.standard.removeObject(forKey: self.defaultsKey) }
            }
            self.finishWith(outcome)
        }
    }
    private func finishWith(_ outcome: AppStore.AnalysisOutcome) {
        switch outcome {
        case .ready(let result):
            analysis = result; phase = .ready
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            notifyIfInBackground()
        case .clarify(let question):
            phase = .question(question)
            UserDefaults.standard.removeObject(forKey: defaultsKey)   // nothing to resume: it waits for the answer
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .failed(let message):
            if message.isEmpty { return }   // cancelled or the account changed
            phase = .failed(message)
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    // MARK: Persistence and background time

    private func save(_ pending: Pending) { if let data = try? JSONEncoder().encode(pending) { UserDefaults.standard.set(data, forKey: defaultsKey) } }
    private func load() -> Pending? { UserDefaults.standard.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) } }
    private func beginBackground() {
        guard background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "meal-analysis") { [weak self] in
            // Out of time: stop waiting here, the job continues on the server and is asked for again when the app returns.
            Task { @MainActor in self?.task?.cancel(); self?.task = nil; self?.endBackground() }
        }
    }
    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background); background = .invalid
    }
    private func notifyIfInBackground() {
        guard UIApplication.shared.applicationState != .active else { return }
        let correction = isCorrection
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            if correction { content.title = "הארוחה עודכנה"; content.body = "התיקון שביקשת הוחל על הארוחה. אפשר לפתוח ולבדוק." }
            else { content.title = "הארוחה נשמרה ביומן"; content.body = "הניתוח הושלם והארוחה נוספה. אפשר לבדוק ולערוך את הפרטים והשעה." }
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "meal-analysis-ready", content: content, trigger: nil))
        }
    }
}

// MARK: - Review

/// The step after analysis: check quantities, pick the meal type, save.
struct MealReviewView: View {
    @EnvironmentObject private var store: AppStore
    let analysis: AppStore.MealAnalysis
    let onSaved: () -> Void
    @State private var items: [JSONValue] = []
    @State private var kind = "snack"
    @State private var loaded = false
    var body: some View {
        List {
            if analysis.needsClarification, !analysis.question.isEmpty {
                Section { Label(analysis.question, systemImage: "questionmark.bubble") } footer: { Text("אפשר לתקן את הכמויות למטה לפני השמירה.") }
            }
            Section {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item["food"]["name"].stringValue ?? "רכיב").font(.hb(.headline, .semibold))
                            Text("\(Int((item["quantity"].doubleValue ?? 0).rounded())) \(item["food"]["basis"].stringValue == "ml" ? "מ״ל" : "גרם") · \(Int(kcal(item).rounded())) קק״ל").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary)
                            if let assumption = item["assumption"].stringValue, !assumption.isEmpty { Text(assumption).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).lineLimit(1) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Stepper("", onIncrement: { change(index, 10) }, onDecrement: { change(index, -10) }).labelsHidden()
                    }.swipeActions { if items.count > 1 { Button(role: .destructive) { withAnimation { _ = items.remove(at: index) } } label: { Label("הסרה", systemImage: "trash") } } }
                }
            } header: { Text("הערכת AI — בדוק ותקן") } footer: { Text("זו הערכה בלבד. הערכים עשויים להיות לא מדויקים.") }
            Section("סוג ארוחה") {
                Picker("סוג", selection: $kind) { Text("בוקר").tag("breakfast"); Text("צהריים").tag("lunch"); Text("ערב").tag("dinner"); Text("נשנוש").tag("snack") }.pickerStyle(.segmented)
            }
            Section {
                Button { Task { if await store.saveAnalyzedMeal(analysis, items: items, kind: kind) { onSaved() } } } label: {
                    Text("הוסף לארוחה · \(Int(items.reduce(0) { $0 + kcal($1) }.rounded())) קק״ל").frame(maxWidth: .infinity)
                }.buttonStyle(PrimaryButton()).listRowBackground(Color.clear).listRowInsets(EdgeInsets()).disabled(store.busy || items.isEmpty).accessibilityIdentifier("review-save")
            }
        }.wellnessList()
        .onAppear {
            guard !loaded else { return }; loaded = true
            items = analysis.items
            let hour = Calendar.current.component(.hour, from: Date()); kind = hour < 11 ? "breakfast" : hour < 16 ? "lunch" : hour < 21 ? "dinner" : "snack"
        }
    }
    private func kcal(_ item: JSONValue) -> Double { (item["food"]["per100"]["kcal"].doubleValue ?? 0) * (item["quantity"].doubleValue ?? 0) / 100 }
    private func change(_ index: Int, _ delta: Double) {
        guard items.indices.contains(index), case .object(var fields) = items[index] else { return }
        let value = min(10_000, max(1, (fields["quantity"]?.doubleValue ?? 0) + delta))
        fields["quantity"] = .number(value)
        if fields["quantityRange"] != nil { fields["quantityRange"] = .object(["low": .number(value), "high": .number(value)]) } // a user-set amount is exact: the old AI range must not contradict it
        items[index] = .object(fields)
    }
}

/// Review presented from the root once an analysis finished.
struct MealReviewSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var center: MealAnalysisCenter
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let analysis = center.analysis {
                    VStack(spacing: 0) {
                        if let preview = center.preview {
                            Image(uiImage: preview).resizable().scaledToFill().frame(height: 170).frame(maxWidth: .infinity).clipped()
                                .accessibilityLabel("תמונת הארוחה")
                        }
                        MealReviewView(analysis: analysis) { center.finish(); dismiss() }
                    }
                } else { ProgressView() }
            }
            .wellnessScreen().navigationTitle(center.isTextOnly ? "ארוחה מתיאור" : "ארוחה מתמונה").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("סגור") { dismiss() } } }
        }.interactiveDismissDisabled(false)
    }
}

// MARK: - Banner while a job is pending

/// Small card over the tab bar: analysing, ready to review, or failed.
struct MealAnalysisBanner: View {
    @ObservedObject var center: MealAnalysisCenter
    var body: some View {
        if let phase = center.phase {
            HStack(spacing: 12) {
                ZStack {
                    if let preview = center.preview { Image(uiImage: preview).resizable().scaledToFill() } else { ZStack { Color.wellnessChip; Image(systemName: center.isCorrection ? "wand.and.stars" : center.isTextOnly ? "text.bubble" : "fork.knife").foregroundStyle(Color.wellnessSecondary) } }
                }.frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    switch phase {
                    case .analyzing: Text(center.isCorrection ? "מתקן את הארוחה…" : "מנתח את הארוחה…").font(.hb(.subheadline, .semibold)); Text("אפשר להמשיך להשתמש באפליקציה, או לצאת ממנה").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                    case .ready:
                        Text(center.isCorrection ? "הארוחה עודכנה" : center.savedMealID != nil ? "הארוחה נשמרה ביומן" : "הניתוח מוכן").font(.hb(.subheadline, .semibold))
                        Text(center.isCorrection ? "התיקון הוחל" : center.savedMealID != nil ? "אפשר לערוך את הפרטים והשעה" : "בדוק ושמור את הארוחה").font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary)
                    case .question(let question): Text("צריך עוד פרט אחד").font(.hb(.subheadline, .semibold)); Text(question).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).lineLimit(2)
                    case .failed(let message): Text(center.isCorrection ? "התיקון לא הושלם" : "הניתוח נכשל").font(.hb(.subheadline, .semibold)); Text(message).font(.hb(.caption)).foregroundStyle(Color.wellnessSecondary).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                switch phase {
                case .analyzing: ProgressView()
                case .ready:
                    Button(center.isCorrection ? "צפייה" : center.savedMealID != nil ? "עריכה" : "בדיקה") { center.openResult() }.font(.hb(.subheadline, .bold)).padding(.horizontal, 16).frame(minHeight: 38).background(Color.wellnessPrimary, in: Capsule()).foregroundStyle(Color.wellnessOnPrimary).accessibilityIdentifier("analysis-review")
                    if center.savedMealID != nil { Button { center.dismissSaved() } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 34, height: 34).background(Color.wellnessChip, in: Circle()) }.accessibilityLabel("סגירה").accessibilityIdentifier("analysis-dismiss") }
                case .question: Button("לענות") { center.answering = true }.font(.hb(.subheadline, .bold)).padding(.horizontal, 16).frame(minHeight: 38).background(Color.wellnessPrimary, in: Capsule()).foregroundStyle(Color.wellnessOnPrimary).accessibilityIdentifier("analysis-answer")
                case .failed: Button { center.clear() } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 34, height: 34).background(Color.wellnessChip, in: Circle()) }.accessibilityLabel("סגירה")
                }
            }
            .padding(12).background(Color.wellnessCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.wellnessHairline))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
            .padding(.horizontal, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            // A meal that is already saved needs no action: the banner goes away on its own after a few seconds.
            .task(id: center.phase == .ready && center.savedMealID != nil) {
                guard center.phase == .ready, center.savedMealID != nil else { return }
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { withAnimation(.snappy) { center.dismissSaved() } }
            }
        }
    }
}

// MARK: - The AI's question

/// Shows the AI's question with the original description and sends the answer back for a new estimate.
struct MealQuestionSheet: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var center: MealAnalysisCenter
    @Environment(\.dismiss) private var dismiss
    @State private var reply = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if case .question(let question) = center.phase {
                Label("צריך עוד פרט אחד", systemImage: "questionmark.bubble").font(.hb(.title3, .bold)).padding(.top, 22)
                if !center.describedText.isEmpty { Text("״\(center.describedText)״").font(.hb(.subheadline)).foregroundStyle(Color.wellnessSecondary) }
                Text(question).font(.hb(.headline, .semibold)).foregroundStyle(Color.wellnessInk)
                TextField("התשובה שלך (למשל: בקר, כ־200 גרם)", text: $reply, axis: .vertical).lineLimit(2...5).focused($focused).padding(14)
                    .background(Color.wellnessChip, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).accessibilityIdentifier("question-reply")
                Spacer(minLength: 0)
                Button { center.answer(reply, store: store); dismiss() } label: { Label("המשך ניתוח", systemImage: "sparkles") }
                    .buttonStyle(PrimaryButton()).disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("question-submit")
                Button("ביטול הניתוח", role: .destructive) { center.clear(); dismiss() }.frame(maxWidth: .infinity)
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.padding(.horizontal, 20).padding(.bottom, 12).background(Color.wellnessCard).onAppear { focused = true }
    }
}
