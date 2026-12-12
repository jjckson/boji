import Foundation

/// Compile with WatchWorkoutMessage.swift and the unmodified ContentState
/// declaration extracted by validate-watch-logic.py. No HealthKit writes.
@main struct ValidateWatchLogic {
    static func main() throws {
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        precondition(WatchWorkoutWire.freshHeartRate(132, at: time, now: time + 30) == 132)
        precondition(WatchWorkoutWire.freshHeartRate(132, at: time, now: time + 31) == nil)
        precondition(WatchWorkoutWire.freshHeartRate(132, at: time + 10, now: time) == nil)
        precondition(WatchWorkoutWire.freshHeartRate(0, at: time, now: time) == nil)
        precondition(WatchWorkoutWire.freshHeartRate(301, at: time, now: time) == nil)
        precondition(WatchWorkoutWire.freshHeartRate(nil, at: time, now: time) == nil)
        var gate = HeartRateUpdateGate()
        precondition(gate.accept(132, now: time))
        precondition(!gate.accept(134, now: time + 1))
        precondition(gate.accept(135, now: time + 2))
        precondition(!gate.accept(135, now: time + 16))
        precondition(gate.accept(135, now: time + 17))
        precondition(gate.accept(nil, now: time + 18))
        precondition(!gate.accept(nil, now: time + 19))
        let context = WatchWorkoutContext(recordID: "synthetic-record", exercise: "腿举", setNumber: 2, restEndsAt: time + 90,
                                          startedAt: time, finishRequested: true, discard: true, endedAt: time + 1800)
        let decodedContext = try WatchWorkoutWire.decode(WatchWorkoutContext.self, from: WatchWorkoutWire.encode(context))
        precondition(decodedContext == context)
        var legacyContext = try JSONSerialization.jsonObject(with: WatchWorkoutWire.encode(context)) as! [String: Any]
        legacyContext.removeValue(forKey: "endedAt")
        let decodedLegacy = try WatchWorkoutWire.decode(WatchWorkoutContext.self, from: JSONSerialization.data(withJSONObject: legacyContext))
        precondition(decodedLegacy.endedAt == nil)
        var active = context; active.finishRequested = false; active.discard = false
        precondition(WatchWorkoutWire.acceptsMirror(start: time + 3600, context: active, now: time + 3601))
        precondition(!WatchWorkoutWire.acceptsMirror(start: time - 120, context: active, now: time + 3601))
        precondition(!WatchWorkoutWire.acceptsMirror(start: time + 10, context: active, now: time))
        precondition(!WatchWorkoutWire.acceptsContext(active, current: context, running: true, now: time + 1))
        var other = active; other.recordID = "other"
        precondition(!WatchWorkoutWire.acceptsContext(other, current: active, running: true, now: time + 1))
        precondition(WatchWorkoutWire.acceptsContext(context, current: active, running: true, now: time + 1))
        let report = WatchLinkReport(recordID: "synthetic-record", state: "failed", detail: "权限未完成", at: time)
        precondition(report.canRetry)
        let reportRoundTrip = try WatchWorkoutWire.decode(WatchLinkReport.self, from: WatchWorkoutWire.encode(report))
        precondition(reportRoundTrip == report)
        let failure = WatchWorkoutMessage(at: time, event: "failed", recordID: "synthetic-record", detail: "权限未完成")
        let failureRoundTrip = try WatchWorkoutWire.decode(WatchWorkoutMessage.self, from: WatchWorkoutWire.encode(failure))
        precondition(failureRoundTrip.detail == failure.detail && failureRoundTrip.recordID == failure.recordID)
        let message = WatchWorkoutMessage(hr: 132, kcal: 85, at: time)
        let wire = try WatchWorkoutWire.encode(message)
        let json = try JSONSerialization.jsonObject(with: wire) as! [String: Any]
        precondition(json["at"] as? String == "2023-11-14T22:13:20Z")
        let decoded = try WatchWorkoutWire.decode(WatchWorkoutMessage.self, from: wire)
        precondition(decoded.hr == 132 && decoded.kcal == 85 && decoded.at == time)
        // A pre-heart-rate activity must remain decodable after an app update.
        let legacy = Data(#"{"exercise":"腿举","detail":"第 2 组","completedSets":1,"totalSets":3,"startedAt":721692800,"restTotal":90,"nextSetNumber":2}"#.utf8)
        let state = try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: legacy)
        precondition(state.heartRate == nil && state.heartRateAt == nil && state.nextSetNumber == 2)
        let oldAttributes = try JSONDecoder().decode(WorkoutActivityAttributes.self, from: Data(#"{"title":"旧训练"}"#.utf8))
        precondition(oldAttributes.recordID == nil)
        print("Watch logic checks passed: freshness, invalid samples, HR throttling, ISO wire round trip, finish/discard context, legacy activity decoding")
    }
}
