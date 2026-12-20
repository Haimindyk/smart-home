import XCTest
@testable import WellnessCore

final class RenewalTests: XCTestCase {
    private var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!; return c }()
    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: h))! }
    private func key(_ date: Date) -> String { let p = cal.dateComponents([.year, .month, .day], from: date); return "\(p.year!)-\(p.month!)-\(p.day!)" }

    func testMonthEndStaysAtMonthEnd() {
        let now = d(2027, 1, 1)
        let feb = Renewal.next(after: d(2027, 1, 31), months: 1, now: now, calendar: cal)
        XCTAssertEqual(key(feb), "2027-2-28")
        XCTAssertEqual(key(Renewal.next(after: feb, months: 1, now: now, calendar: cal)), "2027-3-31")
    }
    func testMidMonthDayIsKept() {
        let now = d(2027, 1, 1)
        XCTAssertEqual(key(Renewal.next(after: d(2027, 1, 15, 9), months: 12, now: now, calendar: cal)), "2028-1-15")
        XCTAssertEqual(cal.component(.hour, from: Renewal.next(after: d(2027, 1, 15, 9), months: 1, now: now, calendar: cal)), 9)
        XCTAssertEqual(key(Renewal.next(after: d(2027, 1, 30), months: 1, now: now, calendar: cal)), "2027-2-28")
    }
    func testLateRenewalMovesAhead() {
        let now = d(2027, 6, 10)
        XCTAssertEqual(key(Renewal.next(after: d(2027, 1, 5), months: 1, now: now, calendar: cal)), "2027-7-5")
        XCTAssertEqual(key(Renewal.next(after: d(2027, 1, 20), months: 1, now: now, calendar: cal)), "2027-6-20")
        XCTAssertEqual(key(Renewal.next(after: d(2026, 3, 1), months: 12, now: now, calendar: cal)), "2028-3-1")
    }
}
