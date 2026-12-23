import SwiftUI
import MapKit

/// Links that open a written place (an address or a place name) in Waze or in Apple Maps.
enum PlaceLinks {
    /// Waze navigation to the place: opens the Waze app when it is installed, otherwise the Waze web page.
    static func waze(_ place: String) -> URL? {
        var c = URLComponents(string: "https://waze.com/ul")
        c?.queryItems = [.init(name: "q", value: place.trimmingCharacters(in: .whitespacesAndNewlines)), .init(name: "navigate", value: "yes")]
        return c?.url
    }
    /// Apple Maps search for the place.
    static func appleMaps(_ place: String) -> URL? {
        var c = URLComponents(string: "https://maps.apple.com/")
        c?.queryItems = [.init(name: "q", value: place.trimmingCharacters(in: .whitespacesAndNewlines))]
        return c?.url
    }
}

/// Live place suggestions from Apple Maps as the person types (no location permission needed).
@MainActor
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    struct Result: Identifiable, Hashable {
        let title: String
        let subtitle: String
        var id: String { title + "|" + subtitle }
        /// What is saved: the name and the address, so Waze and Maps find the exact place.
        var text: String { subtitle.isEmpty || title.contains(subtitle) ? title : "\(title), \(subtitle)" }
    }
    @Published private(set) var results: [Result] = []
    @Published private(set) var searching = false
    /// The query the current results answer; "no places found" is shown only for it, so it does not flash while typing.
    @Published private(set) var answered = ""
    private let completer = MKLocalSearchCompleter()
    private var pending: Task<Void, Never>?
    private var asked = ""

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        // Prefer places in Israel; results elsewhere still appear when they match better.
        completer.region = MKCoordinateRegion(center: .init(latitude: 31.6, longitude: 34.9), span: .init(latitudeDelta: 4, longitudeDelta: 4))
    }

    /// Asks Apple Maps a quarter second after the last keystroke, and keeps the previous suggestions on screen until the
    /// new ones arrive, so the list does not empty and refill (and jump) with every letter.
    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        pending?.cancel()
        guard query.count >= 2 else { completer.cancel(); asked = ""; results = []; answered = ""; searching = false; return }
        guard query != asked else { return }
        searching = true
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            self.asked = query
            self.completer.queryFragment = query
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let fragment = completer.queryFragment
        let found = completer.results.prefix(12).map { Result(title: $0.title, subtitle: $0.subtitle) }
        Task { @MainActor in self.finish(fragment, Array(found)) }
    }
    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let fragment = completer.queryFragment
        Task { @MainActor in self.finish(fragment, []) }
    }
    /// Applies results only for the latest question (late answers for an earlier fragment are dropped).
    private func finish(_ fragment: String, _ found: [Result]) {
        guard fragment == asked else { return }
        if found != results { results = found }
        answered = fragment
        searching = false
    }
}

/// A place row for editors: shows the chosen place (or a prompt), opens Apple Maps search to pick one,
/// and offers Waze navigation and Maps once a place is set.
struct PlaceField: View {
    @Binding var place: String
    var prompt: String = "הוספת מיקום"
    var tint: Color = .wellnessSecondary
    var identifier: String = "place-field"
    @State private var picking = false

    private var hasPlace: Bool { !place.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { picking = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(tint)
                        Text(hasPlace ? place : prompt).foregroundStyle(hasPlace ? Color.wellnessInk : Color.wellnessSecondary)
                            .multilineTextAlignment(.leading).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                        if !hasPlace { Image(systemName: "magnifyingglass").foregroundStyle(Color.wellnessSecondary) }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.borderless).accessibilityIdentifier(identifier)
                if hasPlace {
                    Button { place = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.wellnessSecondary) }
                        .buttonStyle(.borderless).accessibilityLabel("הסרת המיקום")
                }
            }
            if hasPlace { PlaceActions(place: place) }
        }
        .sheet(isPresented: $picking) { PlacePickerSheet(place: $place) }
    }
}

/// "Waze" and "Maps" buttons for a place.
struct PlaceActions: View {
    let place: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 8) {
            if let url = PlaceLinks.waze(place) {
                Button { openURL(url) } label: { Label("ניווט ב־Waze", systemImage: "car.fill").font(.hb(.footnote, .semibold)) }
                    .buttonStyle(.bordered).tint(.proteinBlue).accessibilityIdentifier("place-waze")
            }
            if let url = PlaceLinks.appleMaps(place) {
                Button { openURL(url) } label: { Label("מפות", systemImage: "map").font(.hb(.footnote, .semibold)) }
                    .buttonStyle(.bordered).tint(.wellnessSecondary).accessibilityIdentifier("place-maps")
            }
        }
    }
}

/// Search Apple Maps for a place; the person picks a suggestion or keeps what they typed.
struct PlacePickerSheet: View {
    @Binding var place: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = PlaceSearch()
    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var started = false

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.wellnessSecondary)
                        TextField("חיפוש כתובת או מקום", text: $query).focused($focused).submitLabel(.search)
                            .autocorrectionDisabled().accessibilityIdentifier("place-search")
                        // A fixed slot, so the row keeps its size while a search runs.
                        ProgressView().controlSize(.small).opacity(search.searching ? 1 : 0).frame(width: 20)
                    }
                    if !typed.isEmpty {
                        Button { choose(typed) } label: {
                            Label { Text("שימוש ב„\(typed)”").foregroundStyle(Color.wellnessInk).lineLimit(1) } icon: { Image(systemName: "text.cursor") }
                        }.accessibilityIdentifier("place-use-typed")
                    }
                } footer: {
                    if typed.count >= 2, search.results.isEmpty, search.answered == typed, !search.searching {
                        Text("לא נמצאו מקומות. אפשר לשמור את מה שכתבת.")
                    }
                }
                if !search.results.isEmpty {
                    Section("מ־Apple Maps") {
                        ForEach(search.results) { r in
                            Button { choose(r.text) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "mappin.circle.fill").font(.title3).foregroundStyle(Color.fatCoral)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.title).font(.hb(.callout, .semibold)).foregroundStyle(Color.wellnessInk).lineLimit(1)
                                        if !r.subtitle.isEmpty { Text(r.subtitle).font(.hb(.footnote)).foregroundStyle(Color.wellnessSecondary).lineLimit(1) }
                                    }
                                }
                            }.accessibilityIdentifier("place-result")
                        }
                    }
                }
            }
            // New suggestions replace the old ones in place, without row animations that make the list jump.
            .transaction { $0.animation = nil }
            .scrollDismissesKeyboard(.never)
            .wellnessList().navigationTitle("מיקום").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("ביטול") { dismiss() } } }
            .onChange(of: query) { _, q in search.search(q) }
            .onAppear { guard !started else { return }; started = true; query = place; focused = true }
        }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
    }

    private func choose(_ text: String) {
        place = String(text.prefix(200))
        dismiss()
    }
}
