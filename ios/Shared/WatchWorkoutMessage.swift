import Foundation

/// Only exchanged between the paired devices; never part of the record/sync schema.
struct WatchWorkoutContext: Codable, Equatable {
    var recordID: String
    var exercise: String
    var setNumber: Int?
    var restEndsAt: Date?
    var startedAt: Date
    var title: String = "波吉训练"
    var completedSets: Int = 0
    var totalSets: Int = 0
    var finishRequested = false
    var discard = false
    var endedAt: Date? = nil
}

struct WatchWorkoutMessage: Codable {
    var hr: Int? = nil
    var kcal: Double? = nil
    /// Time of the HR sample, not the time a cached sample was retransmitted.
    var at: Date
    var event: String? = nil
    var recordID: String? = nil
    var workoutID: String? = nil
    var detail: String? = nil
}

enum WatchWorkoutWire {
    static func acceptsMirror(start: Date, context: WatchWorkoutContext, now: Date = Date()) -> Bool {
        context.startedAt <= now && now.timeIntervalSince(context.startedAt) < 12 * 3600 &&
        start >= context.startedAt.addingTimeInterval(-60) && start <= now.addingTimeInterval(5)
    }
    static func acceptsContext(_ incoming: WatchWorkoutContext, current: WatchWorkoutContext?, running: Bool, now: Date = Date()) -> Bool {
        guard incoming.startedAt <= now.addingTimeInterval(5), now.timeIntervalSince(incoming.startedAt) < 12 * 3600 else { return false }
        guard let current else { return true }
        if running && current.recordID != incoming.recordID { return false }
        if current.startedAt > incoming.startedAt { return false }
        // A delayed normal update must never resurrect a finish request.
        if current.recordID == incoming.recordID && current.startedAt == incoming.startedAt && current.finishRequested && !incoming.finishRequested { return false }
        return true
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
    static func freshHeartRate(_ value: Int?, at sampleDate: Date?, now: Date = Date()) -> Int? {
        guard let value, (1...300).contains(value), let sampleDate,
              now.timeIntervalSince(sampleDate) >= -5, now.timeIntervalSince(sampleDate) <= 30 else { return nil }
        return value
    }
}

/// Throttle only HR updates. Exercise/rest changes still update immediately.
struct HeartRateUpdateGate {
    private(set) var value: Int?
    private(set) var sentAt: Date?
    mutating func accept(_ next: Int?, now: Date) -> Bool {
        let changed = next != value
        let significant = next.flatMap { n in value.map { abs(n - $0) >= 3 } } ?? changed
        guard sentAt == nil || significant || now.timeIntervalSince(sentAt!) >= 15 else { return false }
        value = next; sentAt = now
        return true
    }
}

/// Local diagnostics only. Never part of the record or cloud sync schema.
struct WatchLinkReport: Codable, Equatable {
    var recordID: String
    var state: String
    var detail: String
    var at: Date = Date()
    var sampleAt: Date? = nil
    var canRetry: Bool { ["failed", "stale", "disconnected"].contains(state) }
}
