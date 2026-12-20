import Foundation

/// When a recurring renewal (insurance, license, subscription) comes back.
public enum Renewal {
    /// `months` after `due`, on the same day of the month. A date on the last day of its month stays on the last day
    /// (31 Jan → 28 Feb → 31 Mar), so a month-end date does not drift to the 28th for good. A date long past (renewed
    /// late) moves on until it is today or later. The time of day is kept.
    public static func next(after due: Date, months: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
        guard months > 0 else { return due }
        let monthEnd = isLastDay(due, calendar)
        let day = calendar.component(.day, from: due)
        let today = calendar.startOfDay(for: now)
        var step = 1, next = due
        repeat {
            next = shifted(due, by: months * step, day: day, monthEnd: monthEnd, calendar)
            step += 1
        } while next < today && step < 1_000
        return next
    }

    private static func isLastDay(_ date: Date, _ calendar: Calendar) -> Bool {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { return false }
        return calendar.component(.month, from: tomorrow) != calendar.component(.month, from: date)
    }

    private static func shifted(_ date: Date, by months: Int, day: Int, monthEnd: Bool, _ calendar: Calendar) -> Date {
        var parts = calendar.dateComponents([.year, .month, .hour, .minute, .second], from: date)
        parts.day = 1
        guard let first = calendar.date(from: parts), let target = calendar.date(byAdding: .month, value: months, to: first),
              let days = calendar.range(of: .day, in: .month, for: target)?.count else { return date }
        let wanted = monthEnd ? days : min(day, days)
        return calendar.date(byAdding: .day, value: wanted - 1, to: target) ?? target
    }
}
