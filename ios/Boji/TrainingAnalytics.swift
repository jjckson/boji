import Foundation
import os

/// 训练分析：动作历史、个人纪录与每周训练量。
/// 口径与服务端 `get_exercise_history` / `get_personal_records` / `get_training_volume` 完全一致，
/// 跨端样例在 shared/fixtures/analytics-cases.json。
/// 注意：肌群只按 bodyPart 或 catalogID 对应的动作库条目判断，不按名称猜测（与「本周肌群」的旧规则不同）。
enum TrainingAnalytics {
    struct Entry {
        let id: String
        let version: Int
        let archived: Bool
        let workout: Workout
        let occurredAt: Date

        init(id: String, version: Int, archived: Bool, workout: Workout) {
            self.id = id
            self.version = version
            self.archived = archived
            self.workout = workout
            occurredAt = dateFromISO(workout.occurredAt)
        }
    }

    /// Read SwiftData objects on their owning actor; workers only receive immutable bytes.
    struct WorkoutPayload {
        let id: String
        let version: Int
        let archived: Bool
        let data: Data
    }

    static func decode(_ payloads: [WorkoutPayload]) -> [Entry] {
        func entries(in range: Range<Int>) -> [Entry] {
            let decoder = JSONDecoder()
            return payloads[range].compactMap { payload in
                guard let workout = try? decoder.decode(Workout.self, from: payload.data) else { return nil }
                return Entry(id: payload.id, version: payload.version, archived: payload.archived, workout: workout)
            }
        }
        let batches = min(ProcessInfo.processInfo.activeProcessorCount, (payloads.count + 15) / 16)
        guard batches > 1 else { return entries(in: payloads.indices) }
        let results = OSAllocatedUnfairLock(initialState: Array(repeating: [Entry](), count: batches))
        DispatchQueue.concurrentPerform(iterations: batches) { batch in
            let start = batch * payloads.count / batches
            let end = (batch + 1) * payloads.count / batches
            let decoded = entries(in: start..<end)
            results.withLock { $0[batch] = decoded }
        }
        return results.withLock { $0.flatMap { $0 } }
    }

    struct ExerciseRef: Codable, Equatable { var key: String; var name: String; var catalogID: String? }
    struct BestSet: Codable, Equatable { var weightKg: Double; var reps: Int? }
    struct Session: Codable, Equatable, Identifiable {
        var workoutID: String; var version: Int; var occurredAt: String; var completedSets: Int
        var volumeKg: Double; var bestSet: BestSet?; var estimated1RMKg: Double?
        var id: String { workoutID }
    }
    struct History: Codable, Equatable { var exercise: ExerciseRef; var sessions: [Session]; var total: Int; var hasMore: Bool }
    struct Heaviest: Codable, Equatable { var weightKg: Double; var reps: Int?; var workoutID: String; var occurredAt: String }
    struct BestEstimate: Codable, Equatable { var valueKg: Double; var weightKg: Double; var reps: Int; var workoutID: String; var occurredAt: String }
    struct BestVolume: Codable, Equatable { var volumeKg: Double; var weightKg: Double; var reps: Int; var workoutID: String; var occurredAt: String }
    struct PersonalRecord: Codable, Equatable, Identifiable {
        var key: String; var name: String; var catalogID: String?
        var heaviest: Heaviest?; var bestEstimated1RM: BestEstimate?; var bestSetVolume: BestVolume?
        var id: String { key }
    }
    struct MuscleVolume: Codable, Equatable { var sets: Int; var volumeKg: Double }
    struct WeekVolume: Codable, Equatable, Identifiable {
        var weekStart: String; var sessions: Int; var completedSets: Int; var volumeKg: Double; var byMuscle: [String: MuscleVolume]
        var id: String { weekStart }
    }

    // MARK: 口径

    static func key(of exercise: Exercise) -> String {
        if let id = exercise.catalogID, !id.isEmpty { return id }
        return exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    static func catalogEntry(id: String?) -> CatalogExercise? {
        guard let id, !id.isEmpty else { return nil }
        return ExerciseCatalog.byID[id]
    }
    static func counted(_ set: TrainingSet) -> Bool { set.completed && set.skipped != true }
    static func isWarmup(_ set: TrainingSet) -> Bool { set.notes?.contains("热身组") == true }
    static func volume(_ set: TrainingSet) -> Double {
        guard let weight = set.weightKg, let reps = set.reps else { return 0 }
        return weight * Double(reps)
    }
    /// Epley：重量 × (1 + 次数 / 30)，只用 1–12 次；一位小数，floor(x × 10 + 0.5) / 10。
    static func estimated1RM(_ set: TrainingSet) -> Double? {
        guard let weight = set.weightKg, let reps = set.reps, (1...12).contains(reps) else { return nil }
        let value = weight * (1 + Double(reps) / 30)
        return (value * 10 + 0.5).rounded(.down) / 10
    }
    static func muscle(of exercise: Exercise) -> String {
        let part = (exercise.bodyPart?.isEmpty == false ? exercise.bodyPart : nil) ?? catalogEntry(id: exercise.catalogID)?.bodyParts.first
        guard let part, part != "cardio" else { return "unclassified" }
        return part
    }
    private static func displayName(key: String, names: [String]) -> String {
        if let entry = catalogEntry(id: key) { return entry.name }
        return (names.last ?? key).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// 未归档、不是计划、发生时间不晚于 now；按发生时间、编号升序。
    static func active(_ entries: [Entry], now: Date) -> [Entry] {
        entries.filter { !$0.archived && $0.workout.status != "planned" && $0.occurredAt <= now }
            .sorted { ($0.occurredAt, $0.id) < ($1.occurredAt, $1.id) }
    }

    // MARK: 动作历史

    static func history(_ entries: [Entry], key: String, now: Date, from: Date? = nil, to: Date? = nil, limit: Int = 50) -> History {
        var sessions: [Session] = [], names: [String] = []
        for entry in active(entries, now: now) {
            let date = entry.occurredAt
            if let from, date < from { continue }
            if let to, date > to { continue }
            let matching = entry.workout.exercises.filter { self.key(of: $0) == key }
            let sets = matching.flatMap(\.analyticsSets).filter(counted)
            guard !sets.isEmpty else { continue }
            names += matching.map(\.name)
            var best: TrainingSet?, bestEstimate: Double?
            for set in sets where !isWarmup(set) {
                if let value = estimated1RM(set), bestEstimate == nil || value > bestEstimate! { best = set; bestEstimate = value }
            }
            if best == nil {
                for set in sets where !isWarmup(set) {
                    if let weight = set.weightKg, best?.weightKg == nil || weight > best!.weightKg! { best = set }
                }
            }
            sessions.append(Session(workoutID: entry.id, version: entry.version, occurredAt: entry.workout.occurredAt,
                                    completedSets: sets.count, volumeKg: sets.reduce(0) { $0 + volume($1) },
                                    bestSet: best.flatMap { set in set.weightKg.map { BestSet(weightKg: $0, reps: set.reps) } },
                                    estimated1RMKg: bestEstimate))
        }
        sessions.reverse()
        let entry = catalogEntry(id: key)
        return History(exercise: ExerciseRef(key: key, name: displayName(key: key, names: names), catalogID: entry?.id),
                       sessions: Array(sessions.prefix(limit)), total: sessions.count, hasMore: sessions.count > limit)
    }

    // MARK: 个人纪录

    static func personalRecords(_ entries: [Entry], now: Date, catalogID: String? = nil) -> [PersonalRecord] {
        var records: [String: PersonalRecord] = [:]
        for entry in active(entries, now: now) {
            for exercise in entry.workout.exercises {
                let key = self.key(of: exercise)
                if let catalogID, key != catalogID { continue }
                guard exercise.sets.contains(where: counted) else { continue }
                var record = records[key] ?? PersonalRecord(key: key, name: exercise.name, catalogID: nil)
                record.name = exercise.name
                for set in exercise.analyticsSets where counted(set) && !isWarmup(set) {
                    let at = entry.workout.occurredAt
                    if let weight = set.weightKg, record.heaviest == nil || weight > record.heaviest!.weightKg {
                        record.heaviest = Heaviest(weightKg: weight, reps: set.reps, workoutID: entry.id, occurredAt: at)
                    }
                    if let value = estimated1RM(set), record.bestEstimated1RM == nil || value > record.bestEstimated1RM!.valueKg {
                        record.bestEstimated1RM = BestEstimate(valueKg: value, weightKg: set.weightKg!, reps: set.reps!, workoutID: entry.id, occurredAt: at)
                    }
                    let setVolume = volume(set)
                    if setVolume > 0, record.bestSetVolume == nil || setVolume > record.bestSetVolume!.volumeKg {
                        record.bestSetVolume = BestVolume(volumeKg: setVolume, weightKg: set.weightKg!, reps: set.reps!, workoutID: entry.id, occurredAt: at)
                    }
                }
                records[key] = record
            }
        }
        return records.values.sorted { $0.key < $1.key }.map { item in
            var record = item
            let catalog = catalogEntry(id: item.key)
            record.name = catalog?.name ?? item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            record.catalogID = catalog?.id
            return record
        }
    }

    struct RecordBreak {
        let key: String
        let name: String
        let labels: [String]
        let setIDs: Set<String>
    }

    /// Mark the winning sets for metrics that strictly exceeded an existing best.
    static func recordBreaks(current: Entry, history: [Entry], now: Date) -> [RecordBreak] {
        let earlier = history.filter { $0.id != current.id && ($0.occurredAt, $0.id) < (current.occurredAt, current.id) }
        let previous = Dictionary(uniqueKeysWithValues: personalRecords(earlier, now: now).map { ($0.key, $0) })
        return personalRecords([current], now: now).compactMap { best in
            guard let old = previous[best.key] else { return nil }
            let sets = current.workout.exercises.filter { key(of: $0) == best.key }
                .flatMap(\.sets).filter { counted($0) && !isWarmup($0) }
            var labels: [String] = []
            var ids: Set<String> = []
            if let value = best.heaviest, value.workoutID == current.id, let old = old.heaviest, value.weightKg > old.weightKg,
               let set = sets.first(where: { $0.weightKg == value.weightKg }) {
                labels.append("最大重量 \(value.weightKg.massText)")
                ids.insert(set.id)
            }
            if let value = best.bestEstimated1RM, value.workoutID == current.id, let old = old.bestEstimated1RM, value.valueKg > old.valueKg,
               let set = sets.first(where: { estimated1RM($0) == value.valueKg }) {
                labels.append("估算 1RM \(value.valueKg.massText)")
                ids.insert(set.id)
            }
            if let value = best.bestSetVolume, value.workoutID == current.id, let old = old.bestSetVolume, value.volumeKg > old.volumeKg,
               let set = sets.first(where: { volume($0) == value.volumeKg }) {
                labels.append("单组容量 \(value.volumeKg.massText)")
                ids.insert(set.id)
            }
            return ids.isEmpty ? nil : RecordBreak(key: best.key, name: best.name, labels: labels, setIDs: ids)
        }
    }

    static func recordedDuration(_ workout: Workout) -> TimeInterval? {
        guard let start = workout.startedAt.map(dateFromISO), start != .distantPast,
              let end = workout.endedAt.map(dateFromISO), end >= start else { return nil }
        return end.timeIntervalSince(start)
    }

    // MARK: 每周训练量

    static func weeklyVolume(_ entries: [Entry], weeks: Int, now: Date, timeZone: TimeZone) -> [WeekVolume] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone; calendar.firstWeekday = 2; calendar.minimumDaysInFirstWeek = 4
        func weekStart(_ date: Date) -> Date {
            let day = calendar.startOfDay(for: date)
            let weekday = calendar.component(.weekday, from: day)          // 1 = 周日
            return calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: day)!
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar; formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        let current = weekStart(now)
        let starts = (0..<max(weeks, 1)).reversed().map { calendar.date(byAdding: .day, value: -7 * $0, to: current)! }
        var table = Dictionary(uniqueKeysWithValues: starts.map { ($0, WeekVolume(weekStart: formatter.string(from: $0), sessions: 0, completedSets: 0, volumeKg: 0, byMuscle: [:])) })
        for entry in active(entries, now: now) {
            let start = weekStart(entry.occurredAt)
            guard var row = table[start] else { continue }
            var anySet = false
            for exercise in entry.workout.exercises {
                for set in exercise.analyticsSets where counted(set) {
                    anySet = true
                    let muscle = muscle(of: exercise), setVolume = volume(set)
                    row.byMuscle[muscle, default: MuscleVolume(sets: 0, volumeKg: 0)].sets += 1
                    row.byMuscle[muscle]!.volumeKg += setVolume
                    row.completedSets += 1; row.volumeKg += setVolume
                }
            }
            if anySet { row.sessions += 1 }
            table[start] = row
        }
        return starts.map { table[$0]! }
    }
}

/// Owned by one store. Reloading replaces the index and all of its derived values together.
@MainActor final class AppStoreRecordIndex {
    let records: [LocalRecord]
    let byID: [String: LocalRecord]
    let visibleByKind: [String: [LocalRecord]]
    let revision = UUID()

    init(_ records: [LocalRecord] = []) {
        self.records = records
        var ids = Dictionary<String, LocalRecord>(minimumCapacity: records.count)
        var visible: [String: [LocalRecord]] = [:]
        for record in records {
            ids[record.id] = record
            if !record.archived { visible[record.kind, default: []].append(record) }
        }
        byID = ids
        visibleByKind = visible
    }

    // Keep archived workouts in analytics only. Both projections preserve the SwiftData sort.
    lazy var entries: [TrainingAnalytics.Entry] = records.compactMap { record in
        guard record.kind == "workout", let workout = record.decoded(Workout.self) else { return nil }
        return .init(id: record.id, version: record.serverVersion, archived: record.archived, workout: workout)
    }
    lazy var workouts: [(id: String, workout: Workout)] = entries.compactMap {
        $0.archived ? nil : ($0.id, $0.workout)
    }
    lazy var meals: [(record: LocalRecord, meal: Meal, date: Date)] = (visibleByKind["meal"] ?? []).compactMap { record in
        guard let meal = record.decoded(Meal.self) else { return nil }
        return (record, meal, dateFromISO(meal.occurredAt))
    }
    // Only identifiers cross the actor boundary when matching an external review.
    lazy var reviewRecordIDs = Set(records.compactMap { record in
        record.kind == "workout" || record.kind == "meal" ? record.id : nil
    })
}
