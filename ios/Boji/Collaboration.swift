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
        if !worker.authReady { return "Mac 在线 · Codex 未登录" }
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
            for item in disk.items where (item.waiting || details[item.id] != nil) && details[item.id]?.cursor != item.cursor {
                try await load(item.id, api: api)
                guard accountID == id else { return }
            }
            if changed || !rows.isEmpty { persist() }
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
        await store.sync()
    }
}

// MARK: - 协作名称与语义辅助

private func collaborationRecipientName(_ recipient: CollaborationRecipient, among all: [CollaborationRecipient]) -> String {
    let duplicates = all.filter { $0.name == recipient.name }.count
    return duplicates > 1 ? "\(recipient.name) (\(recipient.id.prefix(4)))" : recipient.name
}

struct CollaborationRoutingHeader: View {
    @Environment(AppStore.self) private var store
    @Binding var draft: CollaborationDraft
    let recipients: [CollaborationRecipient]
    private var box: CollaborationInbox { store.inbox }
    private var receiver: CollaborationRecipient? { recipients.first { $0.id == draft.assignedActorID } }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(recipients) { item in
                    Button {
                        BojiHaptics.tick()
                        draft.assignedActorID = item.id
                        if !item.canPropose { draft.mode = "advice" }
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
                        AgentBrandGlyph(name: receiver.name, size: 26, circular: true)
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
                .padding(.leading, 6)
                .padding(.trailing, 11)
                .frame(minHeight: 38)
                .bojiSurface(.card, in: Capsule())
            }

            .accessibilityIdentifier("collaborationRecipient")

            Spacer(minLength: 4)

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
                Label(title, systemImage: "bubble.left.and.text.bubble.right")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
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
            ScrollView {
                CollaborationComposer(source: source, initial: context, suggestion: suggestion, proposal: proposal, close: { dismiss() })
                    .padding(16)
            }.agentCanvas().navigationTitle("发起协作").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.paperSheet().presentationDetents([.medium, .large])
    }
}

struct CollaborationComposer: View {
    @Environment(AppStore.self) private var store
    var source = "agent"
    var initial = CollaborationContext()
    var suggestion = ""
    var proposal = false
    var close: (() -> Void)?
    @State private var error: String?
    @State private var adding = false
    @State private var expanded = false
    @FocusState private var enteringPrompt: Bool
    @State private var submitted = false
    @State private var account = ""
    @State private var draft = CollaborationDraft(assignedActorID: "", prompt: "", mode: "advice", source: "agent", context: .init())
    private var box: CollaborationInbox { store.inbox }
    private var receiver: CollaborationRecipient? { box.recipient(draft.assignedActorID) }
    private var key: String { [source,initial.workoutID ?? "",initial.exerciseID ?? "",initial.setID ?? ""].joined(separator: "-") }
    private var contextWorkout: Workout? { store.record(draft.context.workoutID ?? "")?.decoded(Workout.self) }
    private var focused: Exercise? { contextWorkout?.exercises.first { $0.id == draft.context.exerciseID } }
    private var compact: Bool { source == "agent" && !expanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if compact && draft.prompt.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        shortcut("调整训练", "请帮我调整本次训练，", true)
                        shortcut("训练复盘", "请复盘最近一次训练并给出下次建议。")
                        shortcut("安排下次", "请帮我安排下一次训练，", true)
                        shortcut("分析饮食", "请分析今天已经吃过的食物和营养。")
                    }
                }
            }
            HStack {
                Menu {
                    ForEach(box.recipients) { item in
                        Button(item.label) {
                            draft.assignedActorID = item.id
                            if !item.canPropose { draft.mode = "advice" }
                        }
                    }
                } label: {
                    Label(receiver?.label ?? "选择接收者", systemImage: "person.crop.circle")
                        .lineLimit(1).font(.subheadline.weight(.medium))
                }
                Spacer()
                Menu {
                    Button("只给建议") { draft.mode = "advice" }
                    if receiver?.canPropose == true && source != "meal" {
                        Button("提案需我确认") { draft.mode = "proposal" }
                    }
                } label: {
                    Label(draft.mode == "proposal" ? "提案需我确认" : "只给建议", systemImage: "chevron.down")
                        .font(.caption.weight(.medium))
                }.accessibilityIdentifier("collaborationMode")
            }
            if let receiver, !compact || source == "workout_editor" {
                Text(receiver.role == "worker" ? "由指定 Mac 接手。可以继续训练。" :
                     "接收偏好 · " + box.schedule(receiver.id) + "。可以继续训练，也可以手动提醒。")
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            if !compact {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                    ForEach(draft.context.keys, id: \.self) { id in
                        Button { draft.context.remove(id) } label: {
                            Label(store.record(id)?.title ?? "关联记录不可用", systemImage: "xmark.circle")
                        }.font(.subheadline)
                    }
                    if let workout = contextWorkout {
                        Text("已完成 \(workout.completedSets)/\(workout.totalSets) 组 · 发送后读取最新进度").font(.caption)
                        Picker("关联动作", selection: Binding(get: { draft.context.exerciseID ?? "" }, set: {
                            draft.context.exerciseID = $0.isEmpty ? nil : $0; draft.context.setID = nil
                        })) {
                            Text("整次训练").tag("")
                            ForEach(workout.exercises) { Text($0.name).tag($0.id) }
                        }
                        if let focused {
                            Picker("关联组", selection: Binding(get: { draft.context.setID ?? "" }, set: { draft.context.setID = $0.isEmpty ? nil : $0 })) {
                                Text("全部组").tag("")
                                ForEach(Array(focused.sets.enumerated()), id: \.element.id) { i, set in Text("第 \(i+1) 组").tag(set.id) }
                            }
                        }
                    }
                    if let from = draft.context.from, let to = draft.context.to {
                        Text(dateFromISO(from).formatted(date: .abbreviated, time: .omitted) + " – " + dateFromISO(to).formatted(date: .abbreviated, time: .omitted)).font(.caption)
                    }
                    Text("移除关联不会更改已有资料权限。").font(.caption).foregroundStyle(BojiStyle.graphite)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: source == "agent" ? 145 : (contextWorkout == nil && draft.context.keys.count <= 1 ? 82 : 180))
            }
            HStack(alignment: .bottom, spacing: 9) {
                Menu {
                    Button("添加记录") { adding = true }
                    if source == "agent" { Button(expanded ? "收起关联" : "查看关联") { expanded.toggle() } }
                } label: {
                    Image(systemName: draft.context.keys.isEmpty ? "plus.circle" : "paperclip.circle.fill")
                        .font(.title2).frame(width: 36, height: 44)
                }.accessibilityLabel("管理关联资料，共 \(draft.context.keys.count) 条")
                TextField("告诉你的 Agent…", text: $draft.prompt, axis: .vertical)
                    .lineLimit(1...4).padding(11).background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 14))
                    .focused($enteringPrompt).accessibilityIdentifier("collaborationPrompt")
                Button { submit() } label: {
                    Image(systemName: "arrow.up").font(.headline).frame(width: 44, height: 44)
                        .background(BojiStyle.signal, in: Circle())
                }.accessibilityLabel("发送请求").accessibilityIdentifier("sendCollaboration")
                    .disabled(receiver == nil || box.caps.paused || draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.prompt.count > 12000)
            }
            ErrorNotice(message: error)
        }.foregroundStyle(BojiStyle.ink)
        .onChange(of: store.credentials?.id, initial: true) { _, id in
            account = id ?? ""
            draft = box.draft(key) ?? fresh(suggestion, proposal)
        }
        .onChange(of: draft) { _, value in
            if !submitted && store.credentials?.id == account { box.saveDraft(key, value.prompt.isEmpty && value.context.keys.isEmpty ? nil : value) }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                List(store.records.filter { !$0.archived && !draft.context.keys.contains($0.id) &&
                    receiver?.kinds?.contains($0.kind) != false }, id: \.id) { record in
                    Button {
                        if record.kind == "workout" && draft.context.workoutID == nil { draft.context.workoutID = record.id }
                        else { draft.context.recordIDs.append(record.id) }
                        expanded = true; adding = false
                    } label: {
                        VStack(alignment: .leading) {
                            Text(record.title)
                            Text(dateFromISO(record.updatedAt).formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.navigationTitle("关联资料").toolbar { Button("完成") { adding = false } }
            }.paperSheet()
        }
    }
    private func fresh(_ text: String, _ wantsProposal: Bool) -> CollaborationDraft {
        .init(assignedActorID: box.selected, prompt: text, mode: wantsProposal && box.recipient(box.selected)?.canPropose == true ? "proposal" : "advice", source: source, context: initial)
    }
    private func shortcut(_ title: String, _ text: String, _ wantsProposal: Bool = false) -> some View {
        Button(title) {
            draft = fresh(text, wantsProposal)
            if title == "分析饮食" { draft.context.recordIDs = store.today("meal").map(\.id) }
            if title == "训练复盘" {
                draft.context.workoutID = TrainingReport.eligible(store.analyticsEntries, now: Date()).max { $0.occurredAt < $1.occurredAt }?.id
            }
            if title == "调整训练" {
                draft.context.workoutID = store.openWorkoutSessions.first?.id ?? ScheduledWorkout.on(Date(), calendar: .current, workouts: trainingHomeWorkouts(store)).first?.id
            }
            expanded = !draft.context.keys.isEmpty
        }.font(.caption.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8).background(BojiStyle.sunk, in: Capsule())
    }
    private func submit() {
        do {
            try box.enqueue(draft, key: key, store: store)
            enteringPrompt = false
            submitted = close != nil
            draft = fresh("", false); expanded = false; error = nil
            close?()
        } catch { self.error = error.localizedDescription }
    }
}

struct CollaborationList: View {
    @Environment(AppStore.self) private var store
    @State private var all = false
    private var box: CollaborationInbox { store.inbox }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let selected = box.recipient(box.selected) {
                HStack {
                    Text(selected.label).font(.headline)
                    Spacer()
                    NavigationLink { DeliveryPreferences() } label: {
                        Text(selected.role == "worker" ? "Mac 接手" : box.schedule(selected.id)).font(.caption)
                    }
                }
                Text(selected.lastCheck.map { "上次检查 " + dateFromISO($0).formatted() } ?? "等待首次检查")
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            if box.caps.paused { Text("协作已暂停，待发送请求保留在本机。").font(.subheadline) }
            ErrorNotice(message: box.warning)
            ForEach(box.pending) { draft in
                HStack {
                    Text(draft.prompt).lineLimit(2)
                    Spacer()
                    Text("等待同步").font(.caption).accessibilityIdentifier("collaborationPending")
                    Button("取消") { box.removePending(draft.id) }
                }.agentCard()
            }
            let waiting = box.items.filter(\.waiting)
            if !waiting.isEmpty { Text("等待你处理 · \(waiting.count)").font(.headline) }
            ForEach(waiting) { row in link(row) }
            let rest = box.items.filter { !$0.waiting }
            if !rest.isEmpty { Text("最近协作").font(.headline) }
            ForEach(Array(rest.prefix(all ? rest.count : 5))) { row in link(row) }
            if rest.count > 5 { Button(all ? "收起" : "查看全部协作") { all.toggle() } }
            if box.ready && box.items.isEmpty && box.pending.isEmpty {
                Text("从下方发起第一项协作，或在训练中选择「与 Agent 协作」。").font(.subheadline)
            }
        }.padding(.horizontal, 18).padding(.vertical, 10)
    }
    private func link(_ row: CollaborationItem) -> some View {
        NavigationLink { CollaborationDetail(item: row) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(row.title).font(.subheadline.bold()).lineLimit(2)
                    Spacer()
                    Text(row.state).font(.caption.weight(.semibold)).foregroundStyle(row.waiting ? BojiStyle.green : BojiStyle.graphite)
                    Image(systemName:"chevron.right").font(.caption)
                }
                if let item = box.details[row.id], row.waiting && item.cursor == row.cursor {
                    if let p = item.proposal { Text(p.summary).font(.subheadline) }
                    else if let body = item.messages?.last?.body { Text(body).lineLimit(3).font(.subheadline) }
                }
                Text((box.recipient(row.assignedActorID)?.name ?? "连接已失效") + " · " + dateFromISO(row.updatedAt).formatted())
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
            }.frame(maxWidth: .infinity, alignment: .leading).agentCard(18, inset: 14)
        }.buttonStyle(.plain).accessibilityIdentifier("collaborationRow_" + row.status)
    }
}

struct CollaborationDetail: View {
    @Environment(AppStore.self) private var store
    let item: CollaborationItem
    @State private var busy = false
    @State private var error: String?
    @State private var transferring = false
    @State private var target = ""
    @State private var summary = ""
    @State private var copied = false
    @State private var undoing = false
    @FocusState private var composing: Bool
    private var box: CollaborationInbox { store.inbox }
    private var row: CollaborationItem { box.details[item.id] ?? item }
    private var canReply: Bool { !["cancelled", "expired"].contains(row.status) }
    private var latest: Bool { row.cursor == box.items.first(where: { $0.id == row.id })?.cursor }
    private var reply: Binding<String> { Binding(get: { box.reply(item.id) }, set: { box.saveReply(item.id, $0) }) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(box.recipient(row.assignedActorID)?.label ?? "连接已失效").font(.headline)
                    Spacer()
                    Text(row.state).font(.subheadline.bold())
                }
                Text(row.mode == "advice" ? "只给建议" : "仅本次训练 · 需你确认").font(.caption)
                if let context = row.context {
                    ForEach(context.keys, id: \.self) { id in
                        if let record = store.record(id) {
                            Label(record.title, systemImage: "paperclip").font(.subheadline)
                        }
                    }
                }
                if row.status == "queued" {
                    Button(copied ? "已复制领取指令" : "立即交给对方 · 复制指令") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text":"请通过 Boji MCP 调用 get_request 读取事项 \(item.id)，核对权限和版本，再用 claim_request 领取。使用返回的 task.id 处理并交回结果。"]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                        copied = true
                    }.buttonStyle(.bordered)
                    if copied {
                        HStack {
                            Link("打开 ChatGPT", destination: URL(string:"https://chatgpt.com/")!)
                            Link("打开 Claude", destination: URL(string:"https://claude.ai/")!)
                        }
                        Text("粘贴到指定连接所在的客户端。复制不代表对方已接手。").font(.caption)
                    }
                }
                ForEach(row.messages ?? []) { message in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(author(message) + " · " + dateFromISO(message.createdAt).formatted())
                            .font(.caption).foregroundStyle(BojiStyle.graphite)
                        Text(message.body).font(.body).textSelection(.enabled)
                    }.agentCard(16, inset: 13)
                }
                if let p = row.proposal, let next = p.decodedWorkout {
                    VStack(alignment: .leading, spacing: 11) {
                        Text(p.baseVersion == 0 ? "新建单次训练" : "仅调整本次训练").font(.headline)
                        Text(p.headline(in: store))
                        if p.summary != p.headline(in: store) {
                            DisclosureGroup("原始说明") { Text(p.summary) }
                        }
                        ProposalDiff(previous: store.record(p.recordID)?.decoded(Workout.self), next: next)
                        Text("保留已记录的组，长期计划不变。").font(.caption)
                        Button("采纳调整") { composing = false; run { try await box.decide(p, accept: true, store: store) } }
                            .buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).accessibilityIdentifier("collaborationAccept")
                        HStack {
                            Button("继续讨论") { composing = true }
                            Spacer()
                            Button("忽略") { run { try await box.decide(p, accept: false, store: store) } }
                        }.frame(minHeight: 44)
                    }.agentCard().disabled(!latest || busy)
                }
                if let saved = row.accepted {
                    if let w = store.record(saved.recordID)?.decoded(Workout.self) {
                        Text("\(w.title) · 已完成 \(w.completedSets)/\(w.totalSets) 组").font(.subheadline)
                    }
                    let canUndo = store.record(saved.recordID)?.serverVersion == saved.version
                    if !canUndo { Text("训练已有后续修改或尚未同步。请在训练详情核对修改历史。").font(.caption) }
                    Button("撤销本次调整") { undoing = true }.disabled(busy || !canUndo)
                        .confirmationDialog("仅在训练尚无后续修改时撤销。", isPresented: $undoing) {
                            Button("确认撤销", role: .destructive) {
                                run {
                                    guard let api = store.api, !store.pending.contains(where: { $0.recordID == saved.recordID }),
                                          store.record(saved.recordID)?.conflict == nil else { throw APIError(message:"请先同步本机训练。") }
                                    _ = try await api.send("/v1/tasks/" + saved.taskID + "/undo", body: TaskUndoBody(), as: EmptyResponse.self)
                                    await store.sync()
                                }
                            }
                        }
                }
                if row.status == "failed" { Button("重试") { run { try await box.act(row,"retry",store: store) } } }
                if box.recipients.contains(where: { $0.id != row.assignedActorID }) {
                    Button("转交其他 Agent") { transferring.toggle() }
                }
                if transferring { transferView }
                if canReply && row.status != "completed" {
                    Button("取消本事项", role: .destructive) { run { try await box.act(row,"cancel",store: store) } }
                }
            }.padding(18)
        }.scrollDismissesKeyboard(.interactively).agentCanvas().navigationTitle("协作详情").navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.sync() }
            .task(id: item.id) {
                guard let api = store.api else { return }
                do { try await box.load(item.id, api: api) } catch { self.error = error.localizedDescription }
            }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    ErrorNotice(message: error)
                    if canReply && !transferring {
                        HStack {
                            TextField("追问或补充信息", text: reply, axis: .vertical).lineLimit(1...5).agentInput().focused($composing)
                                .accessibilityIdentifier("collaborationReply")
                            Button("发送") {
                                composing = false
                                let value = reply.wrappedValue
                                run { try await box.act(row,"messages",store: store,prompt: value) }
                            }.disabled(busy || !latest || reply.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityIdentifier("collaborationSendReply")
                        }
                    }
                }.agentDock().background(BojiStyle.paper)
            }
    }
    private var transferView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("接收者", selection: $target) {
                Text("请选择").tag("")
                ForEach(box.recipients.filter { $0.id != row.assignedActorID }) { Text($0.label).tag($0.id) }
            }
            Text("只共享下面的摘要、关联记录和已确认调整的编号与版本。原始对话不转交，待确认提案将失效。").font(.caption)
            if let saved = row.accepted { Text("已采纳 · " + (store.record(saved.recordID)?.title ?? "单次训练") + " v" + String(saved.version)) }
            ForEach(row.context?.keys ?? [], id: \.self) { id in
                Text(store.record(id)?.title ?? "记录已不可用").font(.subheadline)
            }
            TextField("写下允许共享的摘要", text: $summary, axis: .vertical).lineLimit(2...6).agentInput()
            Button("确认转交") {
                run {
                    try await box.act(row,"transfer",store: store,prompt: summary,target: target)
                    transferring = false; summary = ""; target = ""
                }
            }.disabled(busy || !latest || target.isEmpty || summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.agentCard()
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

private struct ProposalDiff: View {
    let previous: Workout?
    let next: Workout
    private func outline(_ w: Workout) -> [String] {
        var lines = [w.title + " · " + dateFromISO(w.occurredAt).formatted()]
        for (i, ex) in w.exercises.enumerated() {
            let count = ex.sets.filter { $0.skipped != true }.count
            let target = ex.targets.map { targetsSummary($0,kind: ex.kind,load: ex.loadMode) } ?? "目标未设"
            lines.append("\(i+1). \(ex.name) · \(count) 组 · " + target)
            let attributes = [ex.kind == "cardio" ? "有氧" : "力量", ex.equipment, ex.bodyPart, ex.catalogID].compactMap { $0 }
            lines.append(attributes.joined(separator: " · "))
            if let note = ex.replacementNote { lines.append(note) }
            for (n,set) in ex.sets.enumerated() {
                let state = set.skipped == true ? "跳过" : set.completed ? "完成" : "待练"
                let values = [set.weightKg.map { "\($0) kg" }, set.reps.map { "\($0) 次" }, set.durationSeconds.map { "\($0) 秒" },
                              set.distanceKm.map { "\($0) km" }, set.exertion.map { "RPE \($0)" }, set.notes].compactMap { $0 }
                let targetFlag = set.useTargetValues == true ? ["使用目标值"] : []
                lines.append("第 \(n+1) 组 · " + ([state]+values+targetFlag).joined(separator:" · "))
            }
        }
        if !w.notes.isEmpty { lines.append(w.notes) }
        return lines
    }
    var body: some View {
        if let previous {
            ForEach(Array(summarizeAgentWorkoutDiff(local: previous,remote: next).enumerated()),id:\.offset) { _,line in
                Text(line).font(.subheadline.bold())
            }
            DisclosureGroup("查看原安排") { Text(outline(previous).joined(separator:"\n")).font(.subheadline) }
        }
        Text("调整后").font(.subheadline.bold())
        Text(outline(next).joined(separator:"\n")).font(.subheadline)
    }
}

struct DeliveryPreferences: View {
    @Environment(AppStore.self) private var store
    @State private var error: String?
    @State private var custom = ""
    @State private var time = Date()
    @State private var copied = false
    private var box: CollaborationInbox { store.inbox }
    private let modes = ["手动检查","实时通知","每 15 分钟","每 30 分钟","每小时","每天指定时间","自定义周期"]
    @State private var choice = "每 30 分钟"
    var body: some View {
        Form {
            Picker("默认接收者",selection: Binding(get:{box.selected},set:{box.select($0)})) {
                ForEach(box.recipients) { Text($0.label).tag($0.id) }
            }
            if let actor = box.recipient(box.selected) {
                if actor.role == "worker" { Text("指定的 Mac 执行端在线时会领取。") }
                else {
                    Picker("接收方式", selection: $choice) {
                        ForEach(modes,id:\.self) { Text($0).tag($0) }
                    }
                    if choice == "实时通知" {
                        Text("选择属于这个接收者的推送地址。协作通知只包含编号、版本和时间，原有记录推送设置仍然有效。")
                        ForEach(box.caps.hooks) { hook in
                            Button(hook.name + (actor.hookID == hook.id ? " ✓" : "")) { bind(actor.id,hook.id) }
                        }
                        if box.caps.hooks.isEmpty { Text("请先在管理页配置推送。") }
                    } else {
                        if choice == "每天指定时间" { DatePicker("检查时间",selection:$time,displayedComponents:.hourAndMinute) }
                        if choice == "自定义周期" { TextField("例如工作日 18 点",text:$custom) }
                        if choice != "手动检查" {
                            Text("请在外部 Agent 配置并启用定时任务。仅在此复制指令不会自动启动。平台可能对每次检查计费。")
                        }
                        Button(copied ? "已复制，等待外部配置" : "复制配置指令") {
                            let period = choice == "自定义周期" ? custom : choice == "每天指定时间" ? "每天 " + time.formatted(date:.omitted,time:.shortened) : choice
                            UIPasteboard.general.string = "\(period)检查 Boji 的 list_requests，无待办立即结束。用 get_request 核对 revision、授权及关联记录，用 claim_request 领取，直接用 task.id。按最新进度处理，只建议或提交单次提案，保护已完成组，不修改长期计划。问题放在 questions，用 finish_external_task 返回结论、证据或失败原因。"
                            copied = true
                            if actor.hookID != nil { bind(actor.id,nil,period) } else { box.setSchedule(actor.id,period) }
                        }.disabled(choice == "自定义周期" && custom.isEmpty)
                    }
                }
                Text(actor.lastCheck.map { "上次检查 " + dateFromISO($0).formatted() } ?? "等待首次检查")
            }
            ErrorNotice(message:error)
        }.navigationTitle("接收协作请求").navigationBarTitleDisplayMode(.inline)
            .onChange(of: box.selected, initial:true) { _, id in
                let preference = box.configuredSchedule(id) ?? "每 30 分钟"
                choice = box.recipient(id)?.hookID != nil ? "实时通知" : (modes.contains(preference) ? preference : "自定义周期")
                if choice == "自定义周期" { custom = box.schedule(id) }
                copied = false
            }.onChange(of: choice) { _,_ in copied = false }
    }
    private func bind(_ id:String,_ hook:String?,_ period:String = "实时通知") {
        guard let api = store.api else { return }
        Task {
            do {
                _ = try await api.send("/v1/collaboration/delivery",body:["actorID":id,"hookID":hook],as:OKResponse.self)
                guard api.credentials.id == store.credentials?.id else { return }
                box.setSchedule(id,period); await store.sync()
            } catch { self.error = error.localizedDescription }
        }
    }
}
