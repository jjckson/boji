import Foundation
import Observation
import SwiftData

@MainActor @Observable final class AppStore {
    let context: ModelContext
    var programDrafts: [TrainingProgramDraft] = []
    var pending: [PendingMutation] = []
    var attachments: [LocalAttachment] = []
    var tasks: [AgentTask] = []
    var changes: [Change] = []
    let inbox = CollaborationInbox()
    var credentials: Credentials? {
        didSet {
            identityRequest?.cancel()
            identityRequest = nil
            identityUnavailable = false
            verifiedOwner = nil
            inbox.bind(credentials?.id)
        }
    }
    // Never authorize uploads with an identity restored from defaults or a pairing token alone.
    @ObservationIgnored var identityRequest: Task<Void, Error>?
    var identityUnavailable = false
    var verifiedOwner: String?
    // A locally matched email session may show a pending state, never grant API access.
    var restoringAccount: Bool {
        guard !isAccountLoggedIn, let owner = credentials?.loginAccountID, !owner.isEmpty,
              owner == accountIdentity?.accountID, owner == UserDefaults.standard.string(forKey: "bojiRetainedAccountID")
        else { return false }
        return accountIdentity?.email?.isEmpty == false
    }
    var accountIdentity: AccountIdentity?
    var serviceStatus: ServiceStatus?
    var syncBusy = false
    var signingOut = false
    private var syncAgain = false
    var lastSync: Date?
    var connectionMessage = ""
    var receiptMessage = "手机保存回执尚未确认"
    var pairingInvitation: PairingInvitation?
    private var receiptClientID: String?
    private var receiptSupported = false
    private var pairingBusy = false
    var notice: String?
    /// Agent 正在请求连接、等手机确认账户与授权的请求；有内容时全局弹出确认。
    var agentApprovals: [AgentApproval] = []
    /// Agent 对进行中训练发起的修改提案；由用户在训练页内一键点勾确认并自动与本机进度合并上传。
    var workoutProposals: [WorkoutProposal] = []
    var agentProfileRevision = 0
    var agentInvitationPresented = false
    @ObservationIgnored var agentApprovalRefreshBusy = false
    @ObservationIgnored var agentApprovalRevision = 0
    /// 本次打开 App 里点过「稍后」的请求，不再自动弹出。
    var deferredApprovals: Set<String> = []
    var showWelcome = false
    var selectedTab = 1
    var recordFilter = "workout"
    /// 每次加一，「我的」页滚到记录部分。
    var recordsFocus = 0
    func showRecords(_ kind: String) { recordFilter = kind; selectedTab = 4; recordsFocus += 1 }
    @ObservationIgnored var workoutCommandHandler: (id: String, handle: () -> Void)?
    @ObservationIgnored var workoutInactivityHandler: (id: String, handle: (Date) -> Void)?
    @ObservationIgnored var processingWorkoutCommands = false
    #if DEBUG
    @ObservationIgnored var failNextWorkoutCommandSave = ProcessInfo.processInfo.arguments.contains("-bojiFailNextLiveCompletion")
    #endif
    @ObservationIgnored private var workoutCommandObserver: NSObjectProtocol?
    private var cursor: Int
    private let taskCache: URL

    init(context: ModelContext) {
        self.context = context
        credentials = AppKeychain.read()
        if let data = UserDefaults.standard.data(forKey: "bojiAccountIdentity") { accountIdentity = try? JSONDecoder().decode(AccountIdentity.self, from: data) }
        cursor = UserDefaults.standard.integer(forKey: "syncCursor")
        taskCache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("boji-tasks.json")
        if let data = try? Data(contentsOf: taskCache), let cached = try? JSONDecoder().decode([AgentTask].self, from: data) { tasks = cached }
        reload()
        workoutCommandObserver = NotificationCenter.default.addObserver(forName: .bojiCompleteSet, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.processWorkoutCommands(); self?.finishInactiveWorkouts() }
        }
    }
    deinit { if let workoutCommandObserver { NotificationCenter.default.removeObserver(workoutCommandObserver) } }
    var isAccountLoggedIn: Bool {
        credentials != nil && verifiedOwner != nil && verifiedOwner == accountIdentity?.accountID &&
        !(accountIdentity?.email?.isEmpty ?? true)
    }
    var api: API? { isAccountLoggedIn ? credentials.map { API(credentials: $0) } : nil }
    var conflicts: [LocalRecord] { records.filter { $0.conflict != nil } }
    var profile: Profile { record("profile")?.decoded(Profile.self) ?? Profile() }
    var activePlans: [LocalRecord] { visible("page").filter { $0.decoded(Page.self)?.active == true } }
    var syncLabel: String {
        if !conflicts.isEmpty { return "有 \(conflicts.count) 条修改需要合并" }
        if !isAccountLoggedIn {
            return pending.isEmpty ? "记录保存在这台 iPhone" : "已保存本机 · \(pending.count) 条修改待登录后同步"
        }
        if syncBusy { return "正在同步记录" }
        if !pending.isEmpty { return "已保存本机 · \(pending.count) 条修改尚未同步" }
        if !connectionMessage.isEmpty { return "连接中断 · 本地记录可用" }
        return lastSync == nil ? "已配对 · 尚未完成首次同步" : "记录已同步"
    }
    private(set) var recordIndex = AppStoreRecordIndex()
    var records: [LocalRecord] { recordIndex.records }
    var recordsRevision: UUID { recordIndex.revision }
    var analyticsEntries: [TrainingAnalytics.Entry] { recordIndex.entries }

    func reload() {
        do {
            programDrafts = try context.fetch(FetchDescriptor<TrainingProgramDraft>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
            let records = try context.fetch(FetchDescriptor<LocalRecord>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
            recordIndex = AppStoreRecordIndex(records)
            pending = try context.fetch(FetchDescriptor<PendingMutation>(sortBy: [SortDescriptor(\.createdAt)]))
            attachments = try context.fetch(FetchDescriptor<LocalAttachment>())
        } catch { notice = "无法读取本地记录：\(error.localizedDescription)" }
    }
    func visible(_ kind: String) -> [LocalRecord] { recordIndex.visibleByKind[kind] ?? [] }
    func record(_ id: String) -> LocalRecord? { recordIndex.byID[id] }
    var todayMeals: [(record: LocalRecord, meal: Meal, date: Date)] {
        let calendar = Calendar.current
        return recordIndex.meals.filter { calendar.isDateInToday($0.date) }
    }
    func isPending(_ id: String) -> Bool { pending.contains { $0.recordID == id } }
    func ensureUnchanged(id: String?, original: Data?) throws {
        guard let id, let original else { return }
        guard let latest = record(id), !latest.archived,
              (latest.payload == original || (try? JSONDecoder().decode(JSONValue.self, from: latest.payload)) == (try? JSONDecoder().decode(JSONValue.self, from: original))) else {
            throw APIError(message: "这条资料刚刚有了新修改。请返回并重新打开，查看最新内容后再编辑。")
        }
    }

    @discardableResult func save<T: RecordPayload>(_ payload: T, id: String? = nil, removingProgramDraft draftID: String? = nil) throws -> String {
        let id = try stageRecord(payload, id: id)
        if let draftID, let draft = programDrafts.first(where: { $0.id == draftID }) { context.delete(draft) }
        do { try context.save() } catch { context.rollback(); reload(); throw error }
        reload()
        Task { await sync() }
        return id
    }
    /// Allows the initial goal and first measurement to commit in one local transaction.
    @discardableResult func stageRecord<T: RecordPayload>(_ payload: T, id: String? = nil) throws -> String {
        let id = id ?? (T.kind == "profile" ? "profile" : newID())
        let existing = record(id)
        let value = try encodePreservingUnknownFields(payload, existing: existing)
        let bytes = try JSONEncoder().encode(value)
        guard existing?.conflict == nil else { throw APIError(message: "请先处理这条记录的修改冲突。") }
        let forRecord = pending.filter { $0.recordID == id }
        let basePayload = forRecord.first?.basePayload ?? existing?.payload
        // A rejected payload has never committed. Replace the rejected operation and its descendants with the latest edit.
        if forRecord.contains(where: { $0.failure != nil }) { forRecord.forEach { context.delete($0) }; reload() }
        let expectedVersion = pending.last(where: { $0.recordID == id }).map { $0.expectedVersion + 1 } ?? existing?.serverVersion ?? 0
        let operation = PendingMutation(recordID: id, kind: T.kind, payload: bytes, archive: false, expectedVersion: expectedVersion, basePayload: basePayload)
        context.insert(operation)
        if let existing {
            existing.payload = bytes; existing.updatedAt = isoDate(); existing.archived = false
        } else {
            context.insert(try LocalRecord(RecordEnvelope(id: id, kind: T.kind, data: value, version: 0, archived: false, createdAt: isoDate(), updatedAt: isoDate())))
        }
        return id
    }
    func saveProgramDraft(id: String, payload: Data) throws {
        if let draft = programDrafts.first(where: { $0.id == id }) {
            guard draft.payload != payload else { return }
            draft.payload = payload; draft.updatedAt = Date()
        } else { context.insert(TrainingProgramDraft(id: id, payload: payload)) }
        do { try context.save(); reload() } catch { context.rollback(); reload(); throw error }
    }
    func discardProgramDraft(id: String) throws {
        if let draft = programDrafts.first(where: { $0.id == id }) { context.delete(draft) }
        do { try context.save(); reload() } catch { context.rollback(); reload(); throw error }
    }
    func archive(_ record: LocalRecord) throws {
        guard record.conflict == nil else { throw APIError(message: "请先处理修改冲突。") }
        let expectedVersion = pending.last(where: { $0.recordID == record.id }).map { $0.expectedVersion + 1 } ?? record.serverVersion
        if expectedVersion == 0 { pending.filter { $0.recordID == record.id }.forEach { context.delete($0) }; context.delete(record) }
        else {
            context.insert(PendingMutation(recordID: record.id, kind: record.kind, payload: record.payload, archive: true, expectedVersion: expectedVersion))
            record.archived = true; record.updatedAt = isoDate()
        }
        try context.save(); reload()
        Task { await sync() }
    }
    func addPhoto(_ data: Data) throws -> String {
        let attachment = LocalAttachment(bytes: data)
        context.insert(attachment); try context.save(); reload()
        return attachment.id
    }
    func photo(_ id: String) async -> Data? {
        if let local = attachments.first(where: { $0.id == id }) { return local.bytes }
        guard let api else { return nil }
        do {
            let bytes = try await api.raw("/v1/attachments/" + id)
            if let local = attachments.first(where: { $0.id == id }) { return local.bytes }
            context.insert(LocalAttachment(id: id, bytes: bytes)); try context.save(); reload()
            return bytes
        } catch { return nil }
    }
    func pair(baseURL: String, code: String) async throws {
        guard !syncBusy && !pairingBusy else { throw APIError(message: "正在同步或配对，请稍后重试。") }
        pairingBusy = true
        defer { pairingBusy = false }
        // Switching accounts requires the current outbox to be empty, so local edits are never silently transferred.
        let validatedURL = try API.validateBaseURL(baseURL)
        #if DEBUG
        print("波吉正在配对：" + validatedURL)
        #endif
        guard credentials == nil || credentials?.baseURL == validatedURL || pending.isEmpty else {
            throw APIError(message: "请先同步本机修改，再切换服务器。")
        }
        guard inbox.pending.isEmpty else { throw APIError(message: "请先同步或取消待发送的协作请求。") }
        let newCredentials = try await API.pair(baseURL: baseURL, code: code)
        let switching = credentials != nil && credentials?.baseURL != newCredentials.baseURL
        if switching {
            try WorkoutCommandJournal.shared.reset()
            LocalBasics.clear()
            programDrafts.forEach { context.delete($0) }
            records.forEach { context.delete($0) }; attachments.forEach { context.delete($0) }
            tasks = []; changes = []; try context.save(); reload()
        }
        credentials = newCredentials; cursor = 0; UserDefaults.standard.set(0, forKey: "syncCursor")
        lastSync = nil; serviceStatus = nil; connectionMessage = ""
        receiptClientID = nil; receiptMessage = "手机保存回执尚未确认"
        #if DEBUG
        print("波吉配对已完成。")
        #endif
        pairingBusy = false
        await sync()
    }
    #if DEBUG
    /// Recovery-only reconnect: the new service must already contain an exact copy of this iPhone.
    /// Keeps every pending mutation and its request ID; never treats a new empty service as a restore.
    func reconnectRestoredWorkspace(baseURL: String, code: String) async throws {
        guard !records.isEmpty, conflicts.isEmpty, attachments.isEmpty else {
            throw APIError(message: "此恢复连接仅适用于已完整备份、无冲突和无照片附件的资料库。")
        }
        let previous = credentials
        let restored = try await API.pair(baseURL: baseURL, code: code)
        do {
            let api = API(credentials: restored)
            var remote: [String: RecordEnvelope] = [:], after = 0, more = true
            while more {
                let response = try await api.get("/v1/sync?after=\(after)", as: SyncResponse.self)
                for record in response.records { remote[record.id] = record }
                after = response.cursor; more = response.hasMore
            }
            guard remote.count == records.count, records.allSatisfy({ local in
                guard let copy = remote[local.id] else { return false }
                return copy.kind == local.kind && copy.version == local.serverVersion && copy.archived == local.archived && copy.data == local.value
            }) else { throw APIError(message: "新服务与本机备份不一致，未切换连接，也未删除待同步修改。") }
            credentials = restored; cursor = 0; UserDefaults.standard.set(0, forKey: "syncCursor")
            lastSync = nil; serviceStatus = nil; connectionMessage = ""
            await sync()
        } catch {
            if let previous { try AppKeychain.save(previous) } else { AppKeychain.remove() }
            throw error
        }
    }
    #endif
    func disconnect() {
        AppKeychain.remove(); credentials = nil; serviceStatus = nil; lastSync = nil; connectionMessage = ""; agentApprovals = []
        receiptClientID = nil; receiptMessage = "手机保存回执尚未确认"
    }
    /// 被服务端拒收的修改会一直挡住同一条记录的后续修改，自动同步不重试，避免反复提交坏数据。
    /// 资料服务升级后这些修改往往就能通过：用户手动「立即同步」或断开前清除失败标记，再试一次。
    func retryFailedUploads() {
        let failed = pending.filter { $0.failure != nil }
        guard !failed.isEmpty else { return }
        failed.forEach { $0.failure = nil }
        try? context.save(); reload()
    }
    /// 断开资料服务，回到未连接的状态。资料保存在服务里：先同步确认本机没有未上传的修改，
    /// 再删除钥匙串里的凭据并清空本机副本，避免旧副本日后混进另一个服务。重新连接原服务会下载回来。
    func disconnectService() async throws {
        guard credentials != nil else { return }
        guard !syncBusy && !pairingBusy else { throw APIError(message: "正在同步或配对，请稍后重试。") }
        retryFailedUploads()
        await sync()
        guard pending.isEmpty else { throw APIError(message: "还有 \(pending.count) 条修改没有上传到资料服务。请先完成同步，再断开。") }
        guard conflicts.isEmpty else { throw APIError(message: "还有需要合并的修改。请先在设置里处理，再断开。") }
        guard inbox.pending.isEmpty else { throw APIError(message: "请先同步或取消待发送的协作请求。") }
        inbox.clear()
        disconnect()
        clearLocalData()
        UserDefaults.standard.set(false, forKey: "bojiConnectPromptDismissed")
    }
    /// 托管账号登录后采用服务端返回的凭据；切换到另一个服务时沿用配对的保护规则（本机修改必须已同步）。
    func adopt(_ newCredentials: Credentials) async throws {
        guard credentials?.id == newCredentials.id || inbox.pending.isEmpty else { throw APIError(message: "请先同步或取消待发送的协作请求。") }
        guard !syncBusy && !pairingBusy else { throw APIError(message: "正在同步或配对，请稍后重试。") }
        guard credentials == nil || credentials?.baseURL == newCredentials.baseURL || pending.isEmpty else {
            throw APIError(message: "请先同步本机修改，再切换服务器。")
        }
        pairingBusy = true
        defer { pairingBusy = false }
        try AppKeychain.save(newCredentials)
        if credentials != nil && credentials?.baseURL != newCredentials.baseURL { clearLocalData() }
        credentials = newCredentials; cursor = 0; UserDefaults.standard.set(0, forKey: "syncCursor")
        lastSync = nil; serviceStatus = nil; connectionMessage = ""
        receiptClientID = nil; receiptMessage = "手机保存回执尚未确认"
        pairingBusy = false
        await sync()
    }
    /// 清空本机缓存的记录、照片、任务与历史（账号删除或切换服务时使用）。
    func clearLocalData() {
        LocalBasics.clear()
        try? FileManager.default.removeItem(at: taskCache)
        inbox.clear()
        try? WorkoutCommandJournal.shared.reset()
        programDrafts.forEach { context.delete($0) }
        records.forEach { context.delete($0) }; attachments.forEach { context.delete($0) }
        pending.forEach { context.delete($0) }
        tasks = []; changes = []; workoutProposals = []; try? context.save(); reload()
        cursor = 0; UserDefaults.standard.set(0, forKey: "syncCursor")
    }
    /// Another edit can be queued while the first upload is awaiting a response.
    /// Commit the acknowledgment and the server version in one local transaction.
    func commitAcknowledgement(_ envelope: RecordEnvelope, for operation: PendingMutation) throws {
        let hasOtherEdits = pending.contains { $0.recordID == envelope.id && $0.requestID != operation.requestID }
        if hasOtherEdits { record(envelope.id)?.serverVersion = envelope.version }
        try apply(envelope, replacePending: !hasOtherEdits)
        context.delete(operation)
        try context.save()
        reload()
    }

    private func apply(_ envelope: RecordEnvelope, replacePending: Bool = false) throws {
        var receiptIDs: Set<String>?
        try apply(envelope, replacePending: replacePending, receiptIDs: &receiptIDs)
    }

    private func apply(_ envelope: RecordEnvelope, replacePending: Bool = false, receiptIDs: inout Set<String>?) throws {
        if !replacePending && isPending(envelope.id) {
            // 本机仍有待上传修改时不覆盖 payload，但若已标记冲突，必须同步刷新冲突快照到云端最新版本，
            // 避免同步游标越过后续版本（如 v23）后导致冲突快照永久滞留在旧版本（如 v22）。
            if let existing = record(envelope.id), let bytes = existing.conflict {
                let storedVersion = (try? JSONDecoder().decode(RecordEnvelope.self, from: bytes))?.version ?? 0
                if envelope.version >= storedVersion {
                    existing.conflict = try JSONEncoder().encode(envelope)
                }
            }
            return
        }
        if let record = record(envelope.id) {
            record.payload = try JSONEncoder().encode(envelope.data)
            record.serverVersion = envelope.version; record.archived = envelope.archived
            record.createdAt = envelope.createdAt; record.updatedAt = envelope.updatedAt; record.conflict = nil
        } else { context.insert(try LocalRecord(envelope)) }
        if receiptSupported, let clientID = credentials?.id {
            let id = clientID + ":" + envelope.id + ":" + String(envelope.version)
            if receiptIDs == nil {
                receiptIDs = Set(try context.fetch(FetchDescriptor<PendingPhoneReceipt>()).map(\.id))
            }
            if receiptIDs?.insert(id).inserted == true {
                context.insert(PendingPhoneReceipt(clientID: clientID, recordID: envelope.id, version: envelope.version))
            }
        }
    }
    func sync() async {
        guard !signingOut else { return }
        await syncRecords()
    }

    func syncRecords() async {
        guard let current = credentials, current.loginAccountID != "", !pairingBusy else { return }
        if syncBusy { syncAgain = true; return }
        syncBusy = true
        defer {
            syncBusy = false
            if syncAgain { syncAgain = false; Task { await sync() } }
        }
        do {
            if !isAccountLoggedIn { try await loadAccountIdentity() }
            guard let api else { return }
            if receiptClientID != api.credentials.id {
                do {
                    let enrollmentKey = "bojiReceiptEnrollment." + api.credentials.id
                    if !UserDefaults.standard.bool(forKey: enrollmentKey) {
                        // Reset before the network call so a crash cannot skip the first receipt backfill.
                        cursor = 0; UserDefaults.standard.set(0, forKey: "syncCursor")
                    }
                    let registration = try await api.send("/v1/devices/self", body: EmptyBody(), as: PhoneRegistration.self)
                    guard registration.deviceID == api.credentials.id else { throw APIError(message: "手机回执登记与当前连接不一致。") }
                    receiptSupported = registration.receiptProtocol == 1
                    if registration.newlyRegistered { cursor = 0; UserDefaults.standard.set(0, forKey: "syncCursor") }
                    if receiptSupported { UserDefaults.standard.set(true, forKey: enrollmentKey) }
                } catch let error as APIError where error.status == 404 {
                    receiptSupported = false // Keep existing servers usable during a rolling upgrade.
                    receiptMessage = "服务器暂不支持手机保存回执"
                }
                receiptClientID = api.credentials.id
            }
            for attachment in attachments.filter({ !$0.uploaded }) {
                guard self.api?.credentials.id == api.credentials.id else { return }
                // Photos are uploaded before any record referencing them.
                _ = try await api.raw("/v1/attachments/" + attachment.id, method: "PUT", body: attachment.bytes, contentType: "image/jpeg")
                attachment.uploaded = true; try context.save()
            }
            var blocked = Set<String>()
            for operation in pending {
                guard self.api?.credentials.id == api.credentials.id else { return }
                if blocked.contains(operation.recordID) || record(operation.recordID)?.conflict != nil { continue }
                if operation.failure != nil { blocked.insert(operation.recordID); continue }
                do {
                    let envelope: RecordEnvelope
                    if operation.archive {
                        envelope = try await api.send("/v1/records/" + operation.recordID + "/archive", body: MutationBody(expectedVersion: operation.expectedVersion, requestID: operation.requestID), as: RecordEnvelope.self)
                    } else {
                        let value = try JSONDecoder().decode(JSONValue.self, from: operation.payload)
                        envelope = try await api.send("/v1/records", body: SaveBody(id: operation.recordID, kind: operation.kind, data: value, expectedVersion: operation.expectedVersion, requestID: operation.requestID), as: RecordEnvelope.self)
                    }
                    try commitAcknowledgement(envelope, for: operation)
                } catch let error as APIError where error.status == 409 && error.latest != nil {
                    let latest = error.latest!
                    if operation.kind == Workout.kind, !operation.archive,
                       let localRec = record(operation.recordID),
                       let baseBytes = operation.basePayload,
                       let baseWorkout = try? JSONDecoder().decode(Workout.self, from: baseBytes),
                       let localWorkout = localRec.decoded(Workout.self),
                       let remoteBytes = try? JSONEncoder().encode(latest.data),
                       let remoteWorkout = try? JSONDecoder().decode(Workout.self, from: remoteBytes) {
                        let merge = mergeWorkouts(base: baseWorkout, local: localWorkout, remote: remoteWorkout, preferRemoteOnConflict: true)
                        if !merge.hadTrueConflicts {
                            // 双方改了完全不重叠的动作/组：静默自动三方合并，基于云端最新版本重新上传，零弹窗、零丢数。
                            let mergedValue = try encodePreservingUnknownFields(merge.merged, existing: localRec)
                            let mergedBytes = try JSONEncoder().encode(mergedValue)
                            pending.filter { $0.recordID == operation.recordID }.forEach { context.delete($0) }
                            localRec.payload = mergedBytes
                            localRec.serverVersion = latest.version
                            localRec.updatedAt = isoDate()
                            localRec.conflict = nil
                            context.insert(PendingMutation(recordID: operation.recordID, kind: Workout.kind, payload: mergedBytes, archive: false, expectedVersion: latest.version, basePayload: remoteBytes))
                            blocked.insert(operation.recordID)
                            syncAgain = true
                            try context.save(); reload()
                            continue
                        }
                    }
                    record(operation.recordID)?.conflict = try JSONEncoder().encode(latest)
                    blocked.insert(operation.recordID); try context.save(); reload()
                } catch let error as APIError where error.status == 422 {
                    operation.failure = error.message; blocked.insert(operation.recordID); try context.save(); reload()
                } catch let error as APIError where error.status == 409 && error.code == "body_duplicate" {
                    // Another device (or an earlier attempt) already imported this Apple Health sample.
                    // The server copy arrives through normal sync; drop the local duplicate instead of blocking all sync.
                    if operation.expectedVersion == 0 {
                        pending.filter { $0.recordID == operation.recordID }.forEach { context.delete($0) }
                        if let local = record(operation.recordID) { context.delete(local) }
                    } else { operation.failure = error.message; blocked.insert(operation.recordID) }
                    try context.save(); reload()
                }
            }
            var more = true
            while more {
                let response = try await api.get("/v1/sync?after=\(cursor)", as: SyncResponse.self)
                if !response.records.isEmpty {
                    var receiptIDs: Set<String>?
                    for envelope in response.records { try apply(envelope, receiptIDs: &receiptIDs) }
                    try context.save(); reload()
                }
                if response.cursor != cursor {
                    cursor = response.cursor; UserDefaults.standard.set(cursor, forKey: "syncCursor")
                }
                more = response.hasMore
            }
            let fetchedTasks = try await api.get("/v1/tasks", as: TasksResponse.self).tasks
            if fetchedTasks != tasks {
                tasks = fetchedTasks
                try? FileManager.default.createDirectory(at: taskCache.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(tasks).write(to: taskCache, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            let fetchedStatus = try await api.get("/v1/status", as: ServiceStatus.self)
            if fetchedStatus != serviceStatus {
                serviceStatus = fetchedStatus
            }
            if !connectionMessage.isEmpty { connectionMessage = "" }
            lastSync = Date()
            if receiptSupported { await flushPhoneReceipts(api) }
            await refreshApprovals()
            await refreshWorkoutProposals(api)
            Task { [api] in await inbox.refresh(self, api: api) }
        } catch {
            if credentials?.token == current.token, (error as? APIError)?.status == 401 { verifiedOwner = nil }
            if context.hasChanges { context.rollback(); reload() }
            let message = (error as? APIError)?.message ?? "暂时无法连接，修改已保存在本机。"
            if connectionMessage != message { connectionMessage = message }
        }
    }
    private func flushPhoneReceipts(_ api: API) async {
        do {
            let queue = try context.fetch(FetchDescriptor<PendingPhoneReceipt>()).filter { $0.clientID == api.credentials.id }
            if queue.isEmpty {
                if receiptMessage != "本机保存回执已送达资料服务" { receiptMessage = "当前无待发送的手机保存回执" }
                return
            }
            for start in stride(from: 0, to: queue.count, by: 100) {
                let batch = Array(queue[start..<min(start + 100, queue.count)])
                let response = try await api.send("/v1/sync/receipts", body: PhoneReceiptBody(receipts: batch.map { PhoneReceiptItem(recordID: $0.recordID, version: $0.version) }), as: PhoneReceiptResponse.self)
                guard response.accepted == batch.count else { throw APIError(message: "保存回执尚未完整确认。") }
                batch.forEach { context.delete($0) }; try context.save()
            }
            receiptMessage = "本机保存回执已送达资料服务"
        } catch {
            context.rollback()
            receiptMessage = "本机已保存 · 回执待重试"
        }
    }
    func listenForUpdates() async {
        var lastUpdate: WorkspaceUpdate?
        while !Task.isCancelled {
            guard let api else { return }
            do {
                let bytes = try await api.updates()
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard credentials?.id == api.credentials.id else { break }
                    guard line.hasPrefix("data: "), let data = line.dropFirst(6).data(using: .utf8),
                          let update = try? JSONDecoder().decode(WorkspaceUpdate.self, from: data) else { continue }
                    if update != lastUpdate { lastUpdate = update; await sync() }
                }
            } catch {
                if Task.isCancelled { return }
                // Periodic synchronization remains available when streaming is unavailable.
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }
    func resolveConflict(_ record: LocalRecord, keepLocal: Bool) throws {
        guard let bytes = record.conflict, let remote = try? JSONDecoder().decode(RecordEnvelope.self, from: bytes) else { return }
        if record.kind == Workout.kind {
            let localTimer = record.decoded(Workout.self)?.runningSet
            let remoteTimer = try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(remote.data)).runningSet
            // Two offline starts require an explicit choice; neither may be auto-merged.
            let retained = keepLocal ? localTimer : remoteTimer
            let discarded = keepLocal ? remoteTimer : localTimer
            guard !inbox.resolving.contains(record.id), !inbox.dirtyWorkouts.contains(record.id),
                  discarded == nil || retained != nil else {
                throw APIError(message: "这项选择会覆盖正在进行的组或未保存的修改，请保留相应版本。")
            }
        }
        pending.filter { $0.recordID == record.id }.forEach { context.delete($0) }
        if keepLocal {
            context.insert(PendingMutation(recordID: record.id, kind: record.kind, payload: record.payload, archive: record.archived, expectedVersion: remote.version))
            record.serverVersion = remote.version; record.conflict = nil
        } else { try apply(remote, replacePending: true) }
        try context.save(); reload(); Task { await sync() }
    }
    func refreshWorkoutProposals(_ client: API? = nil) async {
        guard let api = client ?? api else {
            if !workoutProposals.isEmpty { workoutProposals = [] }
            return
        }
        do {
            let fetched = try await api.get("/v1/workout-proposals?status=pending", as: WorkoutProposalsResponse.self).proposals
            if fetched != workoutProposals { workoutProposals = fetched }
        } catch let error as APIError where error.status == 404 {
            if !workoutProposals.isEmpty { workoutProposals = [] } // 兼容尚未升级提案接口的旧版服务端
        } catch { }
    }
    /// 审批服务端推送的 Agent 修改提案（Layer 1 协议层单写主权）：
    /// 同意时先将提案与手机最新进度做字段/组级三方合并，再以单事务原子提交给服务端并更新本机；拒绝则直接标记拒绝、零干扰主记录。
    @discardableResult
    func resolveServerWorkoutProposal(_ proposal: WorkoutProposal, accept: Bool, localDraft: Workout) async throws -> WorkoutMergeResult? {
        guard let api else { throw APIError(message: "当前未连接资料服务，请连网后再确认。") }
        try inbox.beginResolution([proposal.recordID], store: self, rejecting: !accept)
        defer { inbox.endResolution([proposal.recordID]) }
        if !accept {
            _ = try await api.send("/v1/workout-proposals/" + proposal.id + "/resolve",
                                   body: ResolveWorkoutProposalBody(decision: "reject", expectedVersion: nil, requestID: nil, mergedData: nil),
                                   as: ResolveWorkoutProposalResponse.self)
            workoutProposals.removeAll { $0.id == proposal.id }
            return nil
        }
        guard localDraft.runningSet == nil else { throw APIError(message: "请先完成或停止当前组。") }
        guard proposal.isCurrent(in: self) else {
            await sync()
            throw APIError(message: "训练进度已变化，请重新核对调整。")
        }
        guard let proposedWorkout = proposal.decodedWorkout else { throw APIError(message: "无法解析 Agent 修改内容。") }
        guard let record = record(proposal.recordID), !record.archived else { throw APIError(message: "训练记录不存在或已归档。") }
        guard !syncBusy, record.conflict == nil else { throw APIError(message: "正在同步或有未解决冲突，请稍后核对再试。") }
        guard let base = record.decoded(Workout.self) else {
            throw APIError(message: "训练版本已变化，请让 Agent 根据最新记录重新提议。")
        }
        let merge = mergeWorkouts(base: base, local: localDraft, remote: proposedWorkout)
        try merge.merged.checkProposalPreserves(localDraft)
        guard !merge.hadTrueConflicts else { throw APIError(message: "你和 Agent 修改了同一内容，请先核对后再调整。") }
        let mergedJSON = try encodePreservingUnknownFields(merge.merged, existing: record)
        let snapshot = record.payload
        syncBusy = true
        defer { syncBusy = false; syncAgain = false; Task { await sync() } }
        let response = try await api.send(
            "/v1/workout-proposals/" + proposal.id + "/resolve",
            body: ResolveWorkoutProposalBody(decision: "accept", expectedVersion: proposal.baseVersion, requestID: newID(), mergedData: mergedJSON),
            as: ResolveWorkoutProposalResponse.self
        )
        guard credentials?.id == api.credentials.id, self.record(record.id)?.payload == snapshot,
              !isPending(record.id),
              let committed = response.record, response.proposal.status == "accepted" else {
            throw APIError(message: "确认时本机记录有变化，已保留本机修改，请同步后核对。")
        }
        do {
            try apply(committed, replacePending: true)
            try context.save(); reload()
        } catch { context.rollback(); reload(); throw error }
        workoutProposals.removeAll { $0.id == proposal.id }
        return merge
    }
    /// 在训练页内直接确认 Agent 发起的远程修改 / 冲突（Layer 2 + Layer 3）：
    /// 确认前主动拉取云端最新版本（避免旧游标跳过 v23），同意时智能三方合并并自动保留本机新已完成但云端未完成的组，再立即上传同步。
    @discardableResult
    func resolveWorkoutAgentProposal(recordID: String, acceptRemote: Bool, localDraft: Workout) async throws -> WorkoutMergeResult? {
        guard let record = record(recordID), !record.archived else { return nil }
        try inbox.beginResolution([recordID], store: self, rejecting: !acceptRemote)
        defer { inbox.endResolution([recordID]) }
        let snapshot = record.payload, account = credentials?.id
        let conflictEnvelope = record.conflict.flatMap { try? JSONDecoder().decode(RecordEnvelope.self, from: $0) }
        let liveEnvelope = await { () -> RecordEnvelope? in
            guard let api else { return nil }
            return try? await api.get("/v1/records/" + recordID, as: RecordEnvelope.self)
        }()
        let freshestEnvelope: RecordEnvelope? = {
            switch (liveEnvelope, conflictEnvelope) {
            case let (a?, b?): return a.version >= b.version ? a : b
            case let (a?, nil): return a
            case let (nil, b?): return b
            case (nil, nil): return nil
            }
        }()
        guard account == credentials?.id, snapshot == self.record(recordID)?.payload else {
            throw APIError(message: "训练已更新，请重新核对。")
        }
        if let remote = freshestEnvelope {
            let baseBytes = pending.first(where: { $0.recordID == record.id })?.basePayload
            let baseWorkout = baseBytes.flatMap { try? JSONDecoder().decode(Workout.self, from: $0) }
            let remoteBytes = try JSONEncoder().encode(remote.data)
            let remoteWorkout = try? JSONDecoder().decode(Workout.self, from: remoteBytes)
            guard remoteWorkout?.runningSet == nil, !acceptRemote || (localDraft.runningSet == nil && !inbox.blocked(recordID, store: self)) else {
                throw APIError(message: "请先完成或停止当前组，再处理调整。")
            }
            if acceptRemote, let remoteWorkout {
                let merge = mergeWorkouts(base: baseWorkout, local: localDraft, remote: remoteWorkout, preferRemoteOnConflict: true)
                try merge.merged.checkProposalPreserves(localDraft)
                pending.filter { $0.recordID == record.id }.forEach { context.delete($0) }
                let mergedMatchesRemote = (try? JSONValue.value(merge.merged)) == (try? JSONValue.value(remoteWorkout))
                if mergedMatchesRemote {
                    try apply(remote, replacePending: true)
                } else {
                    let mergedValue = try encodePreservingUnknownFields(merge.merged, existing: record)
                    let encoded = try JSONEncoder().encode(mergedValue)
                    record.payload = encoded
                    record.updatedAt = isoDate()
                    record.serverVersion = remote.version
                    record.conflict = nil
                    context.insert(PendingMutation(recordID: record.id, kind: Workout.kind, payload: encoded, archive: false, expectedVersion: remote.version, basePayload: remoteBytes))
                }
                try context.save(); reload()
                await sync()
                return merge
            } else if acceptRemote {
                throw APIError(message: "无法读取最新训练，已保留本机记录。")
            } else {
                let value = try encodePreservingUnknownFields(localDraft, existing: record)
                pending.filter { $0.recordID == record.id }.forEach { context.delete($0) }
                let encoded = try JSONEncoder().encode(value)
                record.payload = encoded
                record.updatedAt = isoDate()
                record.serverVersion = remote.version
                record.conflict = nil
                context.insert(PendingMutation(recordID: record.id, kind: Workout.kind, payload: encoded, archive: false, expectedVersion: remote.version, basePayload: remoteBytes))
                try context.save(); reload()
                await sync()
                return nil
            }
        } else if acceptRemote {
            await sync()
            return nil
        } else {
            try save(localDraft, id: recordID)
            await sync()
            return nil
        }
    }
    func pauseAgent(_ paused: Bool) async throws {
        guard let api else { throw APIError(message: "请先连接 Personal Agent。") }
        serviceStatus = try await api.send("/v1/settings", method: "PUT", body: PauseBody(agentPaused: paused), as: ServiceStatus.self)
        await sync()
    }
    func loadChanges(taskID: String? = nil) async throws -> [Change] {
        guard let api else { return [] }
        let changes = try await api.get("/v1/changes" + (taskID.map { "?taskID=" + $0 } ?? ""), as: ChangesResponse.self).changes
        if taskID == nil { self.changes = changes }
        return changes
    }
    func loadClients() async throws -> [AgentClient] {
        guard let api else { return [] }
        return try await api.get("/v1/clients", as: ClientsResponse.self).clients
    }
    /// Agent 动态。服务端还没有 /v1/agent/activity 时，用修改历史在本机分组。
    func loadAgentActivity(before: Int? = nil) async throws -> AgentActivityResponse {
        guard let api else { return AgentActivityResponse(groups: [], nextBefore: nil) }
        do {
            return try await api.get("/v1/agent/activity?limit=30" + (before.map { "&before=\($0)" } ?? ""), as: AgentActivityResponse.self)
        } catch let error as APIError where error.status == 404 {
            guard before == nil else { return AgentActivityResponse(groups: [], nextBefore: nil) }
            return AgentActivityResponse(groups: groupAgentChanges(try await loadChanges()), nextBefore: nil)
        }
    }
    func groupAgentChanges(_ changes: [Change]) -> [AgentActivityGroup] {
        let undone = Set(changes.compactMap { $0.reason.hasPrefix("undo:") ? String($0.reason.dropFirst(5)) : nil })
        var groups: [String: AgentActivityGroup] = [:], order: [String] = []
        for change in changes where change.actorRole != "owner" && !change.reason.hasPrefix("undo:") {
            let key = change.taskID.map { "task:" + $0 } ?? "change:" + change.id
            let item = AgentActivityGroup.Item(id: change.id, sequence: change.sequence, recordID: change.recordID, recordKind: change.after.kind,
                                               recordTitle: record(change.recordID)?.title, createdAt: change.createdAt, reason: change.reason, undone: undone.contains(change.id))
            if groups[key] == nil {
                let task = change.taskID.flatMap { id in tasks.first { $0.id == id } }
                groups[key] = AgentActivityGroup(id: key, taskID: change.taskID, actorName: change.actorName, actorRole: change.actorRole,
                                                 provider: task?.provider, origin: task?.origin, status: task?.status, prompt: task?.prompt, summary: task?.result,
                                                 startedAt: change.createdAt, finishedAt: change.createdAt, changes: [], undoable: false)
                order.append(key)
            }
            groups[key]!.changes.append(item); groups[key]!.startedAt = min(groups[key]!.startedAt, change.createdAt)
            groups[key]!.finishedAt = max(groups[key]!.finishedAt, change.createdAt)
            if !item.undone { groups[key]!.undoable = true }
        }
        return order.compactMap { groups[$0] }
    }
    /// 撤销一个 Agent 任务的全部修改；旧服务通过一次事务撤销完整任务，不能只撤销当前可见的一页。
    func undoAgentGroup(_ group: AgentActivityGroup) async throws {
        guard let api else { throw APIError(message: "请先连接 Personal Agent。") }
        for _ in 0..<100 where syncBusy { try await Task.sleep(for: .milliseconds(100)) }
        await sync()
        guard pending.isEmpty else { throw APIError(message: "请先同步本机修改，再撤销 Agent 的修改。") }
        if let taskID = group.taskID {
            let ids = Set(group.changes.filter { !$0.undone }.map(\.recordID))
            guard credentials?.id == api.credentials.id, !syncBusy else { throw APIError(message: "请同步后重新核对。") }
            do {
                try inbox.beginResolution(ids, store: self, undo: true)
                defer { inbox.endResolution(ids) }
                _ = try await api.send("/v1/tasks/" + taskID + "/undo", body: TaskUndoBody(), as: EmptyResponse.self)
                await sync(); return
            }
            catch let error as APIError where error.status == 404 {}
            let taskChanges = try await loadChanges(taskID: taskID)
            guard taskChanges.count < 500 else {
                throw APIError(message: "旧版资料服务无法确认这项任务的完整修改，请先升级服务后再整批撤销。")
            }
            let history = try await loadChanges()
            let undone = Set(history.compactMap { $0.reason.hasPrefix("undo:") ? String($0.reason.dropFirst(5)) : nil })
            let selected = taskChanges.filter { $0.actorRole != "owner" && !$0.reason.hasPrefix("undo:") && !undone.contains($0.id) }
            guard !selected.isEmpty else { throw APIError(message: "这项任务没有可撤销的修改。") }
            guard selected.count <= 200 else {
                throw APIError(message: "旧版资料服务一次最多撤销 200 项修改，请先升级服务后再整批撤销。")
            }
            guard credentials?.id == api.credentials.id else { throw APIError(message: "工作区已切换。") }
            try await undo(selected.map(\.id), recordIDs: Set(selected.map(\.recordID)))
            return
        }
        let selected = group.changes.filter { !$0.undone }
        try await undo(selected.map(\.id), recordIDs: Set(selected.map(\.recordID)))
    }
    func undo(_ changeIDs: [String], recordIDs: Set<String>) async throws {
        guard let api else { return }
        for _ in 0..<100 where syncBusy { try await Task.sleep(for: .milliseconds(100)) }
        await sync()
        guard pending.isEmpty else { throw APIError(message: "请先同步本机修改，再撤销历史修改。") }
        guard credentials?.id == api.credentials.id, !syncBusy else { throw APIError(message: "请同步后重新核对。") }
        try inbox.beginResolution(recordIDs, store: self, undo: true)
        defer { inbox.endResolution(recordIDs) }
        _ = try await api.send("/v1/changes/undo", body: UndoBody(changeIDs: changeIDs), as: EmptyResponse.self)
        await sync(); _ = try await loadChanges()
    }
    var openWorkoutSessions: [LocalRecord] { visible("workout").filter { guard let w = $0.decoded(Workout.self) else { return false }; return w.status != "planned" && !w.sessionIsClosed } }
    func createWorkout(from record: LocalRecord, dayID: String? = nil, closing approvedIDs: Set<String> = []) throws -> String {
        try createWorkout(workoutDraft(from: record, dayID: dayID), closing: approvedIDs)
    }
    func workoutDraft(from record: LocalRecord, dayID: String? = nil) throws -> Workout {
        guard !record.archived, let page = record.decoded(Page.self), record.conflict == nil else { throw APIError(message: "请先检查计划是否仍可使用，以及是否有修改冲突。") }
        let day = page.trainingProgram?.days.first { $0.id == dayID }
        if page.trainingProgram != nil && day == nil { throw APIError(message: "先选择一个训练日。") }
        guard day?.rest != true else { throw APIError(message: "这一天是休息日。") }
        let template = day?.template ?? page.trainingTemplate ?? TrainingTemplate()
        guard !template.exercises.isEmpty else { throw APIError(message: "先为这一天添加动作。") }
        var workout = Workout()
        workout.title = day?.title ?? page.title; workout.planID = record.id
        workout.planDayID = day?.id; workout.planVersion = record.serverVersion
        workout.exercises = template.exercises.enumerated().map { index, template in
            var exercise = template.asExercise
            exercise.sourceExerciseIndex = index
            return exercise
        }
        return workout
    }

    func startScheduled(_ scheduled: ScheduledWorkout, closing approvedIDs: Set<String>, now: Date = Date()) throws -> String {
        guard let item = record(scheduled.id), item.kind == "workout", !item.archived, item.conflict == nil,
              let current = item.decoded(Workout.self), current == scheduled.workout,
              current.status == "planned", current.startedAt == nil, current.endedAt == nil,
              current.totalSets > 0, current.completedSets == 0,
              Calendar.current.isDate(dateFromISO(current.occurredAt), inSameDayAs: now) else {
            throw APIError(message: "安排已变更或不在今天，请重新查看。")
        }
        var draft = current
        draft.status = "in_progress"
        draft.occurredAt = isoDate(now)
        draft.startedAt = draft.occurredAt
        draft.lastInteractionAt = draft.startedAt
        return try createWorkout(draft, closing: approvedIDs, scheduledID: item.id)
    }

    func createWorkout(_ workout: Workout, closing approvedIDs: Set<String>) throws -> String {
        try createWorkout(workout, closing: approvedIDs, scheduledID: nil)
    }

    private func createWorkout(_ workout: Workout, closing approvedIDs: Set<String>, scheduledID: String?) throws -> String {
        if scheduledID == nil, let planID = workout.planID {
            guard let plan = record(planID), !plan.archived, plan.conflict == nil else {
                throw APIError(message: "来源计划已变更，请返回训练主页重新打开。")
            }
        }
        let open = openWorkoutSessions
        guard Set(open.map(\.id)) == approvedIDs else { throw APIError(message: "未结束的训练已变化，请返回训练主页重新确认；已有记录已保留。") }
        // Stage old-session closure and the new workout in one local transaction.
        let id = scheduledID ?? newID()
        var changes: [(String, Workout)] = []
        for old in open {
            guard old.conflict == nil, !pending.contains(where: { $0.recordID == old.id && $0.failure != nil }),
                  let value = old.decoded(Workout.self) else {
                throw APIError(message: "旧训练暂时无法结束，请先打开检查；已有记录已保留。")
            }
            let journal = WorkoutCommandJournal.shared, epoch = value.startedAt ?? "", now = Date()
            let pause = try journal.pauseState(recordID: old.id, epoch: epoch)
            let local = try journal.interaction(recordID: old.id, epoch: epoch)
            let end = pause?.pausedAt == nil ? local : now
            guard let closed = value.finishedAtLastInteraction(now: now, localInteraction: end, pause: pause) else {
                throw APIError(message: "旧训练暂时无法结束，请先打开检查；已有记录已保留。")
            }
            changes.append((old.id, closed))
        }
        changes.append((id, workout))
        do {
            for (key, value) in changes {
                let existing = self.record(key)
                let encoded = try encodePreservingUnknownFields(value, existing: existing)
                let bytes = try JSONEncoder().encode(encoded)
                let version = pending.last(where: { $0.recordID == key }).map { $0.expectedVersion + 1 } ?? existing?.serverVersion ?? 0
                context.insert(PendingMutation(recordID: key, kind: "workout", payload: bytes, archive: false, expectedVersion: version, basePayload: existing?.payload))
                if let existing { existing.payload = bytes; existing.updatedAt = isoDate() }
                else { context.insert(try LocalRecord(RecordEnvelope(id: key, kind: "workout", data: encoded, version: 0, archived: false, createdAt: isoDate(), updatedAt: isoDate()))) }
            }
            try context.save()
        } catch { context.rollback(); reload(); throw error }
        reload()
        for (key, value) in changes where key != id { didFinishWorkout(value, recordID: key) }
        Task { await sync() }
        return id
    }
}
