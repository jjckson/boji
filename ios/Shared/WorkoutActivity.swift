import ActivityKit
import OSLog
import AppIntents
import Foundation
import UserNotifications

/// 训练用时：不到一小时显示 m:ss，超过一小时显示 h:mm:ss。
func sessionClock(_ seconds: TimeInterval) -> String {
    let value = max(0, Int(seconds))
    return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
}

/// One rest policy for the editor, Live Activity and recovered commands.
enum RestPresets {
    static let defaultSets = 120
    static let defaultExercises = 210
    static let sets = [60, 90, 120, 150, 180]
    static let exercises = [150, 180, 210, 240, 300]
    static func seconds(betweenExercises: Bool, defaults: UserDefaults = .standard) -> TimeInterval {
        let key = betweenExercises ? "bojiExerciseRestSeconds" : "bojiRestSeconds"
        let allowed = betweenExercises ? exercises : sets
        let value = defaults.object(forKey: key) as? Int
        return TimeInterval(value.flatMap { allowed.contains($0) ? $0 : nil } ?? (betweenExercises ? defaultExercises : defaultSets))
    }
    /// 根据刚完成组的力竭指数 (0–10) 智能匹配建议休息时长（以 9–10 满额基准按 20 秒递减）：
    /// - 未填写力竭指数：保持基础建议时长不变
    /// - 9–10：保持基准（默认组间 2:00）
    /// - 7–8：基准 −20 秒（默认组间 1:40）
    /// - 5–6：基准 −40 秒（默认组间 1:20）
    /// - 3–4：基准 −60 秒（默认组间 1:00）
    /// - 1–2：基准 −80 秒（默认组间 0:40）
    /// - 0：基准 −100 秒（默认组间 0:20，下限 20 秒）
    static func adjustedSeconds(base: TimeInterval, exertion: Double?) -> (seconds: TimeInterval, delta: TimeInterval) {
        guard let exertion, exertion.isFinite else { return (base, 0) }
        let level = min(10, max(0, exertion))
        let rawDelta: TimeInterval
        if level >= 9 { rawDelta = 0 }
        else if level >= 7 { rawDelta = -20 }
        else if level >= 5 { rawDelta = -40 }
        else if level >= 3 { rawDelta = -60 }
        else if level >= 1 { rawDelta = -80 }
        else { rawDelta = -100 }
        let clamped = min(300, max(20, base + rawDelta))
        return (clamped, clamped - base)
    }
    static func label(_ seconds: Int) -> String {
        if seconds <= 90 { return "\(seconds) 秒" }
        return seconds % 60 == 0 ? "\(seconds / 60) 分钟" : "\(seconds / 60) 分 \(seconds % 60) 秒"
    }
}

struct WorkoutSetTarget: Codable, Hashable {
    var recordID: String
    var exerciseID: String
    var setID: String
    var epoch: String
    var token: String
}
struct WorkoutRestReceipt: Codable, Equatable {
    var id: String
    var recordID: String
    var setID: String
    var startedAt: Date
    var endsAt: Date
    var total: TimeInterval
    var betweenExercises: Bool
    var sourceExertion: Double? = nil
    var exertionDelta: TimeInterval? = nil
    mutating func adjust(by seconds: TimeInterval) {
        endsAt = max(startedAt, endsAt.addingTimeInterval(seconds))
        total = max(0, endsAt.timeIntervalSince(startedAt))
    }
}
/// Local to the command journal. The synced Workout payload contains only its effective interval.
struct WorkoutPauseReceipt: Codable, Equatable {
    var recordID: String
    var epoch: String
    var pausedAt: Date?
    var accumulatedSeconds: TimeInterval

    func totalPaused(at date: Date) -> TimeInterval {
        accumulatedSeconds + (pausedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    func elapsed(from start: Date, at date: Date) -> TimeInterval {
        max(0, date.timeIntervalSince(start) - totalPaused(at: date))
    }
}
struct WorkoutInteractionReceipt: Codable, Equatable {
    var epoch: String
    var at: Date
}
struct WorkoutSetCommand: Codable, Identifiable, Equatable {
    var id: String
    var target: WorkoutSetTarget
    var requestedAt: Date
    var status = "pending"
    var failure: String?
    var prepared = false
    var rest: WorkoutRestReceipt?
    var workoutDigest: String? = nil
}
struct WorkoutCommandError: LocalizedError {
    var message: String
    var terminal = false
    var errorDescription: String? { message }
}

/// Access is serialized on MainActor, including LiveActivityIntent. Atomic file writes
/// must succeed before publishing a request; acknowledgement only follows local commit.
@MainActor struct WorkoutCommandJournal {
    static let shared = WorkoutCommandJournal(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("boji-workout-commands.json"))
    struct Contents: Codable {
        var active: WorkoutSetTarget?
        var commands: [WorkoutSetCommand] = []
        var rests: [String: WorkoutRestReceipt] = [:]
        var restChanges: [String: Date]? = nil
        var interactions: [String: WorkoutInteractionReceipt]? = nil
        var pauses: [String: WorkoutPauseReceipt]? = nil
        var finishRequests: [String: String]? = nil
    }
    var url: URL
    var writer: ((Data, URL) throws -> Void)? = nil
    // The app and Live Activity may write independently. Always read the current bytes.
    // Keep only the last successful decode of the shared journal, including across atomic replaces.
    private static var lastRead: (bytes: Data, contents: Contents)?
    func read() throws -> Contents {
        guard FileManager.default.fileExists(atPath: url.path) else { return Contents() }
        let bytes = try Data(contentsOf: url)
        if let cached = Self.lastRead, cached.bytes == bytes { return cached.contents }
        let contents = try JSONDecoder().decode(Contents.self, from: bytes)
        if url == Self.shared.url { Self.lastRead = (bytes, contents) }
        return contents
    }
    private func write(_ value: Contents) throws {
        let bytes = try JSONEncoder().encode(value)
        if let writer { try writer(bytes, url); return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
    }
    func pauseState(recordID: String, epoch: String) throws -> WorkoutPauseReceipt? {
        let receipt = try read().pauses?[recordID]
        return receipt?.epoch == epoch ? receipt : nil
    }
    /// Pause, stop the current rest and invalidate stale Live Activity actions in one write.
    @discardableResult
    func setPaused(_ paused: Bool, recordID: String, epoch: String, at now: Date = Date()) throws -> WorkoutPauseReceipt {
        var value = try read()
        var pauses = value.pauses ?? [:]
        var receipt = pauses[recordID].flatMap { $0.epoch == epoch ? $0 : nil }
            ?? .init(recordID: recordID, epoch: epoch, pausedAt: nil, accumulatedSeconds: 0)
        guard paused != (receipt.pausedAt != nil) else { return receipt }
        if paused {
            receipt.pausedAt = now
            value.clearCommandsAndRest(recordID: recordID, at: now)
        } else {
            receipt.accumulatedSeconds = receipt.totalPaused(at: now)
            receipt.pausedAt = nil
            value.recordInteraction(recordID: recordID, epoch: epoch, at: now)
        }
        pauses[recordID] = receipt
        value.pauses = pauses
        try write(value)
        return receipt
    }
    /// Called after the record's new state commits. A late command cannot revive its timer.
    func clearSession(recordID: String, at now: Date = Date()) throws {
        var value = try read()
        value.clearCommandsAndRest(recordID: recordID, at: now)
        value.pauses?[recordID] = nil
        value.interactions?[recordID] = nil
        value.finishRequests?[recordID] = nil
        try write(value)
    }
    func requestFinish(recordID: String, epoch: String) throws {
        var value = try read()
        var requests = value.finishRequests ?? [:]
        requests[recordID] = epoch
        value.finishRequests = requests
        try write(value)
    }
    func consumeFinishRequest(recordID: String, epoch: String) throws -> Bool {
        var value = try read()
        guard value.finishRequests?[recordID] == epoch else { return false }
        value.finishRequests?[recordID] = nil
        try write(value)
        return true
    }
    func target(recordID: String, exerciseID: String, setID: String, epoch: String) throws -> WorkoutSetTarget {
        var value = try read()
        guard value.pauses?[recordID]?.epoch != epoch || value.pauses?[recordID]?.pausedAt == nil else {
            throw WorkoutCommandError(message: "请先继续训练。")
        }
        if let active = value.active, active.recordID == recordID, active.exerciseID == exerciseID, active.setID == setID, active.epoch == epoch { return active }
        let next = WorkoutSetTarget(recordID: recordID, exerciseID: exerciseID, setID: setID, epoch: epoch, token: UUID().uuidString)
        value.active = next; try write(value); return next
    }
    func invalidate(recordID: String? = nil, setID: String? = nil, cancelPending: Bool = false) throws {
        var value = try read()
        func matches(_ target: WorkoutSetTarget) -> Bool { (recordID == nil || target.recordID == recordID) && (setID == nil || target.setID == setID) }
        if let active = value.active, matches(active) { value.active = nil }
        if cancelPending {
            for i in value.commands.indices where matches(value.commands[i].target) && ["pending", "failed"].contains(value.commands[i].status) { value.commands[i].status = "cancelled" }
        }
        try write(value)
    }
    func submit(_ target: WorkoutSetTarget, at now: Date = Date()) throws -> WorkoutSetCommand {
        var value = try read()
        guard value.active == target,
              value.pauses?[target.recordID]?.epoch != target.epoch || value.pauses?[target.recordID]?.pausedAt == nil else {
            throw WorkoutCommandError(message: "训练已更新，请使用最新的完成按钮。")
        }
        if let index = value.commands.firstIndex(where: { $0.target.token == target.token }) {
            if value.commands[index].status == "failed" {
                value.commands[index].status = "pending"; value.commands[index].failure = nil; try write(value)
            }
            return value.commands[index]
        }
        let command = WorkoutSetCommand(id: UUID().uuidString, target: target, requestedAt: now)
        value.recordInteraction(recordID: target.recordID, epoch: target.epoch, at: now)
        // Never prune an uncommitted request.
        let pending = value.commands.filter { ["pending", "failed"].contains($0.status) }
        let history = value.commands.filter { !["pending", "failed"].contains($0.status) }.suffix(64)
        value.commands = Array(history) + pending + [command]; try write(value); return command
    }
    func pending(recordID: String? = nil) throws -> [WorkoutSetCommand] {
        try read().commands.filter { ["pending", "failed"].contains($0.status) && (recordID == nil || $0.target.recordID == recordID) }
    }
    func prepare(id: String, rest: WorkoutRestReceipt?, workoutDigest: String? = nil) throws {
        var value = try read()
        guard let i = value.commands.firstIndex(where: { $0.id == id }) else { throw WorkoutCommandError(message: "记录请求不存在，请重新打开训练。") }
        value.commands[i].prepared = true; value.commands[i].rest = rest; value.commands[i].workoutDigest = workoutDigest; try write(value)
    }
    func applied(id: String) throws {
        var value = try read()
        guard let i = value.commands.firstIndex(where: { $0.id == id }), !["applied", "cancelled"].contains(value.commands[i].status) else { return }
        value.commands[i].status = "applied"; value.commands[i].failure = nil
        let command = value.commands[i], recordID = command.target.recordID
        // A delayed acknowledgement cannot restore a rest that the user already skipped or superseded.
        if command.requestedAt >= (value.restChanges?[recordID] ?? .distantPast) {
            value.rests[recordID] = command.rest
            var changes = value.restChanges ?? [:]; changes[recordID] = command.requestedAt; value.restChanges = changes
        }
        try write(value)
    }
    func failed(id: String, message: String) throws {
        var value = try read()
        guard let i = value.commands.firstIndex(where: { $0.id == id }) else { return }
        value.commands[i].status = "failed"; value.commands[i].failure = message; try write(value)
    }
    func rest(recordID: String, now: Date = Date()) throws -> WorkoutRestReceipt? {
        guard let rest = try read().rests[recordID], now.timeIntervalSince(rest.endsAt) < 900 else { return nil }
        return rest
    }
    func setRest(_ rest: WorkoutRestReceipt?, recordID: String, interaction: WorkoutInteractionReceipt? = nil) throws {
        var value = try read()
        guard value.rests[recordID] != rest || interaction != nil else { return }
        value.rests[recordID] = rest
        var changes = value.restChanges ?? [:]; changes[recordID] = Date(); value.restChanges = changes
        if let interaction { value.recordInteraction(recordID: recordID, epoch: interaction.epoch, at: interaction.at) }
        try write(value)
    }
    func interaction(recordID: String, epoch: String) throws -> Date? {
        let receipt = try read().interactions?[recordID]
        return receipt?.epoch == epoch ? receipt?.at : nil
    }
    func touch(recordID: String, epoch: String, at date: Date = Date()) throws {
        var value = try read()
        value.recordInteraction(recordID: recordID, epoch: epoch, at: date)
        try write(value)
    }
    func reset() throws { try write(Contents()) }
}

private extension WorkoutCommandJournal.Contents {
    mutating func clearCommandsAndRest(recordID: String, at now: Date) {
        if active?.recordID == recordID { active = nil }
        for index in commands.indices where commands[index].target.recordID == recordID && ["pending", "failed"].contains(commands[index].status) {
            commands[index].status = "cancelled"
        }
        rests[recordID] = nil
        var changes = restChanges ?? [:]
        changes[recordID] = max(changes[recordID] ?? now, now)
        restChanges = changes
    }

    mutating func recordInteraction(recordID: String, epoch: String, at date: Date) {
        var entries = interactions ?? [:]
        if let old = entries[recordID], old.epoch == epoch, old.at <= Date(), old.at >= date { return }
        entries[recordID] = .init(epoch: epoch, at: date); interactions = entries
    }
}

/// 训练中的实时活动：锁屏与灵动岛显示当前动作、组数与组间休息倒计时。App 与小组件扩展共用。
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var exercise: String
        var detail: String
        var completedSets: Int
        var totalSets: Int
        var startedAt: Date
        var restEndsAt: Date?
        var restTotal: TimeInterval = 0
        /// 当前要做的组号（在本动作内），用于灵动岛上的「完成第 N 组」；没有待完成组时为 nil。
        var nextSetNumber: Int? = nil
        var nextExerciseID: String? = nil
        var nextSetID: String? = nil
        var completionEpoch: String? = nil
        var completionTarget: WorkoutSetTarget? = nil
        var completionStatus: String? = nil
        var completionFailure: String? = nil
        var restID: String? = nil
        var restBetweenExercises: Bool? = nil
        var lastInteractionAt: Date? = nil
        var inactivityDeadline: Date? = nil
        var heartRate: Int? = nil
        var heartRateAt: Date? = nil
        var pausedElapsed: TimeInterval? = nil
        var staleDate: Date? {
            [restEndsAt.flatMap { $0 > Date() ? $0 : nil }, heartRateAt?.addingTimeInterval(30), inactivityDeadline].compactMap { $0 }.min()
        }
        var inactive: Bool { inactivityDeadline.map { $0 <= Date() } ?? false }
        var resting: Bool { !inactive && (restEndsAt.map { $0 > Date() } ?? false) }
        var restStartedAt: Date? { restEndsAt.map { $0.addingTimeInterval(-restTotal) } }
    }
    var title: String
    var recordID: String? = nil
}

extension Notification.Name {
    /// 灵动岛或锁屏上调整了休息；userInfo["endsAt"] 为新结束时间，缺省表示跳过。
    static let bojiRestChanged = Notification.Name("bojiRestChanged")
    /// 灵动岛或锁屏的带编号完成请求已入队；由本机保存后确认。
    static let bojiCompleteSet = Notification.Name("bojiCompleteSet")
    /// 灵动岛或锁屏切换了暂停/继续状态。
    static let bojiPauseChanged = Notification.Name("bojiPauseChanged")
    /// 灵动岛或锁屏请求结束本次训练。
    static let bojiFinishWorkout = Notification.Name("bojiFinishWorkout")
}

@MainActor enum WorkoutLiveActivity {
    typealias State = WorkoutActivityAttributes.ContentState
    private static let log = Logger(subsystem: "com.jakksey.boji.fitness", category: "LiveActivity")
    static var current: Activity<WorkoutActivityAttributes>? {
        Activity<WorkoutActivityAttributes>.activities.first {
            $0.activityState == .active || $0.activityState == .stale
        }
    }

    /// 有状态则开始或更新实时活动；nil 表示该训练没有需要展示的计时。
    static func sync(title: String, state: State?, recordID: String? = nil) async {
        guard var state else { await end(recordID: recordID); return }
        if let activity = current, activity.attributes.recordID != recordID { await endAll() }
        do {
            if let recordID, let pause = try WorkoutCommandJournal.shared.pauseState(recordID: recordID, epoch: state.completionEpoch ?? "") {
                if let pausedAt = pause.pausedAt {
                    state.pausedElapsed = pause.elapsed(from: state.startedAt, at: pausedAt)
                    state.inactivityDeadline = nil
                    state.restEndsAt = nil; state.restTotal = 0; state.restID = nil
                    state.nextSetNumber = nil; state.nextSetID = nil; state.nextExerciseID = nil
                    state.completionTarget = nil; state.completionStatus = nil; state.completionFailure = nil
                    state.detail = "已暂停 · 可直接继续或结束"
                } else {
                    state.pausedElapsed = nil
                    state.startedAt = state.startedAt.addingTimeInterval(pause.accumulatedSeconds)
                }
            } else {
                state.pausedElapsed = nil
            }
            if let recordID, let exerciseID = state.nextExerciseID, let setID = state.nextSetID {
                state.completionTarget = try WorkoutCommandJournal.shared.target(recordID: recordID, exerciseID: exerciseID, setID: setID, epoch: state.completionEpoch ?? "")
                if let command = try WorkoutCommandJournal.shared.read().commands.last(where: { $0.target == state.completionTarget }) {
                    state.completionStatus = command.status; state.completionFailure = command.failure
                }
            } else { try WorkoutCommandJournal.shared.invalidate(recordID: recordID) }
        } catch { state.completionTarget = nil; state.completionStatus = "failed"; state.completionFailure = error.localizedDescription }
        let content = ActivityContent(state: state, staleDate: state.staleDate)
        if let activity = current {
            if activity.activityState == .stale || activity.content.state != state { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                _ = try Activity.request(attributes: WorkoutActivityAttributes(title: title, recordID: recordID), content: content)
            } catch {
                log.error("Live Activity request failed: \(String(describing: error), privacy: .private)")
            }
        } else if state.resting {
            log.notice("Live Activities are disabled during rest")
        }
        RestReminder.schedule(at: state.restEndsAt, exercise: state.exercise, nextSet: state.nextSetNumber)
    }
    /// Called by the mirrored-session delegate, including while the phone is locked.
    static func updateHeartRate(_ rate: Int?, at date: Date?, recordID: String?) async {
        guard let recordID, let activity = current, activity.attributes.recordID == recordID else { return }
        var state = activity.content.state
        state.heartRate = rate; state.heartRateAt = date
        await activity.update(ActivityContent(state: state, staleDate: state.staleDate))
    }
    static func end(recordID: String?) async {
        guard let recordID else { return }
        try? WorkoutCommandJournal.shared.invalidate(recordID: recordID)
        if current?.attributes.recordID == recordID { RestReminder.schedule(at: nil, exercise: "", nextSet: nil) }
        for activity in Activity<WorkoutActivityAttributes>.activities where activity.attributes.recordID == recordID { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    static func endAll() async {
        try? WorkoutCommandJournal.shared.invalidate()
        RestReminder.schedule(at: nil, exercise: "", nextSet: nil)
        for activity in Activity<WorkoutActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    static func changeRest(recordID: String, restID: String, extendBy seconds: TimeInterval?) async throws {
        guard let activity = current, activity.attributes.recordID == recordID, activity.content.state.restID == restID, activity.content.state.pausedElapsed == nil,
              var receipt = try WorkoutCommandJournal.shared.rest(recordID: recordID), receipt.id == restID else { return }
        if let deadline = activity.content.state.inactivityDeadline, deadline <= Date() {
            NotificationCenter.default.post(name: .bojiCompleteSet, object: recordID)
            await end(recordID: recordID); return
        }
        var state = activity.content.state
        let now = Date()
        let interaction = state.completionTarget.map { WorkoutInteractionReceipt(epoch: $0.epoch, at: now) }
        if let seconds {
            receipt.adjust(by: seconds)
            try WorkoutCommandJournal.shared.setRest(receipt, recordID: recordID, interaction: interaction)
            state.restEndsAt = receipt.endsAt; state.restTotal = receipt.total
        } else {
            try WorkoutCommandJournal.shared.setRest(nil, recordID: recordID, interaction: interaction)
            state.restEndsAt = nil; state.restTotal = 0; state.restID = nil
        }
        if interaction != nil {
            state.lastInteractionAt = now; state.inactivityDeadline = now.addingTimeInterval(3600)
        }
        await activity.update(ActivityContent(state: state, staleDate: state.staleDate))
        RestReminder.schedule(at: state.restEndsAt, exercise: state.exercise, nextSet: state.nextSetNumber)
        NotificationCenter.default.post(name: .bojiRestChanged, object: recordID)
        await RestReminder.waitForScheduledChanges()
    }
    static func completeCurrentSet(target: WorkoutSetTarget) async throws {
        guard let activity = current, activity.attributes.recordID == target.recordID,
              activity.content.state.completionTarget == target, activity.content.state.pausedElapsed == nil, !activity.content.state.resting else { return }
        if let deadline = activity.content.state.inactivityDeadline, deadline <= Date() {
            NotificationCenter.default.post(name: .bojiCompleteSet, object: target.recordID)
            await end(recordID: target.recordID); return
        }
        let command = try WorkoutCommandJournal.shared.submit(target)
        guard command.status != "applied" && command.status != "cancelled" else { return }
        NotificationCenter.default.post(name: .bojiCompleteSet, object: target.recordID)
        await publishCommandStatus()
    }
    static func publishCommandStatus(failure: String? = nil, targetToken: String? = nil) async {
        guard let activity = current else { return }
        var state = activity.content.state
        if let token = state.completionTarget?.token,
           let command = try? WorkoutCommandJournal.shared.read().commands.last(where: { $0.target.token == token }) {
            state.completionStatus = command.status; state.completionFailure = command.failure
        } else { state.completionStatus = nil; state.completionFailure = nil }
        if let failure, targetToken == state.completionTarget?.token { state.completionStatus = "failed"; state.completionFailure = failure }
        await activity.update(ActivityContent(state: state, staleDate: state.staleDate))
    }

    static func setPausedFromLiveActivity(recordID: String, epoch: String, paused: Bool) async throws {
        guard let activity = current, activity.attributes.recordID == recordID else { return }
        let now = Date()
        let receipt = try WorkoutCommandJournal.shared.setPaused(paused, recordID: recordID, epoch: epoch, at: now)
        var state = activity.content.state
        if paused {
            let effectiveBase = state.startedAt.addingTimeInterval(-receipt.accumulatedSeconds)
            state.pausedElapsed = receipt.elapsed(from: effectiveBase, at: receipt.pausedAt ?? now)
            state.inactivityDeadline = nil
            state.restEndsAt = nil; state.restTotal = 0; state.restID = nil
            state.completionTarget = nil; state.completionStatus = nil; state.completionFailure = nil
            state.detail = "已暂停 · 可直接继续或结束"
        } else {
            let pausedDuration = state.pausedElapsed.map { max(0, now.timeIntervalSince(state.startedAt) - $0) } ?? 0
            state.pausedElapsed = nil
            state.startedAt = state.startedAt.addingTimeInterval(pausedDuration)
            state.lastInteractionAt = now
            state.inactivityDeadline = now.addingTimeInterval(3600)
            state.detail = "已继续训练"
        }
        await activity.update(ActivityContent(state: state, staleDate: state.staleDate))
        RestReminder.schedule(at: state.restEndsAt, exercise: state.exercise, nextSet: state.nextSetNumber)
        NotificationCenter.default.post(name: .bojiPauseChanged, object: recordID)
        await RestReminder.waitForScheduledChanges()
    }

    static func finishFromLiveActivity(recordID: String, epoch: String) async throws {
        guard let activity = current, activity.attributes.recordID == recordID else { return }
        try WorkoutCommandJournal.shared.requestFinish(recordID: recordID, epoch: epoch)
        NotificationCenter.default.post(name: .bojiFinishWorkout, object: recordID)
        await end(recordID: recordID)
    }

}

/// 休息结束的本地提醒：默认打开，锁屏或在其他 App 时弹出横幅并响铃；App 在前台时由训练页自己提示。
enum RestReminder {
    static let enabledKey = "bojiRestAlerts"
    private static let id = "boji.rest.end"
    static var enabled: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: enabledKey) == nil || defaults.bool(forKey: enabledKey)
    }
    /// 首次休息静默开通通知，完整通知权限由设置中的操作发起。
    static func requestPermissionIfNeeded() async {
        guard enabled else { return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .provisional])
    }
    // Notification cancellation can synchronously wait on the system service.
    // Serialize changes to the shared reminder ID without stalling the workout UI.
    private static let queue = DispatchQueue(label: "boji.rest.notifications", qos: .userInitiated)
    static func schedule(at date: Date?, exercise: String, nextSet: Int?) {
        queue.async { replaceReminder(at: date, exercise: exercise, nextSet: nextSet) }
    }
    static func waitForScheduledChanges() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }
    private static func replaceReminder(at date: Date?, exercise: String, nextSet: Int?) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard enabled, let date, date.timeIntervalSinceNow > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "建议休息时间到"
        let set = nextSet.map { "第 \($0) 组" } ?? "下一组"
        content.body = exercise.isEmpty ? "准备好就开始" + set + "。" : "准备好就开始" + set + "：\(exercise)"
        content.sound = .default
        // 个人开发团队不支持「时效性通知」权限，这里用普通提醒级别：仍会弹横幅、响铃。
        content.interruptionLevel = .active
        let remaining = date.timeIntervalSinceNow
        guard remaining > 1 else { return }
        center.add(UNNotificationRequest(identifier: id, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)))
    }
}

struct ExtendRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "休息加 30 秒"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "休息") var restID: String
    init() {}
    init(recordID: String, restID: String) { self.recordID = recordID; self.restID = restID }
    func perform() async throws -> some IntentResult { try await WorkoutLiveActivity.changeRest(recordID: recordID, restID: restID, extendBy: 30); return .result() }
}
struct CompleteSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "完成这一组"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "动作") var exerciseID: String
    @Parameter(title: "组") var setID: String
    @Parameter(title: "训练阶段") var epoch: String
    @Parameter(title: "请求") var token: String
    init() {}
    init(target: WorkoutSetTarget) { recordID = target.recordID; exerciseID = target.exerciseID; setID = target.setID; epoch = target.epoch; token = target.token }
    func perform() async throws -> some IntentResult {
        try await WorkoutLiveActivity.completeCurrentSet(target: .init(recordID: recordID, exerciseID: exerciseID, setID: setID, epoch: epoch, token: token))
        return .result()
    }
}
struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "跳过休息"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "休息") var restID: String
    init() {}
    init(recordID: String, restID: String) { self.recordID = recordID; self.restID = restID }
    func perform() async throws -> some IntentResult { try await WorkoutLiveActivity.changeRest(recordID: recordID, restID: restID, extendBy: nil); return .result() }
}
struct ReduceRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "减少休息 30 秒"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "休息") var restID: String
    init() {}
    init(recordID: String, restID: String) { self.recordID = recordID; self.restID = restID }
    func perform() async throws -> some IntentResult { try await WorkoutLiveActivity.changeRest(recordID: recordID, restID: restID, extendBy: -30); return .result() }
}
struct PauseWorkoutIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "暂停训练"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "训练阶段") var epoch: String
    init() {}
    init(recordID: String, epoch: String) { self.recordID = recordID; self.epoch = epoch }
    func perform() async throws -> some IntentResult {
        try await WorkoutLiveActivity.setPausedFromLiveActivity(recordID: recordID, epoch: epoch, paused: true)
        return .result()
    }
}
struct ResumeWorkoutIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "继续训练"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "训练阶段") var epoch: String
    init() {}
    init(recordID: String, epoch: String) { self.recordID = recordID; self.epoch = epoch }
    func perform() async throws -> some IntentResult {
        try await WorkoutLiveActivity.setPausedFromLiveActivity(recordID: recordID, epoch: epoch, paused: false)
        return .result()
    }
}
struct FinishWorkoutIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "结束训练"
    @Parameter(title: "训练") var recordID: String
    @Parameter(title: "训练阶段") var epoch: String
    init() {}
    init(recordID: String, epoch: String) { self.recordID = recordID; self.epoch = epoch }
    func perform() async throws -> some IntentResult {
        try await WorkoutLiveActivity.finishFromLiveActivity(recordID: recordID, epoch: epoch)
        await RestReminder.waitForScheduledChanges()
        return .result()
    }
}
