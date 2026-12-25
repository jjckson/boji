import SwiftUI
import UIKit
import PhotosUI

/// 把 personal agent 接到波吉的两种方式，都要手机点头：
/// - 邀请（推荐）：一次性链接。Agent 走 OAuth，授权页显示波吉账户，手机确认账户和来源后才放行。邀请用一次就作废。
/// - 链接：只能填 URL 的 Agent 用。链接里带着凭据，所以第一次使用、换了来源使用，都要在手机上批准。
/// 两种都能选「只读」和开放哪些资料，并能看到最近 7 天它调用了什么。

enum AgentDataKind: String, CaseIterable, Identifiable {
    case workout, meal, body, page, profile
    var id: String { rawValue }
    var title: String { ["workout": "训练", "meal": "饮食", "body": "体重", "page": "计划与笔记", "profile": "目标与偏好"][rawValue]! }
    var cardTitle: String { ["workout": "训练记录", "meal": "饮食摄入", "body": "身体数据", "page": "计划与笔记", "profile": "目标与偏好"][rawValue]! }
    var subtitle: String { ["workout": "动作、组数与重量", "meal": "餐食与三大营养素", "body": "体重与体脂趋势", "page": "训练周期与复盘", "profile": "增肌减脂与器材"][rawValue]! }
    var icon: String { ["workout": "dumbbell.fill", "meal": "fork.knife", "body": "scalemass.fill", "page": "book.pages.fill", "profile": "target"][rawValue]! }
    static func summary(_ kinds: [String]?) -> String {
        guard let kinds else { return "全部资料" }
        return AgentDataKind.allCases.filter { kinds.contains($0.rawValue) }.map(\.title).joined(separator: "、")
    }
}

struct AgentConnection: Decodable, Identifiable, Equatable {
    var id: String, name: String, via: String, access: String
    var provider: String? = nil
    var kinds: [String]?
    var approved: Bool
    var expiresAt: String?
    var expired: Bool
    var createdAt: String, lastSeenAt: String?
    var calls7d: Int?
    var avatar: String?
    var canWrite: Bool { access == "write" }
    var isInvite: Bool { via == "invite" }
    var isGrok: Bool { provider == "grok" }
    var permissionLabel: String { isGrok ? "确认后调整" : canWrite ? "可微调" : "只读" }
}
struct AgentInvite: Decodable, Identifiable, Equatable {
    var provider: String? = nil
    var id: String, name: String, access: String
    var kinds: [String]?
    var createdAt: String?, expiresAt: String
}
struct AgentPairingAccount: Decodable, Equatable {
    var accountID: String, displayName: String
    var email: String?, avatar: String?
}
struct AgentApproval: Decodable, Identifiable, Equatable {
    var account: AgentPairingAccount?
    var avatar: String?
    var id: String, source: String, reason: String, name: String, client: String
    var provider: String? = nil
    var origin: String?
    var code: String, access: String
    var kinds: [String]?
    var createdAt: String, expiresAt: String
}
struct AgentConnectionsResponse: Decodable { var available: Bool; var links: [AgentConnection]; var invites: [AgentInvite]? }
struct AgentLinkCreated: Decodable { var link: AgentConnection; var url: String }
struct AgentInviteCreated: Decodable { var invite: AgentInvite; var url: String }
struct AgentApprovalsResponse: Decodable { var approvals: [AgentApproval] }
struct AgentDecisionResult: Decodable { var status: String }
struct AgentAccessLog: Decodable {
    struct Entry: Decodable, Hashable {
        var day: String, tool: String, count: Int, lastAt: String
        var estimatedTokens: Int? = nil
    }
    var days: Int; var entries: [Entry]
    var totalCalls: Int { entries.reduce(0) { $0 + $1.count } }
    var totalEstimatedTokens: Int? {
        let tokens = entries.compactMap(\.estimatedTokens)
        return tokens.isEmpty ? nil : tokens.reduce(0, +)
    }
}
private struct AgentPermissionBody: Encodable {
    var access: String
    var kinds: [String]?
    func encode(to encoder: Encoder) throws {
        enum Keys: String, CodingKey { case access, kinds }
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(access, forKey: .access)
        if let kinds { try c.encode(kinds, forKey: .kinds) } else { try c.encodeNil(forKey: .kinds) }
    }
}
struct AgentConnectBody: Encodable {
    var name: String, access: String
    var kinds: [String]?
    var expiresInDays: Int?
    var includeExpiry: Bool
    func encode(to encoder: Encoder) throws {
        enum Keys: String, CodingKey { case name, access, kinds, expiresInDays }
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(name, forKey: .name); try c.encode(access, forKey: .access)
        if let kinds { try c.encode(kinds, forKey: .kinds) } else { try c.encodeNil(forKey: .kinds) }
        // 链接的「不过期」要显式发送 null；邀请没有这个字段。
        if includeExpiry { if let expiresInDays { try c.encode(expiresInDays, forKey: .expiresInDays) } else { try c.encodeNil(forKey: .expiresInDays) } }
    }
}
private struct DecisionBody: Encodable { var decision: String; var profile: AgentProfileBody?; var confirmedCode: String? }

extension AppStore {
    /// 旧资料服务没有这些接口时返回 nil。
    func loadAgentConnections() async throws -> AgentConnectionsResponse? {
        guard let api else { return AgentConnectionsResponse(available: false, links: [], invites: []) }
        do { return try await api.get("/v1/agent/links", as: AgentConnectionsResponse.self) }
        catch let error as APIError where error.status == 404 { return nil }
    }
    func createAgentLink(_ body: AgentConnectBody) async throws -> AgentLinkCreated {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        return try await api.send("/v1/agent/links", body: body, as: AgentLinkCreated.self)
    }
    func createGrokInvite() async throws -> AgentInviteCreated {
        struct Consent: Encodable { let allowProposalDecisions: Bool }
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉。") }
        return try await api.send("/v1/agent/grok/invites", body: Consent(allowProposalDecisions: true), as: AgentInviteCreated.self)
    }
    func createAgentInvite(_ body: AgentConnectBody) async throws -> AgentInviteCreated {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        return try await api.send("/v1/agent/invites", body: body, as: AgentInviteCreated.self)
    }
    func revokeAgentConnection(_ id: String) async throws {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        _ = try JSONDecoder().decode(OKResponse.self, from: await api.raw("/v1/agent/links/" + id, method: "DELETE"))
    }
    func revokeAgentInvite(_ id: String) async throws {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        _ = try JSONDecoder().decode(OKResponse.self, from: await api.raw("/v1/agent/invites/" + id, method: "DELETE"))
    }
    func loadAgentAccess(_ id: String, days: Int = 98) async throws -> AgentAccessLog {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        return try await api.get("/v1/agent/links/" + id + "/access?days=\(days)", as: AgentAccessLog.self)
    }
    func updateAgentPermissions(_ id: String, access: String, kinds: [String]?) async throws {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        do {
            _ = try await api.send("/v1/agent/links/" + id, method: "PATCH", body: AgentPermissionBody(access: access, kinds: kinds), as: OKResponse.self)
            agentProfileRevision += 1
        } catch let error as APIError where error.status == 404 || error.status == 405 {
            throw APIError(message: "当前服务端暂不支持在线修改权限；请升级服务端，或撤销后按新权限重新邀请。")
        }
    }
    /// 同步成功后和实时更新时调用；旧服务没有这个接口就保持为空。
    func refreshApprovals() async {
        guard isAccountLoggedIn, let api else { agentApprovals = []; return }
        guard !agentApprovalRefreshBusy else { return }
        agentApprovalRefreshBusy = true
        defer { agentApprovalRefreshBusy = false }
        let revision = agentApprovalRevision
        let list = (try? await api.get("/v1/agent/approvals", as: AgentApprovalsResponse.self).approvals) ?? agentApprovals
        guard credentials?.id == api.credentials.id, revision == agentApprovalRevision, !Task.isCancelled else { return }
        let current = list.filter { dateFromISO($0.expiresAt) > Date() }
        if current != agentApprovals { agentApprovals = current }
    }
    var nextAgentApproval: AgentApproval? { agentApprovals.first { !deferredApprovals.contains($0.id) } }
    func decideApproval(_ approval: AgentApproval, allow: Bool, name: String? = nil, avatar: String? = nil) async throws {
        guard isAccountLoggedIn, let api else { throw APIError(message: "请先登录波吉，再使用 Agent。") }
        agentApprovalRevision += 1
        _ = try await api.send("/v1/agent/approvals/" + approval.id, body: DecisionBody(decision: allow ? "allow" : "deny", profile: allow ? name.map { AgentProfileBody(name: $0, avatar: avatar) } : nil, confirmedCode: allow && approval.provider == "grok" ? approval.code : nil), as: AgentDecisionResult.self)
        agentApprovals.removeAll { $0.id == approval.id }
        agentProfileRevision += 1
        Task { await self.refreshApprovals() }
    }
}

/// 工具名翻成人话，用在访问记录里。
enum AgentToolCategory: String, CaseIterable, Identifiable {
    case read, analyze, write, task
    var id: String { rawValue }

    var title: String {
        switch self {
        case .read: "读取资料"
        case .analyze: "分析统计"
        case .write: "修改写入"
        case .task: "任务协同"
        }
    }

    var color: Color {
        switch self {
        case .read: Color(hex: 0x2563EB)
        case .analyze: Color(hex: 0x7C3AED)
        case .write: Color(hex: 0xEA580C)
        case .task: Color(hex: 0x0D9488)
        }
    }

    var icon: String {
        switch self {
        case .read: "doc.text.magnifyingglass"
        case .analyze: "chart.xyaxis.line"
        case .write: "pencil.and.outline"
        case .task: "bubble.left.and.bubble.right"
        }
    }

    static func classify(_ tool: String) -> AgentToolCategory {
        if tool.hasPrefix("save_") || ["update_training_set", "replace_workout_exercise", "archive_record", "propose_workout_change"].contains(tool) {
            return .write
        }
        if ["get_exercise_history", "get_personal_records", "get_training_volume"].contains(tool) {
            return .analyze
        }
        if ["begin_external_task", "report_external_progress", "finish_external_task", "list_tasks", "get_task", "read_conversation"].contains(tool) {
            return .task
        }
        return .read
    }
}

/// 每个 Agent 独立的专属附加 Prompt 本地持久化仓库（支持快捷模板、一键复制与协作注入）。
enum AgentCustomPromptStore {
    private static let key = "bojiAgentCustomPromptsV1"

    struct Preset: Identifiable {
        let id: String
        let title: String
        let body: String
    }

    static let presets: [Preset] = [
        Preset(id: "memo", title: "自动写练前备忘", body: "每次训练复盘结束后，请在回复末尾附带一行「【练前备忘】...」给出下次同日训练的重量或动作提醒（不超过 60 字）。"),
        Preset(id: "coach", title: "严格渐进教练", body: "回复直接给可执行结论，严格关注渐进超负荷与 RPE 节奏；若本周容量不足，主动指出具体差几组。"),
        Preset(id: "warm", title: "温和鼓励搭档", body: "用简短自然的中文交流，多肯定持续打卡的进步，疲劳度偏高时提醒减量或充分热身。"),
        Preset(id: "minimal", title: "极简数据流", body: "只输出核心数字变化与变更结果，控制在 3 句话以内，不展开背景解释。")
    ]

    static func load(for agentID: String) -> String {
        let dict = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return dict[agentID] ?? ""
    }

    static func save(_ text: String, for agentID: String) {
        var dict = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { dict.removeValue(forKey: agentID) }
        else { dict[agentID] = trimmed }
        UserDefaults.standard.set(dict, forKey: key)
    }

    static func hasPrompt(for agentID: String) -> Bool {
        !load(for: agentID).isEmpty
    }
}

/// 泛化 4 大分类环形饼图：替代冗长的逐条工具日志，点击扇区或图例可交互高亮，原始明细默认折叠。
struct AgentToolPieCard: View {
    var title: String = "调用分布"
    var log: AgentAccessLog?
    @State private var selected: AgentToolCategory?
    @State private var showRawDetails = false

    private struct Slice: Identifiable {
        let category: AgentToolCategory
        let count: Int
        let share: Double
        let startFraction: Double
        let endFraction: Double
        var id: String { category.rawValue }
    }

    private var slices: [Slice] {
        guard let entries = log?.entries, !entries.isEmpty else { return [] }
        var counts: [AgentToolCategory: Int] = [:]
        for entry in entries {
            counts[AgentToolCategory.classify(entry.tool), default: 0] += entry.count
        }
        let total = max(1, counts.values.reduce(0, +))
        let ordered = AgentToolCategory.allCases
            .compactMap { cat -> (AgentToolCategory, Int)? in
                let c = counts[cat, default: 0]
                return c > 0 ? (cat, c) : nil
            }
            .sorted { $0.1 > $1.1 }
        var cursor = 0.0
        return ordered.map { cat, count in
            let share = Double(count) / Double(total)
            let start = cursor
            cursor += share
            return Slice(category: cat, count: count, share: share, startFraction: start, endFraction: cursor)
        }
    }

    private var totalCalls: Int { log?.totalCalls ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(BojiType.cardTitle).foregroundStyle(BojiStyle.ink)
                Spacer()
                if let log, log.totalCalls > 0 {
                    Text("共 \(log.totalCalls) 次").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite).monospacedDigit()
                }
            }

            if log == nil {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.85)
                    Text("正在整理调用分布…").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                }.padding(.vertical, 12)
            } else if slices.isEmpty {
                Text("最近暂无工具调用记录。").font(.subheadline).foregroundStyle(BojiStyle.graphite).padding(.vertical, 8)
            } else {
                HStack(alignment: .center, spacing: 16) {
                    // 左侧环形饼图
                    ZStack {
                        Circle()
                            .stroke(BojiStyle.sunk, lineWidth: 20)
                        ForEach(slices) { slice in
                            let gap = slices.count > 1 ? 0.008 : 0.0
                            let isHighlighted = selected == nil || selected == slice.category
                            let isSelected = selected == slice.category
                            Circle()
                                .trim(from: slice.startFraction + gap / 2, to: max(slice.startFraction + gap / 2, slice.endFraction - gap / 2))
                                .stroke(
                                    slice.category.color.opacity(isHighlighted ? 1 : 0.25),
                                    style: StrokeStyle(lineWidth: isSelected ? 24 : 20, lineCap: .butt)
                                )
                                .rotationEffect(.degrees(-90))
                                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: selected)
                        }
                        VStack(spacing: 1) {
                            if let selected, let slice = slices.first(where: { $0.category == selected }) {
                                Text("\(Int((slice.share * 100).rounded()))%")
                                    .font(.numeral(22, weight: .bold))
                                    .foregroundStyle(slice.category.color)
                                    .contentTransition(.numericText())
                                BojiMorphText(
                                    text: slice.category.title,
                                    font: .system(size: 10.5, weight: .semibold),
                                    color: BojiStyle.graphite
                                )
                            } else {
                                Text("\(totalCalls)")
                                    .font(.numeral(26, weight: .bold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .contentTransition(.numericText())
                                BojiMorphText(
                                    text: "总调用",
                                    font: .system(size: 10.5, weight: .medium),
                                    color: BojiStyle.graphite
                                )
                            }
                        }
                        .animation(BojiMotion.morph, value: selected)
                    }
                    .frame(width: 126, height: 126)
                    .padding(6)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { selected = nil }
                    }

                    // 右侧 4 大泛化分类图例
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(slices) { slice in
                            let active = selected == slice.category
                            Button {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                    selected = active ? nil : slice.category
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Circle().fill(slice.category.color).frame(width: 9, height: 9)
                                    Text(slice.category.title)
                                        .font(.caption.weight(active ? .bold : .semibold))
                                        .foregroundStyle(BojiStyle.ink)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(slice.count)")
                                        .font(.numeral(14, weight: .bold))
                                        .foregroundStyle(active ? slice.category.color : BojiStyle.ink)
                                    Text("\(Int((slice.share * 100).rounded()))%")
                                        .font(.caption2)
                                        .foregroundStyle(BojiStyle.graphite)
                                        .monospacedDigit()
                                        .frame(width: 30, alignment: .trailing)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(active ? slice.category.color.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let entries = log?.entries, !entries.isEmpty {
                    Divider()
                    DisclosureGroup("查看原始工具明细（\(entries.count) 条）", isExpanded: $showRawDetails) {
                        VStack(spacing: 0) {
                            ForEach(Array(entries.prefix(20).enumerated()), id: \.offset) { idx, entry in
                                HStack {
                                    Circle().fill(AgentToolCategory.classify(entry.tool).color).frame(width: 6, height: 6)
                                    Text(AgentToolLabel.text(entry.tool)).font(.caption).foregroundStyle(BojiStyle.ink)
                                    Spacer()
                                    Text(entry.day.dropFirst(5) + " · \(entry.count) 次")
                                        .font(.caption2).foregroundStyle(BojiStyle.graphite).monospacedDigit()
                                }
                                .padding(.vertical, 6)
                                if idx < min(entries.count, 20) - 1 { Divider() }
                            }
                        }
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiStyle.graphite)
                }
            }
        }
        .bojiCard(radius: 20, inset: 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentAccessLog")
    }
}

/// 长按编辑工作台：修改权限与开放范围、独立设置该 Agent 的专属附加 Prompt、或一键撤销连接。
struct AgentQuickSettingsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let connection: AgentConnection
    var onUpdated: () -> Void = {}
    var onDeleted: () -> Void = {}

    @State private var access: String
    @State private var selectedKinds: Set<AgentDataKind>
    @State private var customPrompt: String
    @State private var saving = false
    @State private var copiedPrompt = false
    @State private var confirmDelete = false
    @State private var statusMessage: String?
    @State private var error: String?

    init(connection: AgentConnection, onUpdated: @escaping () -> Void = {}, onDeleted: @escaping () -> Void = {}) {
        self.connection = connection
        self.onUpdated = onUpdated
        self.onDeleted = onDeleted
        _access = State(initialValue: connection.canWrite ? "write" : "read")
        let initialKinds = connection.kinds.map { Set($0.compactMap(AgentDataKind.init(rawValue:))) } ?? Set(AgentDataKind.allCases)
        _selectedKinds = State(initialValue: initialKinds.isEmpty ? Set(AgentDataKind.allCases) : initialKinds)
        _customPrompt = State(initialValue: AgentCustomPromptStore.load(for: connection.id))
    }

    private var normalizedKinds: [String]? {
        selectedKinds.count == AgentDataKind.allCases.count ? nil : AgentDataKind.allCases.filter { selectedKinds.contains($0) }.map(\.rawValue)
    }

    private var permissionsChanged: Bool {
        let origAccess = connection.canWrite ? "write" : "read"
        let origKinds = connection.kinds.map { Set($0) }
        let newKinds = normalizedKinds.map { Set($0) }
        return access != origAccess || origKinds != newKinds
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        AgentProfileAvatar(name: connection.name, avatar: connection.avatar, size: 60)
                            .shadow(color: BojiStyle.ink.opacity(0.08), radius: 8, y: 3)
                        Text(connection.name).font(.headline).foregroundStyle(BojiStyle.ink)
                        Text(connection.provider == "grok" ? "聊天内确认后修改" : "独立配置此助手的权限与专属提示词").font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                    if connection.provider == "grok" {
                        BojiSectionCard(title: "权限与开放范围", footer: "删除连接后，原来的提案卡也会失效。") {
                            Text("只开放当前或下一节训练。你在卡片点采纳后，才会修改未完成的组。")
                                .font(AgentType.body)
                        }
                    } else {
                        BojiSectionCard(title: "权限与开放范围", footer: "切换为只读后，此助手只能分析与给建议，无法改动你的训练与饮食记录。") {
                            VStack(alignment: .leading, spacing: 12) {
                                Picker("权限级别", selection: $access) {
                                    Text("只读").tag("read")
                                    Text("可读取与修改").tag("write")
                                }
                                .pickerStyle(.segmented)

                                VStack(alignment: .leading, spacing: 8) {
                                    Text("开放资料范围").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                                    Text("保存后，该助手和对应的第三方 AI 服务商可处理选中的资料。身体数据可能含 Apple 健康导入的体重。")
                                        .font(.footnote).foregroundStyle(BojiStyle.graphite)
                                    TagFlowLayout {
                                        ForEach(AgentDataKind.allCases) { kind in
                                            let on = selectedKinds.contains(kind)
                                            Button {
                                                if on && selectedKinds.count > 1 { selectedKinds.remove(kind) }
                                                else { selectedKinds.insert(kind) }
                                            } label: {
                                                HStack(spacing: 5) {
                                                    Image(systemName: kind.icon).font(.caption2)
                                                    Text(kind.title).font(.caption.weight(.semibold))
                                                }
                                                .foregroundStyle(on ? BojiStyle.chalk : BojiStyle.graphite)
                                                .padding(.horizontal, 11)
                                                .frame(minHeight: 34)
                                                .background(on ? BojiStyle.ink : BojiStyle.paper, in: Capsule())
                                                .overlay { Capsule().strokeBorder(on ? BojiStyle.ink : BojiStyle.line, lineWidth: 1) }
                                            }
                                            .buttonStyle(BojiPressStyle())
                                        }
                                    }
                                }
                            }
                        }

                        BojiSectionCard(
                            title: "专属附加 Prompt（独立生效）",
                            footer: "仅针对「\(connection.name)」生效。保存在本机并可在复制上下文或配置外部 Agent 系统提示词时一键带入。"
                        ) {
                            VStack(alignment: .leading, spacing: 10) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 7) {
                                        ForEach(AgentCustomPromptStore.presets) { preset in
                                            Button {
                                                if customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                                    customPrompt = preset.body
                                                } else if !customPrompt.contains(preset.body) {
                                                    customPrompt += "\n" + preset.body
                                                }
                                                BojiHaptics.tap()
                                            } label: {
                                                Label(preset.title, systemImage: "plus")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(BojiStyle.ink)
                                                    .padding(.horizontal, 10)
                                                    .frame(minHeight: 30)
                                                    .background(BojiStyle.paper, in: Capsule())
                                                    .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 1) }
                                            }
                                            .buttonStyle(BojiPressStyle())
                                        }
                                    }
                                }

                                TextEditor(text: $customPrompt)
                                    .scrollContentBackground(.hidden)
                                    .font(.subheadline)
                                    .frame(minHeight: 112)
                                    .padding(10)
                                    .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }

                                HStack(spacing: 10) {
                                    Button {
                                        UIPasteboard.general.string = customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                        copiedPrompt = true
                                        BojiHaptics.tap()
                                    } label: {
                                        Label(copiedPrompt ? "已复制提示词" : "复制专属 Prompt", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(BojiStyle.ink)
                                    }
                                    .disabled(customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                    Spacer()

                                    if !customPrompt.isEmpty {
                                        Button("清空") { customPrompt = ""; copiedPrompt = false }
                                            .font(.caption)
                                            .foregroundStyle(BojiStyle.graphite)
                                    }
                                }
                            }
                        }
                    }

                    if let statusMessage {
                        Label(statusMessage, systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.green)
                    }
                    ErrorNotice(message: error)

                    // 独立居中危险删除行（Apple Settings 风格）
                    VStack(spacing: 0) {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("删除这个连接")
                                .font(.body.weight(.medium))
                                .foregroundStyle(BojiStyle.danger)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 0.75) }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .agentCanvas()
            .navigationTitle(connection.isGrok ? "连接权限" : "编辑助手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                if connection.provider != "grok" {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task { await saveChanges() }
                        } label: {
                            if saving { ProgressView() } else { Text("保存").bold() }
                        }
                        .disabled(saving)
                    }
                }
            }
            .sheet(isPresented: $confirmDelete) {
                AgentRemovalConfirmation(title: "删除 \(connection.name) 的连接？", detail: "删除后，它将无法访问你的资料。本地训练数据保持不变。") {
                    try await store.revokeAgentConnection(connection.id)
                    AgentCustomPromptStore.save("", for: connection.id)
                    confirmDelete = false
                    onDeleted()
                    dismiss()
                }
            }
        }
        .paperSheet()
    }

    private func saveChanges() async {
        saving = true; error = nil; statusMessage = nil
        defer { saving = false }
        AgentCustomPromptStore.save(customPrompt, for: connection.id)
        if permissionsChanged {
            do {
                try await store.updateAgentPermissions(connection.id, access: access, kinds: normalizedKinds)
                onUpdated()
                dismiss()
            } catch {
                self.error = "专属 Prompt 已保存本机；权限修改未同步：" + error.localizedDescription
                onUpdated()
            }
        } else {
            onUpdated()
            dismiss()
        }
    }
}

enum AgentToolLabel {
    static func text(_ tool: String) -> String {
        if tool.hasPrefix("save_") { return "保存" + (AgentDataKind(rawValue: String(tool.dropFirst(5)))?.title ?? "资料") }
        return [
            "boji_workout": "读取本次训练", "boji_propose": "提出训练调整", "boji_show_proposal": "展示训练提案",
            "boji_decide": "处理卡片选择", "boji_card_receipt": "核对设备保存", "boji_proposal_status": "查看提案结果",
            "get_context": "读取概况", "list_records": "查记录", "get_record": "读一条记录", "get_workout_progress": "读训练进度",
            "get_changes_since": "读新变化", "get_exercise_history": "查动作历史", "get_personal_records": "查个人纪录",
            "get_training_volume": "查训练量", "read_attachment": "看照片", "get_exercise_catalog": "查动作库",
            "get_exercise_alternatives": "查替代动作", "get_agent_contract": "读用法说明", "begin_external_task": "登记任务",
            "report_external_progress": "报告进度", "finish_external_task": "交回结果", "archive_record": "归档资料",
            "update_training_set": "改一组记录", "replace_workout_exercise": "替换动作", "list_tasks": "查任务",
            "get_task": "读任务", "read_conversation": "读会话", "list_changes": "查修改历史", "get_phone_delivery": "查手机回执",
        ][tool] ?? tool
    }
}

// MARK: 连接页

struct AgentLinkSection: View {
    @Environment(AppStore.self) private var store
    @State private var connections: [AgentConnection] = []
    @State private var invites: [AgentInvite] = []
    @State private var available = true
    @State private var unsupported = false
    @State private var loaded = false
    @State private var creating: AgentConnectMode?
    @State private var reviewing: AgentApproval?
    @State private var editingConnection: AgentConnection?
    @State private var deletingConnection: AgentConnection?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "person.2.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                Text("已连接的助手").font(AgentType.sectionTitle)
                Spacer()
                if !connections.isEmpty { Text("\(connections.count) 位").font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite) }
            }
            VStack(spacing: 0) {
                if unsupported {
                    note("Personal Agent 暂时无法创建邀请，请稍后重试。")
                } else if loaded && !available {
                    note("Personal Agent 暂时无法创建邀请，请稍后重试。")
                } else {
                    ForEach(store.agentApprovals) { approval in approvalRow(approval) }
                    ForEach(connections) { connection in row(connection) }
                    ForEach(invites) { invite in inviteRow(invite) }
                    if connections.isEmpty && invites.isEmpty && store.agentApprovals.isEmpty {
                        note(loaded ? "还没有已连接的助手或待使用邀请。" : "正在读取…")
                    }
                    VStack(spacing: 10) {
                        Button { creating = .invite } label: { Label("邀请新助手", systemImage: "plus") }
                            .buttonStyle(BojiSecondaryButtonStyle()).disabled(!loaded).accessibilityIdentifier("agentInviteCreate")

                    }.padding(.vertical, 14)
                }
            }.padding(.horizontal, 16).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(BojiStyle.line, lineWidth: 1) }
            ErrorNotice(message: error)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("agentLinks")
            .task(id: store.credentials?.id) { await load() }
            .onChange(of: store.agentProfileRevision) { _, _ in Task { await load() } }
            .onChange(of: store.agentApprovals) { _, _ in Task { await load() } }
            .sheet(item: $creating, onDismiss: { Task { await load() } }) { mode in NavigationStack { AgentConnectEditor(mode: mode) } }
            // 两个 sheet 挂在同一个视图上会互相关掉，确认页挂在单独的背景视图上。
            .background {
                Color.clear
                    .sheet(item: $reviewing) { approval in
                        AgentApprovalView(approval: approval) { reviewing = nil }.background(BojiStyle.paper).presentationDetents([.large])
                    }
                    .sheet(item: $editingConnection) { conn in
                        AgentQuickSettingsSheet(connection: conn, onUpdated: { Task { await load() } }, onDeleted: {
                            connections.removeAll { $0.id == conn.id }
                        })
                    }
                    .sheet(item: $deletingConnection) { conn in
                        AgentRemovalConfirmation(title: "删除 \(conn.name) 的连接？", detail: "删除后，它将无法访问你的资料。本地训练数据保持不变。") {
                            try await store.revokeAgentConnection(conn.id)
                            AgentCustomPromptStore.save("", for: conn.id)
                            deletingConnection = nil
                            connections.removeAll { $0.id == conn.id }
                        }
                    }
            }
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
    }
    private func icon(_ name: String, warn: Bool = false, filled: Bool = false) -> some View {
        Image(systemName: name).font(.subheadline).foregroundStyle(filled ? BojiStyle.ink : warn ? BojiStyle.warn : BojiStyle.ink)
            .frame(width: 36, height: 36).background(filled ? BojiStyle.signal : Color.clear, in: Circle())
            .overlay { Circle().stroke(warn ? BojiStyle.warn : BojiStyle.line, lineWidth: filled ? 0 : 1) }
    }
    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) { content() }.padding(.vertical, 12).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
    }
    private func approvalRow(_ approval: AgentApproval) -> some View {
        Button { reviewing = approval } label: {
            line {
                icon("hand.raised", filled: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(approval.name + " 等你确认").font(.body.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                    Text(approval.account?.email ?? approval.client).font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("确认").font(.caption.weight(.bold)).foregroundStyle(BojiStyle.ink)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("agentApprovalRow_" + approval.id)
    }
    private func row(_ connection: AgentConnection) -> some View {
        NavigationLink {
            AgentConnectionDetail(connection: connection) { connections.removeAll { $0.id == connection.id } }
        } label: {
            line {
                AgentProfileAvatar(name: connection.name, avatar: connection.avatar, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.name).font(AgentType.cardTitle).foregroundStyle(BojiStyle.ink)
                    HStack(spacing: 6) {
                        AgentPill(title: connection.permissionLabel,
                                  icon: connection.canWrite ? "pencil" : "eye",
                                  fill: connection.canWrite ? BojiStyle.signal.opacity(0.28) : BojiStyle.sunk)
                        Text(connection.expired ? "已过期" : !connection.approved ? "待确认" : "7 天 \(connection.calls7d ?? 0) 次")
                            .font(AgentType.metricNum(12, weight: .regular)).foregroundStyle(BojiStyle.graphite)
                    }.accessibilityElement(children: .ignore).accessibilityLabel(Self.summary(connection))
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("agentConnectionRow_" + connection.id)
            .contextMenu {
                Button { editingConnection = connection } label: {
                    Label(connection.isGrok ? "查看连接权限" : "编辑权限与专属 Prompt", systemImage: "slider.horizontal.3")
                }
                Button(role: .destructive) { deletingConnection = connection } label: {
                    Label("删除这个连接", systemImage: "trash")
                }
            }
    }
    private func inviteRow(_ invite: AgentInvite) -> some View {
        NavigationLink { AgentInviteDetail(invite: invite) { invites.removeAll { $0.id == invite.id } } } label: {
            line {
                icon("envelope")
                VStack(alignment: .leading, spacing: 2) {
                    Text(invite.name).font(.body.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                    Text("邀请还没用 · " + dateFromISO(invite.expiresAt).formatted(.relative(presentation: .named)) + "失效").font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }
        }.buttonStyle(.plain).accessibilityIdentifier("agentInviteRow_" + invite.id)
    }
    static func summary(_ connection: AgentConnection) -> String {
        if connection.provider == "grok" { return connection.expired ? "聊天内采纳 · 已过期" : "本次训练 · 聊天内确认后修改" }
        let access = connection.canWrite ? "可修改" : "只读"
        if connection.expired { return access + " · 已过期" }
        if !connection.approved { return access + " · 等待首次使用时确认" }
        let used = connection.lastSeenAt.map { dateFromISO($0).formatted(.relative(presentation: .named)) + "使用" } ?? "还没用过"
        let calls = (connection.calls7d ?? 0) > 0 ? " · 7 天 \(connection.calls7d!) 次" : ""
        return access + " · " + AgentDataKind.summary(connection.kinds) + " · " + used + calls
    }
    private func load() async {
        guard store.credentials != nil else { connections = []; invites = []; loaded = true; return }
        do {
            if let response = try await store.loadAgentConnections() {
                connections = response.links; invites = response.invites ?? []; available = response.available; unsupported = false
            } else { unsupported = true }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }
}

enum AgentConnectMode: String, Identifiable {
    case invite, link
    var id: String { rawValue }
}

/// 邀请或链接：3 步高颜值轻向导（选品牌 → 选资料与权限 → 发毛毡邀请卡并等待确认）。
struct AgentConnectEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var mode: AgentConnectMode
    @State private var step = 1
    @State private var name = ""
    @State private var canWrite = false
    @State private var kinds: Set<AgentDataKind> = [.workout]
    @State private var expiry: LinkExpiry = .quarter
    @State private var saving = false
    @State private var createdURL: String?
    @State private var copied = false
    @State private var copiedRawURL = false
    @State private var showRawURL = false
    @State private var approvalExpired = false
    @State private var connectedInfo: ConnectedInfo?
    @State private var error: String?
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var invite: Bool { mode == .invite }
    @State private var grokSelected = false
    @State private var grokExpiry: String?
    @Environment(\.openURL) private var openURL
    private var grok: Bool { invite && grokSelected && trimmed == AgentBrand.grok.displayName }

    private struct ConnectedInfo: Equatable {
        let name: String
        let avatar: String?
        let writable: Bool
        let isGrok: Bool
        let kindsSummary: String
    }

    var body: some View {
        ZStack {
            BojiStyle.paper.ignoresSafeArea()
            if let connectedInfo {
                connectedSuccess(connectedInfo)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96)))
            } else if let approval = store.nextAgentApproval {
                AgentApprovalView(
                    approval: approval,
                    onApproved: { approvedName, approvedAvatar, writable, approvedKinds in
                        let summary = AgentDataKind.summary(approvedKinds)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
                            connectedInfo = ConnectedInfo(name: approvedName, avatar: approvedAvatar, writable: writable, isGrok: approval.provider == "grok", kindsSummary: summary)
                        }
                    },
                    onClose: { dismiss() }
                ).id(approval.id).agentCanvas()
                    .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            } else if let createdURL {
                Group { if grok { grokInvitation(createdURL) } else { result(createdURL) } }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 8)))
            } else if step == 1 {
                stepPickBrand
                    .transition(reduceMotion ? .identity : .asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                                                       removal: .move(edge: .leading).combined(with: .opacity)))
            } else {
                Group { if grok { grokPermissions } else { stepConfigurePermissions } }
                    .transition(reduceMotion ? .identity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                                       removal: .move(edge: .trailing).combined(with: .opacity)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: step)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: connectedInfo != nil)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: store.nextAgentApproval?.id)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: createdURL != nil)
        .navigationTitle(connectedInfo != nil ? "连接成功" : store.nextAgentApproval != nil ? "确认连接" : createdURL != nil ? (invite ? "邀请已生成" : "链接已生成") : (invite ? "邀请 Agent" : "生成链接"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(store.nextAgentApproval == nil && connectedInfo == nil ? .automatic : .hidden, for: .navigationBar)
            .onAppear { store.agentInvitationPresented = true }
            .onDisappear { store.agentInvitationPresented = false }
            .onChange(of: store.nextAgentApproval) { previous, current in
                if current != nil { approvalExpired = false }
                else if connectedInfo == nil, let previous, dateFromISO(previous.expiresAt) <= Date() { approvalExpired = true }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    if connectedInfo == nil { await store.refreshApprovals() }
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
    }

    private func progressBar(activeStep: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { idx in
                Capsule()
                    .fill(idx < activeStep ? BojiStyle.signal : idx == activeStep ? BojiStyle.ink : BojiStyle.sunk)
                    .frame(height: 4)
            }
        }.accessibilityHidden(true)
    }

    private var stepPickBrand: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                progressBar(activeStep: 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text("第 1 步 · 选择伙伴").font(AgentType.eyebrow).tracking(1.1).foregroundStyle(BojiStyle.graphite)
                    Text("想邀请哪位助手？").font(AgentType.stepDisplay).foregroundStyle(BojiStyle.ink)
                    Text("挑一个你常用的 AI 助手，或起个喜欢的名字。").font(AgentType.subbody).foregroundStyle(BojiStyle.graphite)
                }
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(invite ? [AgentBrand.grok] + AgentBrand.presets : AgentBrand.presets) { brand in
                        let selected = brand == .grok ? grok : trimmed.caseInsensitiveCompare(brand.displayName) == .orderedSame
                        Button {
                            if !reduceMotion { BojiHaptics.tick() }
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                grokSelected = brand == .grok
                                name = brand.displayName
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top) {
                                    AgentBrandGlyph(brand: brand, size: 38, circular: false)
                                    Spacer(minLength: 4)
                                    selectionDot(selected: selected)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(brand.displayName).font(AgentType.cardTitle).foregroundStyle(BojiStyle.ink).lineLimit(1)
                                    Text(brand.tagline).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                                }
                            }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                                .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(selected ? BojiStyle.ink : BojiStyle.line, lineWidth: selected ? 1.5 : 1)
                                }
                                .shadow(color: selected ? BojiStyle.ink.opacity(0.07) : .clear, radius: 10, y: 4)
                                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }.buttonStyle(BojiPressStyle())
                            .accessibilityLabel(brand.displayName)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("自定义名称").font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
                    HStack(spacing: 10) {
                        AgentBrandGlyph(name: name, size: 34, circular: false)
                        TextField("输入任意助手名字，例如 私人教练", text: Binding(get: { name }, set: { name = $0; grokSelected = false }))
                            .textInputAutocapitalization(.never)
                            .font(AgentType.body)
                            .accessibilityIdentifier("agentNameInput")
                    }.padding(.horizontal, 12).padding(.vertical, 9)
                        .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }
                }
            }.padding(18)
        }.agentCanvas().scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) { step = 2 }
                } label: {
                    HStack(spacing: 6) {
                        Text("下一步 · 设置权限")
                        Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold))
                    }
                }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                    .disabled(trimmed.isEmpty || trimmed.count > 60)
                    .accessibilityIdentifier("agentInviteNext").bojiStickyDock()
            }
    }

    private var stepConfigurePermissions: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                progressBar(activeStep: 2)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        AgentBrandGlyph(name: trimmed, size: 34, circular: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("第 2 步 · 权限与范围").font(AgentType.eyebrow).tracking(1.1).foregroundStyle(BojiStyle.graphite)
                            Text("给 \(trimmed) 开放哪些资料？").font(AgentType.stepDisplay).foregroundStyle(BojiStyle.ink).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("开放资料").font(AgentType.sectionTitle)
                        Spacer()
                        Button {
                            if kinds.count == AgentDataKind.allCases.count { kinds = [.workout] }
                            else { kinds = Set(AgentDataKind.allCases) }
                        } label: {
                            Text(kinds.count == AgentDataKind.allCases.count ? "已全选 \(kinds.count)/\(AgentDataKind.allCases.count)" : "全选 (\(kinds.count)/\(AgentDataKind.allCases.count))")
                                .font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
                        }.buttonStyle(.plain)
                    }
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(AgentDataKind.allCases) { kind in
                            let on = kinds.contains(kind)
                            Button {
                                if !reduceMotion { BojiHaptics.tick() }
                                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                                    if on { kinds.remove(kind) } else { kinds.insert(kind) }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Image(systemName: kind.icon)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(on ? BojiStyle.ink : BojiStyle.graphite)
                                            .frame(width: 32, height: 32)
                                            .background(on ? BojiStyle.signal.opacity(0.36) : BojiStyle.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        Spacer()
                                        selectionDot(selected: on)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(kind.cardTitle).font(AgentType.cardTitle).foregroundStyle(BojiStyle.ink).lineLimit(1)
                                        Text(kind.subtitle).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                                    }
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .strokeBorder(on ? BojiStyle.ink : BojiStyle.line, lineWidth: on ? 1.5 : 1)
                                    }
                                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }.buttonStyle(BojiPressStyle())
                                .accessibilityIdentifier("agentKind_" + kind.rawValue)
                                .accessibilityValue(on ? "1" : "0")
                                .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("你同意将上面选中的资料提供给 \(trimmed) 及其第三方 AI 服务商，用于分析和回复。身体数据可能包含从 Apple 健康导入的体重。仅向信任的服务分享，撤销连接不会删除对方已保存的副本。")
                        .font(.footnote).foregroundStyle(BojiStyle.graphite)
                    Text("操作权限").font(AgentType.sectionTitle)
                    HStack(spacing: 10) {
                        permissionChoiceCard(title: "只看给建议", subtitle: "仅读取资料与复盘，不改动记录", icon: "eye.fill", selected: !canWrite, id: "agentLinkReadOnly") {
                            canWrite = false
                        }
                        permissionChoiceCard(title: "允许帮我调整", subtitle: "可微调计划与记录，随时可撤销", icon: "pencil.and.outline", selected: canWrite, id: "agentLinkWrite") {
                            canWrite = true
                        }
                    }
                }
                if !invite {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("链接有效期").font(AgentType.sectionTitle)
                        Picker("有效期", selection: $expiry) {
                            ForEach(LinkExpiry.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).accessibilityIdentifier("agentLinkExpiry")
                    }.agentCard(18, inset: 14)
                }
                ErrorNotice(message: error)
            }.padding(18)
        }.agentCanvas()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) { step = 1 }
                    } label: {
                        Label("上一步", systemImage: "chevron.left")
                    }.disabled(saving)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { Task { await create() } } label: {
                    if saving { ProgressView() } else { Text(invite ? "同意并生成专属邀请" : "同意并生成受限链接") }
                }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                    .disabled(saving || trimmed.isEmpty || trimmed.count > 60 || kinds.isEmpty)
                    .accessibilityIdentifier("agentLinkGenerate").bojiStickyDock()
            }
    }

    private func selectionDot(selected: Bool) -> some View {
        ZStack {
            if selected {
                Circle().fill(BojiStyle.ink)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(BojiStyle.signal)
            } else {
                Circle().strokeBorder(BojiStyle.line, lineWidth: 1.5)
            }
        }.frame(width: 21, height: 21)
    }

    private func permissionChoiceCard(title: String, subtitle: String, icon: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            if !reduceMotion { BojiHaptics.tick() }
            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) { action() }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? BojiStyle.ink : BojiStyle.graphite)
                        .frame(width: 34, height: 34)
                        .background(selected ? BojiStyle.signal.opacity(0.36) : BojiStyle.paper, in: Circle())
                    Spacer()
                    selectionDot(selected: selected)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(AgentType.cardTitle).foregroundStyle(BojiStyle.ink).lineLimit(1)
                    Text(subtitle).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(13).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(selected ? BojiStyle.ink : BojiStyle.line, lineWidth: selected ? 1.5 : 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(BojiPressStyle())
            .accessibilityIdentifier(id)
            .accessibilityValue(selected ? "1" : "0")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var grokPermissions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                progressBar(activeStep: 2)
                Text("连接 Grokbot").font(AgentType.stepDisplay)
                Text("只开放进行中或下一节待开始的训练。Grok 可以给出提案，你在聊天卡片点采纳后才会修改未完成的组。").font(AgentType.body)
                Label("不开放饮食、身体数据和训练历史", systemImage: "lock")
                Label("邀请 10 分钟有效，连接最长 90 天", systemImage: "clock")
                Text("请使用自己的 Grok 账号。能使用这个连接的人也可以点采纳。你可以随时在波吉断开。")
                    .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite)
                ErrorNotice(message: error)
            }.padding(20)
        }.agentCanvas()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { step = 1; error = nil }.disabled(saving) } }
        .safeAreaInset(edge: .bottom) {
            Button { Task { await create() } } label: {
                if saving { ProgressView() } else { Text("同意并生成一次性邀请") }
            }.buttonStyle(BojiPrimaryButtonStyle()).padding(18).disabled(saving)
                .accessibilityIdentifier("grokInviteCreate")
        }
    }

    private func grokInvitation(_ url: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                progressBar(activeStep: 3)
                Text("在 Grokbot 打开邀请").font(AgentType.stepDisplay)
                Text("把邀请发给你自己的 Bot，按提示连接。核对数字后，在这台设备上确认一次。")
                Text("只带入连接邀请，不会自动发送。请先设置默认 Bot 并清空输入框，或用下方分享按钮。").font(AgentType.subbody).foregroundStyle(BojiStyle.graphite)
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    if let deadline = grokExpiry, dateFromISO(deadline) > tick.date {
                        Button("打开 Grokbot") {
                            var parts = URLComponents(string: "grokbot://app/v1/prompt")
                            parts?.queryItems = [URLQueryItem(name: "text", value: "请用 Grokbot 原生远程 MCP 连接波吉，保留完整的 OAuth 邀请地址 " + url)]
                            guard let link = parts?.url else { return }
                            openURL(link) { success in
                                if !success { error = "无法打开 Grokbot。可以在已登录的设备上打开下方邀请。" }
                            }
                        }.buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("grokOpenInvite")
                        ShareLink(item: url) { Label("在另一台设备上打开邀请", systemImage: "square.and.arrow.up") }
                            .frame(minHeight: 44)
                    } else {
                        Button("邀请已过期，重新生成") { Task { await create() } }.disabled(saving)
                    }
                }
                ErrorNotice(message: error)
            }.padding(20)
        }.agentCanvas().toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
    }

    private func create() async {
        saving = true; defer { saving = false }
        let selected = kinds.count == AgentDataKind.allCases.count ? nil : AgentDataKind.allCases.filter { kinds.contains($0) }.map(\.rawValue)
        let body = AgentConnectBody(name: String(trimmed.prefix(60)), access: canWrite ? "write" : "read", kinds: selected, expiresInDays: expiry.days, includeExpiry: !invite)
        do {
            if grok {
                let created = try await store.createGrokInvite()
                grokExpiry = created.invite.expiresAt
                createdURL = created.url
            } else {
                createdURL = invite ? try await store.createAgentInvite(body).url : try await store.createAgentLink(body).url
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    /// Self-contained prompt covering both cloud OAuth MCP connectors and local IDE/CLI agents via mcp-remote.
    private func message(_ url: String) -> String {
        if !invite {
            return """
            请把波吉（Boji）接入为我的远程 MCP 服务（Streamable HTTP，保留完整地址）：
            \(url)

            接入后发起首次调用时，我会在波吉 App 点击「确认连接」。
            """
        }
        return """
        请把波吉（Boji）接入为我的远程 MCP 服务（Streamable HTTP + OAuth 2.1，保留完整地址，不要把链接当 API Key）：
        \(url)

        连接方式：
        - 支持直接创建 OAuth 远程 MCP 连接器的平台：直接创建并给我授权按钮；
        - 本地 / IDE Agent（如 Antigravity、Cursor、Claude Code、Codex）若原生 HTTP MCP 不支持自动 OAuth：使用 `npx -y mcp-remote \(url)` 写入 MCP 配置并拉起浏览器授权。
        - 授权页打开后，我会回到波吉 App 核对账户并点击「确认连接」（无需配对码）。
        """
    }
    private var selectedKindsSummary: String {
        let selected = kinds.count == AgentDataKind.allCases.count ? nil : AgentDataKind.allCases.filter { kinds.contains($0) }.map(\.rawValue)
        return AgentDataKind.summary(selected)
    }
    private func result(_ url: String) -> some View {
        let displayName = trimmed.isEmpty ? "你的助手" : trimmed
        return ScrollView {
            VStack(spacing: 18) {
                progressBar(activeStep: 3)

                AgentMascotIllustration(assetName: "AgentInvitation", maxWidth: 350, maxHeight: 224, cornerRadius: 24)
                    .padding(.top, 4)

                if approvalExpired {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.exclamationmark").foregroundStyle(BojiStyle.warn)
                        Text("请求已过期，请让 \(displayName) 重新连接。").font(AgentType.pill).foregroundStyle(BojiStyle.ink)
                    }.padding(.horizontal, 14).padding(.vertical, 9).background(BojiStyle.warn.opacity(0.14), in: Capsule())
                        .accessibilityIdentifier("agentApprovalExpired")
                } else {
                    HStack(spacing: 8) {
                        BojiPulse()
                        Text(copied ? "已复制 · 正在等待 \(displayName) 回应…" : "已为 \(displayName) 备好专属邀请")
                            .font(AgentType.pill).foregroundStyle(BojiStyle.ink)
                    }.padding(.horizontal, 14).padding(.vertical, 9)
                        .background(copied ? BojiStyle.signal.opacity(0.32) : BojiStyle.sunk, in: Capsule())
                        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: copied)
                }

                VStack(spacing: 6) {
                    Text("发给 \(displayName)，回来点一下确认即可")
                        .font(AgentType.editorialQuote(19.5)).foregroundStyle(BojiStyle.ink).multilineTextAlignment(.center)
                    Text("无需输入配对码，你随时可以暂停或撤销权限。")
                        .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                }.padding(.horizontal, 8)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        AgentBrandGlyph(name: displayName, size: 32, circular: false)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(displayName).font(AgentType.cardTitle)
                            Text(selectedKindsSummary).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                        }
                        Spacer()
                        AgentPill(title: canWrite ? "可微调" : "只读", icon: canWrite ? "pencil" : "eye",
                                  fill: canWrite ? BojiStyle.signal.opacity(0.32) : BojiStyle.sunk)
                    }
                    Divider()
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showRawURL.toggle() }
                    } label: {
                        HStack {
                            Image(systemName: "link").font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                            Text("手动查看或复制连接地址").font(AgentType.pill).foregroundStyle(BojiStyle.graphite)
                            Spacer()
                            Image(systemName: showRawURL ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if showRawURL {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(url).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(BojiStyle.graphite)
                                .textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Button {
                                UIPasteboard.general.string = url
                                copiedRawURL = true
                                if !reduceMotion { BojiHaptics.success() }
                            } label: {
                                Label(copiedRawURL ? "已复制纯地址" : "仅复制连接地址", systemImage: copiedRawURL ? "checkmark" : "doc.on.doc")
                                    .font(AgentType.pill)
                            }.buttonStyle(BojiSecondaryButtonStyle())
                        }
                    }
                }.agentCard(20, inset: 14)
            }.frame(maxWidth: .infinity).padding(18)
        }.agentCanvas()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("agentLinkDone")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 6) {
                    Button {
                        UIPasteboard.general.string = message(url)
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) { copied = true }
                        if !reduceMotion { BojiHaptics.success() }
                    } label: {
                        Label(copied ? "已复制 · 再复制一次" : "复制邀请发给 \(displayName)", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .transaction { $0.animation = nil }
                    }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).accessibilityIdentifier("agentInviteCopy")
                    if copied {
                        Text("粘贴给 \(displayName) 后，保持或切回本页即可自动弹出确认。")
                            .font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                            .padding(.top, 2)
                    }
                }.bojiStickyDock()
            }
    }

    private func connectedSuccess(_ info: ConnectedInfo) -> some View {
        VStack(spacing: 20) {
            Spacer()
            AgentMascotIllustration(assetName: "AgentConnectedSuccess", maxWidth: 330, maxHeight: 210, cornerRadius: 24)
            VStack(spacing: 8) {
                Text("\(info.name) 已加入你的训练").font(AgentType.editorialQuote(22)).foregroundStyle(BojiStyle.ink)
                Text("授权已完成，现在可以回到 \(info.name) 开始聊你的训练了。")
                    .font(AgentType.body).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center).lineSpacing(4)
            }
            HStack(spacing: 12) {
                AgentProfileAvatar(name: info.name, avatar: info.avatar, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.isGrok ? "在卡片确认后才会修改" : info.writable ? "允许读取与微调" : "仅允许读取").font(AgentType.cardTitle)
                    Text(info.isGrok ? "仅当前或下一节训练" : info.kindsSummary).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(2)
                }
                Spacer(minLength: 0)
            }.agentCard(18, inset: 14).padding(.horizontal, 6)
            Spacer()
            Button("完成") { dismiss() }
                .buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                .accessibilityIdentifier("agentConnectSuccessDone")
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).agentCanvas()
            .task {
                do { try await Task.sleep(for: .milliseconds(1600)) } catch { return }
                dismiss()
            }
    }
}

enum LinkExpiry: Int, CaseIterable, Identifiable {
    case week = 7, month = 30, quarter = 90, never = 0
    var id: Int { rawValue }
    var title: String { [7: "7 天", 30: "30 天", 90: "90 天", 0: "不过期"][rawValue]! }
    var days: Int? { self == .never ? nil : rawValue }
}

// MARK: 手机确认

/// 登录账户确认连接，可同时设置 Agent 的显示资料。
struct AgentApprovalView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var approval: AgentApproval
    var onApproved: ((String, String?, Bool, [String]?) -> Void)? = nil
    var onClose: () -> Void
    @State private var name: String
    @State private var avatar: String?
    @State private var photo: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var busy = false
    @State private var approved = false
    @State private var error: String?
    init(approval: AgentApproval, onApproved: ((String, String?, Bool, [String]?) -> Void)? = nil, onClose: @escaping () -> Void) {
        self.approval = approval; self.onApproved = onApproved; self.onClose = onClose
        _name = State(initialValue: approval.name); _avatar = State(initialValue: approval.avatar)
    }
    private var accountMatches: Bool {
        guard store.isAccountLoggedIn else { return false }
        return approval.account == nil || approval.account?.accountID == store.accountIdentity?.accountID
    }
    private var grokConfirmation: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("仅首次确认").font(AgentType.pill).padding(.horizontal, 10).padding(.vertical, 5)
                .background(BojiStyle.signal, in: RoundedRectangle(cornerRadius: 7))
            Text("请确认下方数字与 Grok 授权页一致。").font(AgentType.body)
            HStack {
                Text(approval.code).font(.system(size: 54, weight: .bold).monospacedDigit())
                    .accessibilityIdentifier("grokApprovalCode")
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(approval.account?.email ?? approval.account?.displayName ?? "波吉账号")
                        .font(AgentType.cardTitle).multilineTextAlignment(.trailing)
                    Text(approval.origin ?? approval.client).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
                }
            }.agentCard(22, inset: 16)
            VStack(alignment: .leading, spacing: 12) {
                Label("仅查看当前或下一节待开始的训练", systemImage: "checkmark")
                Divider()
                Label("在聊天里点采纳后才调整未完成的组", systemImage: "arrow.turn.down.right")
            }.font(AgentType.body).agentCard(22, inset: 16)
            Text("数字不一致或请求并非你发起，请拒绝。").font(AgentType.subbody).foregroundStyle(BojiStyle.graphite)
        }
    }
    private var sourceChanged: Bool { approval.reason == "source_changed" }
    private var canAllow: Bool {
        !busy && !loadingPhoto && accountMatches && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 60
    }
    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(BojiStyle.line).frame(width: 34, height: 4).padding(.top, 10).accessibilityHidden(true)
            HStack {
                Text(approval.provider == "grok" ? "连接 Grokbot" : "确认连接助手").font(AgentType.sectionTitle)
                Spacer()
                Button("稍后") { store.deferredApprovals.insert(approval.id); onClose() }
                    .font(AgentType.pill).foregroundStyle(BojiStyle.graphite)
                    .buttonStyle(.plain).frame(minHeight: 44).disabled(busy).accessibilityIdentifier("agentApprovalLater")
            }.padding(.horizontal, 18)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if approval.provider == "grok" {
                        grokConfirmation
                    } else {
                        AgentMascotIllustration(assetName: "AgentApprovalHandshake", maxWidth: 260, maxHeight: 144, cornerRadius: 20)
                            .frame(maxWidth: .infinity)
                        handshake
                        Text("确认后，此助手及其第三方 AI 服务商可为分析和回复处理下列授权资料。你可随时撤销后续访问。")
                            .font(.footnote).foregroundStyle(BojiStyle.graphite)
                        permissionCard
                    }
                    if !accountMatches {
                        Text("当前账户与连接请求不一致，请切回对应账户。").font(AgentType.subbody)
                            .padding(10).background(BojiStyle.warn.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    ErrorNotice(message: error)
                }.padding(.horizontal, 16).padding(.bottom, 8)
            }.scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            VStack(spacing: 0) {
                Button { Task { await decide(true) } } label: {
                    if approved {
                        Label("已确认连接", systemImage: "checkmark").font(.system(size: 16, weight: .bold))
                    } else if busy { ProgressView() } else { Text("确认连接") }
                }
                    .buttonStyle(BojiPrimaryButtonStyle(tone: approval.provider == "grok" ? .ink : .signal)).disabled(!canAllow || approved)
                    .accessibilityIdentifier("agentApprovalAllow")
                Button(role: .destructive) { Task { await decide(false) } } label: { Text("拒绝这次请求") }
                    .buttonStyle(.plain).font(.system(size: 14, weight: .medium)).foregroundStyle(BojiStyle.graphite)
                    .frame(maxWidth: .infinity, minHeight: 44).disabled(busy || approved).accessibilityIdentifier("agentApprovalDeny")
            }.padding(.horizontal, 16).padding(.bottom, 8)
        }.foregroundStyle(BojiStyle.ink).background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .contain).accessibilityIdentifier("agentApproval")
            .onChange(of: photo) { _, item in Task { await loadPhoto(item) } }
    }

    private var handshake: some View {
        VStack(spacing: 11) {
            HStack(spacing: 14) {
                AccountAvatar(name: approval.account?.displayName ?? store.accountIdentity?.displayName ?? "我",
                              avatar: approval.account?.avatar ?? store.accountIdentity?.avatar, size: 48)
                HStack(spacing: 4) {
                    Circle().fill(BojiStyle.line).frame(width: 5, height: 5)
                    if sourceChanged { Circle().fill(BojiStyle.warn).frame(width: 9, height: 9) }
                    else { BojiPulse() }
                    Circle().fill(BojiStyle.line).frame(width: 5, height: 5)
                }.accessibilityHidden(true)
                PhotosPicker(selection: $photo, matching: .images) {
                    AgentProfileAvatar(name: name, avatar: avatar, size: 48)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                                .frame(width: 22, height: 22).background(BojiStyle.card, in: Circle())
                                .overlay { Circle().strokeBorder(BojiStyle.line) }.offset(x: 3, y: 3)
                        }
                }.buttonStyle(.plain).disabled(busy || loadingPhoto).accessibilityIdentifier("agentApprovalAvatar")
            }
            Text(approval.account?.email ?? store.accountIdentity?.email ?? "请先登录")
                .font(.system(size: 13)).foregroundStyle(BojiStyle.graphite).textSelection(.enabled)
                .accessibilityIdentifier("agentApprovalEmail")
            TextField("Agent 名字", text: $name).textInputAutocapitalization(.never).agentInput()
                .disabled(busy).accessibilityIdentifier("agentApprovalName")
            if loadingPhoto { ProgressView("正在读取头像") }
            if avatar != nil {
                Button("移除头像") { avatar = nil; photo = nil }
                    .buttonStyle(.plain).font(.system(size: 13)).disabled(busy || loadingPhoto)
            }
            if sourceChanged {
                Text("连接来源有变化，请确认是你发起的。").font(.system(size: 13)).padding(8)
                    .background(BojiStyle.warn.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }.frame(maxWidth: .infinity).agentCard()
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            let writable = approval.access == "write"
            HStack(spacing: 10) {
                Image(systemName: writable ? "pencil.and.outline" : "eye.fill")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                    .frame(width: 34, height: 34)
                    .background(writable ? BojiStyle.signal.opacity(0.32) : BojiStyle.paper, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(writable ? "允许读取与修改资料" : "仅允许读取资料").font(AgentType.cardTitle)
                    Text(writable ? "每次修改都留有记录，可在资料更改中撤销。" : "助手可用授权资料为你生成评价。")
                        .font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
                }
            }
            TagFlowLayout(spacing: 6) {
                ForEach(AgentDataKind.allCases.filter { approval.kinds?.contains($0.rawValue) ?? true }) { kind in
                    AgentPill(title: kind.title, icon: kind.icon, fill: BojiStyle.paper)
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel(AgentDataKind.summary(approval.kinds))
            Divider()
            VStack(alignment: .leading, spacing: 2) {
                Text("连接来源：" + (approval.origin ?? approval.client)).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
                if name != approval.client {
                    Text("客户端名称：" + approval.client).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
                }
            }
        }.agentCard(20, inset: 15)
    }
    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        loadingPhoto = true; defer { loadingPhoto = false }
        do { avatar = try await avatarDataURL(from: item); error = nil } catch { self.error = error.localizedDescription }
    }
    private func decide(_ allow: Bool) async {
        guard !allow || accountMatches else { return }
        busy = true; defer { busy = false }
        do {
            try await store.decideApproval(approval, allow: allow, name: name, avatar: avatar)
            if allow {
                let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !reduceMotion { BojiHaptics.success() }
                if let onApproved {
                    onApproved(finalName.isEmpty ? approval.name : finalName, avatar, approval.access == "write", approval.kinds)
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { approved = true }
                    try? await Task.sleep(for: .milliseconds(350))
                    onClose()
                }
            } else {
                onClose()
            }
        }
        catch {
            self.error = error.localizedDescription
        }
    }
}

struct AgentAccountBadge: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        if let account = store.accountIdentity {
            HStack(spacing: 10) {
                AccountAvatar(name: account.displayName, avatar: account.avatar, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("波吉账户").font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
                    Text(account.email ?? account.displayName).font(.system(size: 14, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                }
                Spacer()
            }.accessibilityElement(children: .combine).accessibilityIdentifier("agentAccountBadge")
        }
    }
}

// MARK: 详情

/// 一个已接入的 Agent：参考 Apple Settings 风格，居中 Hero + 分组水平键值列表 + 独立危险操作区。
struct AgentConnectionDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var connection: AgentConnection
    var onRevoked: () -> Void
    @State private var log: AgentAccessLog?
    @State private var editingProfile = false
    @State private var editingSettings = false
    @State private var promptRevision = 0
    @State private var confirm = false
    @State private var error: String?

    private var permissionShort: String { connection.isGrok ? "在聊天卡片确认后调整" : connection.canWrite ? "可读取与修改" : "只读" }
    private var expiryText: String {
        if let expiresAt = connection.expiresAt {
            return (connection.expired ? "已过期 · " : "至 ") + dateFromISO(expiresAt).formatted(date: .abbreviated, time: .shortened)
        }
        return connection.isInvite ? "最长 90 天" : "长期有效"
    }
    private var lastSeenText: String {
        connection.lastSeenAt.map { dateFromISO($0).formatted(.relative(presentation: .named)) } ?? "暂未使用"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                // 顶部居中 Hero（Apple 账户 / 设备详情风格）
                VStack(spacing: 10) {
                    AgentProfileAvatar(name: connection.name, avatar: connection.avatar, size: 74)
                        .shadow(color: BojiStyle.ink.opacity(0.08), radius: 12, y: 5)
                    VStack(spacing: 4) {
                        Text(connection.name)
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(BojiStyle.ink)
                        Text(AgentLinkSection.summary(connection))
                            .font(.subheadline)
                            .foregroundStyle(BojiStyle.graphite)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .padding(.bottom, 2)

                // 第 1 组：个性化与权限配置（Apple Settings 导航行）
                settingsGroup {
                    Button { editingProfile = true } label: {
                        HStack(spacing: 12) {
                            settingsIcon("person.crop.circle.fill", tint: Color(hex: 0x3B82F6))
                            Text("名字与头像")
                                .font(.body)
                                .foregroundStyle(BojiStyle.ink)
                            Spacer(minLength: 8)
                            Text(connection.name)
                                .font(.subheadline)
                                .foregroundStyle(BojiStyle.graphite)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiStyle.muted)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("agentEditProfile")

                    settingsDivider

                    Button { editingSettings = true } label: {
                        let _ = promptRevision
                        let hasPrompt = AgentCustomPromptStore.hasPrompt(for: connection.id)
                        HStack(spacing: 12) {
                            settingsIcon("text.bubble.fill", tint: Color(hex: 0x7C3AED))
                            Text(connection.isGrok ? "连接权限" : "权限与专属 Prompt")
                                .font(.body)
                                .foregroundStyle(BojiStyle.ink)
                            Spacer(minLength: 8)
                            Text(connection.isGrok ? "查看" : hasPrompt ? "已设置" : "未设置")
                                .font(.subheadline)
                                .foregroundStyle(hasPrompt ? BojiStyle.ink : BojiStyle.graphite)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiStyle.muted)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("agentEditSettings")
                }

                // 第 2 组：连接详情（Apple Settings 水平键值列表）
                settingsGroup(
                    header: "连接信息",
                    footer: connection.isGrok ? "只开放当前或下一节训练。你在聊天卡片点采纳后，才会调整未完成的组。" : connection.canWrite
                        ? "此助手可读取所选资料并按你的要求微调，所有修改均留痕且支持随时撤销。"
                        : "此助手仅可读取开放范围内的资料，不会改动你的训练或饮食记录。"
                ) {
                    settingsValueRow("权限", value: permissionShort, icon: "lock.shield.fill", tint: connection.canWrite ? BojiStyle.green : Color(hex: 0x2563EB))
                    settingsDivider
                    settingsValueRow("开放资料", value: AgentDataKind.summary(connection.kinds), icon: "folder.fill", tint: Color(hex: 0xD97706))
                    settingsDivider
                    settingsValueRow("有效期", value: expiryText, icon: "calendar.badge.clock", tint: Color(hex: 0x6366F1))
                    settingsDivider
                    settingsValueRow("接入时间", value: dateFromISO(connection.createdAt).formatted(date: .abbreviated, time: .shortened), icon: "clock.fill", tint: Color(hex: 0x64748B))
                    settingsDivider
                    settingsValueRow("最近使用", value: lastSeenText, icon: "waveform.path.ecg", tint: Color(hex: 0x10B981))
                }

                // 第 3 组：泛化分类饼图（默认折叠原始工具明细）
                AgentToolPieCard(title: "最近 7 天调用分布", log: log)

                // 第 4 组：危险操作独立分组（经典 Apple Settings 居中红字行）
                settingsGroup(
                    footer: connection.isInvite
                        ? "要换一个 Agent 用，或者不想再让它读取，就撤销连接；之后需要重新邀请。"
                        : "为了安全，连接链接不再显示。若链接可能泄露，撤销后重新生成即可。"
                ) {
                    Button(role: .destructive) { confirm = true } label: {
                        Text("删除这个连接")
                            .font(.body.weight(.medium))
                            .foregroundStyle(BojiStyle.danger)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("agentLinkRevoke")
                }

                ErrorNotice(message: error)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .agentCanvas()
        .navigationTitle("Agent 连接")
        .navigationBarTitleDisplayMode(.inline)
        .task { do { log = try await store.loadAgentAccess(connection.id, days: 7) } catch { log = AgentAccessLog(days: 7, entries: []) } }
        .sheet(isPresented: $editingProfile) { NavigationStack { AgentProfileEditor(connection: $connection) } }
        .sheet(isPresented: $editingSettings) {
            AgentQuickSettingsSheet(connection: connection, onUpdated: {
                promptRevision += 1
            }, onDeleted: {
                onRevoked(); dismiss()
            })
        }
        .sheet(isPresented: $confirm) {
            AgentRemovalConfirmation(title: "删除 \(connection.name) 的连接？", detail: "删除后，它将无法访问你的资料。重新连接前，也需在对方平台清理旧连接。") {
                try await store.revokeAgentConnection(connection.id)
                confirm = false; onRevoked(); dismiss()
            }
        }
    }

    static func day(_ value: String) -> String {
        let today = String(ISO8601DateFormatter().string(from: Date()).prefix(10))
        if value == today { return "今天" }
        return String(value.dropFirst(5)).replacingOccurrences(of: "-", with: "/")
    }

    private func settingsGroup<Content: View>(header: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let header {
                Text(header)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(BojiStyle.graphite)
                    .padding(.horizontal, 14)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiStyle.line.opacity(0.8), lineWidth: 0.75) }
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(BojiStyle.graphite)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
            }
        }
    }

    private func settingsIcon(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }

    private func settingsValueRow(_ title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            settingsIcon(icon, tint: tint)
            Text(title)
                .font(.body)
                .foregroundStyle(BojiStyle.ink)
            Spacer(minLength: 10)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(BojiStyle.graphite)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 46)
    }

    private var settingsDivider: some View {
        Rectangle()
            .fill(BojiStyle.line)
            .frame(height: 0.6)
            .padding(.leading, 56)
    }
}

/// 还没用过的邀请：可以撤销。
struct AgentInviteDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var invite: AgentInvite
    var onRevoked: () -> Void
    @State private var error: String?
    @State private var confirm = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(invite.name).font(.system(size: 20, weight: .bold))
                    Text(dateFromISO(invite.expiresAt).formatted(date: .abbreviated, time: .shortened) + " 前有效")
                        .font(.system(size: 13)).foregroundStyle(BojiStyle.graphite)
                    AgentPill(title: "未使用")
                }.agentCard()
                Text("权限：" + (invite.provider == "grok" ? "在聊天卡片确认后调整未完成的组" : invite.access == "write" ? "可修改" : "只读") + "\n开放的资料：" + AgentDataKind.summary(invite.kinds))
                    .font(.system(size: 14)).foregroundStyle(BojiStyle.ink).agentCard()
                Text("邀请地址不再显示。还没发出去或发错了，就撤销后重新邀请。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                Button(role: .destructive) { confirm = true } label: { Label("删除这个邀请", systemImage: "envelope.badge.shield.half.filled") }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.warn).frame(minHeight: 44).accessibilityIdentifier("agentInviteRevoke")
                ErrorNotice(message: error)
            }.padding(20)
        }.agentCanvas().navigationTitle("邀请").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $confirm) {
                AgentRemovalConfirmation(title: "删除这个邀请？", detail: "删除后，这份邀请将无法用于连接。") {
                    try await store.revokeAgentInvite(invite.id)
                    confirm = false; onRevoked(); dismiss()
                }
            }
    }
}


/// Shared explicit confirmation. Removing access never removes local training records.
struct AgentRemovalConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    var detail: String
    var action: () async throws -> Void
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "link.badge.minus").font(.system(size: 28)).foregroundStyle(BojiStyle.ink)
                    .padding(.top, 12).accessibilityHidden(true)
                Text(title).font(.title3.bold()).foregroundStyle(BojiStyle.ink).multilineTextAlignment(.center)
                Text(detail).font(.subheadline).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                Button(role: .destructive) {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await action() }
                        catch { self.error = error.localizedDescription }
                    }
                } label: {
                    if busy { ProgressView() } else { Text("确认删除") }
                }.buttonStyle(BojiPrimaryButtonStyle()).disabled(busy)
                    .accessibilityIdentifier("agentRemovalConfirm")
                Text("（您的训练数据一直会保留在本地）")
                    .font(.footnote).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                Button("取消") { dismiss() }.foregroundStyle(BojiStyle.ink).disabled(busy)
                    .frame(minHeight: 44).accessibilityIdentifier("agentRemovalCancel")
                ErrorNotice(message: error)
            }.padding(24).frame(maxWidth: .infinity)
        }.agentCanvas().presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            .interactiveDismissDisabled(busy)
    }
}

struct AgentProfileAvatar: View {
    var name: String, avatar: String?, size: CGFloat
    var body: some View {
        Group {
            if let avatar, !avatar.isEmpty {
                AccountAvatar(name: name, avatar: avatar, size: size)
            } else {
                AgentBrandGlyph(name: name, size: size)
            }
        }.accessibilityLabel("Agent 头像")
    }
}

// MARK: - Agent 专属字体、品牌矢量徽标与毛毡插画系统

enum AgentType {
    static let editorialDisplay = BojiType.heroTitle
    static let stepDisplay = BojiType.pageTitle
    static let sectionTitle = BojiType.sectionTitle
    static let cardTitle = BojiType.cardTitle
    static let body = BojiType.body
    static let subbody = BojiType.subbody
    static let eyebrow = BojiType.eyebrow
    static let pill = BojiType.caption

    static func metricNum(_ size: CGFloat = 14, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    static func editorialQuote(_ size: CGFloat = 17) -> Font {
        .system(size: size, weight: .semibold)
    }
}

enum AgentBrand: String, CaseIterable, Identifiable {
    case grok, claude, gemini, chatgpt, cursor, codex, antigravity, deepseek, mascot
    var id: String { rawValue }

    static let presets: [AgentBrand] = [.claude, .gemini, .chatgpt, .cursor, .codex, .antigravity]

    var displayName: String {
        switch self {
        case .grok: "Grokbot"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .chatgpt: "ChatGPT"
        case .cursor: "Cursor"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .deepseek: "DeepSeek"
        case .mascot: "自定义"
        }
    }

    var tagline: String {
        switch self {
        case .grok: "在聊天中采纳调整"
        case .claude: "细腻复盘与计划"
        case .gemini: "多模态训练顾问"
        case .chatgpt: "全能对话助手"
        case .cursor: "IDE 智能协作"
        case .codex: "自动化数据助理"
        case .antigravity: "主动训练伙伴"
        case .deepseek: "深度推理教练"
        case .mascot: "专属健身伙伴"
        }
    }

    var logoAssetName: String? {
        switch self {
        case .claude: "AgentLogoClaude"
        case .gemini: "AgentLogoGemini"
        case .chatgpt: "AgentLogoChatGPT"
        case .cursor: "AgentLogoCursor"
        case .codex: "AgentLogoCodex"
        case .antigravity: "AgentLogoAntigravity"
        case .deepseek: "AgentLogoDeepSeek"
        case .grok: "AgentLogoGrokbot"
        case .mascot: nil
        }
    }

    var surface: Color {
        switch self {
        case .claude: Color(hex: 0xFFF7F2)
        case .gemini: Color.white
        case .chatgpt: Color(hex: 0x10A37F)
        case .cursor: Color(hex: 0x141413)
        case .codex: Color(hex: 0x4F46E5)
        case .antigravity: Color.white
        case .deepseek: Color.white
        case .grok: BojiStyle.ink
        case .mascot: Color(hex: 0xF4F3EE)
        }
    }

    var ink: Color {
        switch self {
        case .claude: Color(hex: 0xD97757)
        case .gemini: Color(hex: 0x4285F4)
        case .chatgpt: Color.white
        case .cursor: Color.white
        case .codex: Color.white
        case .antigravity: BojiStyle.ink
        case .deepseek: Color(hex: 0x4D6BFE)
        case .grok: BojiStyle.signal
        case .mascot: BojiStyle.ink
        }
    }

    static func match(_ name: String) -> AgentBrand {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.contains("grok") { return .grok }
        if lower.contains("claude") { return .claude }
        if lower.contains("gemini") { return .gemini }
        if lower.contains("chatgpt") || lower.contains("openai") || lower.contains("gpt") { return .chatgpt }
        if lower.contains("cursor") { return .cursor }
        if lower.contains("codex") { return .codex }
        if lower.contains("antigravity") { return .antigravity }
        if lower.contains("deepseek") { return .deepseek }
        return .mascot
    }
}

struct AgentBrandGlyph: View {
    var brand: AgentBrand
    var size: CGFloat = 38
    var circular = true

    init(brand: AgentBrand, size: CGFloat = 38, circular: Bool = true) {
        self.brand = brand; self.size = size; self.circular = circular
    }

    init(name: String, size: CGFloat = 38, circular: Bool = true) {
        self.brand = AgentBrand.match(name); self.size = size; self.circular = circular
    }

    private var iconScale: CGFloat {
        switch brand {
        case .gemini, .antigravity, .claude, .deepseek: 0.68
        case .chatgpt, .codex, .cursor: 0.62
        case .grok: 0.7
        case .mascot: 1.0
        }
    }

    var body: some View {
        ZStack {
            if circular {
                Circle().fill(brand.surface)
            } else {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(brand.surface)
            }

            if let asset = brand.logoAssetName, UIImage(named: asset) != nil {
                Image(asset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size * iconScale, height: size * iconScale)
            } else if UIImage(named: "AgentEmptyWelcome") != nil {
                Image("AgentEmptyWelcome")
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)))
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(brand.ink)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if circular {
                Circle().strokeBorder(BojiStyle.ink.opacity(0.08), lineWidth: 0.8)
            } else {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(BojiStyle.ink.opacity(0.08), lineWidth: 0.8)
            }
        }
        .accessibilityHidden(true)
    }
}

struct AgentMascotIllustration: View {
    let assetName: String
    var maxWidth: CGFloat = 340
    var maxHeight: CGFloat = 196
    var cornerRadius: CGFloat = 22

    var body: some View {
        Group {
            if UIImage(named: assetName) != nil {
                Image(assetName)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: maxWidth, maxHeight: maxHeight)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(BojiStyle.card)
                    AgentBrandGlyph(brand: .mascot, size: 64)
                }.frame(maxWidth: maxWidth, minHeight: 140, maxHeight: maxHeight)
            }
        }.accessibilityHidden(true)
    }
}
private struct AgentProfileValue: Codable { var name: String; var avatar: String?; var originalName: String? }
fileprivate struct AgentProfileBody: Encodable {
    var name: String, avatar: String?
    enum CodingKeys: String, CodingKey { case name, avatar }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        if let avatar { try c.encode(avatar, forKey: .avatar) } else { try c.encodeNil(forKey: .avatar) }
    }
}
struct AgentProfileLink: View {
    @Binding var connection: AgentConnection
    @State private var editing = false
    var body: some View {
        Button { editing = true } label: {
            HStack(spacing: 12) {
                AgentProfileAvatar(name: connection.name, avatar: connection.avatar, size: 44)
                Text("名字与头像").font(.subheadline.weight(.semibold))
                Spacer(); Image(systemName: "chevron.right").font(.caption)
            }.foregroundStyle(BojiStyle.ink).agentCard()
        }.buttonStyle(.plain).accessibilityIdentifier("agentEditProfile")
            .sheet(isPresented: $editing) { NavigationStack { AgentProfileEditor(connection: $connection) } }
    }
}
struct AgentProfileEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var connection: AgentConnection
    @State private var name = ""
    @State private var avatar: String?
    @State private var originalName = ""
    @State private var photo: PhotosPickerItem?
    @State private var loaded = false
    @State private var busy = false
    @State private var loadingPhoto = false
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 12) {
                    AgentProfileAvatar(name: name, avatar: avatar, size: 72)
                    PhotosPicker("从相册选择头像", selection: $photo, matching: .images)
                        .font(.system(size: 14, weight: .semibold)).disabled(busy || loadingPhoto)
                    if avatar != nil {
                        Button("移除头像") { avatar = nil; photo = nil }
                            .font(.system(size: 13)).disabled(busy || loadingPhoto)
                    }
                    TextField("Agent 名字", text: $name).agentInput().disabled(busy).accessibilityIdentifier("agentProfileName")
                }.frame(maxWidth: .infinity).agentCard()
                if !originalName.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("连接时提供的名称").font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
                        Text(originalName).font(.system(size: 14))
                    }.agentCard()
                }
                ErrorNotice(message: error)
            }.padding(16)
        }.agentCanvas().scrollDismissesKeyboard(.interactively).navigationTitle("名字与头像").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { Task { await save() } } label: { if busy { ProgressView() } else { Text("保存") } }
                    .buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                    .disabled(!loaded || busy || loadingPhoto || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 60)
                    .accessibilityIdentifier("agentProfileSave").bojiStickyDock()
            }
            .interactiveDismissDisabled(busy)
            .task {
                do {
                    guard let api = store.api else { throw APIError(message: "请先登录账户。") }
                    let value = try await api.get("/v1/agent/profiles/" + connection.id, as: AgentProfileValue.self)
                    name = value.name; avatar = value.avatar; originalName = value.originalName ?? ""; loaded = true
                } catch { self.error = "暂时无法编辑，请确认服务已更新后重试。" }
            }
            .onChange(of: photo) { _, item in Task { await loadPhoto(item) } }
    }
    private func save() async {
        busy = true; defer { busy = false }
        do {
            guard let api = store.api else { throw APIError(message: "请先登录账户。") }
            let value = try await api.send("/v1/agent/profiles/" + connection.id, method: "PATCH", body: AgentProfileBody(name: name, avatar: avatar), as: AgentProfileValue.self)
            connection.name = value.name; connection.avatar = value.avatar
            store.agentProfileRevision += 1; dismiss()
        } catch { self.error = error.localizedDescription }
    }
    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        loadingPhoto = true; defer { loadingPhoto = false }
        do {
            avatar = try await avatarDataURL(from: item); error = nil
        } catch { self.error = error.localizedDescription }
    }
}
