import XCTest
@testable import WellnessCore

final class HealthDailyTests: XCTestCase {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!; return c }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testANightRecordedByPhoneAndWatchIsCountedOnceUnderTheWakeUpDay() {
        let samples = [
            SleepSample(start: at(1, 23), end: at(2, 7), stage: .inBed),          // phone
            SleepSample(start: at(1, 23, 30), end: at(2, 1), stage: .core),       // watch
            SleepSample(start: at(2, 1), end: at(2, 2), stage: .deep),
            SleepSample(start: at(2, 2), end: at(2, 2, 20), stage: .awake),
            SleepSample(start: at(2, 2, 20), end: at(2, 6, 30), stage: .rem),
            SleepSample(start: at(1, 23, 30), end: at(2, 6, 30), stage: .asleep), // phone, overlapping the watch stages
        ]
        let nights = HealthDaily.sleepByNight(samples, calendar: calendar)
        XCTAssertEqual(Array(nights.keys), ["2026-12-02"])
        let night = nights["2026-12-02"]!
        XCTAssertEqual(night["sleepMinutes"], 420)   // 23:30–06:30 merged, not the sum of both sources
        XCTAssertEqual(night["inBedMinutes"], 480)
        XCTAssertEqual(night["deepSleepMinutes"], 60)
        XCTAssertEqual(night["remSleepMinutes"], 250)
        XCTAssertEqual(night["coreSleepMinutes"], 90)
        XCTAssertEqual(night["awakeMinutes"], 20)
    }

    func testPayloadIsNewestFirstAndSkipsEmptyDays() {
        let payload = HealthDaily.payload(["2026-12-01": ["steps": 5000.123], "2026-12-02": ["steps": 7000], "2026-12-03": [:]], limit: 62)
        let rows = payload.arrayValue
        XCTAssertEqual(rows.map { $0["date"].stringValue }, ["2026-12-02", "2026-12-01"])
        XCTAssertEqual(rows[1]["metrics"]["steps"], .number(5000.12))
        XCTAssertEqual(HealthDaily.payload(["2026-12-01": ["steps": 1], "2026-12-02": ["steps": 2]], limit: 1).arrayValue.count, 1)
    }
}
