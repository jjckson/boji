import SwiftUI

enum WorkoutHelpTopic: String, CaseIterable, Identifiable {
    case equipment, technique, weight, custom, shorten
    var id: String { rawValue }
    var title: String {
        switch self {
        case .equipment: "器械被占"
        case .technique: "动作怎么做"
        case .weight: "重量不合适"
        case .shorten: "只剩 20 分钟"
        case .custom: "自己说"
        }
    }
    var icon: String {
        switch self {
        case .equipment: "arrow.triangle.swap"
        case .technique: "figure.strengthtraining.traditional"
        case .weight: "dumbbell"
        case .shorten: "clock"
        case .custom: "text.bubble"
        }
    }
    var wantsProposal: Bool { self == .equipment || self == .weight || self == .shorten }
    var refinementTitle: String {
        switch self {
        case .equipment: "还能用什么？"
        case .technique: "想了解哪一步？"
        case .weight: "感觉怎么样？"
        case .custom, .shorten: ""
        }
    }
    var refinements: [(title: String, prompt: String)] {
        switch self {
        case .equipment:
            [("都可以", "器械被占了，帮我找个替代动作，只换今天剩下的组。"),
             ("有哑铃", "器械被占了，能用哑铃替代这个动作吗？只换今天剩下的组。"),
             ("只能徒手", "器械被占了，帮我换成徒手动作，只换今天剩下的组。")]
        case .technique:
            [("动作要领", "这个动作怎么做？请用三句话讲清准备姿势、动作过程和注意事项。"),
             ("怎么发力", "做这个动作时，主要哪里发力？给我两个容易记的提示。"),
             ("常见错误", "这个动作最容易哪里做错？给我两个自己能检查的要点。")]
        case .weight:
            [("太重了", "这个重量太重了。请结合已完成的组，帮我调低本次剩余组的目标重量。"),
             ("太轻了", "这个重量太轻了。请根据已完成的组，看看本次剩余组是否适合加重。"),
             ("不确定", "这个重量合适吗？请结合已完成的组给我建议，信息不够时先问我。")]
        case .custom, .shorten: []
        }
    }
    // Never assume the direction of a weight adjustment.
    var initialPrompt: String {
        if self == .shorten { return "只剩 20 分钟，请调整今天剩下的训练，保留已经记录的组。" }
        return self == .weight ? "" : refinements.first?.prompt ?? ""
    }
}

/// Capture the selected set before a timer or the editor's automatic advance moves focus.
struct WorkoutHelpRequest: Identifiable {
    let id = newID()
    let workoutID: String
    let epoch: String
    let context: CollaborationContext
    let focus: String
    let quoted: Bool
    let restUntil: Date?
    let exerciseName: String
    let catalogID: String?
    let setNumber: Int
    let values: String
    let status: String
    let snapshot: TrainingSet?

    init(workoutID: String, workout: Workout, epoch: String, exerciseID: String?, setID: String?, quoted: Bool = false, restUntil: Date? = nil) {
        self.workoutID = workoutID
        self.epoch = epoch
        let exercise = workout.exercises.first { $0.id == exerciseID }
            ?? workout.exercises.first { ex in ex.sets.contains { !$0.completed && $0.skipped != true } }
        let index = exercise?.sets.firstIndex { $0.id == setID }
            ?? exercise?.sets.firstIndex { !$0.completed && $0.skipped != true }
        self.quoted = quoted
        self.restUntil = restUntil
        exerciseName = exercise?.name ?? workout.title
        catalogID = exercise?.catalogID
        setNumber = (index ?? 0) + 1
        let item = index.flatMap { exercise?.sets[$0] }
        snapshot = item
        status = item?.skipped == true ? "已替换" : item?.completed == true ? "已完成" : item?.hasLoggedValues == true ? "已填写" : "待完成"
        let target = exercise.flatMap { ex in ex.targets.map { targetsSummary($0, kind: ex.kind, load: ex.loadMode) } }
        let fallback = item?.completed == true || item?.skipped == true || item?.useTargetValues == false ? nil : target
        values = item?.replySummary(load: exercise?.loadMode) ?? fallback.map { "目标 " + $0 } ?? "暂无数值"
        context = CollaborationContext(workoutID: workoutID, exerciseID: exercise?.id,
                                       setID: index.flatMap { exercise?.sets[$0].id })
        focus = (exercise?.name ?? workout.title) + (index.map { " · 第 \($0 + 1) 组" } ?? "")
    }
}

struct WorkoutHelpChoices: View {
    @Environment(\.dynamicTypeSize) private var type
    let choose: (WorkoutHelpTopic) -> Void

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: type.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(WorkoutHelpTopic.allCases.filter { $0 != .shorten }) { option in
                Button { choose(option) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: option.icon)
                            .foregroundStyle(BojiStyle.graphite)
                        Text(option.title)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BojiStyle.ink)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(BojiStyle.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(BojiStyle.line) }
                    .contentShape(Capsule())
                }
                .buttonStyle(BojiPressStyle())
                .accessibilityIdentifier("workoutHelp_" + option.id)
            }
        }
    }
}

struct WorkoutHelpSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var typing: Bool
    let request: WorkoutHelpRequest
    @State private var topic: WorkoutHelpTopic?
    @State private var draft: CollaborationDraft
    @State private var error: String?
    @State private var submitted = false
    @State private var savedQuestions: [WorkoutHelpTopic: (prompt: String, mode: String)] = [:]
    private let accountID: String?

    private var box: CollaborationInbox { store.inbox }
    private var recipients: [CollaborationRecipient] {
        box.recipients.filter { $0.kinds?.contains("workout") != false }
    }
    private var recipient: CollaborationRecipient? { recipients.first { $0.id == draft.assignedActorID } }
    private var workout: Workout? { store.record(request.workoutID)?.decoded(Workout.self) }
    private var message: String { draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var manual: Bool { recipient.map { box.needsManualPickup($0) } == true }
    private var openExternally: Bool {
        !box.supported || recipients.isEmpty ||
        (recipient.map { box.externalDestination($0) != nil } ?? recipients.allSatisfy { box.externalDestination($0) != nil })
    }
    private var detents: Set<PresentationDetent> {
        if openExternally { return [.large] }
        if type.isAccessibilitySize || typing { return [.large] }
        if request.quoted && topic == nil { return [.height(431), .large] }
        return [.height(topic == nil ? (recipient == nil ? 248 : 284) : 460), .large]
    }
    private var canSubmit: Bool {
        guard !submitted, topic != nil, !message.isEmpty,
              message.utf16.count <= 12000, accountID == store.credentials?.id else { return false }
        guard !openExternally else { return false }
        guard box.supported, !box.caps.paused, let recipient else { return false }
        return draft.mode == "advice" || recipient.canPropose
    }

    init(request: WorkoutHelpRequest, store: AppStore) {
        self.request = request
        accountID = store.credentials?.id
        let box = store.inbox
        let allowed = box.recipients.filter { $0.kinds?.contains("workout") != false }
        let selected = allowed.first { $0.id == box.selected } ?? (allowed.count == 1 ? allowed.first : nil)
        _draft = State(initialValue: CollaborationDraft(assignedActorID: selected?.id ?? "",
            prompt: "", mode: "advice",
            source: "workout_editor", context: request.context))
    }

    private func choose(_ choice: WorkoutHelpTopic) {
        topic = choice
        let saved = savedQuestions[choice]
        draft.prompt = saved?.prompt ?? choice.initialPrompt
        let mode = saved?.mode ?? (choice.wantsProposal ? "proposal" : "advice")
        draft.mode = recipient?.canPropose == true ? mode : "advice"
    }

    var body: some View {
        Group {
            if openExternally {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text(request.focus).font(.headline)
                            Spacer()
                            Button("关闭") { dismiss() }.frame(minHeight: 44)
                                .accessibilityIdentifier("cancelWorkoutHelp")
                        }
                        if request.quoted { SetQuote(request: request) }
                        AgentAskSection(dark: true)
                        ForEach(recipients.filter { box.externalDestination($0) == nil }) { item in
                            Button("在波吉里问 " + item.name) {
                                draft.assignedActorID = item.id
                            }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                        }
                    }.padding(20)
                }.foregroundStyle(BojiStyle.chalk).environment(\.colorScheme, .dark)
                    .presentationBackground(BojiStyle.plate)
            } else if request.quoted && topic == nil {
                SetQuestionPanel(request: request, recipientName: recipient?.name,
                                 choose: choose, close: { dismiss() })
            } else {
                composer
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .onChange(of: store.credentials?.id) { _, _ in dismiss() }
        .sensoryFeedback(.success, trigger: submitted)
    }

    private var composer: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Label(request.focus, systemImage: "dumbbell.fill")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        if let workout {
                            Text("已完成 \(workout.completedSets)/\(workout.totalSets) 组")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(BojiStyle.graphite)
                        }
                    }
                    .accessibilityIdentifier("workoutHelpContext")
                    if let topic {
                        if !topic.refinements.isEmpty { refinementChoices(topic) }
                        question
                        CollaborationRoutingHeader(draft: $draft, recipients: recipients)
                        Text(deliveryHint)
                            .font(.footnote)
                            .foregroundStyle(BojiStyle.graphite)
                            .fixedSize(horizontal: false, vertical: true)
                        ErrorNotice(message: error)
                    } else {
                        if let recipient {
                            HStack(spacing: 6) {
                                Text(recipient.name).lineLimit(1)
                                Spacer()
                                PickupLabel(recipient: recipient)
                            }
                            .font(.caption.weight(.medium)).foregroundStyle(BojiStyle.graphite)
                            .accessibilityIdentifier("workoutHelpRecipient")
                        }
                        WorkoutHelpChoices(choose: choose)
                    }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(BojiStyle.ink)
            .navigationTitle(topic?.title ?? "需要什么帮助？")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("cancelWorkoutHelp")
                }
                if let topic {
                    ToolbarItem(placement: .topBarTrailing) {
                        if typing {
                            KeyboardCollapseButton { typing = false }
                        } else {
                        Button("换个问题") {
                            typing = false
                            savedQuestions[topic] = (draft.prompt, draft.mode)
                            error = nil
                            self.topic = nil
                        }.accessibilityIdentifier("changeWorkoutHelp")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if topic != nil {
                    Button(action: submit) {
                        Label(manual ? "放入收件箱" : "发送请求",
                              systemImage: manual ? "tray.and.arrow.down" : "arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .font(.headline)
                            .foregroundStyle(canSubmit ? BojiStyle.iron : BojiStyle.graphite)
                            .background(canSubmit ? BojiStyle.signal : BojiStyle.sunk, in: Capsule())
                    }
                    .buttonStyle(BojiPressStyle())
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("sendWorkoutHelp")
                    .padding(.horizontal, 18).padding(.bottom, 10)
                }
            }
        }
        .paperSheet()
    }

    private func refinementChoices(_ topic: WorkoutHelpTopic) -> some View {
        let choices = topic.refinements
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: type.isAccessibilitySize ? 1 : choices.count)
        return VStack(alignment: .leading, spacing: 8) {
            Text(topic.refinementTitle).font(.subheadline.weight(.medium))
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(choices.indices, id: \.self) { index in
                    let choice = choices[index]
                    let selected = draft.prompt == choice.prompt
                    Button {
                        typing = false
                        draft.prompt = choice.prompt
                    } label: {
                        Text(choice.title).font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(selected ? BojiStyle.signal : BojiStyle.card, in: Capsule())
                    }
                    .buttonStyle(BojiPressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("workoutHelpOption\(index)")
                }
            }
        }
    }

    private var question: some View {
        TextField(topic == .weight ? "选一种感受，或自己说…" : "想问什么？", text: $draft.prompt, axis: .vertical)
            .font(.body)
            .lineLimit(2...5)
            .focused($typing)
            .padding(14)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier("workoutHelpPrompt")
            .onAppear { if topic == .custom { typing = true } }
    }

    private var deliveryHint: String {
        if box.caps.paused { return "协作已暂停，暂时无法发送。" }
        guard let recipient, box.supported else { return "请选择有训练权限的 Agent。" }
        if recipient.role == "worker" {
            return "等待 Mac 接手时可以继续练。回复保存在 Personal Agent，调整须经你确认。"
        }
        if manual {
            return "需手动交给 \(recipient.name)。回到训练页点「复制指令」，粘贴到对应的 AI 对话中。"
        }
        return "你可以继续练。\(recipient.name) 的回复会显示在训练页和 Personal Agent。"
    }

    private func submit() {
        guard canSubmit else { return }
        guard let workout, workout.startedAt == request.epoch, !workout.sessionIsClosed,
              store.record(request.workoutID)?.archived == false else {
            error = "训练已变化，请返回训练页重新选择。"; return
        }
        if let id = request.context.exerciseID {
            guard let exercise = workout.exercises.first(where: { $0.id == id }),
                  request.context.setID.map({ key in exercise.sets.contains { $0.id == key } }) ?? true else {
                error = "动作或组已变化，请返回训练页重新选择。"; return
            }
        }
        if request.quoted, let ex = workout.exercises.first(where: { $0.id == request.context.exerciseID }),
           (ex.name != request.exerciseName || ex.catalogID != request.catalogID ||
            ex.sets.first(where: { $0.id == request.context.setID }) != request.snapshot ||
            ex.sets.firstIndex(where: { $0.id == request.context.setID }) != request.setNumber - 1) {
            error = "这一组有更新，请返回重新引用。"; return
        }
        var outgoing = draft
        outgoing.prompt = message
        if topic == .shorten, box.caps.liveWorkout == true, message == WorkoutHelpTopic.shorten.initialPrompt {
            outgoing.context.timeBudget = .init(leaveAt: isoDate(Date().addingTimeInterval(20 * 60)),
                                                restUntil: request.restUntil.map { isoDate($0) })
        }
        do { try box.enqueue(outgoing, key: "workout-help-" + request.id, store: store) }
        catch { self.error = error.localizedDescription; return }
        submitted = true
        typing = false
        dismiss()
    }
}

/// Keep delivery state close to the workout without opening a conversation over the next set.
struct WorkoutHelpStatus: View {
    @Environment(AppStore.self) private var store
    let workoutID: String
    let canOpen: Bool
    let live: Bool
    @State private var replyRoute: ReplyRoute?
    @State private var copiedCursor: Int?
    @State private var delayedCursor: Int?
    private var box: CollaborationInbox { store.inbox }

    var body: some View {
        let rows = box.replies(for: workoutID)
        Group {
            if store.isAccountLoggedIn {
                if let waiting = rows.first(where: \.waiting) ?? rows.first {
                    link(waiting)
                } else if live {
                    if let draft = box.pending.last(where: { $0.source == "workout_editor" && $0.context.workoutID == workoutID }) {
                        Label("等待同步 · " + draft.prompt, systemImage: "icloud.and.arrow.up")
                            .font(.subheadline).lineLimit(1).padding(10)
                            .foregroundStyle(BojiStyle.chalk)
                            .accessibilityIdentifier("workoutHelpPending")
                    } else if let row = box.lastRequest(for: workoutID) {
                        link(box.latest(row))
                    }
                }
            }
        }.sheet(item: $replyRoute) { route in
            if store.isAccountLoggedIn { ReplySheet(route: route) }
        }.onChange(of: store.credentials?.id) { _, _ in replyRoute = nil }
    }

    private func link(_ row: CollaborationItem) -> some View {
        let recipient = box.recipient(row.assignedActorID)
        let manual = row.status == "queued" && !box.caps.paused && recipient.map {
            $0.role != "worker" && (box.needsManualPickup($0) || delayedCursor == row.cursor)
        } == true
        let copied = copiedCursor == row.cursor
        let details = box.details[row.id]
        let current = details?.cursor == row.cursor ? details : nil
        let answer = current?.messages?.last
        let preview = switch row.status {
        case "awaiting_approval": canOpen ? (current?.proposal?.headline(in: store) ?? "正在核对训练进度") : "保存本组后核对调整"
        case "needs_input", "completed": answer?.body ?? row.title
        case "queued" where manual && copied: "请粘贴给 " + (recipient?.name ?? "Agent")
        case "queued": recipient.map { store.pickupLabel($0) } ?? "连接已失效"
        case "running": "可以继续练，回复保存在 Personal Agent"
        default: row.title
        }
        return HStack(spacing: 4) {
            let count = box.replies(for: workoutID).count
            Button {
                replyRoute = count > 1 ? ReplyRoute(workoutID: workoutID, dark: true) : ReplyRoute(requestID: row.id, dark: true)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: row.waiting ? "bubble.left.fill" : "bubble.left")
                    Text(answer?.kind == "completed" && row.status == "completed" ? "已回复" : row.state)
                        .fontWeight(.semibold).fixedSize(horizontal: true, vertical: false)
                    Text(count > 1 ? "本次训练有 \(count) 条回复待查看" : preview).lineLimit(row.status == "queued" ? 1 : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.subheadline)
                .foregroundStyle(row.waiting ? BojiStyle.signal : BojiStyle.chalk)
                .padding(.leading, 14).padding(.trailing, manual ? 4 : 14)
                .padding(.vertical, 6).frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(!canOpen)
            .accessibilityIdentifier("workoutHelpStatus_" + row.status)
            if manual, let recipient, let platform = box.externalDestination(recipient) {
                OpenAgentButton(provider: platform, dark: true).frame(maxWidth: 168).padding(.trailing, 8)
            } else if manual {
                Button {
                    row.copyPickupInstruction()
                    copiedCursor = row.cursor
                } label: {
                    Text(copied ? "已复制" : "复制指令")
                        .font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.iron)
                        .padding(.horizontal, 12).frame(minHeight: 34)
                        .background(BojiStyle.signal, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .padding(.trailing, 5)
                .buttonStyle(BojiPressStyle())
                .accessibilityIdentifier("workoutHelpPickup")
            }
        }
        .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 4)
        .task(id: row.cursor) {
            if row.status == "queued" {
                let remaining = max(0, min(15, 15 + dateFromISO(row.updatedAt).timeIntervalSinceNow))
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                delayedCursor = row.cursor
                return
            }
            // The list only carries the question. Fetch the answer for this workout alone.
            guard row.status == "completed", current == nil, let api = store.api else { return }
            try? await box.load(row.id, api: api)
        }
    }
}

extension TrainingSet {
    func replySummary(load: String?) -> String? {
        var parts: [String] = []
        if let weightKg { parts.append((load == "assisted" ? "辅助 " : load == "bodyweight" ? "+" : "") + weightKg.massText) }
        else if load == "bodyweight" && reps != nil { parts.append("自重") }
        if let reps { parts.append("\(reps) 次") }
        if let durationSeconds { parts.append("\(durationSeconds.short) 秒") }
        if let distanceKm { parts.append("\(distanceKm.short) km") }
        if let exertion { parts.append("力竭 \(exertion.short)/10") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

enum SetReplyMotion {
    static let threshold: CGFloat = 65
    static let reveal: CGFloat = 82
    static func distance(_ translation: CGSize) -> CGFloat {
        guard translation.width > abs(translation.height) * 1.6 else { return 0 }
        return min(reveal, translation.width)
    }
}

struct ReplyRowAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

struct SetReplyReveal: View {
    var body: some View {
        Label("问 AI", systemImage: "arrowshape.turn.up.left.fill")
            .font(.caption.bold()).foregroundStyle(BojiStyle.signal)
            .frame(width: SetReplyMotion.reveal, height: 38)
            .background(BojiStyle.signal.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

private struct SetQuote: View {
    let request: WorkoutHelpRequest
    var body: some View {
        HStack(spacing: 11) {
            Capsule().fill(BojiStyle.signal).frame(width: 3, height: 44)
            VStack(alignment: .leading, spacing: 5) {
                Text(request.focus).font(.headline).foregroundStyle(BojiStyle.chalk)
                Text(request.values + " · " + request.status).font(.subheadline).foregroundStyle(BojiStyle.ash)
            }
            Spacer(minLength: 0)
            ExerciseVisual(catalogID: request.catalogID, name: request.exerciseName)
                .frame(width: 46, height: 46).accessibilityHidden(true)
        }
        .padding(12).background(BojiStyle.iron, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine).accessibilityIdentifier("quotedTrainingSet")
    }
}

private struct SetQuestionPanel: View {
    let request: WorkoutHelpRequest
    let recipientName: String?
    let choose: (WorkoutHelpTopic) -> Void
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "sparkles").foregroundStyle(BojiStyle.signal)
                    Text(recipientName.map { "问 " + $0 } ?? "问 AI").font(.title3.bold()).lineLimit(2)
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark").font(.subheadline.bold())
                            .frame(width: 32, height: 32).background(BojiStyle.ironLine, in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("关闭").accessibilityIdentifier("cancelWorkoutHelp")
                }
                SetQuote(request: request)
                VStack(spacing: 0) {
                    choice(.weight, request.snapshot?.completed == true ? "下一组重量怎么调？" : "这组重量怎么选？")
                    Divider()
                    choice(.equipment, "器械被占，换个动作")
                    Divider()
                    choice(.shorten, "只剩 20 分钟，帮我调整")
                }
                Button { choose(.custom) } label: {
                    HStack {
                        Text("问问这一组…")
                        Spacer()
                        Image(systemName: "square.and.pencil")
                    }
                    .padding(.horizontal, 16).frame(minHeight: 48)
                    .foregroundStyle(BojiStyle.ash).background(BojiStyle.iron, in: Capsule())
                }.accessibilityIdentifier("workoutHelp_custom")
            }.padding(.horizontal, 20).padding(.top, 17).padding(.bottom, 12)
        }
        .foregroundStyle(BojiStyle.chalk).buttonStyle(.plain)
        .environment(\.colorScheme, .dark).presentationBackground(BojiStyle.plate)
    }

    private func choice(_ topic: WorkoutHelpTopic, _ title: String) -> some View {
        Button { choose(topic) } label: {
            HStack(spacing: 12) {
                Image(systemName: topic.icon).frame(width: 24).foregroundStyle(BojiStyle.ash)
                Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.right").font(.subheadline).foregroundStyle(BojiStyle.ash)
            }.frame(minHeight: 50).contentShape(Rectangle())
        }.accessibilityIdentifier("workoutHelp_" + topic.id)
    }
}

/// Animate a replica, never the bound workout or a real collaboration request.
struct SetReplyTutorial: View {
    let request: WorkoutHelpRequest
    let row: CGRect
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var step = 0
    @State private var distance: CGFloat = 0

    var body: some View {
        ZStack {
            if step > 0 {
                Color.black.opacity(step == 3 ? 0.5 : 0.36).allowsHitTesting(false)
                if step == 3 {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("已引用这一组", systemImage: "sparkles").font(.headline)
                        SetQuote(request: request)
                        Text("松手只打开提问框，确认后才会发送。").font(.subheadline)
                    }.foregroundStyle(BojiStyle.chalk).padding(18)
                        .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 22))
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(12)
                        .allowsHitTesting(false).accessibilityHidden(true)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                } else {
                    demoRow.allowsHitTesting(false).accessibilityHidden(true)
                        .position(x: row.midX, y: row.midY)
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("右滑这一组，问 AI").font(.subheadline.bold())
                                Text(step == 1 ? "从组号开始，往右滑动。" : "看到「松开提问」就松手。").font(.caption)
                            }
                            Spacer(minLength: 0)
                            Button("跳过引导", action: dismiss)
                                .font(.caption.weight(.medium)).frame(minHeight: 44)
                                .accessibilityIdentifier("skipSetReplyGuide")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .foregroundStyle(BojiStyle.ink)
                        .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 15))
                        .frame(width: row.width)
                        .offset(y: -row.height / 2 - 46)
                    }.position(x: row.midX, y: row.midY)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .task {
            do {
                try await Task.sleep(for: .milliseconds(300))
                step = 1
                try await Task.sleep(for: .milliseconds(900))
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.1)) { distance = SetReplyMotion.reveal }
                try await Task.sleep(for: .milliseconds(980))
                step = 2
                try await Task.sleep(for: .milliseconds(1300))
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { step = 3 }
                try await Task.sleep(for: .milliseconds(2300))
                dismiss()
            } catch { }
        }
    }

    private var demoRow: some View {
        ZStack(alignment: .leading) {
            BojiStyle.plate
            SetReplyReveal()
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(BojiStyle.signal)
                Text("第 \(request.setNumber) 组").font(.subheadline.bold()).fixedSize()
                Text(request.values).font(.caption).foregroundStyle(BojiStyle.ash).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(maxHeight: .infinity)
            .background(BojiStyle.plate).offset(x: distance)
            if step == 2 {
                Text("松开提问").font(.caption.bold()).foregroundStyle(BojiStyle.signal)
                    .padding(.horizontal, 7).frame(maxHeight: .infinity)
                    .background(BojiStyle.plate).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if !reduceMotion {
                Circle().fill(.white.opacity(0.78)).frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
                    .background(Circle().fill(.white.opacity(0.24)).padding(-6))
                    .offset(x: row.width * 0.25 + distance)
            }
        }
        .foregroundStyle(BojiStyle.chalk)
        .frame(width: row.width, height: row.height)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(BojiStyle.signal, lineWidth: 1.5))
    }
}
