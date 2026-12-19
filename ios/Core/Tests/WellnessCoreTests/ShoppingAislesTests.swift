import XCTest
@testable import WellnessCore

final class ShoppingAislesTests: XCTestCase {
    private func id(_ title: String) -> String { ShoppingAisles.guess(title).id }

    func testGuessesCommonItems() {
        XCTAssertEqual(id("חלב"), "dairy"); XCTAssertEqual(id("החלב 3%"), "dairy"); XCTAssertEqual(id("קוטג׳"), "dairy")
        XCTAssertEqual(id("עגבניות שרי"), "produce"); XCTAssertEqual(id("תפוחי אדמה"), "produce"); XCTAssertEqual(id("בננות"), "produce")
        XCTAssertEqual(id("חזה עוף"), "meat"); XCTAssertEqual(id("נייר טואלט"), "cleaning"); XCTAssertEqual(id("מרכך כביסה"), "cleaning")
        XCTAssertEqual(id("מרכך שיער"), "care"); XCTAssertEqual(id("סבון ידיים"), "care"); XCTAssertEqual(id("במבה"), "pantry")
        XCTAssertEqual(id("Milk"), "dairy"); XCTAssertEqual(id("משהו לא מוכר"), "other"); XCTAssertEqual(id(""), "other")
    }

    func testFirstWordDecidesAndFrozenWins() {
        XCTAssertEqual(id("לחם לבן"), "bakery")
        XCTAssertEqual(id("מיץ תפוזים"), "drinks")
        XCTAssertEqual(id("שוקולד חלב"), "pantry")
        XCTAssertEqual(id("פלפל שחור"), "pantry"); XCTAssertEqual(id("פלפל אדום"), "produce")
        XCTAssertEqual(id("שניצל קפוא"), "frozen")
    }

    func testShortStemsNeedTheWholeWord() {
        XCTAssertEqual(id("חלבון"), "other", "חלב must not match חלבון")
        XCTAssertEqual(id("שמנת"), "dairy"); XCTAssertEqual(id("שמן קנולה"), "pantry")
    }

    func testOverrideAndBackToGuess() {
        var memory = ShoppingAisles.Memory()
        let pantry = ShoppingAisles.aisle(id: "pantry")!
        memory.assign("משהו לא מוכר", to: pantry)
        XCTAssertEqual(memory.aisle(for: "  משהו לא מוכר ").id, "pantry")
        memory.assign("משהו לא מוכר", to: ShoppingAisles.other)
        XCTAssertTrue(memory.overrides.isEmpty, "choosing the guessed department again drops the override")
    }

    func testLearnsTheWalkingOrder() {
        var memory = ShoppingAisles.Memory()
        XCTAssertEqual(memory.ordered().first?.id, "produce")
        XCTAssertEqual(memory.ordered().last?.id, "other")
        // This store starts with cleaning, then dairy, then produce.
        for _ in 0..<3 { memory.record(trip: ["cleaning", "cleaning", "dairy", "other", "produce"]) }
        let order = memory.ordered().map(\.id)
        XCTAssertEqual(Array(order.prefix(1)), ["cleaning"])
        XCTAssertLessThan(order.firstIndex(of: "dairy")!, order.firstIndex(of: "produce")!)
        XCTAssertEqual(order.last, "other")
        XCTAssertEqual(order.count, ShoppingAisles.all.count)
    }

    func testTinyTripsTeachNothing() {
        var memory = ShoppingAisles.Memory()
        memory.record(trip: ["dairy", "dairy", "other"])
        XCTAssertEqual(memory, ShoppingAisles.Memory())
    }

    func testGroupsInWalkingOrderKeepingListOrder() {
        let memory = ShoppingAisles.Memory()
        let groups = memory.group(["חלב", "עגבניות", "גבינה", "דבר מוזר"], title: { $0 })
        XCTAssertEqual(groups.map { $0.aisle.id }, ["produce", "dairy", "other"])
        XCTAssertEqual(groups[1].items, ["חלב", "גבינה"])
    }

    func testMemoryRoundTripsAsJSON() throws {
        var memory = ShoppingAisles.Memory()
        memory.record(trip: ["meat", "produce"]); memory.assign("x", to: ShoppingAisles.aisle(id: "care")!)
        let back = try JSONDecoder().decode(ShoppingAisles.Memory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(back, memory)
    }
}
