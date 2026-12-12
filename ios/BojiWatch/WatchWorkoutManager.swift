import Foundation
import HealthKit
import Observation
import WatchConnectivity

@MainActor @Observable final class WatchWorkoutManager: NSObject {
    static let shared = WatchWorkoutManager()
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var streaming: Task<Void, Never>?
    private var starting = false
    private var reconnecting = false
    private var mirrored = false
    private var lastMirrorAttempt = Date.distantPast
    private(set) var finishing = false
    private(set) var context: WatchWorkoutContext?
    private(set) var startedAt: Date?
    private(set) var endedAt: Date?
    private(set) var heartRate: Int?
    private(set) var heartRateAt: Date?
    private var energy: Double?
    var status: String?
    private(set) var pendingContext: WatchWorkoutContext?
    override init() {
        super.init()
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }
    func retryConnection() async {
        guard !reconnecting, !starting else { return }
        reconnecting = true; defer { reconnecting = false }
        if session != nil {
            status = "正在重新连接 iPhone…"
            do { try await session?.startMirroringToCompanionDevice(); mirrored = true }
            catch { status = "连接失败：" + error.localizedDescription; mirrored = false }
            startStreaming()
        } else if let pendingContext, !pendingContext.finishRequested, Date().timeIntervalSince(pendingContext.startedAt) < 12 * 3600 {
            let configuration = HKWorkoutConfiguration()
            await start(configuration: configuration)
        } else { status = "请先在 iPhone 打开正在进行的训练，再点连接手表。" }
    }
    private func publishFailure(_ detail: String) {
        status = detail
        UserDefaults.standard.set(detail, forKey: "bojiWatchLastFailure")
        let message = WatchWorkoutMessage(at: Date(), event: "failed", recordID: context?.recordID ?? pendingContext?.recordID, detail: detail)
        Task { await send(message) }
    }
    private func acceptContext(_ incoming: WatchWorkoutContext) {
        guard WatchWorkoutWire.acceptsContext(incoming, current: context ?? pendingContext, running: session != nil) else { return }
        let firstLink = context == nil && session != nil
        pendingContext = incoming
        if session != nil { context = incoming }
        UserDefaults.standard.set(try? WatchWorkoutWire.encode(incoming), forKey: "bojiWatchContext")
        if incoming.finishRequested, session != nil { context = incoming; stop() }
        else if firstLink { Task { await send(WatchWorkoutMessage(at: Date(), event: "collecting", recordID: incoming.recordID)) } }
    }


    func authorize() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { publishFailure("这台手表不支持 Apple 健康。"); return false }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)],
                                                 read: [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)])
            guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
                publishFailure("请在手表健康权限中允许波吉写入体能训练，再重试连接。"); return false
            }
            status = "已就绪，请在 iPhone 开始训练。"; return true
        } catch { publishFailure("手表健康授权失败：" + error.localizedDescription); return false }
    }

    func start(configuration: HKWorkoutConfiguration) async {
        guard !starting else { return }
        if session != nil { await retryConnection(); return }
        starting = true; defer { starting = false }
        guard await authorize() else { return }
        do {
            // Always use indoor strength training for this companion workflow.
            configuration.activityType = .traditionalStrengthTraining; configuration.locationType = .indoor
            let next = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let live = next.associatedWorkoutBuilder()
            session = next; builder = live; next.delegate = self; live.delegate = self
            live.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            context = pendingContext?.finishRequested == false ? pendingContext : nil
            heartRate = nil; heartRateAt = nil; energy = nil
            endedAt = nil; finishing = false; status = nil
            if let context { UserDefaults.standard.set(try? WatchWorkoutWire.encode(context), forKey: "bojiWatchContext") }
            let start = Date(); startedAt = start
            // Collection must be ready before a remotely requested stop is handled.
            next.startActivity(with: start)
            try await live.beginCollection(at: start)
            // A temporary mirror failure must not discard a live sensor session.
            do { try await next.startMirroringToCompanionDevice(); mirrored = true }
            catch { mirrored = false; status = "手表正在采集，连接 iPhone 未完成：" + error.localizedDescription }
            await send(WatchWorkoutMessage(at: Date(), event: "collecting", recordID: context?.recordID))
            startStreaming()
        } catch {
            streaming?.cancel(); builder?.discardWorkout(); session?.end()
            session = nil; builder = nil; startedAt = nil
            publishFailure("手表未能开始采集：" + error.localizedDescription)
        }
    }

    func recover() async {
        guard session == nil else { return }
        do {
            guard let recovered = try await store.recoverActiveWorkoutSession() else { return }
            session = recovered; builder = recovered.associatedWorkoutBuilder()
            recovered.delegate = self; builder?.delegate = self; startedAt = recovered.startDate
            if let data = UserDefaults.standard.data(forKey: "bojiWatchContext") {
                context = try? WatchWorkoutWire.decode(WatchWorkoutContext.self, from: data)
            }
            do { try await recovered.startMirroringToCompanionDevice(); mirrored = true } catch { mirrored = false }
            if recovered.state == .stopped || recovered.state == .ended { await finish(at: recovered.endDate ?? Date()) }
            else { startStreaming() }
        } catch { status = "训练恢复失败，请检查健康中的记录。" }
    }

    private func startStreaming() {
        streaming?.cancel()
        streaming = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.mirrored, !self.reconnecting, Date().timeIntervalSince(self.lastMirrorAttempt) >= 10, let session = self.session {
                    self.lastMirrorAttempt = Date()
                    do { try await session.startMirroringToCompanionDevice(); self.mirrored = true } catch { }
                }
                await self.send(WatchWorkoutMessage(hr: self.heartRateAt == nil ? nil : self.heartRate, kcal: self.energy, at: self.heartRateAt ?? Date(),
                                                    recordID: self.context?.recordID))
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }
    private func send(_ message: WatchWorkoutMessage) async {
        guard let data = try? WatchWorkoutWire.encode(message) else { return }
        if WCSession.default.activationState == .activated, WCSession.default.isReachable {
            WCSession.default.sendMessage(["bojiWatchMessage": data], replyHandler: nil, errorHandler: nil)
        }
        if let session {
            do { try await session.sendToRemoteWorkoutSession(data: data) }
            catch { mirrored = false; status = "手表继续采集，iPhone 连接已中断，可重试连接。" }
        }
    }
    func stop() { session?.stopActivity(with: context?.endedAt ?? Date()) }

    private func finish(at observedDate: Date) async {
        guard !finishing, let session, let builder else { return }
        let date = min(observedDate, max(session.startDate ?? observedDate, context?.endedAt ?? observedDate))
        finishing = true; endedAt = date; streaming?.cancel(); status = "正在保存到 Apple 健康…"
        await send(WatchWorkoutMessage(at: date, event: "ended", recordID: context?.recordID))
        do {
            // This companion flow must obtain the record link before saving. A lost
            // context must not leave an unlinked second workout in Apple Health.
            let deadline = Date().addingTimeInterval(5)
            while context == nil && Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
            if context == nil || context?.discard == true {
                builder.discardWorkout(); status = "训练已结束，请在 iPhone 查看记录。"
            } else {
                var metadata: [String: Any] = [HKMetadataKeyWorkoutBrandName: "波吉"]
                if let id = context?.recordID { metadata[HKMetadataKeyExternalUUID] = id }
                try await builder.addMetadata(metadata)
                try await builder.endCollection(at: date)
                // SDK contract: no error + nil means saved, but the locked device
                // cannot return the sample. ExternalUUID still supports later lookup.
                let workout = try await builder.finishWorkout()
                await send(WatchWorkoutMessage(at: date, event: "saved", recordID: context?.recordID, workoutID: workout?.uuid.uuidString))
                status = workout == nil ? "已保存，解锁后可在健康中查看。" : "已保存到 Apple 健康。"
            }
        } catch {
            await send(WatchWorkoutMessage(at: date, event: "saveFailed", recordID: context?.recordID))
            status = "健康保存未完成，请检查健康中的记录。"
        }
        // End only after finishWorkout; end() tears down the mirroring channel.
        session.end(); self.session = nil; self.builder = nil; finishing = false
    }
}

extension WatchWorkoutManager: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                   from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            if toState == .stopped || toState == .ended { await self.finish(at: date) }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            await self.finish(at: Date())
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            for item in data {
                guard let incoming = try? WatchWorkoutWire.decode(WatchWorkoutContext.self, from: item),
                      self.context == nil || self.context?.recordID == incoming.recordID else { continue }
                self.acceptContext(incoming)
            }
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            self.mirrored = false
        }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        Task { @MainActor in
            guard self.builder === workoutBuilder else { return }
            if collectedTypes.contains(HKQuantityType(.heartRate)), let stats = workoutBuilder.statistics(for: HKQuantityType(.heartRate)),
               let rate = stats.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())), rate.isFinite {
                self.heartRate = Int(rate.rounded()); self.heartRateAt = stats.mostRecentQuantityDateInterval()?.end
            }
            if collectedTypes.contains(HKQuantityType(.activeEnergyBurned)) {
                self.energy = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            }
        }
    }
}

extension WatchWorkoutManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext["bojiWorkoutContext"] as? Data
        Task { @MainActor in
            if let data, let value = try? WatchWorkoutWire.decode(WatchWorkoutContext.self, from: data) { self.acceptContext(value) }
            if let error { self.publishFailure("手表通信失败：" + error.localizedDescription) }
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receiveContext(applicationContext)
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receiveContext(message) }
    nonisolated private func receiveContext(_ message: [String: Any]) {
        guard let data = message["bojiWorkoutContext"] as? Data else { return }
        Task { @MainActor in
            if let value = try? WatchWorkoutWire.decode(WatchWorkoutContext.self, from: data) { self.acceptContext(value) }
        }
    }
}
