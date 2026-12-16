import Foundation
import HealthKit
import CryptoKit
import WellnessCore

@MainActor
final class HealthReader {
    private let store = HKHealthStore()
    var available: Bool { HKHealthStore.isHealthDataAvailable() }
    private let steps = HKQuantityType(.stepCount)
    private let energy = HKQuantityType(.activeEnergyBurned)
    private let walking = HKQuantityType(.distanceWalkingRunning)
    private let cycling = HKQuantityType(.distanceCycling)
    private let swimming = HKQuantityType(.distanceSwimming)
    /// Daily summaries for the activity screen and the coach (read-only, nothing is written to Health).
    private let summed: [(HKQuantityType, String, HKUnit)] = [
        (HKQuantityType(.stepCount), "steps", .count()),
        (HKQuantityType(.activeEnergyBurned), "activeKcal", .kilocalorie()),
        (HKQuantityType(.basalEnergyBurned), "basalKcal", .kilocalorie()),
        (HKQuantityType(.appleExerciseTime), "exerciseMinutes", .minute()),
        (HKQuantityType(.distanceWalkingRunning), "distanceKm", .meterUnit(with: .kilo)),
        (HKQuantityType(.flightsClimbed), "flightsClimbed", .count()),
    ]
    private let averaged: [(HKQuantityType, String, HKUnit, Double)] = [
        (HKQuantityType(.restingHeartRate), "restingHeartRate", HKUnit.count().unitDivided(by: .minute()), 1),
        (HKQuantityType(.walkingHeartRateAverage), "walkingHeartRate", HKUnit.count().unitDivided(by: .minute()), 1),
        (HKQuantityType(.heartRateVariabilitySDNN), "hrvMs", .secondUnit(with: .milli), 1),
        (HKQuantityType(.respiratoryRate), "respiratoryRate", HKUnit.count().unitDivided(by: .minute()), 1),
        (HKQuantityType(.oxygenSaturation), "oxygenSaturation", .percent(), 100),
        (HKQuantityType(.vo2Max), "vo2Max", HKUnit(from: "ml/kg*min"), 1),
    ]
    private let heartRate = HKQuantityType(.heartRate)
    private let sleep = HKCategoryType(.sleepAnalysis)

    func requestAccess() async throws {
        guard available else { throw HealthError.unavailable }
        // Completion means the permission sheet finished, NOT that read access was granted.
        var read: Set<HKObjectType> = [HKObjectType.workoutType(), steps, energy, walking, cycling, swimming, heartRate, sleep]
        for (type, _, _) in summed { read.insert(type) }
        for (type, _, _, _) in averaged { read.insert(type) }
        try await store.requestAuthorization(toShare: [], read: read)
    }
    func workouts() async throws -> [AppleWorkout] {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -30, to: end)!
        let type = HKObjectType.workoutType()
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let samples: [HKWorkout] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 500, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
            }
            store.execute(query)
        }
        try Task.checkCancellation()
        return samples.map { workout in
            let distanceType: HKQuantityType
            switch workout.workoutActivityType {
            case .cycling: distanceType = cycling
            case .swimming: distanceType = swimming
            default: distanceType = walking
            }
            return AppleWorkout(id: workout.uuid, name: Self.name(workout.workoutActivityType), activityType: workout.workoutActivityType.rawValue,
                                sourceName: workout.sourceRevision.source.name, start: workout.startDate, end: workout.endDate, duration: workout.duration,
                                energyKcal: workout.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                                distanceMeters: workout.statistics(for: distanceType)?.sumQuantity()?.doubleValue(for: .meter()),
                                linkedSessionID: workout.metadata?[LiveWorkout.sessionMetadataKey] as? String)
        }
    }
    /// Opens the watch app in workout mode (heart rate, active energy, ticking sets on the wrist) for the workout just
    /// started here. Nothing happens without a paired watch that has the app.
    func startWatchWorkout() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining; configuration.locationType = .indoor
        store.startWatchApp(with: configuration) { _, _ in }
    }
    func todaySteps() async throws -> Double? {
        let end = Date(); let start = Calendar.current.startOfDay(for: end)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return try await withCheckedThrowingContinuation { continuation in
            // Statistics merges overlapping phone/watch sources instead of adding every sample.
            let query = HKStatisticsQuery(quantityType: steps, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: result?.sumQuantity()?.doubleValue(for: .count())) }
            }
            store.execute(query)
        }
    }
    func todayActiveEnergy() async throws -> Double? {
        let end = Date(); let start = Calendar.current.startOfDay(for: end)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: energy, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: result?.sumQuantity()?.doubleValue(for: .kilocalorie())) }
            }
            store.execute(query)
        }
    }
    /// Per-day summaries for the last `days` days, keyed "yyyy-MM-dd" in the given time zone. Types the person did not
    /// allow (or never measured) are simply missing; one failing type never drops the others.
    func dailyMetrics(days: Int = 30, zone: TimeZone) async -> [String: [String: Double]] {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let end = Date()
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: end)) else { return [:] }
        var out: [String: [String: Double]] = [:]
        func put(_ values: [String: Double], _ key: String) { for (day, value) in values { out[day, default: [:]][key] = value } }
        for (type, key, unit) in summed {
            put(await collection(type, .cumulativeSum, unit: unit, scale: 1, start: start, end: end, calendar: calendar), key)
        }
        for (type, key, unit, scale) in averaged {
            put(await collection(type, .discreteAverage, unit: unit, scale: scale, start: start, end: end, calendar: calendar), key)
        }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        put(await collection(heartRate, .discreteAverage, unit: bpm, scale: 1, start: start, end: end, calendar: calendar), "avgHeartRate")
        put(await collection(heartRate, .discreteMax, unit: bpm, scale: 1, start: start, end: end, calendar: calendar), "maxHeartRate")
        put(await collection(heartRate, .discreteMin, unit: bpm, scale: 1, start: start, end: end, calendar: calendar), "minHeartRate")
        // Sleep that ended in the window, from the evening before the first day.
        let sleepStart = calendar.date(byAdding: .hour, value: -12, to: start) ?? start
        for (day, metrics) in HealthDaily.sleepByNight(await sleepSamples(start: sleepStart, end: end), calendar: calendar) where day >= HealthDaily.dayKey(start, calendar: calendar) {
            for (key, value) in metrics { out[day, default: [:]][key] = value }
        }
        return out
    }
    private func collection(_ type: HKQuantityType, _ option: HKStatisticsOptions, unit: HKUnit, scale: Double, start: Date, end: Date, calendar: Calendar) async -> [String: Double] {
        await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: end),
                                                    options: option, anchorDate: start, intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, results, _ in
                var values: [String: Double] = [:]
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    let quantity: HKQuantity?
                    switch option {
                    case .cumulativeSum: quantity = stats.sumQuantity()
                    case .discreteMax: quantity = stats.maximumQuantity()
                    case .discreteMin: quantity = stats.minimumQuantity()
                    default: quantity = stats.averageQuantity()
                    }
                    if let quantity, quantity.is(compatibleWith: unit) { values[HealthDaily.dayKey(stats.startDate, calendar: calendar)] = quantity.doubleValue(for: unit) * scale }
                }
                continuation.resume(returning: values)
            }
            store.execute(query)
        }
    }
    private func sleepSamples(start: Date, end: Date) async -> [SleepSample] {
        let samples: [HKCategorySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: sleep, predicate: HKQuery.predicateForSamples(withStart: start, end: end), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: samples as? [HKCategorySample] ?? [])
            }
            store.execute(query)
        }
        return samples.compactMap { sample in
            guard let value = HKCategoryValueSleepAnalysis(rawValue: sample.value) else { return nil }
            let stage: SleepSample.Stage
            switch value {
            case .inBed: stage = .inBed
            case .asleepCore: stage = .core
            case .asleepDeep: stage = .deep
            case .asleepREM: stage = .rem
            case .awake: stage = .awake
            default: stage = .asleep
            }
            return SleepSample(start: sample.startDate, end: sample.endDate, stage: stage)
        }
    }
    static func rowID(_ workout: AppleWorkout, owner: String) throws -> String {
        let digest = SHA256.hash(data: Data(try workout.sourceKey(owner: owner).utf8))
        // RFC 9562 UUIDv8: deterministic application-specific SHA-256 bytes.
        var bytes = Array(digest.prefix(16)); bytes[6] = (bytes[6] & 0x0f) | 0x80; bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let chars = Array(hex)
        return [String(chars[0..<8]), String(chars[8..<12]), String(chars[12..<16]), String(chars[16..<20]), String(chars[20..<32])].joined(separator: "-")
    }
    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: return "הליכה"
        case .running: return "ריצה"
        case .cycling: return "רכיבה"
        case .swimming: return "שחייה"
        case .traditionalStrengthTraining: return "אימון כוח"
        case .functionalStrengthTraining: return "אימון פונקציונלי"
        case .highIntensityIntervalTraining: return "אימון אינטרוולים"
        case .yoga: return "יוגה"
        case .pilates: return "פילאטיס"
        case .hiking: return "טיול"
        case .dance, .socialDance, .cardioDance: return "ריקוד"
        case .elliptical: return "אליפטיקל"
        case .rowing: return "חתירה"
        case .soccer: return "כדורגל"
        case .basketball: return "כדורסל"
        case .tennis: return "טניס"
        case .stairClimbing, .stairs: return "מדרגות"
        default: return "אימון"
        }
    }
    enum HealthError: Error { case unavailable }
}
