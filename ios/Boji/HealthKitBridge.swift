import Foundation
import HealthKit

/// Apple 健康桥接：训练完成后写入「健身」，读取最近体重显示在「我的」。
/// 只写真实完成的训练；每条记录只写一次（按记录编号去重）。用户在设置里关闭后不再写入。
@MainActor @Observable final class HealthBridge {
    static let shared = HealthBridge()
    static let enabledKey = "bojiHealthKitEnabled"
    private static let writtenKey = "bojiHealthKitWrittenWorkouts"
    private let store: HKHealthStore? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil
    private var writing = Set<String>()
    var latestBodyMass: (kg: Double, date: Date)?
    var lastError: String?

    var isAvailable: Bool { store != nil }
    var enabled = UserDefaults.standard.bool(forKey: HealthBridge.enabledKey) {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if !enabled { WatchWorkoutBridge.shared.disableHealthIntegration() }
        }
    }
    private var written: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.writtenKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: Self.writtenKey) }
    }
    private var readTypes: Set<HKObjectType> { [HKQuantityType(.bodyMass), HKQuantityType(.heartRate), HKObjectType.workoutType()] }
    private var shareTypes: Set<HKSampleType> { [HKObjectType.workoutType(), HKQuantityType(.bodyMass)] }
    private static let bodyWrittenKey = "bojiHealthKitWrittenBody"
    /// 波吉写回 Apple 健康的体重样本带这个元数据键，导入时据此跳过，避免回环。
    static let bodyRecordMetadataKey = "BojiBodyRecordID"
    private var bodyWritten: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.bodyWrittenKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: Self.bodyWrittenKey) }
    }
    private var bodySyncing = false

    /// 请求授权；用户拒绝读取体重时仍可写入训练。返回是否完成了授权流程。
    func requestAuthorization() async -> Bool {
        guard let store else { lastError = "这台设备不支持 Apple 健康。"; return false }
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
    var canWriteWorkouts: Bool {
        guard let store else { return false }
        return store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }
    func hasWritten(_ recordID: String) -> Bool { written.contains(recordID) }
    func ownsLocalWrite(_ recordID: String) -> Bool { written.contains(recordID) || writing.contains(recordID) }

    /// 已完成的训练写入「健身」。没有任何实际完成时间时不写入，避免编造时长。
    func recordIfNeeded(_ workout: Workout, recordID: String?) async {
        guard enabled, let store, let recordID, workout.status == "completed", !written.contains(recordID) else { return }
        guard !writing.contains(recordID) else { return }
        writing.insert(recordID); defer { writing.remove(recordID) }
        // The watch builder owns this record, including the HealthKit sync delay.
        // A timeout or denied read access is not evidence that no workout was saved.
        guard !WatchWorkoutBridge.shared.manages(recordID) else { return }
        if (try? await savedWorkout(recordID: recordID)) != nil { written.insert(recordID); return }
        guard let activity = Self.activity(for: workout), let interval = Self.interval(of: workout) else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: interval.start)
            var metadata: [String: Any] = [HKMetadataKeyExternalUUID: recordID, HKMetadataKeyWorkoutBrandName: "波吉"]
            metadata["BojiTitle"] = String(workout.title.prefix(100))
            metadata["BojiCompletedSets"] = workout.completedSets
            metadata["BojiTotalVolumeKg"] = Self.volumeKg(of: workout)
            try await builder.addMetadata(metadata)
            if let distance = Self.distanceKm(of: workout), distance > 0 {
                let quantity = HKQuantity(unit: .meterUnit(with: .kilo), doubleValue: distance)
                let sample = HKCumulativeQuantitySample(type: HKQuantityType(.distanceWalkingRunning), quantity: quantity, start: interval.start, end: interval.end)
                try await builder.addSamples([sample])
            }
            try await builder.endCollection(at: interval.end)
            // A successful locked-device save can return nil (HKWorkoutBuilder contract).
            _ = try await builder.finishWorkout()
            written.insert(recordID)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
    struct HeartSummary { var average: Int; var maximum: Int }

    private func savedWorkout(recordID: String) async throws -> HKWorkout? {
        guard let store else { return nil }
        let external = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [recordID])
        let predicate: NSPredicate
        if let uuid = WatchWorkoutBridge.shared.savedWorkoutID(for: recordID) {
            predicate = NSCompoundPredicate(orPredicateWithSubpredicates: [external, HKQuery.predicateForObject(with: uuid)])
        } else { predicate = external }
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate, limit: 1,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples?.first as? HKWorkout) }
            }
            store.execute(query)
        }
    }

    /// Read only HealthKit samples associated with this exact workout, never an
    /// arbitrary overlapping workout or the user's whole day's heart-rate data.
    func heartSummary(recordID: String) async -> HeartSummary? {
        guard enabled, let store, let saved = try? await savedWorkout(recordID: recordID) else { return nil }
        let type = HKQuantityType(.heartRate)
        let stats: HKStatistics? = try? await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: HKQuery.predicateForObjects(from: saved),
                                          options: [.discreteAverage, .discreteMax]) { _, result, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: result) }
            }
            store.execute(query)
        }
        let unit = HKUnit.count().unitDivided(by: .minute())
        guard let average = stats?.averageQuantity()?.doubleValue(for: unit),
              let maximum = stats?.maximumQuantity()?.doubleValue(for: unit), average.isFinite, maximum.isFinite else { return nil }
        return HeartSummary(average: Int(average.rounded()), maximum: Int(maximum.rounded()))
    }
    struct HeartPoint { let time: Date; let bpm: Double }

    func workoutHeartPoints(recordID: String) async -> [HeartPoint] {
        guard enabled, let store, let workout = try? await savedWorkout(recordID: recordID) else { return [] }
        let unit = HKUnit.count().unitDivided(by: .minute())
        return (try? await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKQuantityType(.heartRate), predicate: HKQuery.predicateForObjects(from: workout),
                                      limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let points = (samples as? [HKQuantitySample] ?? []).compactMap { sample -> HeartPoint? in
                    let value = sample.quantity.doubleValue(for: unit)
                    return value.isFinite && value > 0 ? HeartPoint(time: sample.startDate, bpm: value) : nil
                }
                continuation.resume(returning: points)
            }
            store.execute(query)
        }) ?? []
    }
    /// 体重双向同步（F-4）：最近 90 天 Apple 健康里的体重导入为 source=healthkit 的记录（按样本编号去重，
    /// 跳过波吉自己写回的样本）；用户手动或 Agent 写入、还没写回过的体重写入 Apple 健康。
    func syncBodyMass(with app: AppStore) async {
        guard enabled, let store, !bodySyncing else { return }
        bodySyncing = true; defer { bodySyncing = false }
        // Body mass sharing was added after the first release; HealthKit only prompts for types not yet decided.
        _ = await requestAuthorization()
        let type = HKQuantityType(.bodyMass)
        let local = app.visible("body").compactMap { record in record.decoded(BodyMeasurement.self).map { (record.id, $0) } }
        let known = Set(local.compactMap { $0.1.healthKitUUID })
        do {
            let since = Calendar.current.date(byAdding: .day, value: -90, to: Date())!
            let samples: [HKSample] = try await withCheckedThrowingContinuation { continuation in
                let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: Date()), limit: 500,
                                          sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples ?? []) }
                }
                store.execute(query)
            }
            for case let sample as HKQuantitySample in samples {
                let uuid = sample.uuid.uuidString.lowercased()
                guard !known.contains(uuid), sample.metadata?[Self.bodyRecordMetadataKey] == nil else { continue }
                let kg = (sample.quantity.doubleValue(for: .gramUnit(with: .kilo)) * 100).rounded() / 100
                guard kg > 0, kg <= 500 else { continue }
                try app.save(BodyMeasurement(occurredAt: isoDate(sample.startDate), weightKg: kg, source: "healthkit", healthKitUUID: uuid))
            }
            var written = bodyWritten
            for (id, measurement) in local where measurement.source != "healthkit" && !written.contains(id) {
                guard let kg = measurement.weightKg else { continue }
                let date = dateFromISO(measurement.occurredAt)
                guard date != .distantPast else { continue }
                // The local "written" list does not survive a reinstall; Apple Health itself is the source of truth.
                let existing: [HKSample] = try await withCheckedThrowingContinuation { continuation in
                    let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForObjects(withMetadataKey: Self.bodyRecordMetadataKey, allowedValues: [id]),
                                              limit: 1, sortDescriptors: nil) { _, samples, error in
                        if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples ?? []) }
                    }
                    store.execute(query)
                }
                if !existing.isEmpty { written.insert(id); bodyWritten = written; continue }
                let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg), start: date, end: date,
                                              metadata: [Self.bodyRecordMetadataKey: id, HKMetadataKeyWasUserEntered: measurement.source == "user"])
                try await store.save(sample)
                written.insert(id); bodyWritten = written
            }
            lastError = nil
        } catch { lastError = error.localizedDescription }
    }
    func refreshBodyMass() async {
        guard let store, enabled else { return }
        let type = HKQuantityType(.bodyMass)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        do {
            let samples: [HKSample] = try await withCheckedThrowingContinuation { continuation in
                let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples ?? []) }
                }
                store.execute(query)
            }
            if let sample = samples.first as? HKQuantitySample {
                latestBodyMass = (sample.quantity.doubleValue(for: .gramUnit(with: .kilo)), sample.startDate)
            }
        } catch { lastError = error.localizedDescription }
    }

    // MARK: 纯函数，便于单独验证

    static func activity(for workout: Workout) -> HKWorkoutActivityType? {
        let completed = workout.exercises.filter { $0.sets.contains { $0.completed && $0.skipped != true } }
        guard !completed.isEmpty else { return nil }
        if completed.allSatisfy({ $0.kind == "cardio" }) {
            let ids = Set(completed.compactMap(\.catalogID))
            if ids.count == 1, let id = ids.first {
                switch id {
                case "treadmill": return .running
                case "exercise-bike": return .cycling
                case "elliptical": return .elliptical
                case "rowing-ergometer": return .rowing
                case "stair-climber": return .stairClimbing
                default: break
                }
            }
            return .mixedCardio
        }
        return .traditionalStrengthTraining
    }
    /// 开始用训练时间，结束用最后一组的首次完成时间；旧记录没有完成时间时按每组一分钟估算并标注。
    static func interval(of workout: Workout) -> DateInterval? {
        // 点过「开始训练」「结束训练」时直接用这两个时间。
        if let started = workout.startedAt.map(dateFromISO), let ended = workout.endedAt.map(dateFromISO) {
            guard started != .distantPast, ended > started else { return nil }
            return DateInterval(start: started, end: ended)
        }
        let start = workout.startedAt.map(dateFromISO) ?? dateFromISO(workout.occurredAt)
        guard start != .distantPast else { return nil }
        let completed = workout.exercises.flatMap(\.sets).filter { $0.completed && $0.skipped != true }
        guard !completed.isEmpty else { return nil }
        let ends = completed.compactMap { $0.firstCompletedAt.map(dateFromISO) }.filter { $0 > start }
        let end = ends.max() ?? start.addingTimeInterval(Double(completed.count) * 60)
        return DateInterval(start: start, end: max(end, start.addingTimeInterval(60)))
    }
    static func volumeKg(of workout: Workout) -> Double {
        workout.exercises.flatMap(\.analyticsSets).filter { $0.completed && $0.skipped != true }
            .reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
    }
    static func distanceKm(of workout: Workout) -> Double? {
        let values = workout.exercises.filter { $0.kind == "cardio" }.flatMap(\.sets).filter { $0.completed }.compactMap(\.distanceKm)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}
