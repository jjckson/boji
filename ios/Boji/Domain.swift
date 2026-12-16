import Foundation
import os
import SwiftData
import Observation

/// Only the UI converts mass. Records, HealthKit and Agent payloads always use kg.
enum BojiMass: String, Codable, CaseIterable, Sendable {
    case kg, lb
    var step: Double { self == .kg ? 2.5 : 5 }
    var spoken: String { self == .kg ? "公斤" : "磅" }
    func display(_ kg: Double) -> Double { self == .kg ? kg : kg / 0.45359237 }
    func kilograms(_ amount: Double) -> Double { self == .kg ? amount : amount * 0.45359237 }
    func number(_ kg: Double) -> String {
        display(kg).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }
    func label(_ kg: Double) -> String { number(kg) + " " + rawValue }

    // Forecast calculations may read preferences from a detached task.
    private final class Selection: Observable, Sendable {
        let registrar = ObservationRegistrar()
        let storage = OSAllocatedUnfairLock(initialState: BojiMass(rawValue: UserDefaults.standard.string(forKey: "bojiMass") ?? "") ?? .kg)
        var value: BojiMass {
            registrar.access(self, keyPath: \.value)
            return storage.withLock { $0 }
        }
        func select(_ unit: BojiMass) {
            UserDefaults.standard.set(unit.rawValue, forKey: "bojiMass")
            guard value != unit else { return }
            registrar.withMutation(of: self, keyPath: \.value) { storage.withLock { $0 = unit } }
        }
    }
    private static let selection = Selection()
    static var current: BojiMass { selection.value }
    @MainActor static func select(_ unit: BojiMass) { selection.select(unit) }
}
extension Double {
    var massText: String { BojiMass.current.label(self) }
    var massNumber: String { BojiMass.current.number(self) }
    var displayMass: Double { BojiMass.current.display(self) }
}

enum JSONValue: Codable, Equatable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    static func value<T: Encodable>(_ v: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(v))
    }
    func decoded<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }
    var display: String {
        guard let d = try? JSONEncoder.pretty.encode(self) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}
extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
func newID() -> String { UUID().uuidString.lowercased() }
private final class RecordDateFormatters {
    let seconds = ISO8601DateFormatter()
    let fractional = ISO8601DateFormatter()

    init() {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    static var current: RecordDateFormatters {
        let storage = Thread.current.threadDictionary
        let key = "com.jakksey.boji.recordDateFormatters"
        if let cached = storage[key] as? RecordDateFormatters { return cached }
        let formatters = RecordDateFormatters()
        storage[key] = formatters
        return formatters
    }
}
func isoDate(_ date: Date = Date()) -> String {
    RecordDateFormatters.current.seconds.string(from: date)
}
private enum ISODateCache {
    static let storage = OSAllocatedUnfairLock(initialState: [String: Date]())
}
func dateFromISO(_ value: String) -> Date {
    if value.isEmpty { return .distantPast }
    if let cached = ISODateCache.storage.withLock({ $0[value] }) { return cached }
    let parsed: Date = {
        // Only take this path for canonical modern UTC timestamps. Keep the ICU
        // formatter's epoch-millisecond precision when comparing fractional dates.
        let length = value.utf8.count
        if (length == 20 || length == 24), value.hasPrefix("20"), value.hasSuffix("Z") {
            let style = Date.ISO8601FormatStyle(includingFractionalSeconds: length == 24)
            if let date = try? style.parse(value), style.format(date) == value {
                guard length == 24 else { return date }
                let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
                return Date(timeIntervalSince1970: milliseconds / 1000)
            }
        }
        let formatters = RecordDateFormatters.current
        return formatters.fractional.date(from: value) ?? formatters.seconds.date(from: value) ?? .distantPast
    }()
    ISODateCache.storage.withLock { cache in
        if cache.count >= 2048 { cache.removeAll(keepingCapacity: true) }
        cache[value] = parsed
    }
    return parsed
}
protocol RecordPayload: Codable { static var kind: String { get } }
struct Profile: RecordPayload {
    static let kind = "profile"
    var goal = "", trainingPreferences = "", dietPreferences = "", notes = ""
    var activeTrainingProgramID: String?
    /// 每日营养目标。没有设置时为 nil，编码时省略该键。
    var nutritionTargets: NutritionTargets?
}
/// 体重与体脂。source：user 手动、healthkit 从 Apple 健康导入、agent 由 Agent 写入。
struct BodyMeasurement: RecordPayload, Equatable {
    static let kind = "body"
    var occurredAt = isoDate()
    var weightKg: Double?
    var bodyFatPercent: Double?
    var source = "user"
    /// Apple 健康样本编号；只在 source=healthkit 时有，服务端按它去重。
    var healthKitUUID: String?
    var notes = ""
}
/// 「我的」体重卡用的趋势：最新一次、约 30 天前的变化、最近 90 天的点。只看有体重的记录。
struct BodyTrend: Equatable {
    struct Point: Equatable { var date: Date; var weightKg: Double; var source: String }
    var points: [Point] = []
    var latest: Point?
    var change30Days: Double?
    init(measurements: [BodyMeasurement], now: Date = Date(), calendar: Calendar = .current) {
        let start = calendar.date(byAdding: .day, value: -90, to: now)!
        var seen = Set<String>()
        points = measurements.compactMap { m -> Point? in
            guard let kg = m.weightKg else { return nil }
            let date = dateFromISO(m.occurredAt)
            guard date <= now, date >= start else { return nil }
            // The same Apple Health sample can reach the phone twice before the server rejects one; count it once.
            if let uuid = m.healthKitUUID { guard seen.insert(uuid).inserted else { return nil } }
            return Point(date: date, weightKg: kg, source: m.source)
        }.sorted { $0.date < $1.date }
        latest = points.last
        // Change against the latest reading at or before 30 days ago; without one, against the earliest reading in range
        // only if it is at least 7 days older, so two readings a day apart are not shown as a "monthly" change.
        if let latest {
            let cutoff = calendar.date(byAdding: .day, value: -30, to: latest.date)!
            let base = points.last { $0.date <= cutoff } ?? points.first.flatMap { latest.date.timeIntervalSince($0.date) >= 7 * 86400 ? $0 : nil }
            change30Days = base.map { ((latest.weightKg - $0.weightKg) * 10).rounded() / 10 }
        }
    }
}
struct NutritionTargets: Codable, Equatable {
    var caloriesKcal: Double?, proteinG: Double?, carbsG: Double?, fatG: Double?
    /// 目标依据；Agent 写入时必须填写，用户在 App 里改数值后清除。
    var basis: String?
    var hasValues: Bool { [caloriesKcal, proteinG, carbsG, fatG].contains { $0 != nil } }
    var values: [Double?] { [caloriesKcal, proteinG, carbsG, fatG] }
}
struct TrainingSet: Codable, Identifiable, Equatable {
    var id: String
    var reps: Int?, weightKg: Double?, durationSeconds: Double?, distanceKm: Double?, exertion: Double?
    var completed = false
    var notes: String?
    var useTargetValues: Bool?
    var skipped: Bool?
    var firstCompletedAt: String?

    init(id: String = newID(), reps: Int? = nil, weightKg: Double? = nil, durationSeconds: Double? = nil,
         distanceKm: Double? = nil, exertion: Double? = nil, completed: Bool = false, notes: String? = nil,
         useTargetValues: Bool? = nil, skipped: Bool? = nil, firstCompletedAt: String? = nil) {
        self.id = id
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.distanceKm = distanceKm
        self.exertion = exertion
        self.completed = completed
        self.notes = notes
        self.useTargetValues = useTargetValues
        self.skipped = skipped
        self.firstCompletedAt = firstCompletedAt
    }
}
struct ExerciseTargets: Codable, Equatable {
    var reps: Int?, weightKg: Double?, durationSeconds: Double?, distanceKm: Double?
}
struct Exercise: Codable, Identifiable, Equatable {
    var id: String
    var name = ""
    var kind = "strength"
    var sets: [TrainingSet]
    var catalogID: String?, equipment: String?, bodyPart: String?
    var targets: ExerciseTargets?
    var sourceExerciseIndex: Int?
    var replacesExerciseID: String?
    var replacementNote: String?

    init(id: String = newID(), name: String = "", kind: String = "strength", sets: [TrainingSet] = [TrainingSet()],
         catalogID: String? = nil, equipment: String? = nil, bodyPart: String? = nil, targets: ExerciseTargets? = nil,
         sourceExerciseIndex: Int? = nil, replacesExerciseID: String? = nil, replacementNote: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sets = sets
        self.catalogID = catalogID
        self.equipment = equipment
        self.bodyPart = bodyPart
        self.targets = targets
        self.sourceExerciseIndex = sourceExerciseIndex
        self.replacesExerciseID = replacesExerciseID
        self.replacementNote = replacementNote
    }
}
struct Workout: RecordPayload, Equatable {
    static let kind = "workout"
    var title = "今天的训练"
    var occurredAt: String
    var status = "in_progress"
    var notes = ""
    var exercises: [Exercise] = []
    /// 开始时间与按最后动作操作结算的结束时间；旧记录可能没有这些字段。
    var startedAt: String?
    var endedAt: String?
    var lastInteractionAt: String?
    var planID: String?
    var planDayID: String?
    var planVersion: Int?
    init(title: String = "今天的训练", occurredAt: String = isoDate(), status: String = "in_progress", notes: String = "",
         exercises: [Exercise] = [], startedAt: String? = nil, endedAt: String? = nil, lastInteractionAt: String? = nil,
         planID: String? = nil, planDayID: String? = nil, planVersion: Int? = nil) {
        self.title = title
        self.occurredAt = occurredAt
        self.status = status
        self.notes = notes
        self.exercises = exercises
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.lastInteractionAt = lastInteractionAt
        self.planID = planID
        self.planDayID = planDayID
        self.planVersion = planVersion
    }
    var completedSets: Int { exercises.flatMap(\.sets).filter { $0.completed && $0.skipped != true }.count }
    var totalSets: Int { exercises.flatMap(\.sets).filter { $0.skipped != true }.count }
}
struct NutritionValue: Codable {
    var value: Double
    var source: String = "user"
    var basis: String?
}
struct Food: Codable, Identifiable {
    var id = newID()
    var name = "", quantity = ""
    var caloriesKcal: NutritionValue?, proteinG: NutritionValue?, carbsG: NutritionValue?, fatG: NutritionValue?
}
struct Meal: RecordPayload {
    static let kind = "meal"
    var title = "一餐"
    var occurredAt = isoDate()
    var status = "candidate"
    var notes = ""
    var foods: [Food] = []
    var attachmentIDs: [String] = []
    var totalCalories: Double? {
        guard !foods.isEmpty, foods.allSatisfy({ $0.caloriesKcal != nil }) else { return nil }
        return foods.compactMap(\.caloriesKcal?.value).reduce(0, +)
    }
    var hasEstimate: Bool {
        foods.contains { [$0.caloriesKcal, $0.proteinG, $0.carbsG, $0.fatG].compactMap { $0 }.contains { $0.source == "agent_estimate" } }
    }
}
struct TemplateExercise: Codable, Identifiable {
    var id: String { name + kind }
    var name = "", kind = "strength", setCount = 3
    var targetReps: Int?, targetWeightKg: Double?, targetDurationSeconds: Double?, targetDistanceKm: Double?
    var catalogID: String?, equipment: String?, bodyPart: String?
}
struct TrainingTemplate: Codable {
    var weekdays: [Int] = []
    var exercises: [TemplateExercise] = []
}
struct NutritionPlanMeal: Codable, Identifiable {
    var id = newID()
    var title = "一餐", notes = ""
    var foods: [Food] = [Food()]
}
struct NutritionPlan: Codable { var meals: [NutritionPlanMeal] = [] }
struct Page: RecordPayload {
    static let kind = "page"
    var title = "新页面", category = "note", body = ""
    var linkedRecordIDs: [String] = []
    var active = false
    var trainingTemplate: TrainingTemplate?
    var trainingProgram: TrainingProgram?
    var nutritionPlan: NutritionPlan?
}
struct RecordEnvelope: Codable, Identifiable {
    var id: String, kind: String, data: JSONValue
    var version: Int, archived: Bool, createdAt: String, updatedAt: String
}
private enum LocalRecordDecodeCache {
    struct Key: Hashable {
        let id: String
        let typeID: ObjectIdentifier
    }
    struct Entry {
        let payload: Data
        let value: Any?
    }
    static let storage = OSAllocatedUnfairLock(initialState: [Key: Entry]())

    static func decode<T: Decodable>(_ type: T.Type, id: String, payload: Data) -> T? {
        let key = Key(id: id, typeID: ObjectIdentifier(type))
        let hit: (Bool, T?) = storage.withLock { cache in
            guard let entry = cache[key], entry.payload == payload else { return (false, nil) }
            return (true, entry.value as? T)
        }
        if hit.0 { return hit.1 }
        let decoded = try? JSONDecoder().decode(type, from: payload)
        storage.withLock { cache in
            if cache.count >= 2048 { cache.removeAll(keepingCapacity: true) }
            cache[key] = Entry(payload: payload, value: decoded)
        }
        return decoded
    }
}
@Model final class LocalRecord {
    @Attribute(.unique) var id: String
    var kind: String
    var payload: Data
    var serverVersion: Int
    var archived: Bool
    var createdAt: String
    var updatedAt: String
    var conflict: Data?
    init(_ record: RecordEnvelope) throws {
        id = record.id; kind = record.kind; payload = try JSONEncoder().encode(record.data)
        serverVersion = record.version; archived = record.archived
        createdAt = record.createdAt; updatedAt = record.updatedAt
    }
    func decoded<T: Decodable>(_ type: T.Type) -> T? {
        LocalRecordDecodeCache.decode(type, id: id, payload: payload)
    }
    var value: JSONValue { decoded(JSONValue.self) ?? .null }
    var title: String {
        switch kind {
        case "profile": return "我的目标与偏好"
        case "workout": return decoded(Workout.self)?.title ?? "训练"
        case "meal": return decoded(Meal.self)?.title ?? "饮食"
        case "body": return "体重记录"
        default: return decoded(Page.self)?.title ?? "页面"
        }
    }
}
@MainActor
enum AppStoreRecordIndex {
    private struct Entry {
        var revision: Int
        var byID: [String: LocalRecord]
        var visibleByKind: [String: [LocalRecord]]
    }
    private static var entries: [ObjectIdentifier: Entry] = [:]

    static func rebuild(owner: AnyObject, records: [LocalRecord]) {
        let key = ObjectIdentifier(owner)
        var byID: [String: LocalRecord] = Dictionary(minimumCapacity: records.count)
        var byKind: [String: [LocalRecord]] = [:]
        for item in records {
            byID[item.id] = item
            if !item.archived {
                byKind[item.kind, default: []].append(item)
            }
        }
        let nextRev = (entries[key]?.revision ?? 0) &+ 1
        entries[key] = Entry(revision: nextRev, byID: byID, visibleByKind: byKind)
    }

    static func revision(owner: AnyObject) -> Int {
        entries[ObjectIdentifier(owner)]?.revision ?? 0
    }

    static func visible(_ kind: String, owner: AnyObject, fallback: [LocalRecord]) -> [LocalRecord] {
        if let entry = entries[ObjectIdentifier(owner)] {
            return entry.visibleByKind[kind] ?? []
        }
        return fallback.filter { !$0.archived && $0.kind == kind }
    }

    static func record(_ id: String, owner: AnyObject, fallback: [LocalRecord]) -> LocalRecord? {
        if let entry = entries[ObjectIdentifier(owner)] {
            return entry.byID[id]
        }
        return fallback.first { $0.id == id }
    }
}
/// Local-only incomplete plan. Never enters the sync outbox or appears as a runnable plan.
@Model final class TrainingProgramDraft {
    @Attribute(.unique) var id: String
    var payload: Data
    var updatedAt: Date
    init(id: String, payload: Data) { self.id = id; self.payload = payload; updatedAt = Date() }
}

@Model final class PendingMutation {
    @Attribute(.unique) var requestID: String
    var recordID: String
    var kind: String
    var payload: Data
    var archive: Bool
    var expectedVersion: Int
    var createdAt: Date
    var failure: String?
    /// 首次本机离线/乐观修改前的云端共同祖先载荷，用于 409 时执行字段/组级三方自动合并。
    var basePayload: Data?
    init(recordID: String, kind: String, payload: Data, archive: Bool, expectedVersion: Int, basePayload: Data? = nil) {
        self.requestID = newID(); self.recordID = recordID; self.kind = kind
        self.payload = payload; self.archive = archive; self.expectedVersion = expectedVersion; self.createdAt = Date()
        self.basePayload = basePayload
    }
}
/// Saved atomically with the server envelope; survives network failure and app termination.
@Model final class PendingPhoneReceipt {
    @Attribute(.unique) var id: String
    var clientID: String
    var recordID: String
    var version: Int
    init(clientID: String, recordID: String, version: Int) {
        self.id = clientID + ":" + recordID + ":" + String(version)
        self.clientID = clientID; self.recordID = recordID; self.version = version
    }
}

@Model final class LocalAttachment {
    @Attribute(.unique) var id: String
    @Attribute(.externalStorage) var bytes: Data
    var uploaded: Bool
    init(bytes: Data, uploaded: Bool = false) { id = newID(); self.bytes = bytes; self.uploaded = uploaded }
    init(id: String, bytes: Data) { self.id = id; self.bytes = bytes; uploaded = true }
}
struct AgentTask: Codable, Identifiable, Equatable {
    var id: String, conversationID: String, prompt: String, contextIDs: [String], timeZone: String
    var status: String, createdAt: String, updatedAt: String
    var result: String?, error: String?, threadID: String?, workerID: String?
    var purpose: String?, attachmentIDs: [String]?
    var intent: String?, modelTier: String?, model: String?, reasoningEffort: String?
    var origin: String?, provider: String?, reportedModel: String?, externalSessionID: String?
    var focus: TrainingSetFocus?, execution: AgentExecution?
    var modelLabel: String {
        if origin == "external" {
            let source = ["codex": "Codex", "chatgpt": "ChatGPT", "claude": "Claude", "other": "外部 Agent"][provider ?? "other"] ?? "外部 Agent"
            return source + " · 外部任务"
        }
        return AgentModelChoice.label(for: modelTier) ?? model ?? "历史任务"
    }
    var output: AgentOutput? {
        guard let result, let data = result.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AgentOutput.self, from: data)
    }
    var running: Bool { status == "queued" || status == "running" }
    var statusName: String {
        ["queued": "等待 Mac", "running": "正在处理", "succeeded": "已完成", "needs_input": "等待你回答",
         "failed": "执行失败", "cancelled": "已停止", "interrupted": "连接中断"][status] ?? status
    }
}
struct AgentOutput: Codable {
    var summary: String, questions: [String], referencedRecordIDs: [String]
    var equipmentRecognition: EquipmentRecognition?
    var schemaVersion: String?, evidence: [AgentEvidence]?, setFeedback: TrainingSetFeedback?
}
struct AgentEvidence: Codable { var recordID: String, version: Int }
struct AgentExecution: Codable, Equatable { var durationMs: Int, inputTokens: Int, cachedInputTokens: Int, outputTokens: Int, toolCalls: Int }
struct TrainingSetFocus: Codable, Equatable { var workoutID: String, exerciseID: String, setID: String }
struct TrainingSetFeedback: Codable { var workoutID: String, exerciseID: String, setID: String, recordVersion: Int, completed: Bool, summary: String, nextStep: String }
enum AgentModelChoice: String, CaseIterable, Identifiable {
    case automatic = "auto", luna, terra, sol
    var id: String { rawValue }
    var title: String { Self.label(for: rawValue) ?? "自动选择" }
    var detail: String {
        switch self {
        case .automatic: "按任务选择：日常 Luna，计划 Terra，复盘 Sol"
        case .luna: "每组反馈、日常记录与食物选择"
        case .terra: "制定完整训练与饮食计划"
        case .sol: "综合复盘和复杂分析"
        }
    }
    static func label(for tier: String?) -> String? { ["luna":"5.6 Luna","terra":"5.6 Terra","sol":"6.1 Sol"][tier ?? ""] }
    static func suggested(prompt: String, intent: String?) -> String {
        let effective = intent ?? (prompt.range(of: "复盘|综合分析|深入分析|长期趋势|多周对比", options: .regularExpression) != nil ? "analysis" : prompt.range(of: "(制定|设计|生成|安排|调整|完善|重新规划)[\\s\\S]{0,60}(计划|训练|一周|本周|下周)|完整.{0,12}(计划|训练)|训练计划|饮食计划", options: .regularExpression) != nil ? "plan" : "routine")
        return label(for: ["routine":"luna","plan":"terra","analysis":"sol"][effective]) ?? "5.6 Luna"
    }
}
struct EquipmentRecognition: Codable {
    struct Match: Codable { var catalogID: String, reason: String }
    var equipmentName: String, visibleText: String, confidence: String, needsClearerPhoto: Bool
    var matches: [Match]
}
struct TaskEvent: Codable, Identifiable {
    var sequence: Int
    var id: Int { sequence }
    var taskID: String?
    var type: String
    var payload: JSONValue
    var createdAt: String
}
struct Change: Codable, Identifiable {
    var id: String, sequence: Int, recordID: String
    var before: RecordEnvelope?, after: RecordEnvelope
    var actorID: String?
    var actorName: String, actorRole: String, taskID: String?, createdAt: String, reason: String
}
struct WorkerStatus: Codable, Equatable {
    var id: String
    var name: String?
    var online: Bool?
    var lastSeenAt: String?
    var authReady: Bool
    var lastError: String?
}
struct ServiceStatus: Codable, Equatable { var agentPaused: Bool, workerOnline: Bool, workers: [WorkerStatus]? }
/// 已接入资料服务的凭据：手机是 owner，Mac 后台助手是 worker，桌面或公开链接的 Agent 是 agent。
struct AgentClient: Codable, Identifiable {
    var id: String, name: String, role: String
    var revoked: Bool
    var createdAt: String?, lastSeenAt: String?
    /// "link" 表示由 App 生成的 Agent 链接，在「链接」区单独管理。
    var via: String?
    enum CodingKeys: String, CodingKey { case id, name, role, revoked, createdAt, lastSeenAt, via }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); name = try c.decode(String.self, forKey: .name); role = try c.decode(String.self, forKey: .role)
        // 旧服务返回 0/1，新服务返回布尔值。
        if let flag = try? c.decode(Bool.self, forKey: .revoked) { revoked = flag }
        else { revoked = ((try? c.decode(Int.self, forKey: .revoked)) ?? 0) != 0 }
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt); lastSeenAt = try c.decodeIfPresent(String.self, forKey: .lastSeenAt)
        via = try c.decodeIfPresent(String.self, forKey: .via)
    }
}
/// Agent 动态里的一组修改：同一任务的修改合为一组，没有任务的修改各自成组。
struct AgentActivityGroup: Codable, Identifiable {
    struct Item: Codable, Identifiable {
        var id: String, sequence: Int, recordID: String
        var recordKind: String?, recordTitle: String?
        var createdAt: String, reason: String, undone: Bool
    }
    var id: String, taskID: String?
    var actorID: String?
    var actorName: String, actorRole: String
    var provider: String?, origin: String?, status: String?
    var prompt: String?, summary: String?
    var startedAt: String, finishedAt: String
    var changes: [Item]
    var undoable: Bool
}
struct AgentActivityResponse: Codable { var groups: [AgentActivityGroup], nextBefore: Int? }
struct ClientsResponse: Decodable { var clients: [AgentClient] }
struct TaskUndoBody: Encodable { var requestID = newID() }
/// 修改由谁做的，用在修改历史与 Agent 动态里。
func actorLabel(name: String, role: String) -> String {
    switch role {
    case "owner": return "你"
    case "worker": return "Mac 后台助手"
    default: return name.isEmpty ? "外部 Agent" : name
    }
}
struct TaskDraft: Identifiable {
    var id = newID(), contextIDs: [String] = [], prompt = ""
    var intent: String?, modelChoice: AgentModelChoice = .automatic, focus: TrainingSetFocus?
    var conversationID: String?
}

/// Unknown nutrients stay unknown; partial sums are explicitly labelled by the view.
struct NutritionTotal {
    var value: Double?
    var partial: Bool
    init(values: [Double?], unspecifiedFoods: Bool = false) {
        let known = values.compactMap { $0 }
        value = known.isEmpty ? nil : known.reduce(0, +)
        partial = unspecifiedFoods || known.count != values.count
    }
    var text: String { value?.short ?? "—" }
}
/// 对照目标的进度。只用已记录的数值；目标为空或为 0 时不计算。
struct TargetProgress: Equatable {
    var fraction: Double?      // 0...1，进度条长度
    var percent: Int?          // 四舍五入的达成百分比，可超过 100
    var detail: String         // 「还差 30 g」「超出 12 g」「已达到」「目标未设置」
    init(value: Double?, target: Double?, unit: String) {
        guard let target, target > 0 else { fraction = nil; percent = nil; detail = "目标未设置"; return }
        let current = value ?? 0
        fraction = min(max(current / target, 0), 1)
        percent = Int((current / target * 100).rounded())
        let gap = target - current
        if abs(gap) < 0.05 { detail = "已达到" }
        else if gap > 0 { detail = "还差 " + gap.short + " " + unit }
        else { detail = "超出 " + (-gap).short + " " + unit }
    }
}
struct DailyNutrition {
    var calories: NutritionTotal, protein: NutritionTotal, carbs: NutritionTotal, fat: NutritionTotal
    init(meals: [Meal]) {
        let eaten = meals.filter { $0.status == "eaten" }
        let foods = eaten.flatMap(\.foods)
        let missing = eaten.contains { $0.foods.isEmpty }
        calories = NutritionTotal(values: foods.map { $0.caloriesKcal?.value }, unspecifiedFoods: missing)
        protein = NutritionTotal(values: foods.map { $0.proteinG?.value }, unspecifiedFoods: missing)
        carbs = NutritionTotal(values: foods.map { $0.carbsG?.value }, unspecifiedFoods: missing)
        fat = NutritionTotal(values: foods.map { $0.fatG?.value }, unspecifiedFoods: missing)
    }
}
struct WeeklyTrainingSummary {
    var start: Date
    var totalSets = 0, sessions = 0, unclassifiedSets = 0
    var muscles: [BodyPart: Int] = [:]
    init(workouts: [Workout], now: Date = Date(), calendar: Calendar = .current) {
        var week = calendar; week.firstWeekday = 2; week.minimumDaysInFirstWeek = 4
        let interval = week.dateInterval(of: .weekOfYear, for: now)!
        start = interval.start
        for workout in workouts {
            let date = dateFromISO(workout.occurredAt)
            guard date >= interval.start, date < interval.end, date <= now, workout.status != "planned" else { continue }
            let count = workout.exercises.flatMap(\.sets).filter { $0.completed && $0.skipped != true }.count
            if count > 0 { sessions += 1 }
            totalSets += count
            for exercise in workout.exercises {
                let count = exercise.sets.filter { $0.completed && $0.skipped != true }.count
                if let part = BodyPart(rawValue: exercise.bodyPart ?? exercise.catalogEntry?.bodyParts.first ?? ""), part != .cardio {
                    muscles[part, default: 0] += count
                } else { unclassifiedSets += count }
            }
        }
    }
    static func level(for sets: Int) -> Int {
        switch sets { case ..<1: 0; case 1...5: 1; case 6...9: 2; case 10...13: 3; default: 4 }
    }
}

/// 个人主页的坚持记录：按天统计实际完成的组，并累计举起的总重量。
/// 只数完成且未跳过的组；计划中、未来时间的训练不计入。完成的计划休息日也算坚持的一天。
struct ProfileActivity {
    struct Day { var sets = 0, reps = 0, volumeKg = 0.0, rest = false, titles: [String] = [] }
    var days: [Date: Day] = [:]
    var totalSets = 0, totalReps = 0, sessions = 0
    var totalVolumeKg = 0.0
    var currentStreak = 0, longestStreak = 0
    var firstDay: Date?
    let calendar: Calendar
    init(workouts: [Workout], meals: [Meal] = [], now: Date = Date(), calendar: Calendar = .current) {
        var week = calendar; week.firstWeekday = 2; week.minimumDaysInFirstWeek = 4
        self.calendar = week
        let today = week.startOfDay(for: now)
        for workout in workouts where workout.status != "planned" {
            let date = dateFromISO(workout.occurredAt)
            guard date <= now else { continue }
            let key = week.startOfDay(for: date)
            let done = workout.exercises.flatMap(\.sets).filter { $0.completed && $0.skipped != true }
            let rest = workout.exercises.isEmpty && workout.status == "completed" && workout.planDayID != nil
            guard !done.isEmpty || rest else { continue }
            var day = days[key] ?? Day()
            day.sets += done.count
            day.reps += done.compactMap(\.reps).reduce(0, +)
            day.volumeKg += workout.exercises.flatMap(\.analyticsSets).filter { $0.completed && $0.skipped != true }.reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
            day.rest = day.rest || rest
            day.titles.append(workout.title)
            days[key] = day
            if !done.isEmpty { sessions += 1 }
        }
        for day in days.values { totalSets += day.sets; totalReps += day.reps; totalVolumeKg += day.volumeKg }
        let mealDays = meals.filter { $0.status == "eaten" }.map { week.startOfDay(for: dateFromISO($0.occurredAt)) }
        firstDay = (Array(days.keys) + mealDays).filter { $0 <= today }.min()
        (currentStreak, longestStreak) = Self.streaks(days: Set(days.keys), today: today, calendar: week)
    }
    static func streaks(days: Set<Date>, today: Date, calendar week: Calendar) -> (Int, Int) {
        var currentStreak = 0, longestStreak = 0
        // 连续坚持：今天还没练时从昨天往前数，不因为一天刚开始就清零。
        var cursor = days.contains(today) ? today : week.date(byAdding: .day, value: -1, to: today)!
        while days.contains(cursor) {
            currentStreak += 1
            cursor = week.date(byAdding: .day, value: -1, to: cursor)!
        }
        var run = 0, previous: Date?
        for day in days.sorted() {
            if let previous, week.date(byAdding: .day, value: 1, to: previous) == day { run += 1 } else { run = 1 }
            longestStreak = max(longestStreak, run); previous = day
        }
        return (currentStreak, longestStreak)
    }
    func day(_ date: Date) -> Day? { days[calendar.startOfDay(for: date)] }
    /// 格子深浅只看当天完成组数，阈值固定，便于自己对照。
    static func level(for day: Day?) -> Int {
        guard let day else { return 0 }
        switch day.sets { case 0: return 1; case 1...5: return 1; case 6...11: return 2; case 12...19: return 3; default: return 4 }
    }
    /// 把累计重量换成直观的东西：取能凑满至少 1 个的最大单位。
    static func comparison(for kg: Double) -> String? {
        let ladder: [(String, String, Double)] = [("架", "波音 747 客机", 400_000), ("头", "蓝鲸", 150_000), ("头", "非洲象", 6_000),
                                                   ("辆", "家用轿车", 1_500), ("袋", "25 kg 大米", 25)]
        guard let item = ladder.first(where: { kg >= $0.2 }) else { return nil }
        let count = kg / item.2
        return "相当于举起 " + (count >= 10 ? "\(Int(count))" : count.formatted(.number.precision(.fractionLength(0...1)))) + " \(item.0)\(item.1)"
    }
}
