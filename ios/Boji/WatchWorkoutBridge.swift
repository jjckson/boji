import Foundation
import HealthKit
import Observation
import WatchConnectivity

/// Owns the mirrored session even while the editor is off screen. Only local
/// UserDefaults stores the link between a record and the watch-owned workout.
@MainActor @Observable final class WatchWorkoutBridge: NSObject {
    static let shared = WatchWorkoutBridge()
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var launching = false
    private var retrying = false
    private var restObserver: NSObjectProtocol?
    private var staleTask: Task<Void, Never>?
    private var gate = HeartRateUpdateGate()
    private var connectionTimeout: Task<Void, Never>?
    private(set) var report: WatchLinkReport? = UserDefaults.standard.data(forKey: "bojiWatchLinkReport").flatMap { try? WatchWorkoutWire.decode(WatchLinkReport.self, from: $0) }
    private func report(_ state: String, _ detail: String) {
        guard let context else { return }
        report = WatchLinkReport(recordID: context.recordID, state: state, detail: detail, sampleAt: heartRateAt)
        UserDefaults.standard.set(try? WatchWorkoutWire.encode(report), forKey: "bojiWatchLinkReport")
    }
    func retry(_ next: WatchWorkoutContext) async {
        guard !launching, !retrying, !next.finishRequested else { return }
        retrying = true; defer { retrying = false }
        if !HealthBridge.shared.enabled || !HealthBridge.shared.canWriteWorkouts {
            guard await HealthBridge.shared.requestAuthorization(), HealthBridge.shared.canWriteWorkouts else {
                context = next; report("failed", "请在 iPhone 健康权限中允许波吉写入体能训练，再重试。")
                return
            }
            HealthBridge.shared.enabled = true
        }
        if let session, context?.recordID == next.recordID {
            report("waiting", "正在重新连接手表，等待新的心率…")
            context = next; persistContext(); await sendContext()
            _ = session
            armTimeout()
        } else { await start(next) }
    }
    private func armTimeout() {
        connectionTimeout?.cancel()
        let id = context?.recordID
        connectionTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, self.context?.recordID == id, self.context?.finishRequested == false,
                  self.rate(for: id, now: Date()) == nil else { return }
            self.report("failed", self.connected ? "手表已连接，但未收到新心率。请佩戴并解锁手表，检查手表健康权限后重试。" : "未收到手表响应。请打开手表上的波吉、确认健康授权并重试。")
        }
    }

    private(set) var context: WatchWorkoutContext?
    private(set) var heartRate: Int?
    private(set) var heartRateAt: Date?
    private(set) var activityHeartRate: Int?
    private(set) var activityHeartRateAt: Date?
    private(set) var watchEnded = false
    private(set) var connected = false
    private static let contextKey = "bojiMirroredWorkoutContext"
    private static let managedKey = "bojiWatchManagedWorkouts"
    private static let savedKey = "bojiWatchSavedWorkoutIDs"
    private static let endedKey = "bojiWatchEndedRecordID"

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.contextKey) {
            context = try? WatchWorkoutWire.decode(WatchWorkoutContext.self, from: data)
            if let context { watchEnded = UserDefaults.standard.string(forKey: Self.endedKey) == context.recordID }
        }
    }
    var mayHaveActiveWorkout: Bool {
        context.map { !watchEnded && !$0.finishRequested && Date().timeIntervalSince($0.startedAt) < 12 * 3600 } ?? false
    }
    func configure() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        store.workoutSessionMirroringStartHandler = { [weak self] mirrored in
            Task { @MainActor in self?.attach(mirrored) }
        }
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
        if session == nil, let context, !context.finishRequested, !watchEnded {
            report("disconnected", "上次手表连接尚未恢复，请重试连接。")
        }
        if restObserver == nil {
            restObserver = NotificationCenter.default.addObserver(forName: .bojiRestChanged, object: nil, queue: .main) { [weak self] note in
                let end = note.userInfo?["endsAt"] as? Date
                Task { @MainActor in
                    guard let self, self.context?.finishRequested == false else { return }
                    self.context?.restEndsAt = end; self.persistContext(); await self.sendContext()
                }
            }
        }
    }
    func manages(_ recordID: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.managedKey) ?? []).contains(recordID)
    }
    private func reserve(_ id: String, owned: Bool) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: Self.managedKey) ?? [])
        if owned { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: Self.managedKey)
    }
    func savedWorkoutID(for recordID: String) -> UUID? {
        (UserDefaults.standard.dictionary(forKey: Self.savedKey)?[recordID] as? String).flatMap(UUID.init(uuidString:))
    }
    private func persistContext() {
        UserDefaults.standard.set(context.flatMap { try? WatchWorkoutWire.encode($0) }, forKey: Self.contextKey)
    }

    func start(_ next: WatchWorkoutContext) async {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-bojiWatchHeartRateFixture") {
            context = next; connected = true; watchEnded = false
            await receive(WatchWorkoutMessage(hr: 132, at: Date().addingTimeInterval(-24), recordID: next.recordID))
            Task {
                try? await Task.sleep(for: .seconds(12))
                await receive(WatchWorkoutMessage(at: Date(), event: "ended", recordID: next.recordID))
            }
            return
        }
        #endif
        guard !launching else { return }
        if let current = context, current.recordID != next.recordID, session != nil {
            return // Do not replace a live session belonging to another record.
        }
        context = next; persistContext(); watchEnded = false
        if session != nil { await sendContext(); return }
        guard HealthBridge.shared.enabled else { report("failed", "尚未连接 Apple 健康。点连接手表完成授权。" ); return }
        guard HealthBridge.shared.canWriteWorkouts else { report("failed", "iPhone 尚未允许写入体能训练，请重新授权。"); return }
        guard WCSession.isSupported() else { report("failed", "此设备不支持 Apple Watch 连接。"); return }
        launching = true; defer { launching = false }
        report("connecting", "正在连接 Apple Watch…")
        WCSession.default.activate()
        for _ in 0..<50 where WCSession.default.activationState != .activated {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard context?.recordID == next.recordID, context?.finishRequested == false else { return }
        guard WCSession.default.activationState == .activated else { report("failed", "手表通信尚未就绪，请稍后重试。"); return }
        guard WCSession.default.isPaired else { report("failed", "iPhone 尚未配对 Apple Watch。"); return }
        // Installation state can lag immediately after installing the companion.
        // Let HealthKit attempt the launch and surface its actual error instead.
        UserDefaults.standard.removeObject(forKey: Self.endedKey)
        heartRate = nil; heartRateAt = nil; activityHeartRate = nil; activityHeartRateAt = nil
        gate = HeartRateUpdateGate(); staleTask?.cancel()
        await sendContext()
        armTimeout()
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining; configuration.locationType = .indoor
        do { try await store.startWatchApp(toHandle: configuration) }
        catch {
            if session == nil, context?.recordID == next.recordID {
                // Launch failed before a mirrored session existed; local health saving remains available.
                connectionTimeout?.cancel()
                report("failed", "无法启动手表训练：" + error.localizedDescription)
            }
        }
    }
    private func attach(_ mirrored: HKWorkoutSession) {
        // HealthKit supplies a new mirrored object after reconnection; replace the old delegate.
        session?.delegate = nil
        // Accept only a session requested for a local record. Never bind to whichever
        // editor happens to be visible, including after an app restart.
        guard let context, WatchWorkoutWire.acceptsMirror(start: mirrored.startDate ?? Date(), context: context) else {
            mirrored.stopActivity(with: Date()); return
        }
        session = mirrored; mirrored.delegate = self; connected = true
        report("waiting", "手表已连接，等待心率…"); armTimeout()
        // A late mirroring callback can arrive after the phone completed its fallback save.
        // Tell the watch to discard in that case; don't create two HealthKit workouts.
        self.context?.discard = context.discard || !HealthBridge.shared.enabled || HealthBridge.shared.ownsLocalWrite(context.recordID)
        reserve(context.recordID, owned: self.context?.discard != true)
        persistContext()
        Task {
            // A mirrored session can wake a terminated phone app in the background.
            // Rebuild a live activity from local context within the launch window.
            if !context.finishRequested, context.totalSets > 0, WorkoutLiveActivity.current == nil {
                let state = WorkoutLiveActivity.State(exercise: context.exercise, detail: context.setNumber.map { "第 \($0) 组" } ?? "训练中",
                    completedSets: context.completedSets, totalSets: context.totalSets, startedAt: context.startedAt,
                    restEndsAt: context.restEndsAt, nextSetNumber: context.setNumber)
                await WorkoutLiveActivity.sync(title: context.title, state: state, recordID: context.recordID)
            }
            await sendContext()
        }
    }
    func updateContext(_ next: WatchWorkoutContext) async {
        guard context?.recordID == next.recordID else { return }
        var updated = next
        updated.finishRequested = context?.finishRequested ?? false
        updated.discard = context?.discard ?? false
        updated.endedAt = context?.endedAt
        guard updated != context else { return }
        context = updated; persistContext(); await sendContext()
    }
    private func sendContext() async {
        guard let context, let data = try? WatchWorkoutWire.encode(context) else { return }
        if WCSession.default.activationState == .activated {
            do { try WCSession.default.updateApplicationContext(["bojiWorkoutContext": data]) }
            catch { if session == nil { report("failed", "训练状态未能传给手表：" + error.localizedDescription) } }
            if WCSession.default.isReachable { WCSession.default.sendMessage(["bojiWorkoutContext": data], replyHandler: nil, errorHandler: nil) }
        }
        if let session {
            do { try await session.sendToRemoteWorkoutSession(data: data) }
            catch { report("disconnected", "手表传输中断：" + error.localizedDescription) }
            if context.finishRequested { session.stopActivity(with: context.endedAt ?? Date()) }
        }
    }
    func disableHealthIntegration() {
        guard context != nil else { return }
        context?.discard = true; context?.finishRequested = true; persistContext()
        clearHeartRate()
        Task { await sendContext() }
    }
    func finish(recordID: String, at endedAt: Date? = nil) async {
        // Allow a start task already scheduled by the editor to establish its context.
        let launchDeadline = Date().addingTimeInterval(3)
        while launching && context?.recordID != recordID && Date() < launchDeadline { try? await Task.sleep(for: .milliseconds(100)) }
        guard context?.recordID == recordID else { return }
        let finishTime = endedAt.map { min(Date(), max(context?.startedAt ?? $0, $0)) }
        connectionTimeout?.cancel()
        context?.finishRequested = true
        context?.endedAt = finishTime
        report("ended", "训练已结束")
        persistContext()
        await sendContext()
        // Give a launched watch time to return its session. If it never does, the
        // phone can save normally; any later callback is explicitly discarded above.
        let deadline = Date().addingTimeInterval(10)
        while session == nil && context?.recordID == recordID && !watchEnded && !manages(recordID) && Date() < deadline { try? await Task.sleep(for: .milliseconds(200)) }
        session?.stopActivity(with: context?.endedAt ?? Date())
        clearHeartRate()
    }
    func rate(for recordID: String?, now: Date) -> Int? {
        guard context?.recordID == recordID, !watchEnded, context?.finishRequested != true else { return nil }
        return WatchWorkoutWire.freshHeartRate(heartRate, at: heartRateAt, now: now)
    }
    func showsWatch(for recordID: String?) -> Bool {
        guard let recordID, context?.recordID == recordID else { return false }
        return connected || watchEnded || manages(recordID)
    }
    private func markWatchEnded() {
        guard context?.finishRequested != true else { return }
        connectionTimeout?.cancel()
        watchEnded = true
        report("ended", "手表训练已结束")
        UserDefaults.standard.set(context?.recordID, forKey: Self.endedKey)
    }
    private func clearHeartRate() {
        staleTask?.cancel(); heartRate = nil
        _ = gate.accept(nil, now: Date())
        activityHeartRate = nil
        let lastSample = activityHeartRateAt
        let id = context?.recordID
        Task { await WorkoutLiveActivity.updateHeartRate(nil, at: lastSample, recordID: id) }
    }
    private func receive(_ message: WatchWorkoutMessage) async {
        guard let context, message.recordID == nil || message.recordID == context.recordID else { return }
        if let id = message.recordID, id != context.recordID { return }
        if message.event == "failed", !context.finishRequested {
            connectionTimeout?.cancel(); report("failed", message.detail ?? "手表启动失败，请打开手表检查健康权限。")
            return
        }
        if message.event == "collecting", !context.finishRequested {
            connected = true; reserve(context.recordID, owned: true)
            report("waiting", "手表正在采集，等待心率…")
        }
        if message.event == "saved", let id = message.workoutID, UUID(uuidString: id) != nil {
            var ids = UserDefaults.standard.dictionary(forKey: Self.savedKey) as? [String: String] ?? [:]
            ids[context.recordID] = id; UserDefaults.standard.set(ids, forKey: Self.savedKey)
        }
        if message.event == "saved" { NotificationCenter.default.post(name: .bojiWatchWorkoutSaved, object: nil) }
        if let event = message.event, ["ended", "saved", "saveFailed"].contains(event) {
            markWatchEnded()
            clearHeartRate(); return
        }
        if message.recordID == nil { await sendContext() }
        guard !context.finishRequested, !watchEnded,
              let rate = WatchWorkoutWire.freshHeartRate(message.hr, at: message.at),
              heartRateAt.map({ message.at >= $0 }) ?? true else { return }
        connectionTimeout?.cancel()
        connected = true; reserve(context.recordID, owned: true)
        heartRate = rate; heartRateAt = message.at
        report("collecting", "心率采集中")
        if gate.accept(rate, now: Date()) {
            activityHeartRate = rate; activityHeartRateAt = message.at
            await WorkoutLiveActivity.updateHeartRate(rate, at: message.at, recordID: context.recordID)
        }
        staleTask?.cancel()
        staleTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, message.at.addingTimeInterval(30).timeIntervalSinceNow))) } catch { return }
            self?.clearHeartRate()
            if self?.context?.finishRequested == false { self?.report("stale", "心率超过 30 秒未更新，请检查佩戴和连接后重试。") }
        }
    }
}

extension Notification.Name { static let bojiWatchWorkoutSaved = Notification.Name("bojiWatchWorkoutSaved") }

extension WatchWorkoutBridge: HKWorkoutSessionDelegate, WCSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                   from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            if toState == .stopped || toState == .ended {
                self.markWatchEnded()
                self.clearHeartRate()
            }
            if toState == .ended { self.session = nil; self.connected = false }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            self.session = nil; self.connected = false; self.clearHeartRate()
            self.report("failed", "手表训练出错：" + error.localizedDescription)
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            for item in data {
                if let message = try? WatchWorkoutWire.decode(WatchWorkoutMessage.self, from: item) { await self.receive(message) }
            }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            self.session = nil; self.connected = false; self.clearHeartRate()
            self.report("disconnected", "手表已断开，请保持手机与手表靠近后重试。")
        }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in if let error { self.report("failed", "手表通信失败：" + error.localizedDescription) } }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message["bojiWatchMessage"] as? Data else { return }
        Task { @MainActor in
            guard let value = try? WatchWorkoutWire.decode(WatchWorkoutMessage.self, from: data),
                  let id = value.recordID, id == self.context?.recordID else { return }
            await self.receive(value)
        }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
