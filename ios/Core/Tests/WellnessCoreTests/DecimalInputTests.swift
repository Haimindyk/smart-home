import XCTest
@testable import WellnessCore

final class DecimalInputTests: XCTestCase {
    func testKeepsAValidWeight() {
        XCTAssertEqual(DecimalInput.clean("82.4", integer: 3, fraction: 1), "82.4")
        XCTAssertEqual(DecimalInput.clean("82,4", integer: 3, fraction: 1), "82.4")
        XCTAssertEqual(DecimalInput.clean("82.", integer: 3, fraction: 1), "82.")
        XCTAssertEqual(DecimalInput.clean(".5", integer: 3, fraction: 1), "0.5")
    }
    func testDropsExtraDigitsInsteadOfAppending() {
        XCTAssertEqual(DecimalInput.clean("82.480", integer: 3, fraction: 1), "82.4")
        XCTAssertEqual(DecimalInput.clean("82.4.5", integer: 3, fraction: 1), "82.4")
        XCTAssertEqual(DecimalInput.clean("12345", integer: 3, fraction: 1), "123")
        XCTAssertEqual(DecimalInput.clean("8a2 ק", integer: 3, fraction: 1), "82")
        XCTAssertEqual(DecimalInput.clean("٨٢", integer: 3, fraction: 1), "82")
    }
}
