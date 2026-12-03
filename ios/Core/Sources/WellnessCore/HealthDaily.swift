import Foundation

/// One sleep sample as Apple Health records it (several sources, e.g. iPhone and Watch, can overlap).
public struct SleepSample: Equatable, Sendable {
    public enum Stage: String, Sendable { case inBed, asleep, core, deep, rem, awake }
    public let start: Date, end: Date, stage: Stage
    public init(start: Date, end: Date, stage: Stage) { self.start = start; self.end = end; self.stage = stage }
}

public enum HealthDaily {
    /// Sleep per night, keyed by the local day the person woke up ("yyyy-MM-dd"). Overlapping samples from several
    /// sources are merged before counting, so a night recorded by both phone and watch is not counted twice.
    public static func sleepByNight(_ samples: [SleepSample], calendar: Calendar) -> [String: [String: Double]] {
        var byDay: [String: [SleepSample]] = [:]
        for sample in samples where sample.end > sample.start {
            byDay[dayKey(sample.end, calendar: calendar), default: []].append(sample)
        }
        var out: [String: [String: Double]] = [:]
        for (day, list) in byDay {
            let asleepStages: Set<SleepSample.Stage> = [.asleep, .core, .deep, .rem]
            var metrics: [String: Double] = [:]
            let asleep = minutes(merge(list.filter { asleepStages.contains($0.stage) }))
            let inBed = minutes(merge(list.filter { $0.stage != .awake }))
            if asleep > 0 { metrics["sleepMinutes"] = asleep }
            if inBed > 0 { metrics["inBedMinutes"] = max(inBed, asleep) }
            for (stage, key) in [(SleepSample.Stage.deep, "deepSleepMinutes"), (.rem, "remSleepMinutes"), (.core, "coreSleepMinutes"), (.awake, "awakeMinutes")] {
                let value = minutes(merge(list.filter { $0.stage == stage }))
                if value > 0 { metrics[key] = value }
            }
            if !metrics.isEmpty { out[day] = metrics }
        }
        return out
    }

    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The upload body for `upsert_health_daily_metrics`: newest days first, at most `limit` days, only days with values.
    public static func payload(_ days: [String: [String: Double]], limit: Int = 62) -> JSONValue {
        let rows = days.filter { !$0.value.isEmpty }.sorted { $0.key > $1.key }.prefix(limit).map { day, metrics in
            JSONValue.object(["date": .string(day), "metrics": .object(metrics.mapValues { .number(($0 * 100).rounded() / 100) })])
        }
        return .array(Array(rows))
    }

    private static func merge(_ samples: [SleepSample]) -> [(Date, Date)] {
        let sorted = samples.map { ($0.start, $0.end) }.sorted { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        for interval in sorted {
            if let last = merged.last, interval.0 <= last.1 { merged[merged.count - 1].1 = max(last.1, interval.1) }
            else { merged.append(interval) }
        }
        return merged
    }
    private static func minutes(_ intervals: [(Date, Date)]) -> Double {
        (intervals.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) } / 60).rounded()
    }
}
