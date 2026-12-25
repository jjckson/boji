import SwiftUI

// Message IDs identify answers. A cursor can also represent a rebase, approval or user action.
extension CollaborationItem {
    var agentReply: Message? {
        messages?.last {
            $0.author != "user" && $0.author != "system" &&
            ["completed", "awaiting_approval", "needs_input"].contains($0.kind) &&
            !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.body != "本轮已结束"
        }
    }
    var replyID: Int? {
        guard let id = latestAgentMessageID ?? agentReply?.id else { return nil }
        return waiting || (status == "completed" && id == cursor) ? id : nil
    }
    var replyLabel: String {
        switch messages?.last?.kind {
        case "accept": return "已采纳"
        case "reject": return "已拒绝"
        case "undo": return "已撤销"
        default: break
        }
        switch status {
        case "awaiting_approval": return "待确认"
        case "needs_input": return "待补充"
        case "completed" where replyID != nil: return "已回复"
        default: return state
        }
    }
}

struct ReplyRoute: Identifiable {
    let id = UUID()
    var requestID: String?
    var workoutID: String?
    var dark = false
}

struct ReplyNotice: Equatable {
    let requestID: String
    let messageID: Int
}

struct ReplySetGuard: Codable {
    let epoch: String
    let setID: String
    let startedAt: Date
    init(epoch: String, run: ActiveSetRun) {
        self.epoch = epoch; setID = run.setID; startedAt = run.startedAt
    }
    func restore(in workout: Workout) -> ActiveSetRun? {
        guard workout.startedAt == epoch, !workout.sessionIsClosed,
              workout.exercises.contains(where: { ex in ex.sets.contains { $0.id == setID && !$0.completed && $0.skipped != true } })
        else { return nil }
        return ActiveSetRun(setID: setID, startedAt: startedAt)
    }
}

extension CollaborationInbox {
    var attention: [CollaborationItem] { items.map { latest($0) }.filter { $0.waiting || unread($0) } }
    func replies(for workout: String) -> [CollaborationItem] {
        attention.filter { workoutKey($0) == workout }
    }
    func show(_ item: CollaborationItem) {
        banner = nil
        replyRoute = ReplyRoute(requestID: item.id)
    }
}

// A weight-only proposal can use the short approval card. Never hide other edits behind that card.
struct ReplyWeight {
    let exercise: Exercise
    let old: Double
    let new: Double
    let numbers: [Int]
    var range: String {
        let indexes = numbers.count > 1 && numbers.last! - numbers.first! == numbers.count - 1
            ? "\(numbers.first!)–\(numbers.last!)" : numbers.map(String.init).joined(separator: "、")
        return "第 \(indexes) 组"
    }
    init?(_ proposal: WorkoutProposal, current: Workout) {
        guard var next = proposal.decodedWorkout, current.exercises.map(\.id) == next.exercises.map(\.id),
              let i = current.exercises.indices.first(where: { current.exercises[$0] != next.exercises[$0] }) else { return nil }
        let before = current.exercises[i]
        guard let a = before.targets?.weightKg, let b = next.exercises[i].targets?.weightKg, a != b,
              before.sets.count == next.exercises[i].sets.count else { return nil }
        var indexes = [Int]()
        for j in before.sets.indices {
            let set = before.sets[j]
            if !set.hasActualValues && set.setStartedAt == nil && set.firstCompletedAt == nil && set.skipped != true && set.useTargetValues != false {
                indexes.append(j + 1)
                if next.exercises[i].sets[j].useTargetValues == true {
                    next.exercises[i].sets[j].useTargetValues = set.useTargetValues
                }
            }
        }
        next.exercises[i].targets?.weightKg = a
        next.lastInteractionAt = current.lastInteractionAt
        guard next == current, !indexes.isEmpty else { return nil }
        exercise = before; old = a; new = b; numbers = indexes
    }
}

private struct ReplyLogo: View {
    let name: String
    var size: CGFloat = 32
    var body: some View {
        AgentBrandGlyph(brand: name.lowercased().contains("codex") ? .chatgpt : .match(name), size: size, circular: false)
    }
}

struct ReplySummary: View {
    @Environment(AppStore.self) private var store
    let item: CollaborationItem
    var expanded = false
    var dark = false
    var extra = 0
    private var ink: Color { dark ? BojiStyle.chalk : BojiStyle.ink }
    private var muted: Color { dark ? BojiStyle.ash : BojiStyle.graphite }
    var body: some View {
        let box = store.inbox
        let row = box.latest(item)
        let name = box.recipient(row.assignedActorID)?.name ?? "Agent"
        let change = row.proposal.flatMap { p in
            store.record(p.recordID)?.decoded(Workout.self).flatMap { ReplyWeight(p, current: $0) }
        }
        HStack(spacing: 11) {
            if !expanded { ReplyLogo(name: name) }
            VStack(alignment: .leading, spacing: expanded ? 10 : 4) {
                HStack(spacing: 7) {
                    if expanded { ReplyLogo(name: name, size: 30) }
                    Text(name).font(.subheadline.bold()).lineLimit(1)
                    if expanded {
                        Text(dateFromISO(row.updatedAt), style: .relative).font(.caption2).foregroundStyle(muted)
                        Spacer(minLength: 2)
                    }
                    Text(box.unread(item) ? "未读" : row.replyLabel)
                        .font(.caption2.bold()).foregroundStyle(BojiStyle.ink)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(row.waiting || box.unread(item) ? BojiStyle.signal : BojiStyle.sunk, in: Capsule())
                    if extra > 0 { Text("另有 \(extra) 条").font(.caption).foregroundStyle(muted) }
                }
                if let p = row.proposal, let change, p.isCurrent(in: store) {
                    if expanded {
                        Text("\(change.exercise.name) · 剩余 \(change.numbers.count) 组").font(.headline)
                        Text("仅调整本次重量").font(.subheadline).foregroundStyle(muted)
                        Divider()
                        HStack {
                            Text(change.old.massNumber + " → " + change.new.massText).font(.numeral(27))
                            Spacer()
                            Text("查看调整").font(.subheadline.bold())
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    } else {
                        Text("\(change.exercise.name) · \(change.range)　\(change.old.massNumber) → \(change.new.massText)")
                            .font(.subheadline.weight(.medium)).lineLimit(2)
                    }
                } else {
                    let preview = row.replyID == nil ? nil : row.agentReply?.body
                    Text(row.proposal?.headline(in: store) ?? (expanded ? row.title : preview ?? row.title))
                        .font(expanded ? .headline : .subheadline.weight(.medium)).lineLimit(2)
                    if expanded, let body = row.agentReply?.body, row.status != "expired" {
                        Text(body).font(.subheadline).foregroundStyle(muted).lineLimit(2)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !expanded || change == nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(muted) }
        }
        .foregroundStyle(ink).multilineTextAlignment(.leading)
        .padding(expanded ? 16 : 12)
        .bojiSurface(dark ? .plate : .card, in: RoundedRectangle(cornerRadius: expanded ? 20 : 16))
        .contentShape(Rectangle())
    }
}

struct WorkoutReplyEntry: View {
    @Environment(AppStore.self) private var store
    let workoutID: String
    var body: some View {
        let box = store.inbox
        let rows = box.replies(for: workoutID)
        if store.isAccountLoggedIn, let first = rows.first(where: \.waiting) ?? rows.first {
            Button {
                if rows.count == 1 { box.show(first) }
                else { box.replyRoute = ReplyRoute(workoutID: workoutID) }
            } label: {
                ReplySummary(item: first, extra: rows.count - 1)
            }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("homeWorkoutReply")
        }
    }
}

struct ReplyOverlay: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var keyboard = false
    @State private var showing: ReplyNotice?
    private var box: CollaborationInbox { store.inbox }
    private var available: Bool {
        phase == .active && store.isAccountLoggedIn && store.selectedTab != 1 && store.selectedTab != 3 &&
        store.nextAgentApproval == nil && !keyboard && box.replyRoute == nil &&
        store.pairingInvitation == nil && !store.agentInvitationPresented
    }
    func body(content: Content) -> some View {
        @Bindable var inbox = box
        content
            .sheet(item: $inbox.replyRoute) { route in
                if store.isAccountLoggedIn { ReplySheet(route: route) }
            }
            .overlay(alignment: .top) {
                if available, let showing, showing == box.banner,
                   let row = box.attention.first(where: { $0.id == showing.requestID && box.latest($0).replyID == showing.messageID }) {
                    HStack(spacing: 0) {
                        Button { box.show(row) } label: { ReplySummary(item: row, dark: true) }
                            .buttonStyle(.plain).accessibilityIdentifier("agentReplyBanner")
                        Button { box.banner = nil } label: {
                            Image(systemName: "xmark").foregroundStyle(BojiStyle.ash).frame(width: 44, height: 52)
                        }.accessibilityLabel("收起提示")
                    }
                    .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 18))
                    .shadow(color: .black.opacity(0.14), radius: 16, y: 6)
                    .padding(.horizontal, 14).padding(.top, 4)
                    .simultaneousGesture(DragGesture(minimumDistance: 15).onEnded { if $0.translation.height < -20 { box.banner = nil } })
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .task(id: box.banner) {
                guard let event = box.banner else { showing = nil; return }
                guard available else { box.banner = nil; return }
                withAnimation(.easeOut(duration: 0.22)) { showing = event }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                if box.banner == event { withAnimation { box.banner = nil } }
            }
            .onChange(of: available) { _, flag in if !flag { box.banner = nil } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
    }
}

struct ReplySheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    let route: ReplyRoute
    @State private var selection: String?
    @State private var explanation = false
    @State private var full = false
    @State private var busy = false
    @State private var failure: String?
    @State private var confirmation: Confirmation?
    @State private var prompt = ""
    @State private var replyAccount: String?
    @State private var composing = false
    @FocusState private var typing: Bool
    private enum Confirmation { case decline, undo }
    private var box: CollaborationInbox { store.inbox }
    private var id: String? { selection ?? route.requestID }
    private var summary: CollaborationItem? { box.items.first { $0.id == id } }
    private var detail: CollaborationItem? {
        guard let summary, let row = box.details[summary.id], row.cursor >= summary.cursor else { return nil }
        return row
    }
    private var ink: Color { route.dark ? BojiStyle.chalk : BojiStyle.ink }
    private var muted: Color { route.dark ? BojiStyle.ash : BojiStyle.graphite }
    private var field: Color { route.dark ? BojiStyle.ironLine : BojiStyle.sunk }
    private var title: String {
        if let w = weight {
            return (w.numbers.count == 1 ? w.range : "剩余 \(w.numbers.count) 组") +
                (w.new < w.old ? "，减到 " : "，加到 ") + w.new.massText
        }
        guard let row = detail ?? summary else { return "等待你处理" }
        switch row.status {
        case "needs_input": return "还需要一个信息"
        case "awaiting_approval": return "核对本次调整"
        case "completed" where row.messages?.last?.kind == "accept": return "已调整本次训练"
        case "expired": return "这条提案已失效"
        default: return row.replyLabel
        }
    }
    private var weight: ReplyWeight? {
        guard let p = detail?.proposal, let current = store.record(p.recordID)?.decoded(Workout.self),
              p.isCurrent(in: store) else { return nil }
        return ReplyWeight(p, current: current)
    }
    private var detents: Set<PresentationDetent> {
        if size.isAccessibilitySize || typing || composing || explanation || id == nil { return [.large] }
        if detail?.status == "needs_input" { return [.height(465), .large] }
        if detail?.messages?.last?.kind == "accept" { return [.height(295), .large] }
        return [.height(405), .large]
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if selection != nil {
                    Button { saveDraft(); selection = nil; reset() } label: { Image(systemName: "chevron.left") }
                }
                Text(title).font(.title2.bold()).minimumScaleFactor(0.8)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 34, height: 34).background(field, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("收起").accessibilityIdentifier("closeAgentReply")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if id == nil, let wid = route.workoutID {
                        ForEach(box.replies(for: wid)) { row in
                            Button { selection = row.id } label: { ReplySummary(item: row, dark: route.dark) }
                        }
                    } else if let row = detail {
                        replyBody(row)
                    } else if failure == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let failure {
                        Text(failure).font(.footnote).foregroundStyle(BojiStyle.warn)
                        Button("重新同步") { run { await store.sync() } }.font(.subheadline.bold())
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollDismissesKeyboard(.interactively)
            if let row = detail { actions(row) }
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)
        .foregroundStyle(ink).buttonStyle(.plain)
        .presentationBackground(route.dark ? BojiStyle.plate : BojiStyle.paper)
        .environment(\.colorScheme, route.dark ? .dark : .light)
        .presentationDragIndicator(.visible).presentationDetents(detents)
        .interactiveDismissDisabled(busy)
        .disabled(busy)
        .task(id: summary?.cursor) {
            guard let summary else { return }
            guard let api = store.api else { failure = "请先登录原账号。"; return }
            replyAccount = api.credentials.id
            if prompt.isEmpty { prompt = box.reply(summary.id) }
            if detail == nil {
                do { try await box.load(summary.id, api: api) }
                catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
        }
        .onChange(of: detail?.cursor) { _, _ in confirmation = nil }
        .task(id: prompt) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            saveDraft()
        }
        .onDisappear { saveDraft() }
        .sheet(isPresented: $full) {
            if let summary {
                NavigationStack {
                    CollaborationDetail(item: summary)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { full = false } } }
                }
            }
        }
        .alert(confirmation == .decline ? "拒绝这次调整？" : "撤销本次调整？",
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })) {
            Button("取消", role: .cancel) {}
            if confirmation == .decline, let proposal = detail?.proposal {
                Button("确认拒绝", role: .destructive) { run { try await box.decide(proposal, accept: false, store: store) } }
            } else if let saved = detail?.accepted {
                Button("确认撤销", role: .destructive) { run { try await box.undo(saved, store: store) } }
            }
        } message: {
            Text(confirmation == .decline ? "保持原计划，提案将移入最近协作。" : "恢复调整前的目标。训练如有新记录，将保留新记录并停止撤销。")
        }
    }
    private func saveDraft() {
        guard let id, !busy, let replyAccount, replyAccount == store.credentials?.id,
              composing || detail?.status == "needs_input" else { return }
        box.saveReply(id, prompt)
    }
    private func reset() {
        explanation = false; failure = nil; confirmation = nil; prompt = ""; composing = false
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy, let id, let api = store.api else { return }
        busy = true; failure = nil; typing = false
        Task { @MainActor in
            defer { busy = false }
            do {
                try await work()
                guard api.credentials.id == store.api?.credentials.id else { return }
                reset()
                try await box.load(id, api: api)
            } catch {
                failure = error.localizedDescription
                if api.credentials.id == store.api?.credentials.id { await store.sync() }
            }
        }
    }
    @ViewBuilder private func replyBody(_ row: CollaborationItem) -> some View {
        let actor = box.recipient(row.assignedActorID)?.name ?? "Agent"
        let workout = row.context?.workoutID.flatMap { store.record($0)?.decoded(Workout.self) }
        HStack {
            ReplyLogo(name: actor, size: 24)
            Text(actor).font(.subheadline.bold()).lineLimit(1)
            if let ex = workout?.exercises.first(where: { $0.id == row.context?.exerciseID }) {
                let n = ex.sets.firstIndex { $0.id == row.context?.setID }
                Text(ex.name + (n.map { " · 第 \($0+1) 组" } ?? "")).font(.caption).foregroundStyle(muted)
            }
            Spacer()
            Button("完整记录") { full = true }.font(.caption.weight(.medium)).foregroundStyle(muted)
                .accessibilityIdentifier("fullReplyHistory")
        }
        if let p = row.proposal {
            if let w = weight {
                weightCard(w)
            } else {
                Text(p.headline(in: store)).font(.headline)
                if let current = workout, let next = p.decodedWorkout {
                    Text(summarizeAgentWorkoutDiff(local: current, remote: next).joined(separator: "\n"))
                        .font(.subheadline)
                }
            }
            HStack {
                Label("已完成 \(workout?.completedSets ?? 0) 组不变 · 仅本次", systemImage: "lock")
                    .font(.caption).foregroundStyle(muted)
                Spacer()
                Button { explanation.toggle() } label: {
                    Label("调整理由", systemImage: explanation ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).frame(minHeight: 38)
                }.accessibilityIdentifier("agentAdjustmentReason")
            }
            if explanation {
                if let question = row.messages?.last(where: { $0.author == "user" }) {
                    Text(question.body).font(.footnote).foregroundStyle(muted)
                }
                Text(row.agentReply?.body ?? p.summary).font(.subheadline)
            }
            if box.blocked(p.recordID, store: store) {
                Text("请先完成或保存当前组，再核对调整。").font(.footnote)
            } else if !p.isCurrent(in: store) {
                Text("进度已变化，同步后请重新核对。").font(.footnote)
            }
        } else if let saved = row.accepted, row.messages?.last?.kind == "accept" {
            Label("已采纳本次调整，长期计划不变。", systemImage: "checkmark.circle.fill").font(.headline)
            Text(box.canUndo(saved, store: store) ? "开始下一组前可撤销。" : "进度已变化或尚未同步，不能直接撤销。")
                .font(.subheadline).foregroundStyle(muted)
        } else {
            if let question = row.messages?.last(where: { $0.author == "user" && ["request","messages"].contains($0.kind) }) {
                Text(question.body).font(.subheadline).foregroundStyle(muted)
                    .padding(.leading, 12).overlay(alignment: .leading) { Capsule().fill(BojiStyle.signal).frame(width: 3) }
            }
            if let message = row.messages?.last {
                Text(message.body).font(.body).textSelection(.enabled)
                    .task(id: message.id) { box.read(row) }
            }
            if row.status == "expired" { Text("此事项不能再修改训练。").font(.footnote).foregroundStyle(muted) }
        }
        if row.status == "queued" || row.status == "running" {
            Text("可以继续训练，回复会保存在 Personal Agent 的协作收件箱。").font(.subheadline).foregroundStyle(muted)
        }
        if row.status == "needs_input" || composing {
            if row.status == "needs_input", let question = row.agentReply?.body,
               question.contains("每档") || question.contains("一档") {
                let options = BojiMass.current == .kg ? ["2.5 kg", "5 kg", "不确定"] : ["5 lb", "10 lb", "不确定"]
                let choices = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                choices {
                    ForEach(options, id: \.self) { value in
                        Button {
                            prompt = value
                            typing = false
                        } label: {
                            Text(value).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(value == prompt ? BojiStyle.ink : ink)
                                .background(value == prompt ? BojiStyle.signal : field, in: Capsule())
                        }.accessibilityIdentifier("replyChoice_" + value)
                    }
                }
            }
            TextField("补充给\(actor)…", text: $prompt, axis: .vertical).lineLimit(2...6)
                .padding(14).background(field, in: RoundedRectangle(cornerRadius: 14)).focused($typing)
                .accessibilityIdentifier("agentReplyInput")
        }
    }
    private func weightCard(_ w: ReplyWeight) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(w.exercise.name).font(.headline)
                    Label(abs(w.new-w.old).massText, systemImage: w.new > w.old ? "arrow.up" : "arrow.down")
                        .font(.caption.bold()).foregroundStyle(w.new > w.old ? BojiStyle.signal : Color(red: 1, green: 0.56, blue: 0.52))
                }
                HStack(spacing: 7) {
                    Text(w.old.massNumber)
                    Image(systemName: "arrow.right").font(.title3)
                    Text(w.new.massNumber).foregroundStyle(BojiStyle.signal)
                    Text(BojiMass.current.rawValue).font(.subheadline)
                }.font(.numeral(40)).lineLimit(1).minimumScaleFactor(0.55)
                Text(w.range + (w.exercise.targets?.reps.map { " · 每组 \($0) 次" } ?? ""))
                    .font(.caption).foregroundStyle(BojiStyle.ash)
            }
            Spacer(minLength: 0)
            if !size.isAccessibilitySize {
                ExerciseVisual(catalogID: w.exercise.catalogID, name: w.exercise.name)
                    .frame(width: 98, height: 94).accessibilityHidden(true)
            }
        }.padding(15).foregroundStyle(BojiStyle.chalk)
            .background(BojiStyle.iron, in: RoundedRectangle(cornerRadius: 18))
            .accessibilityIdentifier("replyWeightCard")
    }
    private func action(_ label: String, primary: Bool = false, _ call: @escaping () -> Void) -> some View {
        Button(action: call) {
            Text(label).font(.body.bold()).frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(primary ? (route.dark ? BojiStyle.ink : BojiStyle.chalk) : ink)
                .background(primary ? (route.dark ? BojiStyle.signal : BojiStyle.ink) : field, in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
        }.buttonStyle(BojiPressStyle())
    }
    @ViewBuilder private func actions(_ row: CollaborationItem) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        layout {
            if let p = row.proposal {
                action("保持原计划") { confirmation = .decline }
                if weight == nil {
                    action("核对完整提案", primary: true) { full = true }.accessibilityIdentifier("replyFullProposal")
                } else {
                    let enabled = p.isCurrent(in: store) && !box.blocked(p.recordID, store: store)
                    action("采纳调整", primary: true) { run { try await box.decide(p, accept: true, store: store) } }
                        .disabled(!enabled).opacity(enabled ? 1 : 0.45).accessibilityIdentifier("collaborationAccept")
                }
            } else if row.status == "needs_input" || composing {
                let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                action(row.status == "needs_input" ? "稍后补充" : "稍后") { dismiss() }
                action(row.status == "needs_input" ? "发送补充" : "发送", primary: true) { run { try await box.act(row, "messages", store: store, prompt: text) } }
                    .disabled(text.isEmpty || text.utf16.count > 12000 || box.caps.paused)
                    .opacity(text.isEmpty ? 0.45 : 1).accessibilityIdentifier("sendAgentReply")
            } else {
                if let saved = row.accepted, row.messages?.last?.kind == "accept", box.canUndo(saved, store: store) {
                    action("撤销") { confirmation = .undo }.accessibilityIdentifier("undoAgentReply")
                } else if row.status == "completed" && row.replyID != nil {
                    action("继续追问") { composing = true; typing = true }.accessibilityIdentifier("askAgainInReply")
                } else if ["queued","running","failed"].contains(row.status) {
                    action("查看进度") { full = true }
                }
                action("知道了", primary: true) { dismiss() }.accessibilityIdentifier("doneAgentReply")
            }
        }
    }
}
