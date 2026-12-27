import SwiftUI
import CryptoKit

struct CollaborationContext: Codable, Equatable {
    struct TimeBudget: Codable, Equatable { let leaveAt: String; let restUntil: String? }
    var timeBudget: TimeBudget?
    var workoutID: String?
    var exerciseID: String?
    var setID: String?
    var planID: String?
    var planDayID: String?
    var recordVersion: Int?
    var recordIDs: [String] = []
    var from: String?
    var to: String?
    var timeZone = TimeZone.current.identifier
    var sentAt: String?
    var keys: [String] { [workoutID, planID].compactMap { $0 } + recordIDs }
    mutating func remove(_ key: String) {
        if workoutID == key { timeBudget = nil; workoutID = nil; exerciseID = nil; setID = nil; recordVersion = nil }
        if planID == key { planID = nil; planDayID = nil }
        recordIDs.removeAll { $0 == key }
    }
}

struct CollaborationRecipient: Codable, Identifiable, Hashable {
    let id: String, name: String, role: String, access: String
    let kinds: [String]?
    var computerProvider: String?
    var hookID: String?
    let lastCheck: String?
    var label: String { name + " · " + String(id.prefix(5)) }
    var canPropose: Bool { access != "read" && kinds?.contains("workout") != false }
}
struct CollaborationCapabilities: Codable, Equatable {
    struct Hook: Codable, Identifiable, Equatable { let id: String, name: String }
    var liveWorkout: Bool?
    var recipients: [CollaborationRecipient] = []
    var hooks: [Hook] = []
    var paused = false
}

extension WorkoutProposal {
    @MainActor func isCurrent(in store: AppStore) -> Bool {
        let record = store.record(recordID)
        return record?.conflict == nil && record?.archived != true &&
            !store.pending.contains { $0.recordID == recordID } && (record?.serverVersion ?? 0) == baseVersion
    }

    @MainActor func headline(in store: AppStore) -> String {
        guard isCurrent(in: store) else { return "训练进度已变化，正在核对调整" }
        guard baseVersion != 0 else { return summary }
        guard let current = store.record(recordID)?.decoded(Workout.self),
              let next = decodedWorkout else { return "等待同步训练详情" }
        return workoutProposalHeadline(current: current, proposed: next)
    }
}

@MainActor extension AppStore {
    func pickupLabel(_ recipient: CollaborationRecipient, at now: Date = Date()) -> String {
        if inbox.caps.paused || serviceStatus?.agentPaused == true { return "协作已暂停" }
        if recipient.role != "worker" {
            if recipient.hookID != nil { return "已配置通知 · 待对方领取" }
            return inbox.schedule(recipient.id) == "手动检查" ? "手动接手" : "定时接手未验证"
        }
        guard inbox.supported, connectionMessage.isEmpty, let lastSync,
              (0..<30).contains(now.timeIntervalSince(lastSync)),
              let workers = serviceStatus?.workers else { return "Mac 状态待确认" }
        guard let worker = workers.first(where: { $0.id == recipient.id }) else { return "Mac 尚未上线" }
        guard worker.online == true else { return "Mac 离线" }
        guard let seen = worker.lastSeenAt, (-5..<30).contains(now.timeIntervalSince(dateFromISO(seen))) else {
            return "Mac 状态待确认"
        }
        if !worker.authReady { return recipient.computerProvider == nil ? "Mac 在线 · Codex 未登录" : "Mac 在线 · 请检查 Agent 登录" }
        if tasks.contains(where: { $0.running && $0.workerID == worker.id }) { return "Mac 忙碌 · 等待接手" }
        return "Mac 在线 · 自动接手"
    }
}

struct PickupLabel: View {
    @Environment(AppStore.self) private var store
    let recipient: CollaborationRecipient
    var body: some View {
        if recipient.role == "worker" {
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                Text(store.pickupLabel(recipient))
            }
        } else {
            Text(store.pickupLabel(recipient))
        }
    }
}

struct CollaborationItem: Codable, Identifiable {
    let id: String, title: String, status: String, assignedActorID: String, mode: String, source: String
    let revision: Int, cursor: Int
    let updatedAt: String
    var workoutID: String?
    var latestAgentMessageID: Int?
    var context: CollaborationContext?
    var messages: [Message]?
    var proposal: WorkoutProposal?
    var accepted: Accepted?
    struct Message: Codable, Identifiable {
        let id: Int, author: String, kind: String, body: String, createdAt: String
    }
    struct Accepted: Codable { let taskID: String, recordID: String, version: Int }
    var waiting: Bool { status == "needs_input" || status == "awaiting_approval" }
    var state: String {
        ["queued":"待接手", "running":"处理中", "needs_input":"等你补充", "awaiting_approval":"等你确认",
         "failed":"处理失败", "expired":"已过期", "cancelled":"已取消", "completed":"已完成"][status] ?? status
    }

    @MainActor func copyPickupInstruction() {
        let instruction = "请通过 Boji MCP 调用 get_request 读取事项 \(id)，核对权限和版本，再用 claim_request 领取。使用返回的 task.id 处理并交回结果。"
        UIPasteboard.general.setItems([["public.utf8-plain-text": instruction]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
    }
}
private struct CollaborationPage: Decodable {
    let requests: [CollaborationItem]
    let nextBefore: Int?
    let hasMore: Bool
}
struct CollaborationDraft: Codable, Identifiable, Equatable {
    var id: String { requestID }
    var requestID = newID()
    var assignedActorID: String
    var prompt: String
    var mode: String
    var source: String
    var context: CollaborationContext
}
private struct CollaborationAction: Encodable {
    var requestID = newID()
    var expectedRevision: Int
    var prompt: String?
    var assignedActorID: String?
    var mode: String?
}
private struct InboxDisk: Codable {
    var capabilities = CollaborationCapabilities()
    var selected = ""
    var drafts: [String:CollaborationDraft] = [:]
    var replies: [String:String] = [:]
    var pending: [CollaborationDraft] = []
    var items: [CollaborationItem] = []
    var schedules: [String:String] = [:]
    // The list response omits context. Keep the last local handoff address across relaunches.
    var lastWorkoutRequest: [String:String]?
    var readReplies: [String:Int]?
    var announcedReplies: [String:Int]?
    var undoBarriers: [String:Int]?
    var activeWork: [String:ReplySetGuard]?
}

@MainActor @Observable final class CollaborationInbox {
    private let path = "/v1/collaboration/requests"
    private var disk = InboxDisk()
    private var cacheURL: URL?
    private var accountID: String?
    private var refreshing = false
    private var refreshAgain = false
    private var sending: String?
    private var lastReceipt: (clientID: String, row: CollaborationItem)?
    func receipt(for clientID: String) -> CollaborationItem? {
        guard let lastReceipt, lastReceipt.clientID == clientID else { return nil }
        return items.first { $0.id == lastReceipt.row.id } ?? lastReceipt.row
    }
    var details: [String:CollaborationItem] = [:]
    var replyRoute: ReplyRoute?
    var banner: ReplyNotice?
    var dirtyWorkouts = Set<String>()
    private(set) var resolving = Set<String>()
    func latest(_ item: CollaborationItem) -> CollaborationItem {
        guard let detail = details[item.id], detail.cursor >= item.cursor else { return item }
        return detail
    }
    func workoutKey(_ item: CollaborationItem) -> String? {
        let row = latest(item)
        return row.workoutID ?? row.context?.workoutID ?? item.workoutID ??
            disk.lastWorkoutRequest?.first(where: { $0.value == row.id })?.key
    }
    func unread(_ item: CollaborationItem) -> Bool {
        let row = latest(item)
        guard row.status == "completed", let message = row.replyID else { return false }
        return (disk.readReplies?[row.id] ?? 0) < message
    }
    func read(_ row: CollaborationItem) {
        guard let message = row.replyID, row.agentReply?.id == message,
              row.cursor == details[row.id]?.cursor, (disk.readReplies?[row.id] ?? 0) < message else { return }
        if disk.readReplies == nil { disk.readReplies = [:] }
        disk.readReplies?[row.id] = message
        if banner?.requestID == row.id { banner = nil }
        persist()
    }
    func trackSet(_ id: String, run: ActiveSetRun?, epoch: String?, version: Int) {
        guard accountID != nil else { return }
        if let run, let epoch {
            // New timers travel with the workout. Only legacy timers need a local fallback.
            if disk.activeWork?[id]?.setID != run.setID || disk.activeWork?[id]?.epoch != epoch {
                disk.activeWork?[id] = nil
            }
            if disk.undoBarriers == nil { disk.undoBarriers = [:] }
            disk.undoBarriers?[id] = version
        } else {
            guard disk.activeWork?[id] != nil else { return }
            disk.activeWork?[id] = nil
        }
        persist()
    }
    func activeRun(_ id: String, in workout: Workout) -> ActiveSetRun? {
        if let set = workout.runningSet, let stamp = set.setStartedAt {
            return ActiveSetRun(setID: set.id, startedAt: dateFromISO(stamp))
        }
        return disk.activeWork?[id]?.restore(in: workout)
    }
    func blocked(_ id: String, store: AppStore) -> Bool {
        if dirtyWorkouts.contains(id) { return true }
        guard let workout = store.record(id)?.decoded(Workout.self) else { return false }
        return activeRun(id, in: workout) != nil
    }
    func beginResolution(_ ids: Set<String>, store: AppStore, undo: Bool = false, rejecting: Bool = false) throws {
        guard resolving.isDisjoint(with: ids) else { throw APIError(message: "正在处理本次调整。") }
        if !rejecting {
            for id in ids {
                guard !blocked(id, store: store) else { throw APIError(message: "请先完成或停止当前组，并保存修改。") }
                if undo, let record = store.record(id), record.kind == Workout.kind {
                    guard record.conflict == nil, !store.isPending(id), disk.undoBarriers?[id] != record.serverVersion else {
                        throw APIError(message: "训练已有新操作，请同步后再核对。")
                    }
                }
            }
        }
        resolving.formUnion(ids)
    }
    func endResolution(_ ids: Set<String>) { resolving.subtract(ids) }

    func canUndo(_ saved: CollaborationItem.Accepted, store: AppStore) -> Bool {
        guard let record = store.record(saved.recordID), !record.archived, record.conflict == nil,
              record.serverVersion == saved.version, !store.isPending(saved.recordID),
              disk.undoBarriers?[saved.recordID] != saved.version,
              !blocked(saved.recordID, store: store), !resolving.contains(saved.recordID) else { return false }
        return record.decoded(Workout.self)?.sessionIsClosed == false
    }
    func undo(_ saved: CollaborationItem.Accepted, store: AppStore) async throws {
        guard let api = store.api, api.credentials.id == accountID, canUndo(saved, store: store) else {
            throw APIError(message: "训练已有新操作，不能直接撤销。")
        }
        try beginResolution([saved.recordID], store: store, undo: true)
        defer { endResolution([saved.recordID]) }
        _ = try await api.send("/v1/tasks/" + saved.taskID + "/undo", body: TaskUndoBody(), as: EmptyResponse.self)
        guard api.credentials.id == accountID else { return }
        await store.sync()
    }
    var warning: String?
    var supported = false
    var caps: CollaborationCapabilities { disk.capabilities }
    var items: [CollaborationItem] { disk.items }
    var pending: [CollaborationDraft] { disk.pending }
    var selected: String { disk.selected }
    var recipients: [CollaborationRecipient] { caps.recipients }
    // A heartbeat, a draft edit or a delivery receipt should not invalidate every training view.
    private(set) var ready = false
    private func updateAvailability(_ available: Bool) {
        if supported != available { supported = available }
        let canSend = available && !disk.capabilities.recipients.isEmpty
        if ready != canSend { ready = canSend }
    }
    func recipient(_ key: String) -> CollaborationRecipient? { recipients.first { $0.id == key } }
    func lastRequest(for workoutID: String) -> CollaborationItem? {
        guard let id = disk.lastWorkoutRequest?[workoutID] else { return nil }
        return items.first { $0.id == id }
    }
    func draft(_ key: String) -> CollaborationDraft? { disk.drafts[key] }
    func reply(_ key: String) -> String { disk.replies[key] ?? "" }
    func configuredSchedule(_ key: String) -> String? { disk.schedules[key] }
    func schedule(_ key: String) -> String { disk.schedules[key] ?? "手动检查" }
    func needsManualPickup(_ recipient: CollaborationRecipient) -> Bool {
        recipient.role != "worker" && recipient.hookID == nil
    }
    func select(_ id: String) { disk.selected = id; persist() }
    func setSchedule(_ id: String, _ value: String) { disk.schedules[id] = value; persist() }
    func saveDraft(_ key: String, _ value: CollaborationDraft?) {
        guard disk.drafts[key] != value else { return }
        disk.drafts[key] = value
        persist()
    }
    func saveReply(_ key: String, _ value: String) {
        guard reply(key) != value else { return }
        disk.replies[key] = value.isEmpty ? nil : value
        persist()
    }
    func bind(_ identity: String?) {
        guard accountID != identity else { return }
        banner = nil; replyRoute = nil; dirtyWorkouts.removeAll()
        disk = InboxDisk(); details = [:]; warning = nil; updateAvailability(false); lastReceipt = nil
        accountID = identity; cacheURL = nil
        guard let identity else { return }
        let hash = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = URL.applicationSupportDirectory.appendingPathComponent("collaboration-" + hash + ".json")
        cacheURL = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            disk = try JSONDecoder().decode(InboxDisk.self, from: Data(contentsOf: url))
            updateAvailability(!disk.capabilities.recipients.isEmpty)
        } catch {
            cacheURL = nil
            warning = "本机协作缓存暂时无法读取，已保留原文件。"
        }
    }
    func clear() {
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
        bind(nil)
    }
    private func writeDisk() throws {
        guard let cacheURL else { throw APIError(message: "请先连接工作区。") }
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(disk).write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    private func persist() {
        do { try writeDisk() } catch { warning = error.localizedDescription }
    }
    func enqueue(_ draft: CollaborationDraft, key: String, store: AppStore) throws {
        guard accountID == store.credentials?.id, let recipient = recipient(draft.assignedActorID), !caps.paused else {
            throw APIError(message: "请选择可用的接收者，确认协作未暂停。")
        }
        if recipient.computerProvider != nil {
            guard let id = draft.context.workoutID, draft.context.planID == nil,
                  draft.context.recordIDs.allSatisfy({ $0 == id }),
                  store.record(id)?.decoded(Workout.self)?.status == "in_progress" else {
                throw APIError(message: "这台电脑仅接收进行中的训练问题，请在训练页提问。")
            }
        }
        var d = draft
        d.context.sentAt = isoDate()
        d.context.timeZone = TimeZone.current.identifier
        if let id = d.context.workoutID, let record = store.record(id), record.serverVersion > 0 {
            // A pending phone edit will advance the version before delivery. The service
            // binds the request to the synced version when no base version is supplied.
            d.context.recordVersion = d.context.timeBudget != nil && store.isPending(id) ? nil : record.serverVersion
        }
        guard d.context.keys.count <= 200 else { throw APIError(message: "每次最多关联 200 条记录。") }
        for id in d.context.keys {
            guard let r = store.record(id), recipient.kinds?.contains(r.kind) != false else { throw APIError(message: "接收者无法读取部分关联资料，请移除后再发送。") }
        }
        let backup = disk
        disk.pending.append(d); disk.drafts[key] = nil; disk.selected = d.assignedActorID
        do { try writeDisk() } catch { disk = backup; throw error }
        // The queue is durable. Don't put a ready message behind a full history sync.
        if let api = store.api, d.context.keys.allSatisfy({ id in
            guard let record = store.record(id) else { return false }
            return record.serverVersion > 0 && record.conflict == nil && !store.isPending(id)
        }) {
            Task { await refresh(store, api: api) }
        } else {
            Task { await store.sync() }
        }
    }
    func removePending(_ key: String) {
        guard key != sending else { return }
        disk.pending.removeAll { $0.id == key }; persist()
    }
    func refresh(_ store: AppStore, api: API) async {
        let id = api.credentials.id
        guard store.api?.credentials.id == id else { return }
        bind(id)
        guard !refreshing else { refreshAgain = true; return }
        refreshing = true
        defer {
            refreshing = false
            if refreshAgain { refreshAgain = false; Task { if let next = store.api { await refresh(store, api: next) } } }
        }
        do {
            let capabilities = try await api.get("/v1/collaboration/capabilities", as: CollaborationCapabilities.self)
            guard accountID == id else { return }
            var changed = disk.capabilities != capabilities
            if changed { disk.capabilities = capabilities }
            updateAvailability(true)
            if warning != nil { warning = nil }
            if disk.selected.isEmpty, let first = recipients.first { disk.selected = first.id; changed = true }
            for request in disk.pending where !capabilities.paused {
                guard store.api?.credentials.id == id, accountID == id else { return }
                guard disk.pending.contains(where: { $0.id == request.id }) else { continue }
                guard request.context.keys.allSatisfy({ key in
                    guard let r = store.record(key) else { return false }
                    return !r.archived && r.serverVersion > 0 && r.conflict == nil && !store.pending.contains { $0.recordID == key }
                }) else { warning = "请先同步关联记录或处理冲突。"; continue }
                sending = request.id
                do {
                    let receipt = try await api.send(path, body: request, as: CollaborationItem.self)
                    guard accountID == id else { return }
                    lastReceipt = (request.id, receipt)
                    if request.source == "workout_editor", let workoutID = request.context.workoutID {
                        if disk.lastWorkoutRequest == nil { disk.lastWorkoutRequest = [:] }
                        disk.lastWorkoutRequest?[workoutID] = receipt.id
                    }
                    disk.pending.removeAll { $0.id == request.id }; persist()
                } catch { if accountID == id { warning = error.localizedDescription } }
                sending = nil
            }
            var rows: [CollaborationItem] = []
            let after = disk.items.first?.cursor ?? 0
            let base = path + "?limit=100&after=\(after)"
            var endpoint = base
            while true {
                let page = try await api.get(endpoint, as: CollaborationPage.self)
                guard accountID == id else { return }
                rows.append(contentsOf: page.requests)
                guard page.hasMore, let cursor = page.nextBefore else { break }
                endpoint = base + "&before=\(cursor)"
            }
            var seen = Set<String>()
            if !rows.isEmpty { disk.items = (rows + disk.items).filter { seen.insert($0.id).inserted } }
            for item in disk.items where (item.waiting || details[item.id] != nil ||
                (item.status == "completed" && item.latestAgentMessageID == nil && disk.lastWorkoutRequest?.values.contains(item.id) == true))
                && details[item.id]?.cursor != item.cursor {
                try await load(item.id, api: api)
                guard accountID == id else { return }
            }
            // Revisions can change on every set. Only an actual new answer merits a notice.
            // Initial history is still unread until displayed. Do not replay old banners.
            let initialSync = disk.announcedReplies == nil && after == 0
            if disk.announcedReplies == nil { disk.announcedReplies = [:] }
            var newest: ReplyNotice?
            for summary in rows {
                let row = latest(summary)
                guard let message = row.replyID,
                      (disk.announcedReplies?[row.id] ?? 0) < message else { continue }
                disk.announcedReplies?[row.id] = message
                if (!initialSync || lastReceipt?.row.id == row.id) && newest == nil && (row.waiting || unread(row)) {
                    newest = ReplyNotice(requestID: row.id, messageID: message)
                }
            }
            if let newest { banner = newest }
            if initialSync || changed || !rows.isEmpty { persist() }
            // Fetch the new answer for its preview, without fetching the whole history on login.
            if let newest, details[newest.requestID] == nil {
                try? await load(newest.requestID, api: api)
            }
        } catch let error as APIError where error.status == 404 {
            if accountID == id { updateAvailability(false); warning = "资料服务需升级后才能接收协作请求。" }
        } catch { if accountID == id { warning = error.localizedDescription } }
    }
    func load(_ id: String, api: API) async throws {
        let value = try await api.get(path + "/" + id, as: CollaborationItem.self)
        guard accountID == api.credentials.id, value.cursor >= (details[id]?.cursor ?? 0) else { return }
        details[id] = value
    }
    func act(_ item: CollaborationItem, _ operation: String, store: AppStore, prompt: String? = nil, target: String? = nil) async throws {
        guard let api = store.api, api.credentials.id == accountID else { throw APIError(message:"工作区已切换。") }
        let action = CollaborationAction(expectedRevision: item.revision, prompt: prompt, assignedActorID: target,
            mode: target.map { recipient($0)?.canPropose == true ? item.mode : "advice" })
        _ = try await api.send(path + "/" + item.id + "/" + operation, body: action, as: CollaborationItem.self)
        guard api.credentials.id == accountID else { return }
        if operation == "messages" { saveReply(item.id, "") }
        try await load(item.id, api: api)
        await store.sync()
    }
    func decide(_ proposal: WorkoutProposal, accept: Bool, store: AppStore) async throws {
        guard let api = store.api, api.credentials.id == accountID else { throw APIError(message:"请先连接工作区。") }
        try beginResolution([proposal.recordID], store: store, rejecting: !accept)
        defer { endResolution([proposal.recordID]) }
        if accept {
            guard proposal.isCurrent(in: store) else {
                await store.sync()
                throw APIError(message: "训练进度在变化，请同步并重新核对差异。")
            }
        }
        let decision = accept ? "accept" : "reject"
        let action = ResolveWorkoutProposalBody(decision: decision, expectedVersion: proposal.baseVersion,
            requestID: proposal.id + "-" + decision + "-" + String(proposal.baseVersion), mergedData: nil)
        _ = try await api.send("/v1/workout-proposals/" + proposal.id + "/resolve", body: action, as: ResolveWorkoutProposalResponse.self)
        guard api.credentials.id == accountID else { return }
        await store.sync()
    }
}

// MARK: - 协作名称与语义辅助

private func collaborationRecipientName(_ recipient: CollaborationRecipient, among all: [CollaborationRecipient]) -> String {
    let duplicates = all.filter { $0.name == recipient.name }.count
    return duplicates > 1 ? "\(recipient.name) (\(recipient.id.prefix(4)))" : recipient.name
}

private func collaborationRecordIcon(_ kind: String) -> String {
    switch kind {
    case "workout": "dumbbell.fill"
    case "meal": "fork.knife"
    case "body": "scalemass.fill"
    case "page": "calendar"
    case "profile": "person.crop.circle"
    default: "doc.text"
    }
}

private func bojiBodyPartLabel(_ raw: String?) -> String? {
    guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
    let map = [
        "chest": "胸部", "back": "背部", "legs": "腿部", "shoulders": "肩部",
        "arms": "手臂", "core": "核心", "cardio": "有氧", "full_body": "全身",
        "glutes": "臀部", "biceps": "二头", "triceps": "三头", "calves": "小腿"
    ]
    return map[raw.lowercased()] ?? raw
}

struct CollaborationEntry: View {
    @Environment(AppStore.self) private var store
    let source: String
    let context: CollaborationContext
    let title: String
    var suggestion = ""
    var proposal = false
    @State private var open = false

    var body: some View {
        if store.inbox.ready {
            Button { open = true } label: {
                Label(title, systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiStyle.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 42)
                    .bojiSurface(.card, in: Capsule())
            }
            .buttonStyle(BojiPressStyle())
            .accessibilityIdentifier("collaborate_" + source)
            .sheet(isPresented: $open) {
                CollaborationSheet(source: source, context: context, suggestion: suggestion, proposal: proposal)
            }
        }
    }
}

struct CollaborationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let source: String
    let context: CollaborationContext
    var suggestion = ""
    var proposal = false

    var body: some View {
        NavigationStack {
            CollaborationComposer(
                source: source,
                initial: context,
                suggestion: suggestion,
                proposal: proposal,
                presentationMode: .sheet,
                close: { dismiss() }
            )
            .navigationTitle("发起协作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .paperSheet()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct CollaborationRoutingHeader: View {
    @Environment(AppStore.self) private var store
    @Binding var draft: CollaborationDraft
    let recipients: [CollaborationRecipient]
    private var box: CollaborationInbox { store.inbox }
    private var receiver: CollaborationRecipient? { recipients.first { $0.id == draft.assignedActorID } }

    private func select(_ item: CollaborationRecipient) {
        BojiHaptics.tick()
        draft.assignedActorID = item.id
        if !item.canPropose { draft.mode = "advice" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if recipients.contains(where: { $0.computerProvider != nil }) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 10)], spacing: 10) {
                    ForEach(recipients) { item in
                        AgentNameButton(title: collaborationRecipientName(item, among: recipients),
                                        selected: draft.assignedActorID == item.id) { select(item) }
                            .accessibilityIdentifier("recipient_" + item.id)
                    }
                }
                HStack {
                    if let receiver { PickupLabel(recipient: receiver).font(.caption).foregroundStyle(BojiStyle.graphite) }
                    Spacer()
                    modeMenu
                }
            } else {
                HStack(spacing: 8) {
                    recipientMenu
                    Spacer(minLength: 4)
                    modeMenu
                }
            }
        }
    }

    private var recipientMenu: some View {
        Menu {
            ForEach(recipients) { item in
                Button {
                    select(item)
                } label: {
                    let label = collaborationRecipientName(item, among: recipients)
                    if item.id == draft.assignedActorID {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                if let receiver {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(collaborationRecipientName(receiver, among: recipients))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiStyle.ink)
                            .lineLimit(1)
                        PickupLabel(recipient: receiver)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(BojiStyle.graphite)
                            .lineLimit(1)
                    }
                } else {
                    Image(systemName: "sparkles").font(.caption.bold()).foregroundStyle(BojiStyle.ink)
                    Text("选择 Agent").font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(BojiStyle.graphite)
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 38)
            .bojiSurface(.card, in: Capsule())
        }

        .accessibilityIdentifier("collaborationRecipient")
    }

    private var modeMenu: some View {

        Menu {
            Button {
                BojiHaptics.tick()
                draft.mode = "advice"
            } label: {
                Label("只给建议", systemImage: draft.mode == "advice" ? "checkmark" : "text.bubble")
            }
            if receiver?.canPropose == true && draft.source != "meal" {
                Button {
                    BojiHaptics.tick()
                    draft.mode = "proposal"
                } label: {
                    Label("提案需我确认", systemImage: draft.mode == "proposal" ? "checkmark" : "slider.horizontal.3")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(draft.mode == "proposal" ? BojiStyle.signal : BojiStyle.graphite.opacity(0.45))
                    .frame(width: 6, height: 6)
                Text(draft.mode == "proposal" ? "提案需我确认" : "只给建议")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiStyle.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(BojiStyle.graphite)
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 36)
            .bojiSurface(
                draft.mode == "proposal"
                    ? .accent
                    : .card,
                in: Capsule()
            )
        }
        .accessibilityIdentifier("collaborationMode")
    }
}

struct KeyboardCollapseButton: View {
    let dismiss: () -> Void
    var body: some View {
        Button(action: dismiss) {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.body.weight(.medium))
                .foregroundStyle(BojiStyle.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起键盘")
        .accessibilityIdentifier("dismissAgentKeyboard")
    }
}

struct CollaborationComposer: View {
    @Environment(\.scenePhase) private var phase
    enum PresentationMode { case inlineDock, sheet }

    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var source = "agent"
    var initial = CollaborationContext()
    var suggestion = ""
    var proposal = false
    var presentationMode: PresentationMode = .inlineDock
    var close: (() -> Void)?

    @State private var error: String?
    @State private var adding = false
    @State private var expanded = false
    @FocusState private var enteringPrompt: Bool
    @State private var submitted = false
    @State private var lastSubmission: String?
    @State private var account = ""
    @State private var draft = CollaborationDraft(assignedActorID: "", prompt: "", mode: "advice", source: "agent", context: .init())

    private var box: CollaborationInbox { store.inbox }
    private var eligible: [CollaborationRecipient] {
        box.recipients.filter { $0.computerProvider == nil || contextWorkout?.status == "in_progress" }
    }
    private var receiver: CollaborationRecipient? { eligible.first { $0.id == draft.assignedActorID } }
    private var key: String { [source, initial.workoutID ?? "", initial.exerciseID ?? "", initial.setID ?? ""].joined(separator: "-") }
    private var contextWorkout: Workout? { store.record(draft.context.workoutID ?? "")?.decoded(Workout.self) }
    private var focused: Exercise? { contextWorkout?.exercises.first { $0.id == draft.context.exerciseID } }
    private var compact: Bool { presentationMode == .inlineDock && source == "agent" && !expanded }
    private var canSend: Bool {
        receiver != nil && receiver.flatMap { box.externalDestination($0) } == nil && !box.caps.paused
            && !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draft.prompt.count <= 12000
    }

    var body: some View {
        Group {
            if let receiver, let platform = box.externalDestination(receiver) {
                VStack(alignment: .leading, spacing: 12) {
                    recipientAndModeHeader
                    OpenAgentButton(provider: platform)
                    Text("在 " + platform.title + " 里直接输入问题。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                }.padding(.horizontal, presentationMode == .sheet ? 18 : 0)
            } else if presentationMode == .sheet {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        recipientAndModeHeader
                        contextFocusCard
                        if draft.prompt.isEmpty { quickPromptsStrip }
                        ErrorNotice(message: error)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .bojiSoftScrollEdges()
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    floatingInputBar.bojiStickyDock()
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if compact && draft.prompt.isEmpty && !enteringPrompt && lastSubmission == nil {
                        quickPromptsStrip
                    }
                    if let id = lastSubmission, draft.prompt.isEmpty, !enteringPrompt {
                        submissionReceipt(id)
                    }
                    HStack(spacing: 4) {
                        recipientAndModeHeader
                        if enteringPrompt {
                            KeyboardCollapseButton { enteringPrompt = false }
                        }
                    }
                    if !compact && !enteringPrompt {
                        ScrollView { contextFocusCard }.frame(maxHeight: 148)
                    }
                    floatingInputBar
                    ErrorNotice(message: error)
                }
            }
        }
        .foregroundStyle(BojiStyle.ink)
        .onChange(of: store.credentials?.id, initial: true) { _, id in
            account = id ?? ""
            draft = box.draft(key) ?? fresh(suggestion, proposal)
        }
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            saveDraft()
        }
        .onChange(of: phase) { _, state in if state != .active { saveDraft() } }
        .onChange(of: enteringPrompt) { _, typing in
            if typing { expanded = false; lastSubmission = nil } else { saveDraft() }
        }
        .onDisappear { saveDraft() }
        .sheet(isPresented: $adding) {
            NavigationStack {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        let available = store.records.filter {
                            !$0.archived && !draft.context.keys.contains($0.id) && receiver?.kinds?.contains($0.kind) != false
                        }
                        if available.isEmpty {
                            EmptyCard(icon: "doc.text.magnifyingglass", title: "没有可添加的资料", detail: "当前可开放给该 Agent 的记录都已关联。")
                        }
                        ForEach(available, id: \.id) { record in
                            Button {
                                BojiHaptics.tap()
                                if record.kind == "workout" && draft.context.workoutID == nil {
                                    draft.context.workoutID = record.id
                                } else {
                                    draft.context.recordIDs.append(record.id)
                                }
                                expanded = true
                                adding = false
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: collaborationRecordIcon(record.kind))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiStyle.ink)
                                        .frame(width: 36, height: 36)
                                        .background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.title).font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink).lineLimit(1)
                                        Text(dateFromISO(record.updatedAt).formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(BojiStyle.graphite)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(BojiStyle.ink)
                                }
                                .bojiCard(radius: 16, inset: 12)
                            }
                            .buttonStyle(BojiPressStyle())
                        }
                    }
                    .padding(16)
                }
                .pageCanvas()
                .navigationTitle("关联资料")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { adding = false } }
                }
            }
            .paperSheet()
        }
    }

    private var recipientAndModeHeader: some View {
        CollaborationRoutingHeader(draft: $draft, recipients: eligible)
    }

    private func saveDraft() {
        guard !submitted, !account.isEmpty, store.credentials?.id == account else { return }
        box.saveDraft(key, draft.prompt.isEmpty && draft.context.keys.isEmpty ? nil : draft)
    }

    @ViewBuilder private func submissionReceipt(_ id: String) -> some View {
        if box.pending.contains(where: { $0.id == id }) {
            Label(box.warning ?? "已保存在本机，等待同步", systemImage: "icloud.and.arrow.up")
                .font(.caption).lineLimit(2)
                .accessibilityIdentifier("agentSending")
        } else if let row = box.receipt(for: id) {
            NavigationLink { CollaborationDetail(item: row) } label: {
                let name = box.recipient(row.assignedActorID)?.name ?? "Agent"
                Text(name + " · " + (row.status == "queued" && box.recipient(row.assignedActorID)?.role == "agent" ? "待接手，点此查看指令" : row.state))
                    .font(.caption.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2)
            }
            .accessibilityIdentifier("agentReceipt")
        }
    }

    private var contextFocusCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Label("已关联资料", systemImage: "paperclip")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiStyle.graphite)
                if !draft.context.keys.isEmpty {
                    Text("\(draft.context.keys.count)")
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(BojiStyle.ink)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(BojiStyle.sunk, in: Capsule())
                }
                Spacer()
                Button {
                    BojiHaptics.tap()
                    adding = true
                } label: {
                    Label("添加", systemImage: "plus")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiStyle.ink)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 26)
                        .bojiSurface(.card, in: Capsule())
                }
                .buttonStyle(BojiPressStyle())
            }

            if draft.context.keys.isEmpty {
                Text("未关联特定记录，Agent 将基于你的全局档案回复。")
                    .font(.caption)
                    .foregroundStyle(BojiStyle.graphite)
            } else {
                TagFlowLayout(spacing: 7) {
                    ForEach(draft.context.keys, id: \.self) { id in
                        let record = store.record(id)
                        Button {
                            BojiHaptics.tap()
                            withAnimation(reduceMotion ? nil : BojiMotion.press) {
                                draft.context.remove(id)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: collaborationRecordIcon(record?.kind ?? ""))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(BojiStyle.graphite)
                                Text(record?.title ?? "关联记录不可用")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(BojiStyle.graphite)
                                    .frame(width: 16, height: 16)
                                    .background(BojiStyle.sunk, in: Circle())
                            }
                            .padding(.leading, 10)
                            .padding(.trailing, 6)
                            .padding(.vertical, 6)
                            .background(BojiStyle.card.opacity(0.86), in: Capsule())
                            .overlay { Capsule().strokeBorder(BojiStyle.line.opacity(0.9), lineWidth: 0.9) }
                        }
                        .buttonStyle(BojiPressStyle())
                    }
                }
            }

            if let workout = contextWorkout {
                Divider().opacity(0.55)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("已完成 \(workout.completedSets)/\(workout.totalSets) 组")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.ink)
                            .monospacedDigit()
                        Text("· 发送后读取最新进度")
                            .font(.caption2)
                            .foregroundStyle(BojiStyle.graphite)
                        Spacer()
                    }
                    SetTicks(completed: workout.completedSets, total: max(1, workout.totalSets))

                    HStack(spacing: 8) {
                        Text("调整范围")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.graphite)
                        Spacer(minLength: 6)
                        Menu {
                            Button("整次训练") {
                                draft.context.exerciseID = nil
                                draft.context.setID = nil
                            }
                            ForEach(workout.exercises) { ex in
                                Button(ex.name) {
                                    draft.context.exerciseID = ex.id
                                    draft.context.setID = nil
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(focused?.name ?? "整次训练")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(BojiStyle.graphite)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(BojiStyle.card.opacity(0.9), in: Capsule())
                            .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 0.9) }
                        }

                        if let focused {
                            Menu {
                                Button("全部组") { draft.context.setID = nil }
                                ForEach(Array(focused.sets.enumerated()), id: \.element.id) { i, set in
                                    Button("第 \(i + 1) 组") { draft.context.setID = set.id }
                                }
                            } label: {
                                let selectedLabel: String = {
                                    guard let setID = draft.context.setID,
                                          let idx = focused.sets.firstIndex(where: { $0.id == setID }) else { return "全部组" }
                                    return "第 \(idx + 1) 组"
                                }()
                                HStack(spacing: 4) {
                                    Text(selectedLabel)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(BojiStyle.ink)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(BojiStyle.graphite)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(BojiStyle.card.opacity(0.9), in: Capsule())
                                .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 0.9) }
                            }
                        }
                    }
                }
            }

            if let from = draft.context.from, let to = draft.context.to {
                HStack(spacing: 5) {
                    Image(systemName: "calendar").font(.caption2).foregroundStyle(BojiStyle.graphite)
                    Text(dateFromISO(from).formatted(date: .abbreviated, time: .omitted) + " – " + dateFromISO(to).formatted(date: .abbreviated, time: .omitted))
                        .font(.caption).foregroundStyle(BojiStyle.graphite)
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "checkmark.shield").font(.caption2).foregroundStyle(BojiStyle.graphite)
                Text("移除关联不会更改已有资料权限")
                    .font(.caption2)
                    .foregroundStyle(BojiStyle.graphite)
            }
        }
        .bojiCard(radius: 18, inset: 13)
    }

    private var quickPromptsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                shortcut("调整训练", icon: "slider.horizontal.3", "请帮我调整本次训练，", true)
                shortcut("训练复盘", icon: "chart.line.uptrend.xyaxis", "请复盘最近一次训练并给出下次建议。")
                shortcut("安排下次", icon: "calendar.badge.plus", "请帮我安排下一次训练，", true)
                shortcut("分析饮食", icon: "fork.knife", "请分析今天已经吃过的食物和营养。")
            }
        }
    }

    private var floatingInputBar: some View {
        Group {
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { enteringPrompt = false; adding = true } label: { Label("添加记录", systemImage: "plus.circle") }
                    if presentationMode == .inlineDock && source == "agent" {
                        Button {
                            enteringPrompt = false
                            expanded.toggle()
                        } label: {
                            Label(expanded ? "收起关联" : "查看关联", systemImage: expanded ? "chevron.down" : "paperclip")
                        }
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: draft.context.keys.isEmpty ? "plus" : "paperclip")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(BojiStyle.ink)
                            .frame(width: 44, height: 44)
                            .background(BojiStyle.sunk, in: Circle())
                        if !draft.context.keys.isEmpty {
                            Text("\(draft.context.keys.count)")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(BojiStyle.chalk)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(BojiStyle.ink, in: Circle())
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                .accessibilityLabel("管理关联资料，共 \(draft.context.keys.count) 条")

                TextField("告诉你的 Agent…", text: $draft.prompt, axis: .vertical)
                    .font(BojiType.body)
                    .lineLimit(1...4)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(minHeight: 44)
                    .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 20))
                    .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(BojiStyle.line).allowsHitTesting(false) }
                    .focused($enteringPrompt)
                    .accessibilityIdentifier("collaborationPrompt")

                if enteringPrompt && presentationMode == .sheet {
                    KeyboardCollapseButton { enteringPrompt = false }
                }
                Button {
                    BojiHaptics.pop()
                    submit()
                } label: {
                    Text(receiver.map { box.needsManualPickup($0) } == true ? "放入收件箱" : "发送")
                        .font(.subheadline.bold())
                        .lineLimit(1).padding(.horizontal, 10)
                        .foregroundStyle(canSend ? BojiStyle.iron : BojiStyle.graphite)
                        .frame(minWidth: 58, minHeight: 44)
                        .background(canSend ? BojiStyle.signal : BojiStyle.sunk, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("发送请求")
                .accessibilityIdentifier("sendCollaboration")
                .disabled(!canSend)
            }
        }
    }

    private func fresh(_ text: String, _ wantsProposal: Bool) -> CollaborationDraft {
        let live = store.record(initial.workoutID ?? "")?.decoded(Workout.self)?.status == "in_progress"
        let available = box.recipients.filter { $0.computerProvider == nil || live }
        let target = available.first { $0.id == box.selected } ?? available.first
        return .init(assignedActorID: target?.id ?? "", prompt: text, mode: wantsProposal && target?.canPropose == true ? "proposal" : "advice", source: source, context: initial)
    }

    private func shortcut(_ title: String, icon: String, _ text: String, _ wantsProposal: Bool = false) -> some View {
        Button {
            BojiHaptics.tap()
            draft = fresh(text, wantsProposal)
            if title == "分析饮食" { draft.context.recordIDs = store.todayMeals.map(\.record.id) }
            if title == "训练复盘" {
                draft.context.workoutID = TrainingReport.eligible(store.analyticsEntries, now: Date()).max { $0.occurredAt < $1.occurredAt }?.id
            }
            if title == "调整训练" {
                draft.context.workoutID = store.openWorkoutSessions.first?.id ?? ScheduledWorkout.on(Date(), calendar: .current, workouts: store.recordIndex.workouts).first?.id
            }
            expanded = !draft.context.keys.isEmpty
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiStyle.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .bojiSurface(.card, in: Capsule())
        }
        .buttonStyle(BojiPressStyle(haptic: false))
    }

    private func submit() {
        guard canSend, !submitted else { return }
        do {
            var outgoing = draft
            outgoing.prompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            try box.enqueue(outgoing, key: key, store: store)
            lastSubmission = outgoing.id
            enteringPrompt = false
            submitted = close != nil
            draft = fresh("", false)
            expanded = false
            error = nil
            close?()
        } catch { self.error = error.localizedDescription }
    }
}

struct CollaborationList: View {
    @Environment(AppStore.self) private var store
    @State private var all = false
    private var box: CollaborationInbox { store.inbox }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if box.ready {
                HStack {
                    Text("协作收件箱").font(.headline)
                    Spacer()
                    NavigationLink { DeliveryPreferences() } label: {
                        Label("接收设置", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(BojiPressStyle())
                }
            }
            if box.caps.paused {
                Label("协作已暂停，待发送请求保留在本机。", systemImage: "pause.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiStyle.warn)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .bojiSurface(.caution, in: Capsule())
            }
            ErrorNotice(message: box.warning)
            ForEach(box.pending) { draft in
                HStack(spacing: 10) {
                    Image(systemName: "icloud.and.arrow.up")
                        .font(.caption.bold())
                        .foregroundStyle(BojiStyle.graphite)
                    Text(draft.prompt)
                        .font(.subheadline)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("等待同步")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                        .accessibilityIdentifier("collaborationPending")
                    Button("取消") { box.removePending(draft.id) }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.ink)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .bojiSurface(.card, in: Capsule())
                }
                .agentCard(16, inset: 12)
            }
            let rows = box.items.map { box.latest($0) }
            let waiting = rows.filter(\.waiting)
            if !waiting.isEmpty {
                HStack(spacing: 6) {
                    Text("等待你处理").font(BojiType.sectionTitle)
                    Text("\(waiting.count)")
                        .font(.caption2.bold())
                        .monospacedDigit()
                        .foregroundStyle(BojiStyle.iron)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(BojiStyle.signal, in: Capsule())
                }
            }
            ForEach(waiting) { row in link(row) }
            let unread = rows.filter { box.unread($0) }
            if !unread.isEmpty { Text("新回复").font(BojiType.sectionTitle) }
            ForEach(unread) { row in link(row) }
            let rest = rows.filter { !$0.waiting && !box.unread($0) }
            if !rest.isEmpty { Text("最近协作").font(BojiType.sectionTitle).padding(.top, 2) }
            ForEach(Array(rest.prefix(all ? rest.count : 5))) { row in link(row) }
            if rest.count > 5 {
                Button(all ? "收起" : "查看全部协作（\(rest.count)）") {
                    withAnimation(BojiMotion.accordion) { all.toggle() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(BojiStyle.ink)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .bojiSurface(.card, in: Capsule())
                .buttonStyle(BojiPressStyle())
            }
            if box.ready && box.items.isEmpty && box.pending.isEmpty {
                Text("在下方选择接收者，也可以在训练时点「求助」。")
                    .font(.caption)
                    .foregroundStyle(BojiStyle.graphite)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    @ViewBuilder private func link(_ row: CollaborationItem) -> some View {
        if row.source == "workout_editor" || (box.workoutKey(row) != nil && row.proposal == nil && (row.waiting || box.unread(row))) {
            Button { box.show(row) } label: {
                ReplySummary(item: row, expanded: row.waiting || box.unread(row))
            }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("inboxReply_" + row.status)
        } else {
            originalLink(row)
        }
    }
    private func originalLink(_ row: CollaborationItem) -> some View {
        let recipient = box.recipient(row.assignedActorID)
        let actorName = recipient?.name ?? "连接已失效"
        return NavigationLink { CollaborationDetail(item: row) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    AgentBrandGlyph(name: actorName, size: 24, circular: true)
                    Text(row.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(BojiStyle.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(row.state)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(row.waiting ? BojiStyle.iron : BojiStyle.graphite)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(row.waiting ? BojiStyle.signal : BojiStyle.sunk, in: Capsule())
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                }
                if let item = box.details[row.id], row.waiting && item.cursor == row.cursor {
                    if let p = item.proposal {
                        Text(p.headline(in: store)).font(.subheadline).foregroundStyle(BojiStyle.ink).lineLimit(2)
                    } else if let body = item.messages?.last?.body {
                        Text(body).font(.subheadline).foregroundStyle(BojiStyle.ink).lineLimit(2)
                    }
                }
                Text(actorName + " · " + dateFromISO(row.updatedAt).formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(BojiStyle.graphite)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .bojiCard(radius: 18, inset: 13, surface: row.waiting ? .accent : .card)
        }
        .buttonStyle(BojiPressStyle())
        .accessibilityIdentifier("collaborationRow_" + row.status)
    }
}

struct CollaborationDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: CollaborationItem
    @State private var busy = false
    @State private var error: String?
    @State private var transferring = false
    @State private var target = ""
    @State private var summary = ""
    @State private var copied = false
    @State private var undoing = false
    @State private var declining: WorkoutProposal?
    @FocusState private var composing: Bool

    private var box: CollaborationInbox { store.inbox }
    private var row: CollaborationItem { box.details[item.id] ?? item }
    private var canReply: Bool { !["cancelled", "expired"].contains(row.status) }
    private var latest: Bool { row.cursor == box.items.first(where: { $0.id == row.id })?.cursor }
    @State private var reply = ""
    @State private var replyAccount: String?
    @Environment(\.scenePhase) private var phase
    private func persistReply() {
        guard let replyAccount, replyAccount == store.credentials?.id else { return }
        box.saveReply(item.id, reply)
    }
    private var actorName: String {
        if let rec = box.recipient(row.assignedActorID) {
            return collaborationRecipientName(rec, among: box.recipients)
        }
        return "连接已失效"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard

                if row.status == "queued" {
                    queuedHandoffCard
                }

                ForEach(row.messages ?? []) { message in
                    if message.kind == "awaiting_approval", row.proposal != nil {
                        DisclosureGroup("查看 Agent 当时的说明") { messageBubble(message) }
                            .font(.subheadline).foregroundStyle(BojiStyle.graphite)
                    } else {
                        messageBubble(message).onAppear { if row.replyID == message.id { box.read(row) } }
                    }
                }

                if let p = row.proposal, let next = p.decodedWorkout {
                    BojiWorkoutProposalCard(
                        actorName: actorName,
                        badge: p.baseVersion == 0 ? "新建单次训练" : "仅调整本次训练",
                        summary: p.headline(in: store),
                        previous: store.record(p.recordID)?.decoded(Workout.self),
                        next: next,
                        footerHint: "保留已记录的组，长期计划不变",
                        disabled: !latest || busy
                    ) {
                        VStack(spacing: 8) {
                            Button {
                                composing = false
                                run { try await box.decide(p, accept: true, store: store) }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(BojiStyle.signal)
                                    Text("采纳调整")
                                }
                            }
                            .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
                            .disabled(!p.isCurrent(in: store) || box.blocked(p.recordID, store: store))
                            .accessibilityIdentifier("collaborationAccept")

                            HStack(spacing: 8) {
                                Button("继续讨论") { composing = true }
                                    .buttonStyle(BojiSecondaryButtonStyle())
                                Button("保持原计划") { declining = p }
                                .buttonStyle(BojiSecondaryButtonStyle())
                            }
                        }
                    }
                }

                if let saved = row.accepted {
                    acceptedReceiptCard(saved)
                }

                if transferring { transferView }

                secondaryManagementRow
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .agentCanvas()
        .navigationTitle("协作详情")
        .alert("拒绝这次调整？", isPresented: Binding(get: { declining != nil }, set: { if !$0 { declining = nil } }),
               presenting: declining) { proposal in
            Button("取消", role: .cancel) {}
            Button("确认拒绝", role: .destructive) {
                run { try await box.decide(proposal, accept: false, store: store) }
            }
        } message: { _ in Text("保持原计划，提案将移入最近协作。") }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.sync() }
        .task(id: item.id) {
            guard let api = store.api else { return }
            replyAccount = api.credentials.id
            reply = box.reply(item.id)
            do { try await box.load(item.id, api: api) } catch { self.error = error.localizedDescription }
        }
        .task(id: reply) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            persistReply()
        }
        .onDisappear { persistReply() }
        .onChange(of: phase) { _, state in if state != .active { persistReply() } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                ErrorNotice(message: error)
                if canReply && !transferring {
                    let replyTrimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                    let sendEnabled = !busy && latest && !replyTrimmed.isEmpty
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("追问或补充信息…", text: $reply, axis: .vertical)
                            .font(BojiType.body)
                            .lineLimit(1...4)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .frame(minHeight: 44)
                            .bojiSurface(.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .focused($composing)
                            .disabled(busy)
                            .accessibilityIdentifier("collaborationReply")

                        if composing { KeyboardCollapseButton { composing = false } }
                        Button {
                            BojiHaptics.pop()
                            composing = false
                            persistReply()
                            run {
                                try await box.act(row, "messages", store: store, prompt: replyTrimmed)
                                reply = ""
                            }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(sendEnabled ? BojiStyle.iron : BojiStyle.graphite.opacity(0.5))
                                .frame(width: 44, height: 44)
                                .bojiSurface(sendEnabled ? .signal : .card, in: Circle())
                        }
                        .buttonStyle(BojiPressStyle(haptic: false))
                        .disabled(!sendEnabled)
                        .accessibilityLabel("发送")
                        .accessibilityIdentifier("collaborationSendReply")
                    }
                }
            }
            .bojiStickyDock()
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AgentBrandGlyph(name: box.recipient(row.assignedActorID)?.name ?? "Agent", size: 32, circular: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(actorName).font(.subheadline.weight(.bold)).foregroundStyle(BojiStyle.ink)
                    Text(row.mode == "advice" ? "只给建议" : "仅本次训练 · 需你确认")
                        .font(.caption2)
                        .foregroundStyle(BojiStyle.graphite)
                }
                Spacer()
                Text(row.state)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(row.waiting ? BojiStyle.iron : BojiStyle.ink)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(row.waiting ? BojiStyle.signal : BojiStyle.sunk, in: Capsule())
            }
            if let context = row.context, !context.keys.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(context.keys, id: \.self) { id in
                            if let record = store.record(id) {
                                Label(record.title, systemImage: collaborationRecordIcon(record.kind))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(BojiStyle.card.opacity(0.85), in: Capsule())
                                    .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 0.8) }
                            }
                        }
                    }
                }
            }
        }
        .bojiCard(radius: 18, inset: 13)
    }

    private var queuedHandoffCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "paperplane.fill").font(.caption).foregroundStyle(BojiStyle.ink)
                Text("等待对方领取").font(.subheadline.weight(.semibold))
            }
            if let recipient = box.recipient(row.assignedActorID), recipient.role == "worker" {
                PickupLabel(recipient: recipient).font(.subheadline.weight(.semibold))
                Text("只有指定的 Mac 可以领取。可以继续训练，或在下方转交其他连接。")
                    .font(.footnote).foregroundStyle(BojiStyle.graphite)
            } else if !box.caps.paused, let recipient = box.recipient(row.assignedActorID),
                      let platform = box.externalDestination(recipient) {
                OpenAgentButton(provider: platform)
            } else if !box.caps.paused, box.recipient(row.assignedActorID) != nil {
            Button {
                BojiHaptics.tap()
                row.copyPickupInstruction()
                copied = true
            } label: {
                Label(copied ? "已复制领取指令" : "立即交给对方 · 复制指令", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(BojiSecondaryButtonStyle())

            if copied {
                HStack(spacing: 8) {
                    Link(destination: URL(string: "https://chatgpt.com/")!) {
                        Label("打开 ChatGPT", systemImage: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .bojiSurface(.card, in: Capsule())
                    }
                    Link(destination: URL(string: "https://claude.ai/")!) {
                        Label("打开 Claude", systemImage: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .bojiSurface(.card, in: Capsule())
                    }
                }
                .foregroundStyle(BojiStyle.ink)
                Text("粘贴到指定连接所在的客户端，复制不代表对方已接手。")
                    .font(.caption2)
                    .foregroundStyle(BojiStyle.graphite)
            }
            }
        }
        .bojiCard(radius: 18, inset: 14)
    }

    @ViewBuilder
    private func messageBubble(_ message: CollaborationItem.Message) -> some View {
        let isUser = message.author == "user"
        let isSystem = message.author == "system"
        if isSystem {
            Text(message.body)
                .font(.caption)
                .foregroundStyle(BojiStyle.graphite)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(BojiStyle.sunk.opacity(0.65), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            HStack(alignment: .top, spacing: 8) {
                if isUser { Spacer(minLength: 36) }
                else {
                    AgentBrandGlyph(name: author(message), size: 26, circular: true)
                        .padding(.top, 2)
                }
                VStack(alignment: isUser ? .trailing : .leading, spacing: 5) {
                    Text(author(message) + " · " + dateFromISO(message.createdAt).formatted(date: .omitted, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(BojiStyle.graphite)
                    Text(message.body)
                        .font(BojiType.subbody)
                        .foregroundStyle(isUser ? BojiStyle.chalk : BojiStyle.ink)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background {
                            if isUser {
                                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(BojiStyle.ink)
                            } else {
                                Color.clear.bojiSurface(
                                    .card,
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                            }
                        }
                }
                if !isUser { Spacer(minLength: 24) }
            }
        }
    }

    private func acceptedReceiptCard(_ saved: CollaborationItem.Accepted) -> some View {
        let canUndo = box.canUndo(saved, store: store)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(BojiStyle.ink)
                Text("已采纳本次调整").font(.subheadline.weight(.bold))
                Spacer()
                Text("v\(saved.version)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiStyle.graphite)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(BojiStyle.sunk, in: Capsule())
            }
            if let w = store.record(saved.recordID)?.decoded(Workout.self) {
                Text("\(w.title) · 已完成 \(w.completedSets)/\(w.totalSets) 组")
                    .font(.caption)
                    .foregroundStyle(BojiStyle.graphite)
            }
            if !canUndo {
                Text("训练已有后续修改或尚未同步，请在训练详情核对修改历史。")
                    .font(.caption2)
                    .foregroundStyle(BojiStyle.graphite)
            }
            Button {
                undoing = true
            } label: {
                Label("撤销本次调整", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(BojiSecondaryButtonStyle())
            .disabled(busy || !canUndo)
            .confirmationDialog("仅在训练尚无后续修改时撤销。", isPresented: $undoing) {
                Button("确认撤销", role: .destructive) {
                    run {
                        try await box.undo(saved, store: store)
                    }
                }
            }
        }
        .bojiCard(radius: 18, inset: 14, surface: .accent)
    }

    @ViewBuilder
    private var secondaryManagementRow: some View {
        let hasTransfer = box.recipients.contains(where: { $0.id != row.assignedActorID })
        let hasCancel = canReply && row.status != "completed"
        let hasRetry = row.status == "failed"
        if hasTransfer || hasCancel || hasRetry {
            HStack(spacing: 8) {
                if hasRetry {
                    Button("重试") { run { try await box.act(row, "retry", store: store) } }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.ink)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .bojiSurface(.card, in: Capsule())
                        .buttonStyle(BojiPressStyle())
                }
                if hasTransfer {
                    Button {
                        withAnimation(reduceMotion ? nil : BojiMotion.accordion) { transferring.toggle() }
                    } label: {
                        Label(transferring ? "取消转交" : "转交其他 Agent", systemImage: "arrow.triangle.swap")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.ink)
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .bojiSurface(.card, in: Capsule())
                    }
                    .buttonStyle(BojiPressStyle())
                }
                Spacer()
                if hasCancel {
                    Button("取消事项") { run { try await box.act(row, "cancel", store: store) } }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.danger)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .bojiSurface(.destructive, in: Capsule())
                        .buttonStyle(BojiPressStyle())
                }
            }
        }
    }

    private var transferView: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("转交给其他 Agent").font(.subheadline.weight(.bold))
            Menu {
                ForEach(box.recipients.filter { $0.id != row.assignedActorID }) { rec in
                    Button(collaborationRecipientName(rec, among: box.recipients)) { target = rec.id }
                }
            } label: {
                HStack {
                    if let selected = box.recipient(target) {
                        AgentBrandGlyph(name: selected.name, size: 22, circular: true)
                        Text(collaborationRecipientName(selected, among: box.recipients)).font(.subheadline.weight(.semibold))
                    } else {
                        Text("选择接收者").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(BojiStyle.graphite)
                }
                .padding(.horizontal, 12).frame(minHeight: 42)
                .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }
            }
            Text("只共享下面的摘要、关联记录和已确认调整的版本。原始对话不转交，待确认提案将失效。")
                .font(.caption2).foregroundStyle(BojiStyle.graphite)
            if let saved = row.accepted {
                Label("已采纳 · " + (store.record(saved.recordID)?.title ?? "单次训练") + " v\(saved.version)", systemImage: "checkmark.seal")
                    .font(.caption.weight(.medium))
            }
            TextField("写下允许共享的摘要", text: $summary, axis: .vertical).lineLimit(2...5).agentInput()
            Button("确认转交") {
                run {
                    try await box.act(row, "transfer", store: store, prompt: summary, target: target)
                    transferring = false; summary = ""; target = ""
                }
            }
            .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
            .disabled(busy || !latest || target.isEmpty || summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .bojiCard(radius: 18, inset: 14)
    }

    private func author(_ message: CollaborationItem.Message) -> String {
        if message.author == "user" { return "我" }
        if message.author == "system" { return "波吉" }
        return box.recipient(message.author)?.name ?? "原接收者"
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil
        Task {
            defer { busy = false }
            do { try await work() } catch { self.error = error.localizedDescription; await store.sync() }
        }
    }
}

// MARK: - 训练提案对比卡

struct BojiWorkoutProposalCard<Actions: View>: View {
    let actorName: String
    let badge: String
    let summary: String
    let previous: Workout?
    let next: Workout
    var footerHint: String? = "保留已记录的组，长期计划不变"
    var warning: String? = nil
    var disabled: Bool = false
    @ViewBuilder var actions: () -> Actions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedExerciseIDs: Set<String> = []
    @State private var showUnchanged = false
    @State private var showPreviousSheet = false

    private enum ChangeTag {
        case added, removed, modified(String), unchanged
        var text: String? {
            switch self {
            case .added: "新增"
            case .removed: "移除"
            case .modified(let label): label
            case .unchanged: nil
            }
        }
        var isChanged: Bool {
            if case .unchanged = self { return false }
            return true
        }
    }

    private struct ExerciseDiffItem: Identifiable {
        let id: String
        let exercise: Exercise
        let previous: Exercise?
        let tag: ChangeTag
        var activeSets: [TrainingSet] { exercise.sets.filter { $0.skipped != true } }
        var previousActiveSets: [TrainingSet] { previous?.sets.filter { $0.skipped != true } ?? [] }
    }

    private var diffItems: [ExerciseDiffItem] {
        guard let previous else {
            return next.exercises.map { ExerciseDiffItem(id: $0.id, exercise: $0, previous: nil, tag: .added) }
        }
        var items: [ExerciseDiffItem] = []
        let prevByID = Dictionary(uniqueKeysWithValues: previous.exercises.map { ($0.id, $0) })
        let nextIDs = Set(next.exercises.map(\.id))

        for ex in next.exercises {
            if let prev = prevByID[ex.id] {
                let prevCount = prev.sets.filter { $0.skipped != true }.count
                let nextCount = ex.sets.filter { $0.skipped != true }.count
                let delta = nextCount - prevCount
                let tag: ChangeTag
                if delta != 0 {
                    tag = .modified(delta > 0 ? "+\(delta) 组" : "\(delta) 组")
                } else if prev.name != ex.name {
                    tag = .modified("已替换")
                } else if prev.targets != ex.targets || prev.sets != ex.sets {
                    tag = .modified("调参数")
                } else {
                    tag = .unchanged
                }
                items.append(ExerciseDiffItem(id: ex.id, exercise: ex, previous: prev, tag: tag))
            } else {
                items.append(ExerciseDiffItem(id: ex.id, exercise: ex, previous: nil, tag: .added))
            }
        }
        for prev in previous.exercises where !nextIDs.contains(prev.id) {
            items.append(ExerciseDiffItem(id: "removed-" + prev.id, exercise: prev, previous: prev, tag: .removed))
        }
        return items
    }

    private var changedItems: [ExerciseDiffItem] { diffItems.filter { $0.tag.isChanged } }
    private var unchangedItems: [ExerciseDiffItem] { diffItems.filter { !$0.tag.isChanged } }

    private var previousTotalSets: Int {
        previous?.exercises.reduce(0) { $0 + $1.sets.filter { $0.skipped != true }.count } ?? 0
    }
    private var nextTotalSets: Int {
        next.exercises.reduce(0) { $0 + $1.sets.filter { $0.skipped != true }.count }
    }

    /// 聚焦单一变化动作时直接展示该动作的组数对比；多动作变化时展示整次训练组数对比。
    private var heroComparison: (prevCount: Int, nextCount: Int, prevDetail: String, nextDetail: String, deltaText: String?) {
        if changedItems.count == 1, let single = changedItems.first, let prev = single.previous {
            let pCount = single.previousActiveSets.count
            let nCount = single.tag.text == "移除" ? 0 : single.activeSets.count
            let pDetail = exerciseTargetShort(prev)
            let nDetail = single.tag.text == "移除" ? "已移除动作" : exerciseTargetShort(single.exercise)
            let delta = nCount - pCount
            let deltaText = delta == 0 ? single.tag.text : (delta > 0 ? "+\(delta) 组" : "\(delta) 组")
            return (pCount, nCount, pDetail, nDetail, deltaText)
        }
        let delta = nextTotalSets - previousTotalSets
        let prevExCount = previous?.exercises.count ?? 0
        let deltaText = delta == 0 ? (changedItems.isEmpty ? nil : "\(changedItems.count) 处微调") : (delta > 0 ? "+\(delta) 组" : "\(delta) 组")
        return (
            previousTotalSets,
            nextTotalSets,
            "\(prevExCount) 个动作",
            "\(next.exercises.count) 个动作",
            deltaText
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 顶部官方 Agent 头像 + 轻量徽标
            HStack(spacing: 8) {
                AgentBrandGlyph(name: actorName, size: 24, circular: true)
                Text("\(actorName) 建议")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BojiStyle.graphite)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(badge)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(BojiStyle.ink)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(BojiStyle.sunk.opacity(0.85), in: Capsule())
            }

            // 人话摘要标题
            VStack(alignment: .leading, spacing: 3) {
                Text(next.title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(BojiStyle.ink)
                if !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(BojiStyle.graphite)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // 方案 C 核心：左右并排「原安排 vs 调整后」极简对比双栏微卡
            if previous != nil {
                comparisonBento
            } else {
                newWorkoutOverview
            }

            // 紧凑结构化动作列表（彻底告别 \n 纯文本与 lat-pulldown 英文 ID）
            VStack(spacing: 7) {
                let primaryList = changedItems.isEmpty ? Array(diffItems.prefix(3)) : changedItems
                ForEach(primaryList) { item in
                    exerciseCompactRow(item)
                }
                if !unchangedItems.isEmpty && !changedItems.isEmpty {
                    Button {
                        BojiHaptics.tap()
                        withAnimation(reduceMotion ? nil : BojiMotion.accordion) { showUnchanged.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Text(showUnchanged ? "收起未变动作" : "其余 \(unchangedItems.count) 个未变动作")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(BojiStyle.graphite)
                            Spacer()
                            Image(systemName: showUnchanged ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiStyle.graphite)
                        }
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(BojiStyle.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if showUnchanged {
                        ForEach(unchangedItems) { item in
                            exerciseCompactRow(item)
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                }
            }

            // 保护声明 + 轻巧「原安排」入口
            HStack(spacing: 6) {
                if let footerHint {
                    Image(systemName: "checkmark.shield")
                        .font(.caption2)
                        .foregroundStyle(BojiStyle.graphite)
                    Text(footerHint)
                        .font(.caption2)
                        .foregroundStyle(BojiStyle.graphite)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if previous != nil {
                    Button {
                        BojiHaptics.tap()
                        showPreviousSheet = true
                    } label: {
                        HStack(spacing: 2) {
                            Text("原安排")
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(BojiStyle.warn)
            }

            actions()
        }
        .bojiCard(radius: 22, inset: 15)
        .disabled(disabled)
        .sheet(isPresented: $showPreviousSheet) {
            if let previous {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(previous.exercises) { ex in
                                structuredExerciseDetailCard(ex, badge: nil)
                            }
                            if !previous.notes.isEmpty {
                                Text(previous.notes).font(.subheadline).foregroundStyle(BojiStyle.graphite).bojiCard()
                            }
                        }
                        .padding(18)
                    }
                    .pageCanvas()
                    .navigationTitle("原训练安排")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { showPreviousSheet = false } }
                    }
                }
                .paperSheet()
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var comparisonBento: some View {
        let cmp = heroComparison
        return HStack(spacing: 9) {
            // 左栏：原安排
            VStack(alignment: .leading, spacing: 5) {
                Text("原安排")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BojiStyle.graphite)
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(cmp.prevCount)")
                        .font(.numeral(26, weight: .bold))
                        .foregroundStyle(BojiStyle.ink.opacity(0.72))
                    Text("组")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                }
                Text(cmp.prevDetail)
                    .font(.caption2)
                    .foregroundStyle(BojiStyle.graphite)
                    .lineLimit(1)
                setDotsRow(active: cmp.prevCount, removed: 0, added: 0, muted: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(BojiStyle.sunk.opacity(0.55), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(BojiStyle.line.opacity(0.7), lineWidth: 0.8)
            }

            // 右栏：调整后（方案 C 标志荧光绿左竖条）
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Text("调整后")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                    Spacer(minLength: 2)
                    if let deltaText = cmp.deltaText {
                        Text(deltaText)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(BojiStyle.iron)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(BojiStyle.signal, in: Capsule())
                    }
                }
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(cmp.nextCount)")
                        .font(.numeral(26, weight: .bold))
                        .foregroundStyle(BojiStyle.ink)
                    Text("组")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.ink)
                }
                Text(cmp.nextDetail)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(BojiStyle.graphite)
                    .lineLimit(1)
                let removed = max(0, cmp.prevCount - cmp.nextCount)
                let added = max(0, cmp.nextCount - cmp.prevCount)
                let kept = min(cmp.prevCount, cmp.nextCount)
                setDotsRow(active: kept, removed: removed, added: added, muted: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)
            .padding(.trailing, 11)
            .padding(.vertical, 11)
            .background(BojiStyle.card.opacity(0.92), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(BojiStyle.signal)
                    .frame(width: 3.5)
                    .padding(.vertical, 8)
                    .padding(.leading, 4)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(BojiStyle.line.opacity(0.9), lineWidth: 0.9)
            }
        }
    }

    private var newWorkoutOverview: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text("动作数量").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(next.exercises.count)").font(.numeral(26, weight: .bold)).foregroundStyle(BojiStyle.ink)
                    Text("个").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(BojiStyle.sunk.opacity(0.5), in: RoundedRectangle(cornerRadius: 15, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("总训练组").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text("\(nextTotalSets)").font(.numeral(26, weight: .bold)).foregroundStyle(BojiStyle.ink)
                    Text("组").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14).padding(.trailing, 11).padding(.vertical, 11)
            .background(BojiStyle.card.opacity(0.92), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(alignment: .leading) {
                Capsule().fill(BojiStyle.signal).frame(width: 3.5).padding(.vertical, 8).padding(.leading, 4)
            }
        }
    }

    @ViewBuilder
    private func setDotsRow(active: Int, removed: Int, added: Int, muted: Bool) -> some View {
        let total = active + removed + added
        if total > 0 && total <= 10 {
            HStack(spacing: 4) {
                ForEach(0..<active, id: \.self) { _ in
                    Circle()
                        .fill(muted ? BojiStyle.graphite.opacity(0.45) : BojiStyle.ink)
                        .frame(width: 7, height: 7)
                }
                ForEach(0..<added, id: \.self) { _ in
                    Circle()
                        .fill(BojiStyle.signal)
                        .overlay { Circle().strokeBorder(BojiStyle.ink.opacity(0.35), lineWidth: 0.6) }
                        .frame(width: 7.5, height: 7.5)
                }
                ForEach(0..<removed, id: \.self) { _ in
                    ZStack {
                        Circle().strokeBorder(BojiStyle.graphite.opacity(0.45), lineWidth: 1)
                        Rectangle()
                            .fill(BojiStyle.graphite.opacity(0.5))
                            .frame(width: 9, height: 1)
                            .rotationEffect(.degrees(-45))
                    }
                    .frame(width: 7.5, height: 7.5)
                }
            }
            .padding(.top, 2)
        } else if total > 10 {
            SetTicks(completed: active + added, total: total, done: muted ? BojiStyle.graphite.opacity(0.45) : BojiStyle.ink, empty: BojiStyle.line)
                .padding(.top, 3)
        }
    }

    private func exerciseCompactRow(_ item: ExerciseDiffItem) -> some View {
        let expanded = expandedExerciseIDs.contains(item.id)
        let ex = item.exercise
        let isRemoved: Bool = if case .removed = item.tag { true } else { false }
        let part = bojiBodyPartLabel(ex.bodyPart ?? ex.catalogEntry?.bodyParts.first)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                BojiHaptics.tap()
                withAnimation(reduceMotion ? nil : BojiMotion.accordion) {
                    if expanded { expandedExerciseIDs.remove(item.id) }
                    else { expandedExerciseIDs.insert(item.id) }
                }
            } label: {
                HStack(spacing: 9) {
                    Circle()
                        .fill(isRemoved ? BojiStyle.graphite.opacity(0.35) : (ex.kind == "cardio" ? Color(hex: 0x2F9B6E) : BojiStyle.muscle))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(ex.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isRemoved ? BojiStyle.graphite : BojiStyle.ink)
                                .strikethrough(isRemoved)
                                .lineLimit(1)
                            if let tagText = item.tag.text {
                                Text(tagText)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(isRemoved ? BojiStyle.danger : BojiStyle.ink)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(
                                        (isRemoved ? BojiStyle.danger.opacity(0.12) : BojiStyle.signal.opacity(0.42)),
                                        in: Capsule()
                                    )
                            }
                        }
                        HStack(spacing: 5) {
                            tagBadge(ex.kind == "cardio" ? "有氧" : "力量")
                            if let part { tagBadge(part) }
                            if let equip = ex.equipment, !equip.isEmpty, equip != "无器械" {
                                tagBadge(equip)
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Text(isRemoved ? "已移除" : "\(item.activeSets.count) 组" + shortLoadSuffix(ex))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                        .monospacedDigit()
                        .lineLimit(1)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                exerciseExpandedSetsStrip(item)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(BojiStyle.card.opacity(0.86), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(BojiStyle.line.opacity(0.85), lineWidth: 0.85)
        }
    }

    /// 展开后的横向视觉组卡片（彻底替代「第 1 组 · 待练 / 第 2 组 · 待练」TXT 竖排文字）。
    private func exerciseExpandedSetsStrip(_ item: ExerciseDiffItem) -> some View {
        let active = item.activeSets
        let prevCount = item.previousActiveSets.count
        let removedCount = max(0, prevCount - active.count)
        let isRemoved: Bool = if case .removed = item.tag { true } else { false }
        let targetLine = exerciseTargetShort(item.exercise)

        return VStack(alignment: .leading, spacing: 6) {
            if let note = item.exercise.replacementNote, !note.isEmpty {
                Text(note).font(.caption2).foregroundStyle(BojiStyle.graphite)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if !isRemoved {
                        ForEach(Array(active.enumerated()), id: \.element.id) { idx, set in
                            let isAdded = item.previous != nil && idx >= prevCount
                            setMiniTile(
                                index: idx + 1,
                                state: set.completed ? "已完成" : "待练",
                                metric: setMetricLine(set, fallback: targetLine),
                                accent: set.completed ? .completed : (isAdded ? .added : .normal)
                            )
                        }
                        ForEach(0..<removedCount, id: \.self) { offset in
                            setMiniTile(
                                index: active.count + offset + 1,
                                state: "移除",
                                metric: "已削减",
                                accent: .removed
                            )
                        }
                    } else {
                        ForEach(Array(item.previousActiveSets.enumerated()), id: \.element.id) { idx, _ in
                            setMiniTile(index: idx + 1, state: "移除", metric: "原安排", accent: .removed)
                        }
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private enum SetTileAccent { case normal, completed, added, removed }

    private func setMiniTile(index: Int, state: String, metric: String, accent: SetTileAccent) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(String(format: "%02d", index))
                    .font(.numeral(14, weight: .bold))
                    .foregroundStyle(accent == .removed ? BojiStyle.graphite.opacity(0.6) : BojiStyle.ink)
                Spacer(minLength: 2)
                if accent == .completed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(BojiStyle.ink)
                }
            }
            Text(state)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent == .removed ? BojiStyle.danger : BojiStyle.graphite)
            Text(metric)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accent == .removed ? BojiStyle.graphite.opacity(0.6) : BojiStyle.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(minWidth: 74, alignment: .leading)
        .background(
            accent == .completed ? BojiStyle.signal.opacity(0.22)
                : accent == .added ? BojiStyle.signal.opacity(0.14)
                : accent == .removed ? BojiStyle.paper.opacity(0.45)
                : BojiStyle.paper,
            in: shape
        )
        .overlay {
            if accent == .removed {
                shape.strokeBorder(BojiStyle.danger.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            } else {
                shape.strokeBorder(accent == .normal ? BojiStyle.line : BojiStyle.ink.opacity(0.18), lineWidth: 0.85)
            }
        }
    }

    private func structuredExerciseDetailCard(_ ex: Exercise, badge: String?) -> some View {
        let active = ex.sets.filter { $0.skipped != true }
        let targetLine = exerciseTargetShort(ex)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ex.name).font(.subheadline.weight(.bold)).foregroundStyle(BojiStyle.ink)
                Spacer()
                Text("\(active.count) 组 · \(targetLine)").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(active.enumerated()), id: \.element.id) { idx, set in
                        setMiniTile(
                            index: idx + 1,
                            state: set.completed ? "已完成" : "待练",
                            metric: setMetricLine(set, fallback: targetLine),
                            accent: set.completed ? .completed : .normal
                        )
                    }
                }
            }
        }
        .bojiCard(radius: 16, inset: 12)
    }

    private func tagBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(BojiStyle.graphite)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(BojiStyle.sunk.opacity(0.72), in: Capsule())
    }

    private func exerciseTargetShort(_ ex: Exercise) -> String {
        if let t = ex.targets {
            return targetsSummary(t, kind: ex.kind, load: ex.loadMode)
        }
        if let first = ex.sets.first(where: { $0.skipped != true }) {
            let line = setMetricLine(first, fallback: "")
            if !line.isEmpty { return line }
        }
        return "按体感执行"
    }

    private func shortLoadSuffix(_ ex: Exercise) -> String {
        if let w = ex.targets?.weightKg ?? ex.sets.first(where: { $0.skipped != true })?.weightKg {
            return " · \(w.massText)"
        }
        if let r = ex.targets?.reps ?? ex.sets.first(where: { $0.skipped != true })?.reps {
            return " · \(r) 次"
        }
        return ""
    }

    private func setMetricLine(_ set: TrainingSet, fallback: String) -> String {
        if let w = set.weightKg, let r = set.reps { return "\(w.massText)×\(r)" }
        if let w = set.weightKg { return "\(w.massText)" }
        if let r = set.reps { return "\(r) 次" }
        if let s = set.durationSeconds { return "\(s.short) 秒" }
        if let d = set.distanceKm { return "\(d.short) km" }
        return fallback.isEmpty ? "目标值" : fallback
    }
}

struct DeliveryPreferences: View {
    @Environment(AppStore.self) private var store
    @State private var error: String?
    @State private var custom = ""
    @State private var time = Date()
    @State private var copied = false
    private var box: CollaborationInbox { store.inbox }
    private let modes = ["手动检查", "实时通知", "每 15 分钟", "每 30 分钟", "每小时", "每天指定时间", "自定义周期"]
    @State private var choice = "每 30 分钟"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "默认接收者") {
                    VStack(spacing: 0) {
                        ForEach(Array(box.recipients.enumerated()), id: \.element.id) { idx, actor in
                            if idx > 0 { Divider() }
                            let isSelected = actor.id == box.selected
                            Button {
                                BojiHaptics.tick()
                                box.select(actor.id)
                            } label: {
                                HStack(spacing: 10) {
                                    AgentBrandGlyph(name: actor.name, size: 30, circular: true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(collaborationRecipientName(actor, among: box.recipients))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(BojiStyle.ink)
                                        Text(actor.lastCheck.map { "上次检查 " + dateFromISO($0).formatted(.relative(presentation: .named)) } ?? "等待首次检查")
                                            .font(.caption2)
                                            .foregroundStyle(BojiStyle.graphite)
                                    }
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(BojiStyle.ink)
                                    }
                                }
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let actor = box.recipient(box.selected) {
                    if actor.role == "worker" {
                        BojiSectionCard(title: "接收方式") {
                            Label { PickupLabel(recipient: actor) } icon: { Image(systemName: "desktopcomputer") }
                                .font(.subheadline)
                                .foregroundStyle(BojiStyle.ink)
                        }
                    } else {
                        BojiSectionCard(
                            title: "接收方式",
                            footer: choice == "实时通知"
                                ? "协作通知只包含编号、版本和时间，原有记录推送设置仍然有效。"
                                : choice == "手动检查"
                                ? "发起协作后，可在详情页手动复制领取指令交给对方。"
                                : "请在外部 Agent 配置并启用定时任务。仅在此复制指令不会自动启动，平台可能对每次检查计费。"
                        ) {
                            VStack(alignment: .leading, spacing: 12) {
                                TagFlowLayout(spacing: 7) {
                                    ForEach(modes, id: \.self) { mode in
                                        let active = choice == mode
                                        Button {
                                            BojiHaptics.tick()
                                            choice = mode
                                        } label: {
                                            Text(mode)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(active ? BojiStyle.chalk : BojiStyle.ink)
                                                .padding(.horizontal, 11).padding(.vertical, 7)
                                                .background(active ? BojiStyle.ink : BojiStyle.sunk.opacity(0.65), in: Capsule())
                                        }
                                        .buttonStyle(BojiPressStyle(haptic: false))
                                    }
                                }

                                if choice == "实时通知" {
                                    Divider()
                                    if box.caps.hooks.isEmpty {
                                        Text("请先在「管理」页配置推送地址。")
                                            .font(.caption).foregroundStyle(BojiStyle.graphite)
                                    } else {
                                        ForEach(box.caps.hooks) { hook in
                                            let bound = actor.hookID == hook.id
                                            Button {
                                                BojiHaptics.tap()
                                                bind(actor.id, hook.id)
                                            } label: {
                                                HStack {
                                                    Label(hook.name, systemImage: "bell.badge")
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(BojiStyle.ink)
                                                    Spacer()
                                                    if bound {
                                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(BojiStyle.ink)
                                                    }
                                                }
                                                .padding(.vertical, 6)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                } else {
                                    if choice == "每天指定时间" {
                                        Divider()
                                        DatePicker("检查时间", selection: $time, displayedComponents: .hourAndMinute)
                                            .font(.subheadline)
                                    }
                                    if choice == "自定义周期" {
                                        TextField("例如：工作日 18 点", text: $custom).agentInput()
                                    }
                                    Button {
                                        BojiHaptics.success()
                                        let period = choice == "自定义周期" ? custom : choice == "每天指定时间" ? "每天 " + time.formatted(date: .omitted, time: .shortened) : choice
                                        UIPasteboard.general.string = "\(period)检查 Boji 的 list_requests，无待办立即结束。用 get_request 核对 revision、授权及关联记录，用 claim_request 领取，直接用 task.id。按最新进度处理，只建议或提交单次提案，保护已完成组，不修改长期计划。问题放在 questions，用 finish_external_task 返回结论、证据或失败原因。"
                                        copied = true
                                        if actor.hookID != nil { bind(actor.id, nil, period) } else { box.setSchedule(actor.id, period) }
                                    } label: {
                                        Label(copied ? "已复制，等待外部配置" : "复制定时配置指令", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    }
                                    .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
                                    .disabled(choice == "自定义周期" && custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }
                            }
                        }
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .agentCanvas()
        .navigationTitle("接收协作请求")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: box.selected, initial: true) { _, id in
            let preference = box.configuredSchedule(id) ?? "每 30 分钟"
            choice = box.recipient(id)?.hookID != nil ? "实时通知" : (modes.contains(preference) ? preference : "自定义周期")
            if choice == "自定义周期" { custom = box.schedule(id) }
            copied = false
        }
        .onChange(of: choice) { _, _ in copied = false }
    }

    private func bind(_ id: String, _ hook: String?, _ period: String = "实时通知") {
        guard let api = store.api else { return }
        Task {
            do {
                _ = try await api.send("/v1/collaboration/delivery", body: ["actorID": id, "hookID": hook], as: OKResponse.self)
                guard api.credentials.id == store.credentials?.id else { return }
                box.setSchedule(id, period); await store.sync()
            } catch { self.error = error.localizedDescription }
        }
    }
}
