import XCTest
@testable import WellnessCore

final class ReceiptMatchTests: XCTestCase {
    func testMatchesListWordsToReceiptLines() {
        let lines = [ReceiptMatch.Line(name: "חלב תנובה 3% 1 ליטר", unitPrice: 6.9), .init(name: "לחם אחיד פרוס", unitPrice: 8.5),
                     .init(name: "עגבניות שרי", unitPrice: 12.904), .init(name: "פיקדון", unitPrice: 0)]
        let out = ReceiptMatch.match(items: [("1", "חלב"), ("2", "לחם"), ("3", "עגבניות"), ("4", "גבינה צהובה")], lines: lines)
        XCTAssertEqual(out, ["1": 6.9, "2": 8.5, "3": 12.9])
    }
    func testWordsIgnorePunctuationAndLeadingHe() {
        XCTAssertEqual(ReceiptMatch.words("הקפה, נמס!"), ["קפה", "נמס"])
    }
}
