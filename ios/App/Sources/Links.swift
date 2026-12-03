import SwiftUI

/// Finds web links in free text (notes, chat) so they can be tapped.
enum Links {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func urls(in text: String) -> [URL] {
        guard let detector, !text.isEmpty else { return [] }
        var seen = Set<URL>()
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), seen.insert(url).inserted else { return nil }
            return url
        }
    }

    /// The text with every link underlined and tappable (opens through the environment's openURL).
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].link = url
            result[lower..<upper].underlineStyle = .single
        }
        return result
    }

    /// A short label for a link chip: the site without "www.".
    static func label(_ url: URL) -> String {
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// A tappable chip that opens one link.
struct NoteLinkChip: View {
    let url: URL
    var body: some View {
        Link(destination: url) {
            Label(Links.label(url), systemImage: "link").font(.hb(.caption, .semibold)).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 28)
                .foregroundStyle(Color.wellnessInk).background(Color.wellnessChip, in: Capsule())
        }.accessibilityLabel("פתיחת קישור \(Links.label(url))")
    }
}

/// Tappable chips for the links in a piece of text.
struct NoteLinkChips: View {
    let urls: [URL]
    var body: some View {
        if !urls.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(urls, id: \.self) { NoteLinkChip(url: $0) } }
            }
        }
    }
}
