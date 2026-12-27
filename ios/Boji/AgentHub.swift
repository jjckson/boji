import SwiftUI

enum AgentFeedFilter: String, CaseIterable, Identifiable {
    case feed, reviews, changes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .feed: "全部"
        case .reviews: "训练评价"
        case .changes: "资料更改"
        }
    }
    var icon: String {
        switch self {
        case .feed: "sparkles"
        case .reviews: "quote.opening"
        case .changes: "slider.horizontal.3"
        }
    }
}

struct AgentEditorialResult {
    let summary: String
    let recordIDs: [String]

    init?(_ raw: String?) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.first == "{", let result = try? JSONDecoder().decode(Payload.self, from: Data(raw.utf8)) {
            summary = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            recordIDs = (result.referencedRecordIDs ?? []) + (result.workoutID.map { [$0] } ?? [])
        } else {
            summary = raw
            recordIDs = []
        }
        guard !summary.isEmpty else { return nil }
    }

    var paragraphs: (lead: String, remainder: String?) {
        guard let boundary = summary.range(of: #"[。！？!?]|\.(?=\s|$)|\n"#, options: .regularExpression) else { return (summary, nil) }
        let lead = String(summary[..<boundary.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let remainder = String(summary[boundary.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (lead, remainder.isEmpty ? nil : remainder)
    }

    private struct Payload: Decodable {
        let summary: String
        let referencedRecordIDs: [String]?
        let workoutID: String?
    }
}

enum AgentFeedDay: String, CaseIterable, Identifiable {
    case today = "今天", week = "本周", earlier = "更早"
    var id: Self { self }

    static func sections<Item: Identifiable>(_ items: [Item], now: Date = Date(), limit: Int = .max,
                                              date: (Item) -> Date) -> [Self: [Item]] where Item.ID == String {
        let dated = items.map { (item: $0, date: date($0)) }
        let ordered = dated.sorted { ($0.date, $0.item.id) > ($1.date, $1.item.id) }
        return Dictionary(grouping: ordered.prefix(limit)) { Self($0.date, now: now) }.mapValues { $0.map(\.item) }
    }

    init(_ date: Date, now: Date = Date(), calendar: Calendar = .current) {
        var local = calendar
        local.firstWeekday = 2
        if local.isDate(date, inSameDayAs: now) { self = .today }
        else if date <= now, local.dateInterval(of: .weekOfYear, for: now)?.contains(date) == true { self = .week }
        else { self = .earlier }
    }
}

extension View {
    func agentCanvas() -> some View { pageCanvas().foregroundStyle(BojiStyle.ink) }

    func agentCard(_ radius: CGFloat = 22, inset: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiStyle.card, in: shape)
            .overlay { shape.strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
    }

    func agentInput() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return font(.system(size: 15)).padding(.horizontal, 12).padding(.vertical, 11)
            .background(BojiStyle.paper, in: shape).overlay { shape.strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
    }

}

struct AgentPill: View {
    let title: String
    var icon: String? = nil
    var fill = BojiStyle.sunk

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
            Text(title).font(AgentType.pill)
        }.foregroundStyle(BojiStyle.ink)
            .padding(.horizontal, 9).padding(.vertical, 4).background(fill, in: Capsule())
    }
}

/// Review a single scheduled workout without modifying the underlying program.
struct WorkoutProposalReview: View {
    @Environment(AppStore.self) private var store
    let proposal: WorkoutProposal
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        if let record = store.record(proposal.recordID), !record.archived,
           let current = record.decoded(Workout.self), let next = proposal.decodedWorkout {
            let stale = !proposal.isCurrent(in: store)
            BojiWorkoutProposalCard(
                actorName: proposal.actorName,
                badge: "仅调整本次训练",
                summary: proposal.headline(in: store),
                previous: current,
                next: next,
                footerHint: "保留已记录的组，长期计划不变",
                warning: stale ? "训练已更新，请让 Agent 重新提议。" : nil,
                disabled: busy
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    if current.status == "planned" {
                        HStack(spacing: 8) {
                            Button {
                                BojiHaptics.pop()
                                resolve(current, true)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(BojiStyle.signal)
                                    Text("采纳本次调整")
                                }
                            }
                            .accessibilityIdentifier("acceptScheduledProposal")
                            .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
                            .disabled(stale)

                            Button("忽略") {
                                BojiHaptics.tap()
                                resolve(current, false)
                            }
                            .buttonStyle(BojiSecondaryButtonStyle())
                            .frame(width: 82)
                        }
                    } else if current.status == "in_progress" {
                        NavigationLink { WorkoutEditor(record: record) } label: {
                            Label("回到训练中核对", systemImage: "arrow.right")
                        }
                        .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
                    } else {
                        Button("关闭过期提案") { resolve(current, false) }
                            .buttonStyle(BojiSecondaryButtonStyle())
                            .disabled(busy)
                    }
                    ErrorNotice(message: message)
                }
            }
        }
    }

    private func resolve(_ workout: Workout, _ accept: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do { try await store.resolveServerWorkoutProposal(proposal, accept: accept, localDraft: workout) }
            catch { message = error.localizedDescription }
        }
    }
}

// Decode the single shared illustration off the main thread. No user data is cached here.
@MainActor enum AgentBanner {
    private static let images = NSCache<NSString, UIImage>()
    private static let name = "AgentCompanionBanner"
    static var image: UIImage? { images.object(forKey: name as NSString) ?? UIImage(named: name) }
    static func prepare() async {
        guard images.object(forKey: name as NSString) == nil, let source = UIImage(named: name),
              let image = await source.byPreparingForDisplay() else { return }
        images.setObject(image, forKey: name as NSString)
    }
}

struct AgentHome: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var avatarsExpanded = false
    @Namespace private var avatarMotion
    @State private var filter: AgentFeedFilter = .feed
    @State private var clients: [AgentClient] = []
    @State private var groups: [AgentActivityGroup] = []
    @State private var followups: [WorkoutQuestion] = []
    @State private var checkedReviews: [String: ReviewCheck] = [:]
    @State private var hooks: [AgentWebhook] = []
    @State private var pendingConnections = false
    @State private var summary: AgentSummaryResponse?
    @State private var nextBefore: Int?
    @State private var visibleLimit = 15
    @State private var cachedSections: [(day: AgentFeedDay, items: [Entry])] = []
    @State private var totalEntryCount = 0
    @State private var loaded = false
    @State private var loadingActivity = false
    @State private var error: String?
    @State private var undoTarget: AgentActivityGroup?
    @State private var undoingID: String?
    @State private var pausing = false
    @State private var addingAgent = false
    @State private var scanningMac = false
    @State private var reviewing: AgentApproval?

    private static let pageBatchSize = 15

    private struct ReviewCheck: Equatable {
        let updatedAt: String
        let hasWrites: Bool
    }

    private enum Entry: Identifiable {
        case activity(AgentActivityGroup), followup(WorkoutQuestion, AgentActivityGroup)
        var group: AgentActivityGroup {
            switch self {
            case .activity(let group), .followup(_, let group): group
            }
        }
        var id: String { group.id }
    }

    private var agents: [AgentClient] { clients.filter { !$0.revoked && $0.role == "agent" } }
    private var paused: Bool { store.serviceStatus?.agentPaused == true }
    private var unreachable: Bool { loaded && (store.serviceStatus == nil || !store.connectionMessage.isEmpty) }
    private var attention: Bool { pendingConnections || !store.agentApprovals.isEmpty || hooks.contains { $0.lastStatus == "failed" } }
    private struct ReviewInputs: Equatable {
        let tasks: [AgentTask]
        let records: UUID
        let limit: Int
    }
    private struct FeedInputs: Equatable {
        let reviews: ReviewInputs
        let groups: [AgentActivityGroup]
        let followups: [WorkoutQuestion]
        let checks: [String: ReviewCheck]
        let filter: AgentFeedFilter
    }
    @State private var recentReviewTasks: [AgentTask] = []
    @State private var renderedFeed: FeedInputs?

    private nonisolated static func matchingReviews(_ input: ReviewInputs, recordIDs: Set<String>) async -> [AgentTask] {
        let sorted = input.tasks
            .filter { $0.status == "succeeded" && $0.purpose != "identify_equipment" && ($0.result?.isEmpty == false) }
            .sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
        var matched: [AgentTask] = []
        let cap = input.limit + 15
        matched.reserveCapacity(min(sorted.count, cap))
        for task in sorted {
            if Task.isCancelled { return [] }
            guard let result = AgentEditorialResult(task.result) else { continue }
            if task.origin == "external" || result.recordIDs.contains(where: recordIDs.contains) {
                matched.append(task)
                if matched.count >= cap { break }
            }
        }
        return matched
    }
    private var reviewCheckKey: [String] {
        recentReviewTasks.prefix(visibleLimit + 5).map { $0.id + ":" + $0.updatedAt } + groups.prefix(20).map(\.id)
    }

    var body: some View {
        let reviews = ReviewInputs(tasks: store.tasks, records: store.recordsRevision, limit: visibleLimit)
        let feed = FeedInputs(reviews: reviews, groups: groups, followups: followups, checks: checkedReviews, filter: filter)
        ScrollView {
            if store.isAccountLoggedIn && (store.inbox.supported || store.inbox.warning != nil || !store.inbox.pending.isEmpty || !store.inbox.items.isEmpty) { CollaborationList() }
            ForEach(store.workoutProposals) { proposal in
                WorkoutProposalReview(proposal: proposal).padding(.horizontal, 18)
            }
            if store.isAccountLoggedIn {
                LazyVStack(alignment: .leading, spacing: 16) {
                    editorialHeader
                    if !agents.isEmpty || !loaded { hero }
                    pauseNotice
                    ForEach(store.agentApprovals) { approval in approvalReminder(approval) }
                    if !agents.isEmpty || !cachedSections.isEmpty || filter != .feed {
                        filters
                    }
                    activityRows
                    ErrorNotice(message: error)
                }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 24)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("agentActivity")
            } else if store.restoringAccount {
                AccountRestoration()
            } else {
                PersonalAgentConnectionContent().padding(18)
            }
        }.scrollDismissesKeyboard(.immediately)
            .agentCanvas().navigationTitle("Personal Agent").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.inbox.ready && store.inbox.recipients.contains(where: { $0.computerProvider == nil }) {
                    CollaborationComposer().id(store.credentials?.id).bojiStickyDock()
                }
            }
            .toolbar {
                if store.isAccountLoggedIn {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { scanningMac = true } label: {
                            Image(systemName: "qrcode.viewfinder").frame(width: 34, height: 34)
                                .foregroundStyle(BojiStyle.ink).background(BojiStyle.card, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel("扫一扫连接电脑").accessibilityIdentifier("scanComputer")
                        Button { addingAgent = true } label: {
                            Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                                .foregroundStyle(BojiStyle.ink)
                                .frame(width: 34, height: 34).background(BojiStyle.card, in: Circle())
                                .overlay { Circle().strokeBorder(BojiStyle.line) }
                        }.buttonStyle(.plain).accessibilityLabel("邀请 Agent").accessibilityIdentifier("agentHomeAdd")
                        NavigationLink { AgentManageView(onRefresh: loadConnectionsStatus) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.3").font(.system(size: 11.5, weight: .semibold))
                                Text("管理").font(AgentType.pill)
                            }.foregroundStyle(BojiStyle.ink).padding(.horizontal, 12).frame(minHeight: 34)
                                .background(BojiStyle.card, in: Capsule()).overlay { Capsule().strokeBorder(BojiStyle.line) }
                                .overlay(alignment: .topTrailing) {
                                    if attention { Circle().fill(BojiStyle.warn).frame(width: 8, height: 8).offset(x: 1, y: -1).accessibilityHidden(true) }
                                }
                        }.buttonStyle(.plain).accessibilityIdentifier("agentTab_connect")
                            .accessibilityHint(attention ? "有连接或推送事项需要处理" : "")
                    }
                }
            }
            .fullScreenCover(isPresented: $scanningMac, onDismiss: { Task { await loadOverview() } }) {
                if let api = store.api { ComputerPairing(api: api) }
            }
            .sheet(isPresented: $addingAgent, onDismiss: { Task { await loadOverview() } }) {
                NavigationStack { AgentConnectEditor(mode: .invite) }.paperSheet()
            }
            .sheet(item: $reviewing) { approval in
                AgentApprovalView(approval: approval) { reviewing = nil }.agentCanvas().presentationDetents([.large])
            }
            .task {
                guard store.isAccountLoggedIn else { return }
                async let overview: Void = loadOverview()
                async let activity: Void = loadActivity()
                _ = await (overview, activity)
                while !Task.isCancelled {
                    await loadFollowups()
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                }
            }
            .task(id: reviewCheckKey) { await checkReviewTasks() }
            .task(id: feed) {
                guard renderedFeed != feed else { return }
                if renderedFeed?.filter != feed.filter && visibleLimit != Self.pageBatchSize {
                    visibleLimit = Self.pageBatchSize
                    return
                }
                if renderedFeed?.reviews != reviews {
                    let matches: [AgentTask] = reviews.tasks.isEmpty ? [] : await Self.matchingReviews(reviews, recordIDs: store.recordIndex.reviewRecordIDs)
                    guard !Task.isCancelled else { return }
                    recentReviewTasks = matches
                }
                renderedFeed = feed
                rebuildSections()
            }
            .refreshable { await store.sync(); await loadOverview(); await loadActivity(); await loadFollowups(); await checkReviewTasks() }
            .onChange(of: store.lastSync) { _, _ in
                guard store.selectedTab == 3 else { return }
                Task { await loadActivity(); await loadOverview() }
            }
            .onChange(of: store.agentProfileRevision) { _, _ in Task { await loadOverview() } }
            .confirmationDialog("撤销这次 Agent 的全部修改？如果内容之后又被改过，会先提示你。", isPresented: Binding(
                get: { undoTarget != nil }, set: { if !$0 { undoTarget = nil } }), titleVisibility: .visible, presenting: undoTarget) { group in
                Button("撤销全部修改", role: .destructive) { Task { await undo(group) } }.accessibilityIdentifier("confirmAgentUndo")
            }
    }

    private var editorialHeader: some View {
        let count = agents.count
        return VStack(alignment: .leading, spacing: 2) {
            Text(count > 0 ? "已连接 \(count) 位训练伙伴" : "你的专属训练搭档")
                .font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
            Text(count > 0 ? "我的助手" : "请一位健身伙伴")
                .font(AgentType.editorialDisplay).tracking(-0.3).foregroundStyle(BojiStyle.ink)
        }.padding(.horizontal, 2)
    }

    private var hero: some View {
        let ordered = agents.sorted {
            (dateFromISO($0.lastSeenAt ?? ""), $0.id) > (dateFromISO($1.lastSeenAt ?? ""), $1.id)
        }
        let onlineCount = ordered.filter { agent in
            let seen = agent.lastSeenAt.map { Date().timeIntervalSince(dateFromISO($0)) } ?? .infinity
            return (0..<900).contains(seen) && !unreachable
        }.count
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            // 顶部视觉陪伴横幅：右侧毛毡波吉举哑铃，左侧状态与今日协作摘要
            NavigationLink { AgentOverviewView() } label: {
                ZStack(alignment: .leading) {
                    if let image = AgentBanner.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 112)
                            .frame(maxWidth: .infinity)
                            .clipped()
                    } else {
                        BojiStyle.paper.frame(height: 112)
                    }
                    LinearGradient(
                        colors: [Color(hex: 0xF5F4EF).opacity(0.95), Color(hex: 0xF5F4EF).opacity(0.75), Color.clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(unreachable ? BojiStyle.warn : paused ? BojiStyle.graphite.opacity(0.45) : BojiStyle.signal)
                                .overlay { Circle().strokeBorder(BojiStyle.ink.opacity(0.22), lineWidth: 0.75) }
                                .frame(width: 8, height: 8)
                            Text(unreachable ? "暂时离线" : paused ? "仅读建议中" : onlineCount > 0 ? "近 15 分钟有访问" : "近期无访问")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(BojiStyle.ink)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(BojiStyle.card.opacity(0.88), in: Capsule())
                        }
                        Text(heroTitle(ordered))
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(BojiStyle.ink)
                            .lineLimit(1)
                        Text(summary.map { "近 7 天调用 \($0.totals.calls) 次 · 协助调整 \($0.totals.changes) 处" } ?? "查看近 7 天协作与训练跟进")
                            .font(.caption)
                            .foregroundStyle(BojiStyle.graphite)
                            .lineLimit(1)
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 118)
                }
                .frame(height: 112)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agentOverviewOpen")

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if ordered.count >= 2 && !avatarsExpanded {
                        Button { setAvatarsExpanded(true) } label: {
                            HStack(spacing: 5) {
                                HStack(spacing: -11) {
                                    ForEach(Array(ordered.prefix(4).enumerated()), id: \.element.id) { index, agent in
                                        animatedAvatar(agent).zIndex(Double(4 - index))
                                    }
                                    if ordered.count > 4 { overflowAvatar(ordered.count - 4) }
                                }
                                Image(systemName: "chevron.right").font(.caption2.bold())
                                    .foregroundStyle(BojiStyle.graphite).accessibilityHidden(true)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("展开助手列表").accessibilityIdentifier("agentAvatarStack")
                            .transition(reduceMotion ? .identity : .opacity)
                    } else if ordered.count < 2 {
                        heroAvatar(ordered.first)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("允许助手微调计划")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiStyle.ink)
                        Text(paused ? "已暂停写入 · 仅看给建议" : "开启中 · 每次修改均支持一键撤销")
                            .font(.caption2)
                            .foregroundStyle(BojiStyle.graphite)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Toggle("允许 Agent 写入", isOn: Binding(get: { !paused }, set: { allowed in Task { await setWrite(allowed) } }))
                        .labelsHidden().tint(BojiStyle.signal).fixedSize().frame(minHeight: 44)
                        .disabled(pausing || store.serviceStatus == nil).accessibilityIdentifier("agentWriteToggle")
                }

                if ordered.count >= 2 && avatarsExpanded {
                    expandedAvatars(ordered)
                        .transition(reduceMotion ? .identity : .offset(y: -5).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BojiStyle.card, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: BojiStyle.ink.opacity(0.04), radius: 12, y: 4)
        .accessibilityElement(children: .contain).accessibilityIdentifier("agentHero")
        .sensoryFeedback(.selection, trigger: avatarsExpanded) { _, _ in !reduceMotion }
        .onChange(of: ordered.count) { _, count in if count < 2 { avatarsExpanded = false } }
    }

    private func setAvatarsExpanded(_ expanded: Bool) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.72)) {
            avatarsExpanded = expanded
        }
    }

    private func heroTitle(_ ordered: [AgentClient]) -> String {
        if ordered.count > 1 { return "\(ordered.count) 位协作助手" }
        if let agent = ordered.first { return profile(agent.id)?.name ?? agent.name }
        return loaded ? "还没有连接助手" : "正在读取…"
    }

    private func heroAvatar(_ agent: AgentClient?) -> some View {
        let connection = agent.flatMap { profile($0.id) }
        let seen = agent?.lastSeenAt.map { Date().timeIntervalSince(dateFromISO($0)) } ?? .infinity
        return AgentProfileAvatar(name: connection?.name ?? agent?.name ?? "A", avatar: connection?.avatar, size: 38)
            .overlay { Circle().strokeBorder(BojiStyle.card, lineWidth: 2) }
            .overlay(alignment: .bottomTrailing) {
                if (0..<900).contains(seen) && !unreachable {
                    BojiPulse(size: 7).padding(2).background(BojiStyle.card, in: Circle()).offset(x: 1, y: 1)
                }
            }.accessibilityHidden(true)
    }

    private func overflowAvatar(_ count: Int) -> some View {
        Text("+\(count)").font(AgentType.metricNum(11)).foregroundStyle(BojiStyle.ink)
            .frame(width: 38, height: 38).background(BojiStyle.sunk, in: Circle())
            .overlay { Circle().strokeBorder(BojiStyle.card, lineWidth: 2) }
    }

    private func expandedAvatars(_ ordered: [AgentClient]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, agent in
                        let connection = profile(agent.id)
                        NavigationLink {
                            if let summary, let usage = summary.agents.first(where: { $0.id == agent.id }) {
                                AgentUsageDetail(usage: usage, since: summary.since)
                            } else { AgentOverviewView() }
                        } label: {
                            HStack(spacing: 8) {
                                animatedAvatar(agent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(connection?.name ?? agent.name).font(AgentType.pill).foregroundStyle(BojiStyle.ink)
                                    if let connection {
                                        Text(connection.permissionLabel).font(.system(size: 11)).foregroundStyle(BojiStyle.graphite)
                                    }
                                }.transition(reduceMotion ? .identity : .opacity.animation(.easeOut(duration: 0.17).delay(0.08 + Double(min(index, 3)) * 0.035)))
                            }.padding(.leading, 5).padding(.trailing, 12).frame(minHeight: 44).background(BojiStyle.paper, in: Capsule())
                                .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 1) }
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityIdentifier("agentAvatar_" + agent.id)
                    }
                }
            }.scrollIndicators(.hidden)
            HStack {
                Text("轻点助手查看近 7 天统计").font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
                Spacer()
                Button { setAvatarsExpanded(false) } label: {
                    Text("收起").font(AgentType.pill).foregroundStyle(BojiStyle.ink).frame(minWidth: 44, minHeight: 36).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("agentAvatarCollapse")
            }
        }
    }

    @ViewBuilder private func animatedAvatar(_ agent: AgentClient) -> some View {
        if reduceMotion { heroAvatar(agent) }
        else { heroAvatar(agent).matchedGeometryEffect(id: agent.id, in: avatarMotion, properties: .position) }
    }

    private var pauseNotice: some View {
        VStack(spacing: 0) {
            if paused {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "pause.circle.fill").foregroundStyle(BojiStyle.warn).padding(.top, 1)
                    Text("已暂停写入：Agent 仅可读取资料并生成评价，无法修改训练或计划。")
                        .font(.system(size: 13)).lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(12)
                    .background(BojiStyle.warn.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -4)))
            }
        }.animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: paused)
    }

    private func approvalReminder(_ approval: AgentApproval) -> some View {
        Button { reviewing = approval } label: {
            HStack(spacing: 12) {
                if UIImage(named: "AgentApprovalHandshake") != nil {
                    Image("AgentApprovalHandshake")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 0.75) }
                } else {
                    BojiPulse(size: 9)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("「\(approval.name)」请求连接").font(.system(size: 14, weight: .bold))
                    Text("核对账户与开放范围后即可接入").font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
                }
                Spacer()
                Text("去确认").font(.system(size: 13, weight: .bold)).foregroundStyle(BojiStyle.ink)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(BojiStyle.signal, in: Capsule())
            }.foregroundStyle(BojiStyle.ink).agentCard(18, inset: 12).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("agentApprovalRow_" + approval.id)
    }

    private var filters: some View {
        BojiKineticSegmentControl(
            options: AgentFeedFilter.allCases,
            selection: $filter,
            title: \.title,
            icon: \.icon,
            identifier: { "agentTab_" + $0.rawValue }
        )
    }

    private func rebuildSections() {
        let routine = followups.filter(\.showsInFeed)
        let followupIDs = Set(routine.map(\.id))
        let byTask = Dictionary(groups.compactMap { group in group.taskID.map { ($0, group) } }, uniquingKeysWith: { first, _ in first })
        let writes = groups.filter { !$0.changes.isEmpty }
        let directReviews = groups.filter {
            $0.changes.isEmpty && AgentEditorialResult($0.summary) != nil && !followupIDs.contains($0.taskID ?? "")
        }
        let taskReviews = recentReviewTasks.filter {
            byTask[$0.id] == nil && !followupIDs.contains($0.id) && checkedReviews[$0.id]?.updatedAt == $0.updatedAt
                && checkedReviews[$0.id]?.hasWrites == false
        }.map { editorialGroup(task: $0) }
        let taskByID = Dictionary(store.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let routines = routine.map { item in
            let task = taskByID[item.id]
            let existing = byTask[item.id]
            let date = task?.updatedAt ?? existing?.finishedAt ?? store.record(item.workoutID)?.decoded(Workout.self)?.occurredAt ?? ""
            let group = AgentActivityGroup(id: "followup:" + item.id, taskID: item.id,
                actorID: existing?.actorID, actorName: existing?.actorName ?? task?.provider?.capitalized ?? "Agent", actorRole: "agent",
                provider: task?.provider, status: item.status, summary: item.summary, startedAt: date, finishedAt: date, changes: [], undoable: false)
            return Entry.followup(item, group)
        }
        let filtered = ((writes + directReviews + taskReviews).map(Entry.activity) + routines).filter { entry in
            switch filter {
            case .feed: true
            case .reviews: entry.group.changes.isEmpty
            case .changes: !entry.group.changes.isEmpty
            }
        }
        totalEntryCount = filtered.count
        let grouped = AgentFeedDay.sections(filtered, limit: visibleLimit) { dateFromISO($0.group.finishedAt) }
        cachedSections = AgentFeedDay.allCases.compactMap { day in
            guard let items = grouped[day], !items.isEmpty else { return nil }
            return (day: day, items: items)
        }
    }

    @ViewBuilder private var activityRows: some View {
        if loaded && agents.isEmpty && groups.isEmpty && cachedSections.isEmpty && filter == .feed && !unreachable && error == nil {
            VStack(spacing: 16) {
                AgentMascotIllustration(assetName: "AgentEmptyWelcome", maxWidth: 320, maxHeight: 196)
                VStack(spacing: 6) {
                    Text("让常用助手读懂你的训练与饮食")
                        .font(AgentType.editorialQuote(20)).multilineTextAlignment(.center).foregroundStyle(BojiStyle.ink)
                    Text("由你勾选开放范围，每一次微调都留痕可撤销。")
                        .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                }
                HStack(spacing: 8) {
                    welcomeChip(icon: "quote.opening", title: "练后复盘")
                    welcomeChip(icon: "slider.horizontal.3", title: "计划微调")
                    welcomeChip(icon: "arrow.uturn.backward", title: "随时撤销")
                }
                Button { addingAgent = true } label: {
                    Label("邀请第一位助手", systemImage: "plus")
                }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
            }.padding(18).frame(maxWidth: .infinity)
                .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }
        } else if cachedSections.isEmpty {
            if !loaded {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取伙伴动态…").font(AgentType.body).foregroundStyle(BojiStyle.graphite)
                }.frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 34)
            } else {
                VStack(spacing: 14) {
                    AgentMascotIllustration(assetName: "AgentEmptyFeed", maxWidth: 280, maxHeight: 166)
                    VStack(spacing: 5) {
                        Text(emptyText).font(AgentType.editorialQuote(17.5)).foregroundStyle(BojiStyle.ink).multilineTextAlignment(.center)
                        if !agents.isEmpty {
                            Text("在你的助手里聊聊最近训练后，评价与建议会同步到这里。")
                                .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                        }
                    }
                }.padding(.horizontal, 18).padding(.vertical, 22).frame(maxWidth: .infinity)
                    .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }
            }
        }
        ForEach(cachedSections, id: \.day) { section in
            HStack(spacing: 8) {
                Text(section.day.rawValue).font(AgentType.eyebrow).tracking(1.1).foregroundStyle(BojiStyle.graphite)
                Rectangle().fill(BojiStyle.line).frame(height: 0.75)
                Text("\(section.items.count)").font(AgentType.metricNum(11)).foregroundStyle(BojiStyle.graphite)
            }.accessibilityAddTraits(.isHeader).padding(.horizontal, 2).padding(.top, 4)

            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, entry in
                let isFeatured = section.day == cachedSections.first?.day && index == 0
                switch entry {
                case .activity(let group):
                    AgentActivityCard(group: group, profile: profile(group.actorID),
                        taskResult: store.tasks.first { $0.id == group.taskID }?.result,
                        featured: isFeatured,
                        undoing: undoingID == group.id, onUndo: { undoTarget = group })
                case .followup(let item, let group):
                    WorkoutFollowupsView(item: item, group: group, profile: profile(group.actorID), onSaved: loadFollowups)
                }
            }
        }
        if totalEntryCount > visibleLimit {
            Button {
                visibleLimit += Self.pageBatchSize
            } label: {
                HStack(spacing: 6) {
                    Text("显示更多动态（还有 \(totalEntryCount - visibleLimit) 条）").monospacedDigit()
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                }.font(.system(size: 13.5, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BojiStyle.line) }
            }.buttonStyle(.plain).accessibilityIdentifier("agentActivityMoreLocal")
        }
        if nextBefore != nil && filter != .reviews {
            Button {
                Task { await loadActivity(more: true) }
            } label: {
                if loadingActivity { ProgressView().frame(maxWidth: .infinity, minHeight: 44) }
                else {
                    Text("加载更早的资料更改").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }.buttonStyle(.plain).disabled(loadingActivity).accessibilityIdentifier("agentActivityMore")
        }
    }

    private func welcomeChip(icon: String, title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(title).font(AgentType.pill)
        }.foregroundStyle(BojiStyle.ink)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(BojiStyle.paper, in: Capsule())
            .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 1) }
    }

    private var emptyText: String {
        switch filter {
        case .feed: "还没有收到新的评价或更改"
        case .reviews: "还没有收到训练评价"
        case .changes: "还没有资料更改记录"
        }
    }

    private func profile(_ id: String?) -> AgentConnection? {
        summary?.agents.first { $0.id == id }?.connection
    }

    private func editorialGroup(task: AgentTask) -> AgentActivityGroup {
        AgentActivityGroup(id: "task:" + task.id, taskID: task.id, actorName: task.provider?.capitalized ?? "Agent", actorRole: "agent",
            provider: task.provider, status: task.status, summary: task.result, startedAt: task.createdAt, finishedAt: task.updatedAt, changes: [], undoable: false)
    }

    private func checkReviewTasks() async {
        guard store.isAccountLoggedIn else { return }
        let accountID = store.credentials?.id
        let written = Set(groups.filter { !$0.changes.isEmpty }.compactMap(\.taskID))
        var updates: [String: ReviewCheck] = [:]
        for task in recentReviewTasks.prefix(visibleLimit + 5) where !written.contains(task.id) && checkedReviews[task.id]?.updatedAt != task.updatedAt {
            guard !Task.isCancelled, store.credentials?.id == accountID else { return }
            guard let changes = try? await store.loadChanges(taskID: task.id), !Task.isCancelled, store.credentials?.id == accountID else { continue }
            let wroteRecords = changes.contains { $0.taskID == task.id && $0.actorRole != "owner" && !$0.reason.hasPrefix("undo:") }
            updates[task.id] = ReviewCheck(updatedAt: task.updatedAt, hasWrites: wroteRecords)
        }
        if !updates.isEmpty {
            for (k, v) in updates { checkedReviews[k] = v }
        }
    }

    private func loadOverview() async {
        guard store.isAccountLoggedIn else { return }
        let accountID = store.credentials?.id
        async let newClients = try? store.loadClients()
        async let newSummary = try? store.loadAgentSummary()
        async let status: Void = loadConnectionsStatus()
        let (clientResult, summaryResult, _) = await (newClients, newSummary, status)
        guard !Task.isCancelled, store.credentials?.id == accountID else { return }
        if let clientResult, clients != clientResult { clients = clientResult }
        if let summaryResult, summary != summaryResult { summary = summaryResult }
    }

    private func loadConnectionsStatus() async {
        guard store.isAccountLoggedIn else { return }
        let accountID = store.credentials?.id
        async let newHooks = try? store.loadWebhooks()
        async let links = try? store.loadAgentConnections()
        let (hookResult, linkResult) = await (newHooks, links)
        guard !Task.isCancelled, store.credentials?.id == accountID else { return }
        if let hookResult, hooks != hookResult { hooks = hookResult }
        if let linkResult { pendingConnections = linkResult.links.contains { !$0.approved && !$0.expired } }
    }

    private func loadActivity(more: Bool = false) async {
        guard store.isAccountLoggedIn, !loadingActivity, !more || nextBefore != nil else { return }
        let accountID = store.credentials?.id
        loadingActivity = true
        defer { loadingActivity = false }
        do {
            let page = try await store.loadAgentActivity(before: more ? nextBefore : nil)
            guard !Task.isCancelled, store.credentials?.id == accountID else { return }
            if more {
                for group in page.groups {
                    guard let index = groups.firstIndex(where: { $0.id == group.id }) else { groups.append(group); continue }
                    let known = Set(groups[index].changes.map(\.id))
                    groups[index].changes += group.changes.filter { !known.contains($0.id) }
                    groups[index].startedAt = min(groups[index].startedAt, group.startedAt)
                    groups[index].finishedAt = max(groups[index].finishedAt, group.finishedAt)
                    groups[index].undoable = groups[index].undoable || group.undoable
                }
                visibleLimit += page.groups.count
            } else if groups != page.groups { groups = page.groups }
            nextBefore = page.nextBefore; loaded = true; error = nil
            if groups.contains(where: { $0.taskID == nil && !$0.changes.isEmpty }) { _ = try? await store.loadChanges() }
        } catch {
            guard !Task.isCancelled, store.credentials?.id == accountID else { return }
            self.error = error.localizedDescription; loaded = true
        }
    }

    private func loadFollowups() async {
        guard let api = store.api else { return }
        if let response = try? await api.get("/v1/agent/followups", as: WorkoutQuestion.Inbox.self),
           !Task.isCancelled, store.credentials?.id == api.credentials.id {
            if followups != response.questions { followups = response.questions }
        }
    }

    private func setWrite(_ allowed: Bool) async {
        guard !pausing else { return }
        pausing = true
        defer { pausing = false }
        do { try await store.pauseAgent(!allowed); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func undo(_ group: AgentActivityGroup) async {
        guard undoingID == nil else { return }
        undoingID = group.id
        defer { undoingID = nil }
        do {
            try await store.undoAgentGroup(group)
            if let index = groups.firstIndex(where: { $0.id == group.id }) {
                groups[index].undoable = false
                for item in groups[index].changes.indices { groups[index].changes[item].undone = true }
            }
            if !reduceMotion { BojiHaptics.success() }
            error = nil
            await loadActivity()
        } catch { self.error = error.localizedDescription }
    }
}

struct AgentActivityCard: View {
    @Environment(AppStore.self) private var store
    var group: AgentActivityGroup
    var profile: AgentConnection?
    var taskResult: String? = nil
    var featured = false
    var undoing = false
    var onUndo: () -> Void
    @State private var details: [Change] = []
    @State private var cachedFields: [(change: String, field: ReviewField)] = []
    private var actor: String { actorLabel(name: profile?.name ?? group.actorName, role: group.actorRole) }
    private var allUndone: Bool { !group.changes.isEmpty && group.changes.allSatisfy(\.undone) }

    private struct PreviewKey: Equatable {
        let task: String?
        let ids: [String]
        let historyCount: Int
    }
    private var previewKey: PreviewKey {
        PreviewKey(task: group.taskID, ids: group.changes.map(\.id), historyCount: group.taskID == nil ? store.changes.count : 0)
    }

    // Only pass immutable API values to the background executor. The full review stays available.
    private nonisolated static func computeFields(ids: [String], from known: [Change]) async -> [(change: String, field: ReviewField)] {
        let wanted = Set(ids)
        var byID: [String: Change] = [:]
        for change in known where wanted.contains(change.id) && byID[change.id] == nil {
            byID[change.id] = change
            if byID.count == wanted.count { break }
        }
        var result: [(change: String, field: ReviewField)] = []
        for id in ids {
            guard !Task.isCancelled else { return [] }
            guard let change = byID[id] else { continue }
            for field in ReviewField.rows(before: change.before, after: change.after) where field.changed {
                result.append((id, field))
                if result.count == 3 { return result }
            }
        }
        return result
    }

    var body: some View {
        let result = AgentEditorialResult(taskResult) ?? AgentEditorialResult(group.summary)
        if group.changes.isEmpty {
            AgentEvaluationCard(id: group.id, actor: actor, avatar: profile?.avatar, date: group.finishedAt,
                                result: result, records: result?.recordIDs ?? [], featured: featured) { EmptyView() }
        } else {
            VStack(alignment: .leading, spacing: 13) {
                AgentCardHeader(title: allUndone ? "已撤销" : "资料更改", icon: allUndone ? "arrow.uturn.backward" : "slider.horizontal.3",
                                actor: actor, avatar: profile?.avatar, date: group.finishedAt,
                                id: group.id, fill: allUndone ? BojiStyle.sunk : BojiStyle.signal.opacity(0.32))
                if let status = group.status, ["failed", "interrupted", "cancelled"].contains(status) {
                    AgentPill(title: status == "cancelled" ? "已停止" : "未完成", icon: "exclamationmark.triangle", fill: BojiStyle.warn.opacity(0.18))
                }
                Text(result?.paragraphs.lead ?? title).font(AgentType.sectionTitle).lineSpacing(4).lineLimit(3)
                preview
                ViewThatFits(in: .horizontal) {
                    HStack { reviewLink; Spacer(minLength: 8); undoAction }
                    VStack(alignment: .leading, spacing: 3) { reviewLink; undoAction }
                }
            }.agentCard(22, inset: 16).opacity(allUndone ? 0.68 : 1)
                .task(id: previewKey) {
                    let key = previewKey
                    let source: [Change]
                    if let taskID = key.task {
                        guard let loaded = try? await store.loadChanges(taskID: taskID), !Task.isCancelled else { return }
                        source = loaded
                    } else { source = store.changes }
                    let preview = await Self.computeFields(ids: key.ids, from: source)
                    guard !Task.isCancelled, key == previewKey else { return }
                    if key.task != nil { details = source }
                    cachedFields = preview
                }
        }
    }

    private var title: String { group.changes.first?.recordTitle.map { "修改了" + $0 } ?? "更新了资料" }

    private func recordIcon(for recordID: String) -> String {
        switch store.record(recordID)?.kind {
        case "workout": "dumbbell.fill"
        case "meal": "fork.knife"
        case "body": "scalemass.fill"
        case "profile": "target"
        default: "book.pages.fill"
        }
    }

    private var preview: some View {
        let rows = cachedFields
        return VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(group.changes.prefix(3))) { item in
                let itemFields = rows.filter { $0.change == item.id }
                NavigationLink { AgentChangeLoader(changeID: item.id, taskID: group.taskID, isUndone: item.undone) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            Image(systemName: recordIcon(for: item.recordID))
                                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                                .frame(width: 24, height: 24).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 0.75) }
                            Text(item.recordTitle ?? store.record(item.recordID)?.title ?? "资料").font(AgentType.cardTitle).lineLimit(1)
                            Spacer(minLength: 4)
                            if item.undone && !allUndone { AgentPill(title: "已撤销") }
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                        }
                        ForEach(itemFields.map(\.field)) { field in compactDiff(field).padding(.leading, 32) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("agentChange_" + item.id)
                if item.id != group.changes.prefix(3).last?.id { Divider() }
            }
            if group.changes.count > 3 {
                ForEach(group.changes.dropFirst(3)) { item in
                    NavigationLink { AgentChangeLoader(changeID: item.id, taskID: group.taskID, isUndone: item.undone) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: recordIcon(for: item.recordID)).font(.system(size: 11)).foregroundStyle(BojiStyle.graphite)
                            Text(item.recordTitle ?? store.record(item.recordID)?.title ?? "资料").font(AgentType.subbody)
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("agentChange_" + item.id)
                }
            }
        }.padding(12).background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func compactDiff(_ field: ReviewField) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(field.title).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let before = field.before {
                    Text(before).strikethrough().foregroundStyle(BojiStyle.graphite)
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                }
                Text(field.after ?? "已移除").fontWeight(.semibold).padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(allUndone ? BojiStyle.sunk : BojiStyle.signal.opacity(0.32), in: Capsule())
            }.font(AgentType.metricNum(13, weight: .medium)).lineLimit(2)
        }
    }

    private var reviewLink: some View {
        NavigationLink { AgentGroupReview(group: group, profile: profile, seedChanges: details) } label: {
            HStack(spacing: 4) {
                Text("查看完整对比").fixedSize()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
            }.font(AgentType.pill).foregroundStyle(BojiStyle.ink).frame(minHeight: 44)
        }.buttonStyle(.plain).accessibilityIdentifier("agentReview_" + group.id)
    }

    @ViewBuilder private var undoAction: some View {
        if group.undoable {
            Button(action: onUndo) {
                Label("撤销修改", systemImage: "arrow.uturn.backward").font(AgentType.pill)
                    .fixedSize().padding(.horizontal, 12).padding(.vertical, 8)
                    .background(BojiStyle.paper, in: Capsule())
                    .overlay { Capsule().strokeBorder(BojiStyle.line, lineWidth: 1) }.frame(minHeight: 44)
            }.buttonStyle(.plain).disabled(undoing).accessibilityIdentifier("agentUndo_" + group.id)
        } else if allUndone {
            Label("已全部撤销", systemImage: "checkmark").font(AgentType.pill).foregroundStyle(BojiStyle.graphite)
        }
    }
}

struct AgentCardHeader: View {
    let title: String
    var icon: String? = nil
    let actor: String
    var avatar: String? = nil
    let date: String, id: String
    var fill = BojiStyle.sunk
    var body: some View {
        HStack(spacing: 8) {
            AgentProfileAvatar(name: actor, avatar: avatar, size: 26)
            Text(actor).font(AgentType.pill).foregroundStyle(BojiStyle.ink).lineLimit(1).accessibilityIdentifier("agentGroup_" + id)
            AgentPill(title: title, icon: icon, fill: fill)
            Spacer(minLength: 4)
            if dateFromISO(date) != .distantPast {
                Text(dateFromISO(date).formatted(.relative(presentation: .named)))
                    .font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(1)
            }
        }
    }
}

struct AgentEvaluationCard<Actions: View>: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String, actor: String
    var avatar: String? = nil
    let date: String
    var result: AgentEditorialResult?
    var records: [String]
    var featured = false
    @ViewBuilder var actions: () -> Actions
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            AgentCardHeader(title: "训练评价", icon: "quote.opening", actor: actor, avatar: avatar, date: date, id: id)
            if let result {
                let paragraphs = result.paragraphs
                let canExpand = result.summary.count > 45
                Text(paragraphs.lead).font(AgentType.editorialQuote(featured ? 20 : 18.5)).lineSpacing(6)
                    .foregroundStyle(BojiStyle.ink)
                    .lineLimit(expanded || !canExpand ? nil : 3).fixedSize(horizontal: false, vertical: true)
                if let text = paragraphs.remainder {
                    Text(text).font(AgentType.body).foregroundStyle(BojiStyle.graphite).lineSpacing(5.5).monospacedDigit()
                        .lineLimit(expanded || !canExpand ? nil : 3).fixedSize(horizontal: false, vertical: true)
                }
                if canExpand {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(expanded ? "收起全文" : "展开全文")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold))
                        }.font(AgentType.pill).foregroundStyle(BojiStyle.graphite)
                    }.buttonStyle(.plain)
                }
            }
            let linked = records.reduce(into: [LocalRecord]()) { result, id in
                if let record = store.record(id), !record.archived, ["workout", "meal"].contains(record.kind),
                   !result.contains(where: { $0.id == id }) { result.append(record) }
            }
            if !linked.isEmpty {
                VStack(spacing: 8) {
                    ForEach(linked, id: \.id) { record in
                        NavigationLink { RecordDestination(id: record.id) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: record.kind == "workout" ? "dumbbell.fill" : "fork.knife")
                                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                                    .frame(width: 28, height: 28).background(BojiStyle.card, in: Circle())
                                    .overlay { Circle().strokeBorder(BojiStyle.line, lineWidth: 0.75) }
                                Text(record.title).font(AgentType.subbody).foregroundStyle(BojiStyle.ink).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(record.kind == "workout" ? "回看训练" : "回看饮食").font(AgentType.pill).foregroundStyle(BojiStyle.ink)
                                Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                            }.padding(.horizontal, 10).padding(.vertical, 8)
                                .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("agentReviewRecord_" + record.id)
                    }
                }
            }
            actions()
        }.agentCard(22, inset: featured ? 18 : 16)
    }
}

/// 打开某条修改的前后对比；动态里只带了修改编号，这里按任务取回完整内容。
struct AgentChangeLoader: View {
    @Environment(AppStore.self) private var store
    var changeID: String, taskID: String?
    var isUndone = false
    @State private var change: Change?
    @State private var error: String?
    var body: some View {
        Group {
            if let change { ChangeDetail(change: change, undone: isUndone) }
            else if let error { ErrorNotice(message: error).padding(20).frame(maxHeight: .infinity, alignment: .top).agentCanvas() }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).agentCanvas() }
        }.task {
            do {
                change = try await store.loadChanges(taskID: taskID).first { $0.id == changeID }
                if change == nil { error = "这条修改已不在最近的历史中。" }
            } catch { self.error = error.localizedDescription }
        }
    }
}

/// 接入说明：与 CONNECT_YOUR_AGENT.md 保持一致的精简版。

// MARK: 每个 Agent 的连接与使用情况
struct AgentUsage: Decodable, Identifiable, Equatable {
    var connection: AgentConnection
    var changes7d: Int, records7d: Int
    var id: String { connection.id }
}
struct AgentSummaryResponse: Decodable, Equatable {
    struct Totals: Decodable, Equatable { var calls: Int, changes: Int }
    var since: String, days: Int, timeZone: String
    var agents: [AgentUsage], totals: Totals
}
extension AppStore {
    func loadAgentSummary() async throws -> AgentSummaryResponse {
        guard let api else { throw APIError(message: "请先登录账户。") }
        return try await api.get("/v1/agent/summary", as: AgentSummaryResponse.self)
    }
}
struct AgentOverviewView: View {
    @Environment(AppStore.self) private var store
    @State private var summary: AgentSummaryResponse?
    @State private var dailyCalls: [String: Int] = [:]
    @State private var dailyTokens: [String: Int] = [:]
    @State private var loadingHeatmap = false
    @State private var editingSettings: AgentConnection?
    @State private var editingProfile: AgentConnection?
    @State private var deletingConnection: AgentConnection?
    @State private var promptRevision = 0
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if UIImage(named: "AgentCoachOverview") != nil {
                    Image("AgentCoachOverview")
                        .resizable()
                        .scaledToFill()
                        .frame(height: 146)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }
                }

                // 类图三的蓝阶 Agent 调用热力日历
                AgentCallHeatmapCard(dailyCalls: dailyCalls, dailyTokens: dailyTokens, loading: loadingHeatmap)

                HStack {
                    Text("近 7 天协作总览").font(.system(size: 19, weight: .bold))
                    Spacer()
                    Text("长按助手可编辑或删除").font(.caption2).foregroundStyle(BojiStyle.graphite)
                }

                if let summary {
                    HStack(spacing: 16) {
                        stat(summary.agents.count, "个连接")
                        stat(summary.totals.calls, "近 7 天调用")
                        stat(summary.totals.changes, "近 7 天修改")
                    }.agentCard(18, inset: 15).accessibilityElement(children: .contain).accessibilityIdentifier("agentOverviewTotals")

                    if summary.agents.isEmpty {
                        EmptyCard(icon: "sparkles", title: "还没有 Agent", detail: "回到 Personal Agent，点击添加即可邀请。")
                    }
                    let _ = promptRevision
                    ForEach(summary.agents) { usage in
                        agentUsageCard(usage, since: summary.since)
                    }
                } else if error == nil { ProgressView("正在读取…") }
                ErrorNotice(message: error)
            }.padding(18)
        }
        .agentCanvas().navigationTitle("Agent 总览").navigationBarTitleDisplayMode(.inline)
        .task(id: store.credentials?.id) { summary = nil; dailyCalls = [:]; dailyTokens = [:]; await load() }
        .refreshable { await load() }
        .onChange(of: store.lastSync) { _, _ in Task { await load() } }
        .onChange(of: store.agentProfileRevision) { _, _ in Task { await load() } }
        .sheet(item: $editingSettings) { conn in
            AgentQuickSettingsSheet(connection: conn, onUpdated: {
                promptRevision += 1
                Task { await load() }
            }, onDeleted: {
                Task { await load() }
            })
        }
        .sheet(item: $editingProfile) { conn in
            NavigationStack {
                AgentProfileEditor(connection: Binding(get: { conn }, set: { _ in Task { await load() } }))
            }
        }
        .sheet(item: $deletingConnection) { conn in
            AgentRemovalConfirmation(title: "删除 \(conn.name) 的连接？", detail: "删除后，它将无法访问你的资料。本地训练数据保持不变。") {
                try await store.revokeAgentConnection(conn.id)
                AgentCustomPromptStore.save("", for: conn.id)
                deletingConnection = nil
                await load()
            }
        }
    }

    private func agentUsageCard(_ usage: AgentUsage, since: String) -> some View {
        let hasPrompt = AgentCustomPromptStore.hasPrompt(for: usage.connection.id)
        return NavigationLink { AgentUsageDetail(usage: usage, since: since) } label: {
            HStack(spacing: 14) {
                AgentProfileAvatar(name: usage.connection.name, avatar: usage.connection.avatar, size: 46)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(usage.connection.name).font(.headline).lineLimit(1)
                        if hasPrompt {
                            Text("专属 Prompt")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x6D28D9))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(hex: 0x7C3AED).opacity(0.11), in: Capsule())
                        }
                    }
                    Text(AgentLinkSection.summary(usage.connection)).font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                    Text("调用 \(usage.connection.calls7d ?? 0) 次 · 修改 \(usage.changes7d) 次").font(.subheadline).monospacedDigit()
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }.foregroundStyle(BojiStyle.ink).bojiCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agentUsage_" + usage.id)
        .contextMenu {
            Button { editingSettings = usage.connection } label: {
                Label(usage.connection.isGrok ? "查看连接权限" : "编辑权限与专属 Prompt", systemImage: "slider.horizontal.3")
            }
            Button { editingProfile = usage.connection } label: {
                Label("修改名字与头像", systemImage: "person.crop.circle")
            }
            Button(role: .destructive) { deletingConnection = usage.connection } label: {
                Label("删除这个连接", systemImage: "trash")
            }
        }
    }

    private func stat(_ n: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(n)").font(AgentType.metricNum(28, weight: .bold)).foregroundStyle(BojiStyle.ink)
            Text(title).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        let accountID = store.credentials?.id
        do {
            let result = try await store.loadAgentSummary()
            guard store.credentials?.id == accountID, !Task.isCancelled else { return }
            summary = result; error = nil
            await loadHeatmap(for: result.agents)
        } catch {
            guard store.credentials?.id == accountID, !Task.isCancelled else { return }
            self.error = (error as? APIError)?.status == 404 ? "服务更新后即可查看完整统计。" : error.localizedDescription
        }
    }

    private func loadHeatmap(for agents: [AgentUsage]) async {
        guard !agents.isEmpty else { dailyCalls = [:]; dailyTokens = [:]; return }
        loadingHeatmap = true
        defer { loadingHeatmap = false }
        var callMap: [String: Int] = [:]
        var tokenMap: [String: Int] = [:]
        await withTaskGroup(of: AgentAccessLog?.self) { group in
            for agent in agents {
                let id = agent.connection.id
                group.addTask { try? await store.loadAgentAccess(id, days: 98) }
            }
            for await log in group {
                guard let entries = log?.entries else { continue }
                for entry in entries {
                    callMap[entry.day, default: 0] += entry.count
                    if let tokens = entry.estimatedTokens {
                        tokenMap[entry.day, default: 0] += tokens
                    }
                }
            }
        }
        guard !Task.isCancelled else { return }
        dailyCalls = callMap
        dailyTokens = tokenMap
    }
}

/// 类 GitHub / Apple 蓝阶圆角方格的 Agent 调用活跃热力日历（14 周 × 7 天，横轴月份标注，支持点选单日详情）。
private struct AgentCallHeatmapCard: View {
    var dailyCalls: [String: Int]
    var dailyTokens: [String: Int]
    var loading: Bool
    @State private var selectedDayKey: String = Self.dayKey(Date())

    private let weeks = 14
    private static let blueScale: [Color] = [
        Color(hex: 0xEEECE6), // 0 次
        Color(hex: 0xC6E2FF), // 1–3 次
        Color(hex: 0x60AEFF), // 4–10 次
        Color(hex: 0x007AFF), // 11–25 次
        Color(hex: 0x00449E), // 26+ 次
    ]

    private static var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        return cal
    }

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: .init("en_US_POSIX"))
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func dayKey(_ date: Date) -> String { keyFormatter.string(from: date) }

    private var columns: [[Date]] {
        let cal = Self.utcCalendar
        let today = cal.startOfDay(for: Date())
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = cal.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) ?? thisWeek
        return (0..<weeks).map { w in
            (0..<7).map { cal.date(byAdding: .day, value: w * 7 + $0, to: first) ?? first }
        }
    }

    private var monthLabels: [(col: Int, text: String)] {
        let cal = Self.utcCalendar
        var result: [(Int, String)] = []
        var lastMonth = -1
        for (idx, week) in columns.enumerated() {
            guard let firstDay = week.first else { continue }
            let m = cal.component(.month, from: firstDay)
            if m != lastMonth {
                result.append((idx, "\(m)月"))
                lastMonth = m
            }
        }
        return result
    }

    private func level(for count: Int) -> Int {
        switch count {
        case ...0: 0
        case 1...3: 1
        case 4...10: 2
        case 11...25: 3
        default: 4
        }
    }

    private var totalCalls: Int { dailyCalls.values.reduce(0, +) }
    private var totalTokens: Int { dailyTokens.values.reduce(0, +) }

    private var selectedDetail: String {
        let calls = dailyCalls[selectedDayKey] ?? 0
        let tokens = dailyTokens[selectedDayKey]
        let dateLabel: String
        if let date = Self.keyFormatter.date(from: selectedDayKey) {
            dateLabel = date.formatted(.dateTime.month().day())
        } else {
            dateLabel = selectedDayKey
        }
        if calls == 0 { return "\(dateLabel) · 无调用记录" }
        if let tokens, tokens > 0 {
            return "\(dateLabel) · 调用 \(calls) 次 · 约 \(formatTokens(tokens)) tokens"
        }
        return "\(dateLabel) · 共调用 \(calls) 次"
    }

    private func formatTokens(_ n: Int) -> String {
        n >= 1000 ? String(format: "%.1fk", Double(n) / 1000.0) : "\(n)"
    }

    var body: some View {
        let cal = Self.utcCalendar
        let today = cal.startOfDay(for: Date())
        let cols = columns
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline) {
                Text("Agent 活跃日历").font(BojiType.cardTitle).foregroundStyle(BojiStyle.ink)
                Spacer()
                if loading && dailyCalls.isEmpty {
                    ProgressView().scaleEffect(0.75)
                } else {
                    HStack(spacing: 6) {
                        Text("累计 \(totalCalls) 次")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(hex: 0x0062CC))
                            .monospacedDigit()
                        if totalTokens > 0 {
                            Text("· \(formatTokens(totalTokens)) tok")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiStyle.graphite)
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color(hex: 0x007AFF).opacity(0.10), in: Capsule())
                }
            }

            // 14 周 × 7 天蓝阶圆角方格矩阵
            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(cols.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 4) {
                        ForEach(week, id: \.self) { date in
                            let key = Self.dayKey(date)
                            let future = date > today
                            let count = dailyCalls[key] ?? 0
                            let isSelected = key == selectedDayKey
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .fill(future ? Color.clear : Self.blueScale[level(for: count)])
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    if isSelected && !future {
                                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                            .strokeBorder(BojiStyle.ink, lineWidth: 1.5)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if !future {
                                        selectedDayKey = key
                                        BojiHaptics.tap()
                                    }
                                }
                        }
                    }
                }
            }

            // 横轴月份标注（严格对应列位置）
            HStack(spacing: 4) {
                ForEach(0..<weeks, id: \.self) { idx in
                    let label = monthLabels.first(where: { $0.col == idx })?.text
                    Text(label ?? "")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(BojiStyle.graphite)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, -2)

            Divider()

            HStack(spacing: 8) {
                Text(selectedDetail)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BojiStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text("少").font(.system(size: 10)).foregroundStyle(BojiStyle.graphite)
                    ForEach(0..<5, id: \.self) { lvl in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Self.blueScale[lvl])
                            .frame(width: 10, height: 10)
                    }
                    Text("多").font(.system(size: 10)).foregroundStyle(BojiStyle.graphite)
                }
            }
        }
        .bojiCard(radius: 20, inset: 14)
    }
}

struct AgentUsageDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var usage: AgentUsage
    var since: String
    @State private var log: AgentAccessLog?
    @State private var editingSettings = false
    @State private var promptRevision = 0
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    AgentProfileAvatar(name: usage.connection.name, avatar: usage.connection.avatar, size: 68)
                        .shadow(color: BojiStyle.ink.opacity(0.08), radius: 10, y: 4)
                    Text(usage.connection.name).font(.system(size: 22, weight: .bold))
                    Text(AgentLinkSection.summary(usage.connection)).font(.subheadline).foregroundStyle(BojiStyle.graphite)
                }.frame(maxWidth: .infinity).padding(.top, 4)

                AgentProfileLink(connection: $usage.connection)

                HStack(spacing: 10) {
                    Button { editingSettings = true } label: {
                        let _ = promptRevision
                        let hasPrompt = AgentCustomPromptStore.hasPrompt(for: usage.connection.id)
                        Label(usage.connection.isGrok ? "连接权限" : hasPrompt ? "权限与 Prompt · 已设" : "权限与专属 Prompt", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(BojiSecondaryButtonStyle())

                    if usage.connection.via == "link" || usage.connection.via == "invite" {
                        NavigationLink { AgentConnectionDetail(connection: usage.connection, onRevoked: { dismiss() }) } label: {
                            Label("连接详情", systemImage: "checkmark.shield")
                        }
                        .buttonStyle(BojiSecondaryButtonStyle())
                        .accessibilityIdentifier("agentUsagePermissions")
                    }
                }

                VStack(spacing: 14) {
                    metric("工具调用", "\(usage.connection.calls7d ?? 0) 次")
                    metric("资料修改", "\(usage.changes7d) 次")
                    metric("涉及记录", "\(usage.records7d) 条")
                }.agentCard().accessibilityElement(children: .contain).accessibilityIdentifier("agentUsageStats")

                // 泛化分类环形饼图（替代冗长明细，原始日志默认折叠）
                AgentToolPieCard(title: "调用分布", log: log)

                Text("近 7 天按 UTC 日期统计；调用不等于修改，修改次数包含之后被撤销的操作。")
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ErrorNotice(message: error)
            }.padding(18)
        }
        .agentCanvas().navigationTitle("Agent 详情").navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.credentials?.id) { _, _ in dismiss() }
        .task { do { log = try await store.loadAgentAccess(usage.id, days: 7) } catch { self.error = error.localizedDescription } }
        .sheet(isPresented: $editingSettings) {
            AgentQuickSettingsSheet(connection: usage.connection, onUpdated: {
                promptRevision += 1
            }, onDeleted: {
                dismiss()
            })
        }
    }
    private func metric(_ title: String, _ value: String) -> some View { HStack { Text(title).foregroundStyle(BojiStyle.graphite); Spacer(); Text(value).font(.system(size: 24, weight: .semibold)).monospacedDigit() } }
}


struct AgentGroupReview: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let group: AgentActivityGroup
    let profile: AgentConnection?
    @State private var changes: [Change]
    @State private var loading = true
    @State private var error: String?
    @State private var confirmUndo = false
    @State private var busy = false
    @State private var undone = false

    init(group: AgentActivityGroup, profile: AgentConnection? = nil, seedChanges: [Change] = []) {
        self.group = group
        self.profile = profile
        _changes = State(initialValue: Self.relevant(seedChanges, for: group))
    }

    private var actor: String { actorLabel(name: profile?.name ?? group.actorName, role: group.actorRole) }
    private var allUndone: Bool { undone || group.changes.allSatisfy(\.undone) }
    private var count: Int { max(changes.count, group.changes.count) }
    private var undoCount: Int { count - group.changes.filter(\.undone).count }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                overview
                if let summary = AgentEditorialResult(store.tasks.first { $0.id == group.taskID }?.result ?? group.summary) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("本次调整依据").font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                        Text(summary.summary).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                    }.padding(.horizontal, 4)
                }
                if loading && changes.isEmpty { ProgressView("正在读取更改…") }
                ForEach(changes) { change in recordCard(change) }
                if !loading && changes.count < group.changes.count {
                    Text("部分历史暂未读取到，下拉可重试。").font(.system(size: 13)).foregroundStyle(BojiStyle.graphite)
                }
                ErrorNotice(message: error)
            }.padding(16)
        }.agentCanvas().navigationTitle("更改详情").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if group.undoable && !allUndone {
                    VStack(spacing: 7) {
                        Button { confirmUndo = true } label: {
                            if busy { ProgressView() }
                            else { Text("撤销这 \(undoCount) 项更改").monospacedDigit() }
                        }.buttonStyle(BojiSecondaryButtonStyle()).disabled(busy).accessibilityIdentifier("agentGroupUndo")
                        Text("撤销只回滚本次修改，不影响你手动记录的数据")
                            .font(.system(size: 12)).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center)
                    }.bojiStickyDock()
                }
            }
            .task { await load() }.refreshable { await load() }
            .confirmationDialog("撤销本次修改？已有后续修改时会先提示。", isPresented: $confirmUndo) {
                Button("撤销全部修改", role: .destructive) { Task { await undo() } }.accessibilityIdentifier("confirmAgentUndo")
            }
    }

    private var overview: some View {
        HStack(spacing: 11) {
            AgentProfileAvatar(name: actor, avatar: profile?.avatar, size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(actor) · 共 \(count) 项更改").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                Text(dateFromISO(group.finishedAt).formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
            }
            Spacer(minLength: 4)
            AgentPill(title: allUndone ? "已撤销" : "已生效", fill: allUndone ? BojiStyle.sunk : BojiStyle.signal.opacity(0.28))
        }.agentCard(20)
    }

    private func recordCard(_ change: Change) -> some View {
        let fields = ReviewField.rows(before: change.before, after: change.after).filter(\.changed)
        let item = group.changes.first { $0.id == change.id }
        return VStack(alignment: .leading, spacing: 10) {
            NavigationLink { ChangeDetail(change: change, undone: allUndone || item?.undone == true) } label: {
                HStack(spacing: 8) {
                    Text(item?.recordTitle ?? store.record(change.recordID)?.title ?? "资料修改").font(.system(size: 15, weight: .bold))
                    Spacer()
                    Text(change.before.map { "v\($0.version) → v\(change.after.version)" } ?? "新增 · v\(change.after.version)")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(BojiStyle.graphite)
                    Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
                }.frame(minHeight: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("agentGroupRecord_" + change.id)
            ForEach(fields) { field in
                Divider()
                AgentFieldComparison(field: field)
            }
        }.agentCard()
    }

    private static func relevant(_ entries: [Change], for group: AgentActivityGroup) -> [Change] {
        let ids = Set(group.changes.map(\.id))
        return entries.filter { change in
            if let taskID = group.taskID { return change.taskID == taskID && change.actorRole != "owner" && !change.reason.hasPrefix("undo:") }
            return ids.contains(change.id)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { changes = Self.relevant(try await store.loadChanges(taskID: group.taskID), for: group); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func undo() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await store.undoAgentGroup(group)
            undone = true; error = nil
            if !reduceMotion { BojiHaptics.success() }
        } catch { self.error = error.localizedDescription }
    }
}

private struct AgentFieldComparison: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let field: ReviewField

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(field.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
            if let before = field.before {
                let layout = typeSize.isAccessibilitySize || max(before.count, field.after?.count ?? 0) > 28
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7)) : AnyLayout(HStackLayout(alignment: .top, spacing: 7))
                layout {
                    value("修改前", before, old: true)
                    value("修改后", field.after ?? "已移除", old: false)
                }
            } else {
                value("新增内容", field.after ?? "未设置", old: false)
            }
        }
    }

    private func value(_ label: String, _ text: String, old: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
            Text(text).font(.system(size: 14, weight: old ? .medium : .semibold)).monospacedDigit()
                .foregroundStyle(old ? BojiStyle.graphite : BojiStyle.ink).strikethrough(old)
                .textSelection(.enabled).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(11)
            .background(old ? BojiStyle.sunk : BojiStyle.signal.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct AgentManageView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onRefresh: () async -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if UIImage(named: "AgentConnectedSuccess") != nil {
                    Image("AgentConnectedSuccess")
                        .resizable()
                        .scaledToFill()
                        .frame(height: 126)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1) }
                }
                account
                if let api = store.api {
                    ComputerOffers(api: api) { await store.sync(); await onRefresh() }
                }
                AgentAskSection()
                AgentLinkSection()
                if store.inbox.ready {
                    NavigationLink { DeliveryPreferences() } label: {
                        Label("接收协作请求", systemImage: "tray.full").agentCard()
                    }
                }
                AgentPushSection(onChange: onRefresh)
                rules
            }.padding(16).accessibilityElement(children: .contain).accessibilityIdentifier("agentConnections")
        }.agentCanvas().navigationTitle("管理").navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.refreshApprovals(); await onRefresh() }
            .onChange(of: store.isAccountLoggedIn) { _, loggedIn in if !loggedIn { dismiss() } }
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 10) {
            AgentAccountBadge()
            Divider()
            NavigationLink { AgentOverviewView() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 14, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                        .frame(width: 30, height: 30).background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("近 7 天协作统计").font(AgentType.cardTitle)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                }.frame(minHeight: 38).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("agentManageOverview")
        }.agentCard(20, inset: 14)
    }

    private var rules: some View {
        let items: [(icon: String, title: String, detail: String)] = [
            ("lock.shield.fill", "仅读授权", "只看你勾选的资料"),
            ("clock.arrow.circlepath", "修改留痕", "记录改动与操作者"),
            ("checkmark.seal.fill", "手机点头", "每次接入都需确认"),
            ("arrow.uturn.backward.circle.fill", "随时撤销", "不满意可一键回滚")
        ]
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if UIImage(named: "AgentApprovalHandshake") != nil {
                    Image("AgentApprovalHandshake")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 0.75) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("隐私与安全边界").font(AgentType.sectionTitle)
                    Text("波吉帮你把关每一次读写授权").font(.caption).foregroundStyle(BojiStyle.graphite)
                }
                Spacer()
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(items, id: \.title) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: item.icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                            .frame(width: 32, height: 32).background(BojiStyle.signal.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text(item.title).font(AgentType.cardTitle).foregroundStyle(BojiStyle.ink)
                        Text(item.detail).font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }.agentCard(22, inset: 15).accessibilityElement(children: .combine).accessibilityIdentifier("agentRules")
    }

}
