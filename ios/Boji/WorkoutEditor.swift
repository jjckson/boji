import SwiftUI

/// Keep the once-per-second update independent of the workout, store and watch.
private struct WorkoutElapsedText: View {
    let started: Date
    let pause: WorkoutPauseReceipt?
    let timing: WorkoutSessionTiming?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func elapsed(at date: Date) -> String {
        sessionClock(pause?.elapsed(from: started, at: date) ?? max(0, date.timeIntervalSince(started)))
    }

    var body: some View {
        if let pausedAt = pause?.pausedAt {
            Text(elapsed(at: pausedAt)).font(.numeral(26)).foregroundStyle(BojiStyle.warn)
                .accessibilityIdentifier("workoutElapsed")
        } else {
            TimelineView(.periodic(from: started, by: 1)) { context in
                let end = timing.map { context.date >= $0.inactivityDeadline ? $0.lastInteractionAt : context.date } ?? context.date
                Text(elapsed(at: end)).font(.numeral(26)).foregroundStyle(BojiStyle.chalk)
                    .contentTransition(reduceMotion ? .identity : .numericText()).accessibilityIdentifier("workoutElapsed")
            }
        }
    }
}

struct WorkoutEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var workout: Workout
    @State private var recordID: String?
    @State private var watch = WatchWorkoutBridge.shared
    @State private var heartSummary: HealthBridge.HeartSummary?
    @State private var original: Data?
    @State private var persistedWorkout: Workout?
    @State private var timeWasAdjusted = false
    @State private var error: String?
    @State private var showArchive = false
    @State private var confirmRestart = false
    @State private var confirmDiscard = false
    @State private var pauseReceipt: WorkoutPauseReceipt?
    @State private var discussing = false
    @State private var helpRequest: WorkoutHelpRequest?
    @AppStorage("bojiSetReplyGuideSeen") private var replyGuideSeen = false
    @State private var guideTarget: WorkoutHelpRequest?
    @State private var showDetails = false
    @State private var confirmFinish = false
    @State private var finishing = false
    @State private var picker: ExercisePickerRequest?
    @State private var replacement: Exercise?
    @State private var celebration: SetCelebrationEvent?
    @State private var completionSummary: WorkoutCompletionSummary?
    @State private var showPlanUpdate = false
    @State private var expandedSetID: String?
    @State private var expandedExerciseID: String?
    @State private var laidOutExerciseIDs: Set<String> = []
    @State private var scrollTarget: String?
    @State private var initialReplacementOpened = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var rest: RestPeriod?
    @State private var restTrayExpanded = false
    @State private var restReveal = 0
    @State private var activeSet: ActiveSetRun?
    @State private var resolvingProposal = false
    @State private var manualEditSetIDs: Set<String> = []
    @State private var advanceTask: Task<Void, Never>?
    /// 打开训练页的时间：训练记录的日期可能是几天前创建的，计时不能从那时算起。
    @State private var openedAt = Date()
    @State private var restOver: RestOverEvent?
    @State private var editConfirmed = 0
    @State private var restEnded = 0
    private var initialReplacingIndex: Int?

    init(record: LocalRecord? = nil, replacingIndex: Int? = nil, initialExercise: Exercise? = nil, exerciseIndex: Int? = nil) {
        initialReplacingIndex = replacingIndex
        let persisted = record?.decoded(Workout.self)
        var initial = persisted ?? Workout()
        if record == nil, let initialExercise { initial.exercises = [initialExercise] }
        let focused = exerciseIndex.flatMap { index -> Exercise? in
            let linked = initial.exercises.filter { $0.sourceExerciseIndex == index }
            return linked.first { $0.sets.contains { !$0.completed && $0.skipped != true } } ?? linked.last ?? (initial.exercises.indices.contains(index) ? initial.exercises[index] : nil)
        }
        let focusedSet = focused?.sets.first { !$0.completed && $0.skipped != true }?.id ?? focused?.sets.first?.id
        _workout = State(initialValue: initial)
        _recordID = State(initialValue: record?.id); _original = State(initialValue: record?.payload)
        _persistedWorkout = State(initialValue: persisted)
        let pause = record.flatMap { record -> WorkoutPauseReceipt? in
            guard let epoch = initial.startedAt, !initial.sessionIsClosed else { return nil }
            return try? WorkoutCommandJournal.shared.pauseState(recordID: record.id, epoch: epoch)
        }
        _pauseReceipt = State(initialValue: pause)
        // Publish the saved countdown on the very first ActivityKit update.
        if let record, initial.startedAt != nil, !initial.sessionIsClosed, pause?.pausedAt == nil,
           let receipt = try? WorkoutCommandJournal.shared.rest(recordID: record.id) {
            _rest = State(initialValue: RestPeriod(receipt: receipt))
        }
        let sets = initial.exercises.lazy.flatMap(\.sets)
        let initialSet = focusedSet ?? sets.first { !$0.completed && $0.skipped != true }?.id ?? sets.first?.id
        _expandedSetID = State(initialValue: initialSet)
        let initialExerciseID = focused?.id ?? initial.exercises.first { exercise in exercise.sets.contains { $0.id == initialSet } }?.id
        _expandedExerciseID = State(initialValue: initialExerciseID)
        _scrollTarget = State(initialValue: initialSet)
    }
    private var expandedOwnerID: String? {
        guard let expandedSetID else { return nil }
        if let selected = workout.exercises.first(where: { $0.id == expandedExerciseID }), selected.sets.contains(where: { $0.id == expandedSetID }) { return selected.id }
        return workout.exercises.first { $0.sets.contains { $0.id == expandedSetID } }?.id
    }
    private var expandedCardAnchor: String? {
        guard let owner = expandedOwnerID, let expandedSetID else { return nil }
        return trainingSetAnchor(exerciseID: owner, setID: expandedSetID)
    }
    private func expansion(for exerciseID: String) -> Binding<String?> {
        Binding(get: { expandedOwnerID == exerciseID ? expandedSetID : nil }, set: { value in
            expandedExerciseID = value == nil ? nil : exerciseID
            expandedSetID = value
        })
    }
    private func scrollAnchor(for target: String) -> String {
        if target == expandedSetID, let expandedCardAnchor { return expandedCardAnchor }
        if let owner = workout.exercises.first(where: { $0.sets.contains { $0.id == target } }) { return trainingSetAnchor(exerciseID: owner.id, setID: target) }
        return target
    }
    var body: some View {
        ScrollViewReader { proxy in
            observedWorkout
                .overlayPreferenceValue(ReplyRowAnchor.self) { anchor in
                    if let anchor, let target = guideTarget, let rest, rest.counting, rest.setID == target.context.setID,
                       sessionHasStarted, !isPaused, !restTrayExpanded, activeSet == nil,
                       scenePhase == .active, celebration == nil, helpRequest == nil, !replyGuideSeen {
                        GeometryReader { proxy in
                            let rect = proxy[anchor]
                            if rect.minY >= 100 && rect.maxY <= proxy.size.height - 30 {
                                SetReplyTutorial(request: target, row: rect) {
                                    replyGuideSeen = true
                                    guideTarget = nil
                                }
                                .id(target.id)
                            }
                        }
                    }
                }
                .onChange(of: expandedCardAnchor) { _, anchor in scrollTarget = anchor }
                .sheet(item: $helpRequest) { request in
                    WorkoutHelpSheet(request: request, store: store)
                }
                .onChange(of: restReveal) { _, _ in
                    guard let anchor = expandedCardAnchor, inlineRestOwner != nil else { return }
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { proxy.scrollTo(anchor, anchor: .center) }
                }
                .task(id: scrollTarget) { await revealTarget(in: proxy) }
                .onAppear {
                    syncWithLatestRecordIfClean()
                    guard !initialReplacementOpened, let index = initialReplacingIndex else { return }
                    initialReplacementOpened = true
                    replacement = workout.exercises.first { $0.sourceExerciseIndex == index && $0.sets.contains { !$0.completed && $0.skipped != true } }
                        ?? (workout.exercises.indices.contains(index) ? workout.exercises[index] : nil)
                }
                .onChange(of: store.record(recordID ?? "")?.payload) { _, _ in
                    syncWithLatestRecordIfClean()
                }
                .onChange(of: store.lastSync) { _, _ in
                    syncWithLatestRecordIfClean()
                }
                .ironCanvas()
                .preference(key: GymSurfacePreference.self, value: true)
        }
    }
    private var presentedWorkout: some View {
        let proposal = pendingAgentProposal
        return workoutScroll
            .safeAreaInset(edge: .top, spacing: 0) {
                agentProposalBanner(proposal)
                if let recordID {
                    WorkoutHelpStatus(workoutID: recordID, canOpen: unchanged, live: sessionHasStarted)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Keep controls reachable if the user collapses the set or edits a different record.
                if inlineRestOwner == nil, restTrayExpanded || (rest?.counting == true && expandedSetID == nil) {
                    restControls?.padding(.horizontal, 12).padding(.bottom, 6)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.74), value: rest != nil)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: proposal != nil)
            .navigationTitle("训练").navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true).scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(true)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { saveAndClose() } label: { Label("返回", systemImage: "chevron.left") }
                        .accessibilityLabel(recordID == nil && !hasActualInput ? "返回" : "保存并返回").accessibilityIdentifier("saveWorkout")
                    if sessionHasStarted {
                        Button { askDuringWorkout() } label: {
                            Image(systemName: "questionmark.bubble").frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("训练求助")
                        .accessibilityIdentifier("askDuringWorkout")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    finishButton
                    Menu {
                        if sessionHasStarted {
                            Button(isPaused ? "继续训练" : "暂停训练", systemImage: isPaused ? "play.fill" : "pause.fill") { togglePause() }
                                .accessibilityIdentifier("toggleWorkoutPauseMenu")
                            Button("暂停并退出", systemImage: "rectangle.portrait.and.arrow.right") { pauseAndExit() }
                                .accessibilityIdentifier("pauseAndExitWorkout")
                            Button("重新开始本次训练", systemImage: "arrow.counterclockwise") { confirmRestart = true }
                                .accessibilityIdentifier("restartWorkout")
                        }
                        if !workout.sessionIsClosed {
                            Button(sessionHasStarted ? "放弃训练" : "放弃并返回", systemImage: "trash", role: .destructive) { confirmDiscard = true }
                                .accessibilityIdentifier("discardWorkout")
                        }
                        if store.inbox.ready && recordID != nil {
                            Button("与 Agent 协作", systemImage: "bubble.left.and.text.bubble.right") {
                                do { if !unchanged { try persist(touching: false) }; discussing = true }
                                catch { self.error = error.localizedDescription }
                            }.accessibilityIdentifier("collaborationWorkout")
                        }
                        Button("训练信息", systemImage: "info.circle") { showDetails = true }
                        if workout.exercises.contains(where: { $0.replacesExerciseID != nil }), workout.planID != nil {
                            Button("以后也这样练", systemImage: "calendar.badge.checkmark") {
                                do { try persist(); showPlanUpdate = true } catch { self.error = error.localizedDescription }
                            }.accessibilityIdentifier("rememberWorkoutChanges")
                        }
                        if let planID = workout.planID, store.record(planID) != nil { NavigationLink("来源计划") { TrainingPlanView(recordID: planID) } }
                        if let id = recordID {
                            NavigationLink("修改历史") { HistoryView(recordID: id) }
                            Button("归档训练", role: .destructive) { showArchive = true }
                        }
                    } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("更多训练选项").accessibilityIdentifier("workoutOptions")
                }
                ToolbarItem(placement: .principal) {
                    if let rest { RestChip(period: rest) { setRestTrayExpanded(true); restReveal &+= 1 } }
                    else { Text("训练").font(.headline).foregroundStyle(BojiStyle.chalk) }
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成输入") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) } }
            }
            .sheet(isPresented: $discussing) {
                let ex = workout.exercises.first { $0.id == expandedExerciseID || $0.sets.contains { $0.id == expandedSetID } }
                let set = ex?.sets.first { $0.id == expandedSetID }
                CollaborationSheet(source: workout.sessionIsClosed ? "review" : "workout_editor",
                    context: .init(workoutID: recordID, exerciseID: ex?.id, setID: set?.id), proposal: !workout.sessionIsClosed)
            }
            .sheet(isPresented: $showDetails) {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 16) {
                            BojiSectionCard(title: "训练信息") {
                                VStack(alignment: .leading, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("训练名称").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                                        TextField("训练名称", text: $workout.title)
                                            .bojiInputField()
                                            .accessibilityIdentifier("workoutTitle")
                                    }
                                    DatePicker("训练时间", selection: Binding(get: { dateFromISO(workout.occurredAt) }, set: { workout.occurredAt = isoDate($0); timeWasAdjusted = true }))
                                        .font(BojiType.body)
                                        .padding(.vertical, 4)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("训练备注").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                                        TextField("写下今天的体感、调整或提醒", text: $workout.notes, axis: .vertical)
                                            .lineLimit(2...6)
                                            .bojiInputField()
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .pageCanvas()
                    .navigationTitle("训练信息")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showDetails = false } } }
                }.paperSheet()
            }
            .sheet(item: $picker) { request in
                NavigationStack {
                    if request.photo {
                        EquipmentPhotoPicker(onSelect: choose, startWithCamera: true)
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { picker = nil } } }
                    } else { ExercisePicker(onSelect: choose) }
                }.paperSheet()
            }
            .sheet(item: $replacement) { exercise in
                NavigationStack {
                    ExerciseReplacementPicker(exercise: exercise, excluded: Set(workout.exercises.filter { $0.id != exercise.id }.compactMap(\.catalogID))) { chosen, reason in
                        syncWithLatestRecordIfClean()
                        let before = workout
                        do {
                            let nextID = try workout.replaceExercise(id: exercise.id, with: chosen, reason: reason)
                            try persist()
                            if let activeID = activeSet?.setID, !workout.exercises.flatMap(\.sets).contains(where: { $0.id == activeID && !$0.completed && $0.skipped != true }) {
                                activeSet = nil
                            }
                            expandedSetID = workout.exercises.first { $0.id == nextID }?.sets.first?.id
                            scrollTarget = expandedSetID ?? nextID
                        } catch { workout = before; self.error = error.localizedDescription }
                    }
                }.paperSheet()
            }
            .sheet(isPresented: $showPlanUpdate) { NavigationStack { RememberWorkoutChanges(workout: workout) }.paperSheet() }
            .sheet(item: $completionSummary, onDismiss: { dismiss() }) { summary in
                WorkoutCompletionSummaryView(summary: summary, heartSummary: $heartSummary)
                    .interactiveDismissDisabled(false)
            }
            .alert("未能保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                if proposal != nil {
                    Button("同意 Agent 修改并同步") {
                        error = nil
                        resolveAgentProposal(accept: true)
                    }.accessibilityIdentifier("acceptAgentChangeFromAlert")
                }
                if hasRemoteUpdate {
                    Button("加载最新内容") {
                        error = nil
                        syncWithLatestRecordIfClean(force: true)
                    }.accessibilityIdentifier("reloadLatestWorkout")
                }
                if let recordID, (try? WorkoutCommandJournal.shared.pending(recordID: recordID).isEmpty) == false {
                    Button("重试记录") { error = nil; completeFromLiveActivity() }.accessibilityIdentifier("retryLiveCompletion")
                }
                Button("知道了", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
            .alert("结束这次训练？", isPresented: $confirmFinish) {
                Button("继续训练", role: .cancel) {}.accessibilityIdentifier("cancelFinishWorkout")
                Button("确认结束") { finishWorkout() }.accessibilityIdentifier("confirmFinishWorkout")
            } message: {
                Text("还有 \(workout.exercises.flatMap(\.sets).filter { !$0.completed && $0.skipped != true }.count) 组未完成。已有记录会保留，未完成的组不会标记为完成。")
            }
            .alert("归档这次训练？", isPresented: $showArchive) {
                Button("取消", role: .cancel) {}
                Button("归档", role: .destructive, action: discardWorkout)
            } message: {
                Text("内容仍可在修改历史中查看。")
            }
            .alert("重新开始本次训练？", isPresented: $confirmRestart) {
                Button("取消", role: .cancel) {}
                Button("重新开始", role: .destructive, action: restartWorkout).accessibilityIdentifier("confirmRestartWorkout")
            } message: {
                Text("当前已记录的 \(workout.completedSets) 组和计时会清空，回到第 1 组待命态重新开始。")
            }
            .alert("放弃本次训练？", isPresented: $confirmDiscard) {
                Button("取消", role: .cancel) {}
                Button("放弃训练", role: .destructive, action: discardWorkout).accessibilityIdentifier("confirmDiscardWorkout")
            } message: {
                Text(recordID == nil ? "这次训练尚未保存。" : "这条训练会归档，可在修改历史中查看。")
            }
    }
    private var workoutWithFeedback: some View {
        presentedWorkout
            .overlay(alignment: .top) { if let celebration { SetCelebration(event: celebration).id(celebration.id) } }
            .sensoryFeedback(.success, trigger: celebration?.id) { _, id in !reduceMotion && id != nil }
            .task(id: celebration?.id) {
                guard let celebration else { return }
                do {
                    let start = ContinuousClock.now
                    if celebration.kind == .exerciseComplete && !reduceMotion {
                        try await Task.sleep(for: .milliseconds(160))
                        BojiHaptics.success()
                    }
                    try await Task.sleep(until: start.advanced(by: celebration.duration), clock: .continuous)
                    self.celebration = nil
                    prepareReplyGuide()
                } catch { }
            }
            .task(id: rest) {
                guard let rest else { return }
                if rest.reached {
                    // 一直没开始下一组（例如中途离开）：超过建议时间 15 分钟后收起计时。
                    do { try await Task.sleep(for: .seconds(max(0, 15 * 60 - rest.overtime(at: Date())))) } catch { return }
                    if self.rest?.setID == rest.setID { self.rest = nil }
                    return
                }
                do { try await Task.sleep(for: .seconds(max(0, rest.endsAt.timeIntervalSinceNow))) } catch { return }
                guard self.rest?.id == rest.id, self.rest?.reached == false else { return }
                // 建议时间到：轻触感 + 顶部提示，计时继续正数，不催促；完成下一组或点「结束休息」时才结束。
                self.rest?.reached = true; announceRestEnd()
            }
            .overlay(alignment: .top) {
                if let restOver {
                    RestOverBanner(event: restOver) { self.restOver = nil; scrollTarget = expandedSetID }
                        .id(restOver.id).transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: restOver?.id)
            .task(id: restOver?.id) {
                guard restOver != nil else { return }
                do { try await Task.sleep(for: .seconds(4)); restOver = nil } catch { }
            }
            .sensoryFeedback(.success, trigger: editConfirmed)
            .sensoryFeedback(.impact(weight: .medium), trigger: restEnded) { _, _ in !reduceMotion }
    }
    private var observedWorkout: some View {
        let activity = liveActivityState
        let watchUpdate = watchContext
        return workoutWithFeedback
            .task(id: activity) { await WorkoutLiveActivity.sync(title: workout.title, state: activity, recordID: recordID) }
            .task(id: watchUpdate) {
                if let context = watchUpdate {
                    if watch.context?.recordID == context.recordID { await watch.updateContext(context) }
                    else { await watch.start(context) }
                }
            }
            .task(id: workout.sessionIsClosed ? recordID : nil) { await refreshHeartSummary() }
            .onReceive(NotificationCenter.default.publisher(for: .bojiWatchWorkoutSaved)) { _ in Task { await refreshHeartSummary() } }
            .onAppear {
                registerCommandHandler()
                if let recordID, !unchanged { store.inbox.dirtyWorkouts.insert(recordID) }
                if let recordID, activeSet == nil, !isPaused, let restored = store.inbox.activeRun(recordID, in: workout) {
                    activeSet = restored
                    expandedSetID = restored.setID
                }
            }
            .onChange(of: activeSet) { _, value in
                if let recordID {
                    store.inbox.trackSet(recordID, run: value, epoch: workout.startedAt, version: store.record(recordID)?.serverVersion ?? 0)
                }
            }
            .onChange(of: unchanged, initial: true) { _, clean in
                guard let recordID else { return }
                if clean { store.inbox.dirtyWorkouts.remove(recordID) }
                else { store.inbox.dirtyWorkouts.insert(recordID) }
            }
            .onChange(of: recordID) { _, _ in registerCommandHandler() }
            .task(id: recordID) {
                guard let recordID else { return }
                // Let the destination render before opening the command journal.
                do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
                guard !Task.isCancelled, store.workoutCommandHandler?.id == recordID else { return }
                UserDefaults.standard.set(recordID, forKey: "bojiLastOpenedWorkout")
                store.processWorkoutCommands()
                finishIfInactive(at: Date())
                applyPendingRestChange()
                applyPendingFinishRequest()
            }
            .onDisappear {
                advanceTask?.cancel()
                if let recordID { store.inbox.dirtyWorkouts.remove(recordID) }
                if store.workoutCommandHandler?.id == recordID { store.workoutCommandHandler = nil }
                if store.workoutInactivityHandler?.id == recordID { store.workoutInactivityHandler = nil }
                // A pushed screen or back navigation does not end a running workout.
                // Finish, discard, restart and inactivity close their own live activities.
            }
            .onChange(of: rest) { _, value in
                guard let recordID else { return }
                do { try WorkoutCommandJournal.shared.setRest(value?.receipt(recordID: recordID), recordID: recordID) }
                catch { self.error = "训练记录已保留，休息状态未能保存：" + error.localizedDescription }
            }
            .onChange(of: rest?.id) { _, _ in
                restTrayExpanded = false
                guideTarget = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                if restTrayExpanded { setRestTrayExpanded(false, feedback: false) }
            }
            .onChange(of: workout.exercises) { _, exercises in
                guard let originalExercises = persistedWorkout?.exercises else { return }
                if exercises != originalExercises { touchWorkout() }
            }
            .onChange(of: workout.startedAt) { _, _ in reloadPauseState() }
            .task(id: inactivityDeadline) {
                guard let deadline = inactivityDeadline else { return }
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
                finishIfInactive(at: Date())
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    syncWithLatestRecordIfClean()
                    store.processWorkoutCommands(); finishIfInactive(at: Date()); applyPendingRestChange(); applyPendingFinishRequest()
                    Task {
                        let current = WorkoutLiveActivity.current
                        if let state = liveActivityState, let recordID,
                           current == nil || current?.attributes.recordID == recordID {
                            await WorkoutLiveActivity.sync(title: workout.title, state: state, recordID: recordID)
                        }
                        await refreshHeartSummary()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bojiRestChanged)) { _ in applyPendingRestChange() }
            .onReceive(NotificationCenter.default.publisher(for: .bojiPauseChanged)) { _ in
                reloadPauseState()
                if isPaused { rest = nil; restOver = nil; activeSet = nil }
                else { applyPendingRestChange() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bojiFinishWorkout)) { _ in
                applyPendingFinishRequest()
            }
    }
    private var workoutScroll: some View {
        let owner = inlineRestOwner
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) {
                        Text(workout.title).font(.title3.bold()).foregroundStyle(BojiStyle.chalk).lineLimit(1).accessibilityIdentifier("workoutSummary")
                        if workout.endedAt != nil || (workout.status == "completed" && workout.startedAt == nil) { LabelPill(text: "已结束", color: BojiStyle.ash) }
                        Spacer(minLength: 6)
                        HStack(alignment: .lastTextBaseline, spacing: 3) {
                            Text("\(workout.completedSets)").font(.numeral(28)).foregroundStyle(BojiStyle.chalk)
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .animation(reduceMotion ? nil : BojiMotion.morph, value: workout.completedSets)
                            Text("/ \(workout.totalSets) 组").font(.caption.weight(.medium)).foregroundStyle(BojiStyle.ash)
                        }.accessibilityElement(children: .combine)
                    }
                    Text(dateFromISO(workout.occurredAt).formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(BojiStyle.ash).accessibilityIdentifier("workoutTimeSummary")
                    SetTicks(completed: workout.completedSets, total: workout.totalSets, done: BojiStyle.chalk, empty: BojiStyle.ironLine)
                    sessionBar
                    if workout.endedAt == nil, workout.status != "completed" {
                        HStack(spacing: 8) {
                            let report = watch.report?.recordID == recordID ? watch.report : nil
                            VStack(alignment: .leading, spacing: 1) {
                                Label(report?.detail ?? (workout.startedAt == nil ? "连接手表时会同时开始训练计时" : "连接手表查看实时心率"), systemImage: "applewatch")
                                    .font(.caption2).foregroundStyle(BojiStyle.ash).lineLimit(2).accessibilityIdentifier("watchConnectionStatus")
                                if let at = report?.sampleAt {
                                    Text("心率更新 " + at.formatted(date: .omitted, time: .standard))
                                        .font(.caption2).foregroundStyle(BojiStyle.ash)
                                }
                            }
                            Spacer(minLength: 4)
                            if report?.state != "collecting" && report?.state != "connecting" && report?.state != "waiting" {
                                Button { Task {
                                    if workout.startedAt == nil { startWorkout() }
                                    if let context = watchContext { await watch.retry(context) }
                                } } label: {
                                    Label(workout.startedAt == nil ? "连接手表" : (report?.canRetry == true ? "重试" : "连接手表"), systemImage: "arrow.clockwise")
                                        .font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.chalk)
                                        .padding(.horizontal, 10).frame(minHeight: 32)
                                        .overlay { RoundedRectangle(cornerRadius: 9).stroke(BojiStyle.ironLine, lineWidth: 1) }
                                        .contentShape(Rectangle())
                                }.buttonStyle(BojiPressStyle())
                                    .accessibilityLabel(workout.startedAt == nil ? "开始并连接手表" : report?.canRetry == true ? "重试连接手表" : "连接手表")
                                    .accessibilityIdentifier("retryWatchConnection")
                            }
                        }
                    }
                    if workout.endedAt != nil || (workout.status == "completed" && workout.startedAt == nil), let summary = heartSummary {
                        HStack(spacing: 12) {
                            Label("平均 \(summary.average)", systemImage: "heart.fill")
                            Text("最高 \(summary.maximum) 次/分")
                            Spacer()
                            Text("Apple 健康").font(.caption2)
                        }.font(.numeral(17)).foregroundStyle(BojiStyle.ash).accessibilityIdentifier("workoutHeartSummary")
                    }
                }.padding(.top, 2)
                if workout.exercises.isEmpty {
                    Text("先添加今天的第一个动作。按部位选择，也可以拍器械上的名称。").font(.subheadline).foregroundStyle(BojiStyle.ash)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 18))
                }
                ForEach($workout.exercises) { $exercise in
                    let exerciseIndex = workout.exercises.firstIndex(where: { $0.id == exercise.id }) ?? 0
                    ExerciseTrainingCard(exercise: $exercise, expandedSetID: expansion(for: exercise.id),
                        activeSet: activeSet, manualEditSetIDs: manualEditSetIDs,
                        restControls: owner == exercise.id ? restControls : nil, allowsTiming: !workout.sessionIsClosed,
                        canMoveUp: exerciseIndex > 0, canMoveDown: exerciseIndex < workout.exercises.count - 1,
                        onMoveUp: { moveExercise(id: exercise.id, offset: -1) },
                        onMoveDown: { moveExercise(id: exercise.id, offset: 1) },
                        onQuickEdit: enableManualEdit,
                        onReplace: {
                            syncWithLatestRecordIfClean()
                            replacement = workout.exercises.first { $0.id == exercise.id } ?? exercise
                        }, onRemove: { deleteExercise(exercise.id) },
                        onAddSet: { addSet(exerciseID: exercise.id) }, onRemoveLastSet: { removeLastSet(exerciseID: exercise.id) },
                        onDeleteSet: { [id = exercise.id] key in removeSet(exerciseID: id, setID: key) },
                        onAskSet: sessionHasStarted ? { [id = exercise.id] key in
                            askDuringWorkout(exerciseID: id, setID: key)
                        } : nil,
                        guideSetID: guideTarget?.context.exerciseID == exercise.id ? guideTarget?.context.setID : nil,
                        onCompleted: { completed(exerciseID: exercise.id, before: $0) },
                        onStartSet: { startSet(exerciseID: exercise.id, setID: $0) },
                        onStopSet: { stopActiveSet() },
                        onInteraction: { touchWorkout() },
                        onConfirmEdit: { confirmEdit(setID: $0) })
                        .id(exercise.id)
                        .onAppear { laidOutExerciseIDs.insert(exercise.id) }
                        .onDisappear { laidOutExerciseIDs.remove(exercise.id) }
                }
                if !workout.sessionIsClosed && allSetsComplete {
                    BojiSlideToConfirm(
                        title: "全部完成 · 滑动结束训练",
                        confirmedTitle: "训练达成",
                        icon: "flag.checkered",
                        darkSurface: true,
                        onConfirm: requestFinish
                    )
                    .disabled(finishing)
                    .accessibilityIdentifier("finishCompletedWorkout")
                }
                HStack(spacing: 8) {
                    Button { picker = ExercisePickerRequest() } label: {
                        Label("添加动作", systemImage: "plus").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 42)
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(BojiStyle.chalk.opacity(0.75), lineWidth: 1) }
                            .contentShape(Rectangle())
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("addExercise")
                    Button { picker = ExercisePickerRequest(photo: true) } label: {
                        Label("拍器械名称", systemImage: "camera").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 42)
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(BojiStyle.chalk.opacity(0.75), lineWidth: 1) }
                            .contentShape(Rectangle())
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("addExerciseFromPhoto")
                }.foregroundStyle(BojiStyle.chalk)
                ErrorNotice(message: error)
            }.padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 28)
        }
    }
    private func revealTarget(in proxy: ScrollViewProxy) async {
        guard let target = scrollTarget else { return }
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        guard !Task.isCancelled, scrollTarget == target else { return }
        let anchor = scrollAnchor(for: target)
        if let owner = workout.exercises.first(where: { exercise in
            exercise.sets.contains { trainingSetAnchor(exerciseID: exercise.id, setID: $0.id) == anchor }
        }), !laidOutExerciseIDs.contains(owner.id) {
            // Mount the lazy exercise before asking for a set row inside it.
            proxy.scrollTo(owner.id, anchor: .center)
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            guard !Task.isCancelled, scrollTarget == target else { return }
        }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { proxy.scrollTo(anchor, anchor: .center) }
    }
    @ViewBuilder private func agentProposalBanner(_ proposal: PendingProposalPresentation?) -> some View {
        if let proposal {
            AgentChangeProposalCard(
                actorName: proposal.actorName,
                lines: proposal.lines,
                isConflict: proposal.isConflict,
                busy: resolvingProposal,
                onAccept: { resolveAgentProposal(accept: true) },
                onReject: { resolveAgentProposal(accept: false) }
            )
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 6)
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
        }
    }
    private var inlineRestOwner: String? {
        guard let rest, rest.counting || restTrayExpanded,
              let id = expandedSetID, let owner = expandedOwnerID,
              let exercise = workout.exercises.first(where: { $0.id == owner }),
              let set = exercise.sets.first(where: { $0.id == id }),
              !set.completed, set.skipped != true else { return nil }
        return owner
    }
    private var restControls: RestTrayView? {
        guard let rest else { return nil }
        return RestTrayView(period: rest, expanded: restTrayExpanded, onExpanded: { setRestTrayExpanded($0) },
            heartRate: { watch.report?.state == "collecting" ? watch.rate(for: recordID, now: $0) : nil },
            onAdd: { adjustRest(by: 30) }, onSubtract: { adjustRest(by: -30) }, onSkip: skipRest,
            onPreset: useRestPreset)
    }
    /// 灵动岛与锁屏显示的内容；未开始、已结束或还没有组时不显示。
    private var liveActivityState: WorkoutLiveActivity.State? {
        // 计时进行中就显示（做完全部组也一样，直到点「结束训练」）。
        let started = workout.startedAt.map(dateFromISO)
        let running = started.map { workout.endedAt == nil && (isPaused || elapsedWorkout(from: $0, at: .now) < 12 * 3600) }
            ?? (workout.status == "in_progress" && workout.completedSets > 0)
        guard recordID != nil, running, workout.status != "planned", workout.totalSets > 0 else { return nil }
        let focus = focusSet()
        let current = focus.map { workout.exercises[$0.exercise] } ?? workout.exercises.last
        var detail = "全部完成，记得结束训练"
        if let focus, let current {
            detail = liveActivitySetDetail(exercise: current, setIndex: focus.set)
        }
        let timing = sessionTiming
        return .init(exercise: current?.name ?? workout.title, detail: detail, completedSets: workout.completedSets, totalSets: workout.totalSets,
                     startedAt: sessionStart, restEndsAt: rest?.counting == true ? rest?.endsAt : nil, restTotal: rest?.counting == true ? rest?.total ?? 0 : 0, nextSetNumber: focus.map { $0.set + 1 },
                     nextExerciseID: current?.id, nextSetID: focus.map { workout.exercises[$0.exercise].sets[$0.set].id },
                     completionEpoch: workout.startedAt ?? "", restID: rest?.id, restBetweenExercises: rest?.betweenExercises,
                     lastInteractionAt: timing?.lastInteractionAt, inactivityDeadline: sessionHasStarted && !isPaused ? timing?.inactivityDeadline : nil,
                     heartRate: watch.context?.recordID == recordID ? watch.activityHeartRate : nil,
                     heartRateAt: watch.context?.recordID == recordID ? watch.activityHeartRateAt : nil,
                     pausedElapsed: matchingPause?.pausedAt.map { elapsedWorkout(from: sessionStart, at: $0) })
    }
    private var watchContext: WatchWorkoutContext? {
        guard let recordID, let started = workout.startedAt.map(dateFromISO), workout.endedAt == nil else { return nil }
        let focus = focusSet()
        return WatchWorkoutContext(recordID: recordID, exercise: focus.map { workout.exercises[$0.exercise].name } ?? workout.title,
                                   setNumber: focus.map { $0.set + 1 }, restEndsAt: rest?.counting == true ? rest?.endsAt : nil, startedAt: started,
                                   title: workout.title, completedSets: workout.completedSets, totalSets: workout.totalSets)
    }
    private func refreshHeartSummary() async {
        guard workout.endedAt != nil || (workout.status == "completed" && workout.startedAt == nil), let id = recordID else { return }
        heartSummary = await HealthBridge.shared.heartSummary(recordID: id)
    }
    /// 这次训练从什么时候开始计时：训练记录的时间在最近 6 小时内才用它（含手动调整），
    /// 否则用今天最早完成一组的时间，再否则用打开训练页的时间。
    private var sessionStart: Date {
        if let started = workout.startedAt.map(dateFromISO), started != .distantPast, started <= Date() { return started }
        let window: TimeInterval = 6 * 3600
        let recorded = dateFromISO(workout.occurredAt)
        if workout.status != "planned", Date().timeIntervalSince(recorded) < window, recorded <= Date() { return recorded }
        let firstSet = workout.exercises.flatMap(\.sets).compactMap { $0.firstCompletedAt.map(dateFromISO) }
            .filter { Date().timeIntervalSince($0) < window && $0 <= Date() }.min()
        return min(firstSet ?? openedAt, openedAt)
    }
    /// 当前要做的组：展开中的未完成组，否则按训练顺序第一组未完成组。
    private func focusSet(preferExpanded: Bool = true) -> (exercise: Int, set: Int)? {
        workout.pendingFocus(preferredSetID: preferExpanded ? expandedSetID : nil)
    }
    /// 做完或改完一组之后该去哪一组：本动作中这组之后的未完成组，其次本动作更早的未完成组（例如新加的组），
    /// 再其次后面动作的未完成组，最后是整次训练里任何未完成组。
    private func nextFocus(after setID: String) -> String? {
        workout.nextPendingSet(after: setID).map { workout.exercises[$0.exercise].sets[$0.set].id }
    }
    private func registerCommandHandler() {
        guard let recordID else { return }
        store.workoutCommandHandler = (recordID, { completeFromLiveActivity() })
        store.workoutInactivityHandler = (recordID, { finishIfInactive(at: $0) })
    }
    private var sessionTiming: WorkoutSessionTiming? { workout.sessionTiming() }
    private var sessionHasStarted: Bool { workout.startedAt != nil && !workout.sessionIsClosed }
    private var matchingPause: WorkoutPauseReceipt? { pauseReceipt?.epoch == workout.startedAt ? pauseReceipt : nil }
    private var isPaused: Bool { sessionHasStarted && matchingPause?.pausedAt != nil }
    private var inactivityDeadline: Date? { sessionHasStarted && !isPaused ? sessionTiming?.inactivityDeadline : nil }
    private func elapsedWorkout(from start: Date, at now: Date) -> TimeInterval {
        matchingPause?.elapsed(from: start, at: now) ?? max(0, now.timeIntervalSince(start))
    }
    private func reloadPauseState() {
        guard let recordID, let epoch = workout.startedAt, !workout.sessionIsClosed else { pauseReceipt = nil; return }
        do { pauseReceipt = try WorkoutCommandJournal.shared.pauseState(recordID: recordID, epoch: epoch) }
        catch { self.error = "未能读取本机暂停状态：" + error.localizedDescription; return }
        // A lock-screen pause can arrive while the editor is suspended.
        guard let pausedAt = matchingPause?.pausedAt,
              let stamp = workout.runningSet?.setStartedAt, dateFromISO(stamp) <= pausedAt else { return }
        let before = workout
        workout.clearSetTimer(force: true)
        do { try persist(touching: false); activeSet = nil }
        catch { workout = before; self.error = error.localizedDescription }
    }
    private func touchWorkout(at date: Date = Date()) {
        guard !isPaused, workout.endedAt == nil, workout.status != "planned", workout.startedAt != nil else { return }
        workout.recordInteraction(at: date)
        guard let recordID else { return }
        do { try WorkoutCommandJournal.shared.touch(recordID: recordID, epoch: workout.startedAt ?? "", at: date) }
        catch { self.error = "最后操作时间未能保存：" + error.localizedDescription }
    }
    private func finishIfInactive(at now: Date) {
        guard let recordID, workout.endedAt == nil else { return }
        do {
            let journal = WorkoutCommandJournal.shared, epoch = workout.startedAt ?? ""
            let pause = try journal.pauseState(recordID: recordID, epoch: epoch)
            let last = try journal.interaction(recordID: recordID, epoch: epoch)
            guard let closed = workout.finishedAtLastInteraction(now: now, localInteraction: last,
                                                               onlyIfInactive: true, pause: pause) else { return }
            let before = workout
            workout = closed
            do { try persist(touching: false) } catch { workout = before; throw error }
            rest = nil; restOver = nil; celebration = nil; activeSet = nil
            store.didFinishWorkout(closed, recordID: recordID)
        } catch { self.error = "未能自动结束训练，当前输入已保留：" + error.localizedDescription }
    }
    private func applyPendingFinishRequest() {
        guard let recordID, let epoch = workout.startedAt, !workout.sessionIsClosed, !finishing else { return }
        if (try? WorkoutCommandJournal.shared.consumeFinishRequest(recordID: recordID, epoch: epoch)) == true {
            finishWorkout()
        }
    }
    private func applyPendingRestChange() {
        reloadPauseState()
        guard let recordID, !isPaused else { return }
        do {
            if let local = try WorkoutCommandJournal.shared.interaction(recordID: recordID, epoch: workout.startedAt ?? ""), local <= Date() {
                workout.recordInteraction(at: local)
            }
            let restored = try WorkoutCommandJournal.shared.rest(recordID: recordID).map(RestPeriod.init(receipt:))
            let reachedNow = rest?.id == restored?.id && rest?.counting == true && restored?.reached == true
            rest = restored
            if reachedNow { announceRestEnd() }
        }
        catch { self.error = error.localizedDescription }
    }
    private var hasRemoteUpdate: Bool {
        guard let recordID, let latest = store.record(recordID), !latest.archived, let original else { return false }
        guard latest.payload != original else { return false }
        // Preserve unknown fields when checking a remote edit, even if the typed workout matches.
        return latest.decoded(JSONValue.self) != (try? JSONDecoder().decode(JSONValue.self, from: original))
    }
    private struct PendingProposalPresentation {
        var serverProposal: WorkoutProposal?
        var actorName: String
        var remote: Workout
        var lines: [String]
        var isConflict: Bool
    }
    /// 当前训练记录存在待用户确认的 Agent 修改提案、409 冲突或有未保存草稿时的服务端更新。
    private var pendingAgentProposal: PendingProposalPresentation? {
        guard let recordID, let latest = store.record(recordID), !latest.archived else { return nil }
        if let proposal = store.workoutProposals.first(where: { $0.recordID == recordID && $0.status == "pending" }),
           let remote = proposal.decodedWorkout {
            let summaryLines = [unchanged ? proposal.headline(in: store) : "保存本组后核对调整"]
            return PendingProposalPresentation(
                serverProposal: proposal,
                actorName: proposal.actorName,
                remote: remote,
                lines: Array(summaryLines.prefix(3)),
                isConflict: false
            )
        }
        if let bytes = latest.conflict,
           let envelope = try? JSONDecoder().decode(RecordEnvelope.self, from: bytes),
           let data = try? JSONEncoder().encode(envelope.data),
           let remote = try? JSONDecoder().decode(Workout.self, from: data) {
            return PendingProposalPresentation(
                serverProposal: nil,
                actorName: "Agent",
                remote: remote,
                lines: summarizeAgentWorkoutDiff(local: workout, remote: remote),
                isConflict: true
            )
        }
        if hasRemoteUpdate, let remote = latest.decoded(Workout.self) {
            return PendingProposalPresentation(
                serverProposal: nil,
                actorName: "Agent",
                remote: remote,
                lines: summarizeAgentWorkoutDiff(local: workout, remote: remote),
                isConflict: false
            )
        }
        return nil
    }
    private func resolveAgentProposal(accept: Bool) {
        guard let recordID, !resolvingProposal else { return }
        let proposal = pendingAgentProposal
        let draft = workout
        resolvingProposal = true
        Task {
            defer { resolvingProposal = false }
            do {
                if let serverProposal = proposal?.serverProposal {
                    _ = try await store.resolveServerWorkoutProposal(serverProposal, accept: accept, localDraft: draft)
                    if accept {
                        syncWithLatestRecordIfClean(force: true)
                    }
                } else {
                    _ = try await store.resolveWorkoutAgentProposal(recordID: recordID, acceptRemote: accept, localDraft: draft)
                    if accept {
                        syncWithLatestRecordIfClean(force: true)
                    } else {
                        original = store.record(recordID)?.payload
                        persistedWorkout = store.record(recordID)?.decoded(Workout.self)
                    }
                }
                error = nil
                if !reduceMotion { BojiHaptics.success() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
    private func moveExercise(id: String, offset: Int) {
        syncWithLatestRecordIfClean()
        guard let from = workout.exercises.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard workout.exercises.indices.contains(to) else { return }
        let before = workout
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
            let item = workout.exercises.remove(at: from)
            workout.exercises.insert(item, at: to)
        }
        do {
            try persist()
            if !reduceMotion { BojiHaptics.tick() }
        } catch {
            workout = before
            self.error = error.localizedDescription
        }
    }
    /// 当本地没有未保存的业务修改（忽略 `lastInteractionAt` 心跳差异）时，自动采用服务端/Agent 同步来的最新记录，
    /// 避免后续操作陷入「这条资料刚刚有了新修改」的死循环。`force == true` 时用于弹窗内用户主动点「加载最新内容」。
    private func syncWithLatestRecordIfClean(force: Bool = false) {
        guard let recordID, let latest = store.record(recordID), !latest.archived else { return }
        let data = latest.payload
        guard force || data != original else { return }
        guard force || unchanged else { return }
        guard let updated = latest.decoded(Workout.self) else { return }
        let localInteraction = workout.lastInteractionAt
        workout = updated
        if !force, let localInteraction { workout.recordInteraction(at: dateFromISO(localInteraction)) }
        original = data
        persistedWorkout = updated
        if let id = expandedSetID, !workout.exercises.flatMap(\.sets).contains(where: { $0.id == id }) {
            expandedSetID = workout.exercises.flatMap(\.sets).first { !$0.completed && $0.skipped != true }?.id
        }
        let restored = store.inbox.activeRun(recordID, in: updated)
        if restored?.setID != activeSet?.setID, let restored { expandedSetID = restored.setID }
        activeSet = isPaused ? nil : restored
    }
    private func skipRest() {
        touchWorkout()
        restOver = nil
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { rest = nil }
        RestReminder.schedule(at: nil, exercise: "", nextSet: nil)
    }
    private func setRestTrayExpanded(_ expanded: Bool, feedback: Bool = true) {
        if feedback && !reduceMotion { BojiHaptics.tap() }
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) { restTrayExpanded = expanded }
    }
    private func useRestPreset(_ seconds: Int) {
        guard var period = rest else { return }
        touchWorkout()
        period.startedAt = .now
        period.total = TimeInterval(seconds)
        period.endsAt = period.startedAt.addingTimeInterval(period.total)
        period.reached = false
        period.sourceExertion = nil
        period.exertionDelta = nil
        restOver = nil
        rest = period
        if !reduceMotion { BojiHaptics.tick() }
    }
    private func startSet(exerciseID: String, setID: String) {
        syncWithLatestRecordIfClean()
        guard workout.runningSet == nil, activeSet == nil else {
            error = "请先完成或停止当前组。"; return
        }
        if let recordID, store.inbox.resolving.contains(recordID) { error = "正在同步调整，请稍后开始。"; return }
        guard rest?.counting != true else { return }
        if isPaused && !setWorkoutPaused(false) { return }
        touchWorkout()
        if rest != nil || restOver != nil {
            restOver = nil
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { rest = nil }
            RestReminder.schedule(at: nil, exercise: "", nextSet: nil)
        }
        if workout.startedAt == nil && !workout.sessionIsClosed {
            startWorkout()
        }
        guard workout.startedAt != nil && !workout.sessionIsClosed else { return }
        guard let i = workout.exercises.firstIndex(where: { $0.id == exerciseID }),
              let j = workout.exercises[i].sets.firstIndex(where: { $0.id == setID && !$0.completed && $0.skipped != true }) else { return }
        let now = Date(), before = workout
        workout.exercises[i].sets[j].setStartedAt = isoDate(now)
        do { try persist(touching: false) }
        catch { workout = before; self.error = error.localizedDescription; return }
        if !reduceMotion { BojiHaptics.pop() }
        withAnimation(setAnimation) {
            activeSet = ActiveSetRun(setID: setID, startedAt: now)
        }
    }
    private var setAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78)
    }
    private func enableManualEdit(_ setID: String) {
        touchWorkout()
        withAnimation(setAnimation) { _ = manualEditSetIDs.insert(setID) }
    }
    private func stopActiveSet() {
        let before = workout
        workout.clearSetTimer(force: true)
        do { try persist() }
        catch { workout = before; self.error = error.localizedDescription; return }
        withAnimation(setAnimation) {
            if let activeSet { manualEditSetIDs.remove(activeSet.setID) }
            activeSet = nil
        }
    }
    private func adjustRest(by seconds: TimeInterval) {
        touchWorkout()
        let counting = rest?.counting == true
        rest?.extend(by: seconds)
        if counting && rest?.reached == true { announceRestEnd() }
    }
    private func announceRestEnd() {
        restTrayExpanded = false
        restEnded += 1
        let focus = focusSet()
        restOver = RestOverEvent(exercise: focus.map { workout.exercises[$0.exercise].name } ?? "", number: focus.map { $0.set + 1 })
        UIAccessibility.post(notification: .announcement, argument: "建议休息时间到，准备好就开始下一组。")
    }
    /// A retry uses the same durable command and exact set IDs; it never selects the next group by count.
    private func completeFromLiveActivity() {
        guard let recordID else { return }
        syncWithLatestRecordIfClean()
        let journal = WorkoutCommandJournal.shared
        do {
            for command in try journal.pending(recordID: recordID) {
                do {
                    let result = try store.applyWorkoutCommand(command, workout: workout, original: original)
                    workout = result.workout; original = store.record(recordID)?.payload
                    persistedWorkout = store.record(recordID)?.decoded(Workout.self)
                    rest = result.rest.map(RestPeriod.init(receipt:)); error = nil
                    if activeSet?.setID == command.target.setID { activeSet = nil }
                    if let ei = workout.exercises.firstIndex(where: { $0.id == command.target.exerciseID }),
                       let si = workout.exercises[ei].sets.firstIndex(where: { $0.id == command.target.setID }) {
                        if expandedSetID == command.target.setID { advance(from: command.target.setID) }
                        if result.firstCompletion {
                            celebrateSet(exerciseIndex: ei, setIndex: si)
                            if result.rest != nil { Task { await RestReminder.requestPermissionIfNeeded() } }
                        }
                    }
                    Task { await WorkoutLiveActivity.publishCommandStatus() }
                } catch {
                    let terminal = (error as? WorkoutCommandError)?.terminal == true
                    if terminal { try? journal.invalidate(recordID: recordID, setID: command.target.setID, cancelPending: true) }
                    else { try? journal.failed(id: command.id, message: error.localizedDescription) }
                    self.error = "这一组未能确认保存，请重试：" + error.localizedDescription
                    Task { await WorkoutLiveActivity.publishCommandStatus(failure: error.localizedDescription, targetToken: command.target.token) }
                    if !terminal { break }
                }
            }
        } catch { self.error = error.localizedDescription }
    }
    /// 已完成的组改了数值后点「确认修改」：只保存，不重新计时、不再庆祝，然后回到当前该做的组。
    func confirmEdit(setID: String) {
        do {
            try persist(); editConfirmed += 1
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.42)) { expandedSetID = nextFocus(after: setID) }
            if let next = expandedSetID { scrollTarget = next }
        } catch { self.error = error.localizedDescription }
    }
    func choose(_ exercise: Exercise) {
        syncWithLatestRecordIfClean()
        picker = nil; workout.exercises.append(exercise)
        if workout.status == "completed" && !workout.sessionIsClosed { workout.status = "in_progress" }
        expandedSetID = exercise.sets.first?.id; scrollTarget = expandedSetID ?? exercise.id
    }
    /// 删除整个动作（右滑动作标题或动作菜单，卡片已先确认）。已有记录一并删除，可在修改历史中找回。
    func deleteExercise(_ id: String) {
        syncWithLatestRecordIfClean()
        guard let index = workout.exercises.firstIndex(where: { $0.id == id }) else { return }
        let before = workout, removed = workout.exercises[index]
        // 不加移除动画，理由同 removeSet。
        workout.exercises.remove(at: index)
        if let rest, removed.sets.contains(where: { $0.id == rest.setID }) { self.rest = nil }
        if let activeID = activeSet?.setID, removed.sets.contains(where: { $0.id == activeID }) { activeSet = nil }
        if removed.sets.contains(where: { $0.id == expandedSetID }) {
            expandedSetID = workout.exercises.flatMap(\.sets).first { !$0.completed && $0.skipped != true }?.id
        }
        if workout.totalSets > 0 && workout.completedSets == workout.totalSets && workout.status == "in_progress" { workout.status = "completed" }
        guard recordID != nil else { return }
        do { try persist() } catch { workout = before; self.error = error.localizedDescription }
    }
    /// 长按菜单删除某一组（卡片已先确认）。动作只剩这一组时，连同动作一起移除。
    func removeSet(exerciseID: String, setID: String) {
        syncWithLatestRecordIfClean()
        guard let ei = workout.exercises.firstIndex(where: { $0.id == exerciseID }),
              let si = workout.exercises[ei].sets.firstIndex(where: { $0.id == setID }) else { return }
        let before = workout
        // 不加移除动画：ForEach 的绑定按位置读取，动画中的旧视图会读到已删除的位置而崩溃。
        if workout.exercises[ei].sets.count == 1 { workout.exercises.remove(at: ei) } else { workout.exercises[ei].sets.remove(at: si) }
        if rest?.setID == setID { rest = nil }
        if activeSet?.setID == setID { activeSet = nil }
        if expandedSetID == setID { expandedSetID = workout.exercises.flatMap(\.sets).first { !$0.completed && $0.skipped != true }?.id }
        if workout.totalSets > 0 && workout.completedSets == workout.totalSets && workout.status == "in_progress" { workout.status = "completed" }
        guard recordID != nil else { return }
        do { try persist() } catch { workout = before; self.error = error.localizedDescription }
    }
    func addSet(exerciseID: String) {
        syncWithLatestRecordIfClean()
        guard let index = workout.exercises.firstIndex(where: { $0.id == exerciseID }), workout.exercises[index].sets.count < 50 else { return }
        let before = workout, set = TrainingSet()
        workout.exercises[index].sets.append(set)
        if workout.status == "completed" && !workout.sessionIsClosed { workout.status = "in_progress" }
        do { try persist(); expandedSetID = set.id; scrollTarget = set.id }
        catch { workout = before; self.error = error.localizedDescription }
    }
    func removeLastSet(exerciseID: String) {
        syncWithLatestRecordIfClean()
        guard let index = workout.exercises.firstIndex(where: { $0.id == exerciseID }), workout.exercises[index].sets.count > 1 else { return }
        let before = workout, removedID = workout.exercises[index].sets.last?.id
        workout.exercises[index].sets.removeLast()
        if activeSet?.setID == removedID { activeSet = nil }
        if workout.totalSets > 0 && workout.completedSets == workout.totalSets { workout.status = "completed" }
        do { try persist(); if expandedSetID == removedID { expandedSetID = workout.exercises[index].sets.last?.id } }
        catch { workout = before; self.error = error.localizedDescription }
    }
    func completed(exerciseID: String, before: TrainingSet) {
        guard let ei = workout.exercises.firstIndex(where: { $0.id == exerciseID }), let si = workout.exercises[ei].sets.firstIndex(where: { $0.id == before.id }) else { return }
        let newlyCompleted = !before.completed && workout.exercises[ei].sets[si].completed
        var rollback = workout; rollback.exercises[ei].sets[si] = before
        let closed = workout.sessionIsClosed
        if !closed {
            if newlyCompleted && workout.status == "planned" { workout.status = "in_progress"; if !timeWasAdjusted { workout.occurredAt = isoDate() } }
            if newlyCompleted && workout.startedAt == nil {
                let start = isoDate()
                workout.startedAt = start
                if recordID == nil && !timeWasAdjusted { workout.occurredAt = start }
            }
            if workout.totalSets > 0 && workout.completedSets == workout.totalSets { workout.status = "completed" }
            else if workout.status == "completed" { workout.status = "in_progress" }
            if newlyCompleted && before.firstCompletedAt == nil { workout.exercises[ei].sets[si].firstCompletedAt = isoDate() }
        }
        do {
            try persist()
            if activeSet?.setID == before.id { activeSet = nil }
            do { try WorkoutCommandJournal.shared.invalidate(recordID: recordID, setID: before.id, cancelPending: true) }
            catch { self.error = "已保存这一组，操作状态稍后重试：" + error.localizedDescription }
            if before.completed && !workout.exercises[ei].sets[si].completed && rest?.setID == before.id {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { rest = nil }
            }
            if newlyCompleted {
                manualEditSetIDs.remove(before.id)
                advance(from: before.id)
            }
            if newlyCompleted && before.firstCompletedAt == nil && !closed && !isPaused {
                if allSetsComplete {
                    rest = nil; restOver = nil
                } else {
                    if let recordID, let receipt = workout.restAfterCompleting(setID: before.id, at: Date(), recordID: recordID) {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { rest = RestPeriod(receipt: receipt) }
                    }
                    Task { await RestReminder.requestPermissionIfNeeded() }
                }
                celebrateSet(exerciseIndex: ei, setIndex: si)
            }
        } catch { workout = rollback; self.error = error.localizedDescription }
    }
    // Resolve the completed row after automatic advance and the celebration have settled.
    private func prepareReplyGuide() {
        guard !replyGuideSeen, scenePhase == .active, helpRequest == nil,
              let recordID, let epoch = workout.startedAt, let rest, rest.counting, !rest.betweenExercises,
              let owner = workout.exercises.first(where: { $0.sets.contains { $0.id == rest.setID && $0.completed } })
        else { return }
        guideTarget = WorkoutHelpRequest(workoutID: recordID, workout: workout, epoch: epoch,
            exerciseID: owner.id, setID: rest.setID, quoted: true)
    }
    private func celebrateSet(exerciseIndex: Int, setIndex: Int) {
        let exercise = workout.exercises[exerciseIndex]
        let set = exercise.sets[setIndex]
        let active = exercise.sets.filter { $0.skipped != true }
        let done = active.filter(\.completed)
        let kind: SetCelebrationEvent.Kind = allSetsComplete ? .workoutComplete : done.count == active.count ? .exerciseComplete : .set
        let nextExerciseName = kind == .exerciseComplete ? nextFocus(after: set.id).flatMap { nextID in
            workout.exercises.first { $0.sets.contains { $0.id == nextID } }?.name
        } : nil
        let previous = exercise.sets[..<setIndex].last(where: TrainingAnalytics.counted)
        let reference = suggestedTargets(previous: previous, targets: exercise.targets, kind: exercise.kind, load: exercise.loadMode, preferTargetWeight: set.useTargetValues == true)
        let metReference = if let reference { matchesReference(set, reference: reference, assisted: exercise.loadMode == "assisted") } else { false }
        let event = SetCelebrationEvent(kind: kind, name: exercise.name, number: setIndex + 1, workoutCompleted: workout.completedSets,
                                       workoutTotal: workout.totalSets, exerciseCompleted: done.count, exerciseTotal: active.count,
                                       exerciseVolume: exercise.loadMode == "assisted" ? 0 : done.map(TrainingAnalytics.volume).reduce(0, +),
                                       exerciseReps: done.compactMap(\.reps).reduce(0, +), nextExerciseName: nextExerciseName, metReference: metReference)
        celebration = event
        UIAccessibility.post(notification: .announcement, argument: event.title + " " + event.detail)
    }
    private func matchesReference(_ set: TrainingSet, reference: ExerciseTargets, assisted: Bool) -> Bool {
        var comparisons: [Bool] = []
        if let weight = reference.weightKg { comparisons.append(set.weightKg.map { assisted ? $0 <= weight : $0 >= weight } ?? false) }
        if let reps = reference.reps { comparisons.append(set.reps.map { $0 >= reps } ?? false) }
        if let seconds = reference.durationSeconds { comparisons.append(set.durationSeconds.map { $0 >= seconds } ?? false) }
        if let distance = reference.distanceKm { comparisons.append(set.distanceKm.map { $0 >= distance } ?? false) }
        return !comparisons.isEmpty && comparisons.allSatisfy { $0 }
    }
    /// 完成一组后：先让对勾落定，再收起这组、展开下一组，并把休息卡和下一组一起带进视野。
    /// 去哪一组见 nextFocus；没有未完成组时保持当前组展开。
    private func advance(from setID: String) {
        guard let nextID = nextFocus(after: setID) else { return }
        advanceTask?.cancel()
        advanceTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 420)) } catch { return }
            guard expandedSetID == setID, workout.exercises.flatMap(\.sets).contains(where: { $0.id == setID && $0.completed }),
                  workout.exercises.flatMap(\.sets).contains(where: { $0.id == nextID && !$0.completed && $0.skipped != true }) else { return }
            withAnimation(setAnimation) {
                manualEditSetIDs.remove(nextID)
                expandedSetID = nextID
            }
            scrollTarget = nextID
        }
    }
    /// 「开始训练」：从现在开始计时。之前忘了结束、开着好几个小时的训练，也用它从现在重新计时。
    func startWorkout() {
        syncWithLatestRecordIfClean()
        let before = workout, now = isoDate()
        workout.startedAt = now; workout.endedAt = nil; workout.lastInteractionAt = now
        if workout.status == "planned" { workout.status = "in_progress" }
        if !timeWasAdjusted { workout.occurredAt = now }
        do {
            try persist(touching: false)
            if let recordID {
                clearSessionJournal(recordID)
                try? WorkoutCommandJournal.shared.touch(recordID: recordID, epoch: now)
            }
            pauseReceipt = nil
            rest = nil
            if let context = watchContext { Task { await watch.start(context) } }
        } catch { workout = before; self.error = error.localizedDescription }
    }
    private func togglePause() { _ = setWorkoutPaused(!isPaused) }

    private func askDuringWorkout(exerciseID: String? = nil, setID: String? = nil) {
        guideTarget = nil
        syncWithLatestRecordIfClean()
        guard sessionHasStarted, let recordID, let epoch = workout.startedAt else { return }
        do {
            if !unchanged { try persist(touching: false) }
            if let exerciseID, let setID {
                guard workout.exercises.first(where: { $0.id == exerciseID })?.sets.contains(where: { $0.id == setID }) == true
                else { error = "这组训练已变化，请重新选择。"; return }
                replyGuideSeen = true
                helpRequest = WorkoutHelpRequest(workoutID: recordID, workout: workout, epoch: epoch,
                    exerciseID: exerciseID, setID: setID, quoted: true, restUntil: rest?.endsAt)
                return
            }
            let focus = focusSet()
            helpRequest = WorkoutHelpRequest(workoutID: recordID, workout: workout, epoch: epoch,
                exerciseID: focus.map { workout.exercises[$0.exercise].id } ?? expandedOwnerID,
                setID: focus.map { workout.exercises[$0.exercise].sets[$0.set].id } ?? expandedSetID)
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    private func setWorkoutPaused(_ paused: Bool) -> Bool {
        syncWithLatestRecordIfClean()
        guard sessionHasStarted, let epoch = workout.startedAt, let recordID else { return false }
        do {
            // Commit unsaved input before stopping so pause-and-exit never loses it.
            if paused && (!unchanged || workout.runningSet != nil) {
                let before = workout
                workout.clearSetTimer(force: true)
                do { try persist(touching: false) }
                catch { workout = before; throw error }
                activeSet = nil
            }
            let now = Date()
            let receipt = try WorkoutCommandJournal.shared.setPaused(paused, recordID: recordID, epoch: epoch, at: now)
            withAnimation(setAnimation) {
                pauseReceipt = receipt
                if paused {
                    if let activeSet { manualEditSetIDs.remove(activeSet.setID) }
                    activeSet = nil; rest = nil; restOver = nil
                }
            }
            if paused { RestReminder.schedule(at: nil, exercise: "", nextSet: nil) }
            else {
                workout.recordInteraction(at: now)
                activeSet = store.inbox.activeRun(recordID, in: workout)
            }
            return true
        } catch {
            self.error = "未能更新训练的暂停状态：" + error.localizedDescription
            return false
        }
    }

    private func pauseAndExit() {
        guard setWorkoutPaused(true) else { return }
        let state = liveActivityState, title = workout.title, id = recordID
        Task {
            await WorkoutLiveActivity.sync(title: title, state: state, recordID: id)
            dismiss()
        }
    }

    private func restartWorkout() {
        syncWithLatestRecordIfClean()
        guard sessionHasStarted, let recordID else { return }
        let originalWorkout = workout
        workout.resetSession()
        do { try persist(touching: false) }
        catch { workout = originalWorkout; self.error = error.localizedDescription; return }
        clearSessionJournal(recordID)
        advanceTask?.cancel()
        withAnimation(setAnimation) {
            pauseReceipt = nil; activeSet = nil; rest = nil; restOver = nil; celebration = nil
            manualEditSetIDs.removeAll()
            let first = focusSet(preferExpanded: false)
            expandedExerciseID = first.map { workout.exercises[$0.exercise].id }
            expandedSetID = first.map { workout.exercises[$0.exercise].sets[$0.set].id }
            scrollTarget = expandedSetID
        }
        Task { await WorkoutLiveActivity.end(recordID: recordID) }
    }

    private func discardWorkout() {
        if let recordID {
            do {
                guard let record = store.record(recordID), !record.archived else { throw APIError(message: "训练已不存在。") }
                try store.ensureUnchanged(id: recordID, original: original)
                try store.archive(record)
            } catch { self.error = error.localizedDescription; return }
            clearSessionJournal(recordID)
            Task { await WorkoutLiveActivity.end(recordID: recordID) }
        }
        advanceTask?.cancel()
        dismiss()
    }

    private func clearSessionJournal(_ recordID: String) {
        do { try WorkoutCommandJournal.shared.clearSession(recordID: recordID) }
        catch { store.notice = "训练已保存，清理本机计时状态失败：" + error.localizedDescription }
        RestReminder.schedule(at: nil, exercise: "", nextSet: nil)
    }

    /// 训练页顶部的计时条显示开始入口、实时计时或总用时。
    private var sessionBar: AnyView? {
        // Keep the three branches out of a single SwiftUI generic type. The
        // iPhone runtime can exhaust the main-thread stack resolving that type.
        if let started = workout.startedAt.map(dateFromISO), started != .distantPast {
            if let ended = workout.endedAt.map(dateFromISO), ended >= started {
                return AnyView(finishedSessionBar(started: started, ended: ended))
            }
            return AnyView(runningSessionBar(started: started))
        }
        guard workout.status != "completed" else { return nil }
        return AnyView(unstartedSessionBar)
    }

    private func finishedSessionBar(started: Date, ended: Date) -> some View {
        HStack {
            Label("用时 " + sessionClock(ended.timeIntervalSince(started)), systemImage: "stopwatch").font(.subheadline.weight(.semibold))
            Spacer()
            Text(started.formatted(date: .omitted, time: .shortened) + "–" + ended.formatted(date: .omitted, time: .shortened)).font(.subheadline)
        }.foregroundStyle(BojiStyle.ash).accessibilityElement(children: .combine).accessibilityIdentifier("workoutDuration")
    }

    private var unstartedSessionBar: some View {
        HStack(spacing: 10) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text("0:00").font(.numeral(24)).foregroundStyle(BojiStyle.ash)
                Text("未开始").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.ash)
            }
            Spacer(minLength: 6)
            Button(action: startWorkout) {
                Label("开始计时", systemImage: "play.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.chalk)
                    .padding(.horizontal, 12).frame(minHeight: 34)
                    .background(BojiStyle.iron, in: Capsule())
                    .overlay { Capsule().strokeBorder(BojiStyle.ironLine, lineWidth: 1) }
                    .contentShape(Capsule())
            }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("startPlannedWorkout")
        }.padding(.horizontal, 12).padding(.vertical, 8)
            .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(BojiStyle.ironLine, lineWidth: 1) }
    }

    private func runningSessionBar(started: Date) -> some View {
        let color = isPaused ? BojiStyle.warn : BojiStyle.signal
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                AnyView(sessionReadings(started: started, color: color))
                AnyView(sessionControls)
            }
            AnyView(sessionHint)
            if isPaused {
                AnyView(sessionDrawer)
                    .padding(.top, 2)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }.bojiCard(
            radius: 16,
            inset: 12,
            surface: isPaused ? .overtime : .plate
        )
    }

    private func sessionReadings(started: Date, color: Color) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            WorkoutElapsedText(started: started, pause: matchingPause, timing: sessionTiming)
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(isPaused ? "已暂停" : "训练中").font(.caption.weight(.semibold)).foregroundStyle(color)
            }.accessibilityElement(children: .combine).accessibilityIdentifier("workoutSessionState")
            if watch.showsWatch(for: recordID) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let rate = watch.rate(for: recordID, now: context.date)
                    Label(rate.map(String.init) ?? "—", systemImage: "heart.fill")
                        .font(.numeral(16)).foregroundStyle(rate == nil ? BojiStyle.ash : BojiStyle.chalk)
                        .accessibilityIdentifier("workoutHeartRate")
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionControls: some View {
        sessionButton(isPaused ? "继续" : "暂停", icon: isPaused ? "play.fill" : "pause.fill",
                      id: "toggleWorkoutPause", emphasized: isPaused, action: togglePause)
    }

    private var sessionHint: some View {
        HStack(spacing: 8) {
            if isPaused {
                Text("已暂停 · 退出后会保留当前进度").accessibilityIdentifier("workoutLastInteraction")
            } else if let last = sessionTiming?.lastInteractionAt {
                Text("最后操作 " + last.formatted(date: .omitted, time: .shortened) + " · 1 小时无操作自动结束")
                    .accessibilityIdentifier("workoutLastInteraction")
            }
            if watch.context?.recordID == recordID, watch.watchEnded {
                Text("· 手表已结束").accessibilityIdentifier("watchWorkoutEnded")
            }
        }.font(.caption2).foregroundStyle(BojiStyle.ash)
    }

    private var sessionDrawer: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            sessionButton("暂停并退出", icon: "rectangle.portrait.and.arrow.right", id: "pauseAndExitWorkout", warning: true, expanded: true, action: pauseAndExit)
            sessionButton("重新开始", icon: "arrow.counterclockwise", id: "restartWorkout", expanded: true) { confirmRestart = true }
            sessionButton("放弃", icon: "trash", id: "discardWorkout", warning: true, expanded: true) { confirmDiscard = true }
        }
    }

    private func sessionButton(_ title: String, icon: String, id: String, emphasized: Bool = false, warning: Bool = false, expanded: Bool = false,
                               action: @escaping () -> Void) -> WorkoutSessionButton {
        WorkoutSessionButton(title: title, icon: icon, id: id, emphasized: emphasized, warning: warning, expanded: expanded, action: action)
    }

    private var allSetsComplete: Bool { workout.totalSets > 0 && workout.completedSets == workout.totalSets }
    private var finishButton: some View {
        let highlighted = !workout.sessionIsClosed && allSetsComplete
        return Button { requestFinish() } label: {
            Text(workout.sessionIsClosed ? "保存" : highlighted ? "完成" : "结束")
                .font(.subheadline.weight(.semibold)).foregroundStyle(highlighted ? BojiStyle.iron : BojiStyle.chalk)
                .padding(.horizontal, 13).padding(.vertical, 7)
                .bojiSurface(highlighted ? .signal : .plate, in: Capsule())
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(BojiPressStyle())
            .disabled(finishing || (workout.totalSets == 0 && !workout.sessionIsClosed))
            .accessibilityIdentifier("finishWorkout")
    }
    /// 还有没做的组时先确认；不要求把计划组数全部做完。
    private func requestFinish() {
        guard !finishing else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        celebration = nil; restOver = nil
        if !workout.sessionIsClosed && workout.exercises.flatMap(\.sets).contains(where: { !$0.completed && $0.skipped != true }) {
            confirmFinish = true
        } else { finishWorkout() }
    }
    @discardableResult func persist(touching: Bool = true) throws -> String {
        if touching { touchWorkout() }
        workout.clearSetTimer()
        try workout.validateForSaving()
        try store.ensureUnchanged(id: recordID, original: original)
        let id = try store.save(workout, id: recordID)
        if recordID == nil { UserDefaults.standard.set(id, forKey: "bojiLastOpenedWorkout") }
        recordID = id; original = store.record(id)?.payload; persistedWorkout = store.record(id)?.decoded(Workout.self); error = nil
        return id
    }
    private var hasActualInput: Bool {
        workout.exercises.flatMap(\.sets).contains(where: \.hasActualValues) || !workout.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var unchanged: Bool {
        workout.matchesPersistedContent(persistedWorkout)
    }
    func saveAndClose() {
        if (recordID == nil && !hasActualInput && workout.startedAt == nil) || unchanged { writeToHealth(); dismiss(); return }
        do { try persist(touching: false); writeToHealth(); dismiss() } catch { self.error = error.localizedDescription }
    }
    func finishWorkout() {
        guard !finishing else { return }
        finishing = true; defer { finishing = false }
        confirmFinish = false
        if workout.sessionIsClosed { saveAndClose(); return }
        syncWithLatestRecordIfClean()
        guard workout.totalSets > 0 else { error = "先添加动作，再结束训练。"; return }
        let before = workout
        let history = workout.completedSets > 0 ? store.analyticsEntries.filter { $0.id != recordID } : []
        do {
            let journal = WorkoutCommandJournal.shared, epoch = workout.startedAt ?? "", now = Date()
            let local = try recordID.flatMap { try journal.interaction(recordID: $0, epoch: epoch) }
            let pause = try recordID.flatMap { try journal.pauseState(recordID: $0, epoch: epoch) }
            workout = workout.finishedAtLastInteraction(now: now, localInteraction: pause == nil ? local : now, pause: pause) ?? workout
            workout.status = "completed"
            let id = try persist(touching: false)
            rest = nil; restOver = nil; celebration = nil; activeSet = nil
            pauseReceipt = nil
            store.didFinishWorkout(workout, recordID: id)
            if workout.completedSets > 0 {
                let current = TrainingAnalytics.Entry(id: id, version: store.record(id)?.serverVersion ?? 0, archived: false, workout: workout)
                completionSummary = WorkoutCompletionSummary(current: current, history: history, now: Date())
            } else { dismiss() }
        } catch { workout = before; self.error = error.localizedDescription }
    }
    /// 训练完成后写入 Apple 健康（用户已在设置中开启时）。失败只记录，不影响本机保存。
    private func writeToHealth() {
        guard workout.status == "completed", (workout.startedAt == nil || workout.endedAt != nil), HealthBridge.shared.enabled else { return }
        let snapshot = workout, id = recordID
        Task { await HealthBridge.shared.recordIfNeeded(snapshot, recordID: id) }
    }
}
private struct WorkoutSessionButton: View {
    let title: String
    let icon: String
    let id: String
    let emphasized: Bool
    let warning: Bool
    var expanded: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(emphasized ? BojiStyle.iron : warning ? BojiStyle.warn : BojiStyle.chalk)
                .padding(.horizontal, 12)
                .frame(maxWidth: expanded ? .infinity : nil, minHeight: 34)
                .bojiSurface(
                    emphasized ? .signal : (warning ? .overtime : .iron),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }.buttonStyle(BojiPressStyle()).accessibilityIdentifier(id)
    }
}

private func trainingSetAnchor(exerciseID: String, setID: String) -> String {
    "training-set:" + String(exerciseID.utf8.count) + ":" + exerciseID + setID
}
private struct ExercisePickerRequest: Identifiable { let id = newID(); var photo = false }

struct ActiveSetRun: Equatable {
    var setID: String
    var startedAt: Date
}

/// 当 Agent 远程修改了正在进行的训练记录时，在训练页顶部内嵌展示，支持一键点勾同意并自动同步，或拒绝保留本地。
private struct AgentChangeProposalCard: View {
    var actorName: String = "Agent"
    var lines: [String]
    var isConflict: Bool
    var busy = false
    var onAccept: () -> Void
    var onReject: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.subheadline.weight(.bold)).foregroundStyle(BojiStyle.signal)
                Text("\(actorName) 发起的修改").font(.subheadline.weight(.bold)).foregroundStyle(BojiStyle.chalk)
                Spacer(minLength: 4)
                Text(isConflict ? "版本冲突 · 可智能合并" : "待确认").font(.caption2.weight(.semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .foregroundStyle(BojiStyle.iron).background(BojiStyle.signal, in: Capsule())
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text("· " + line).font(.caption).foregroundStyle(BojiStyle.chalk.opacity(0.9))
                }
            }
            HStack(spacing: 8) {
                Button(action: onReject) {
                    Label("保留本地", systemImage: "xmark")
                        .font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                        .frame(minWidth: 96, minHeight: 38).padding(.horizontal, 10)
                        .background(BojiStyle.iron, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).stroke(BojiStyle.ironLine, lineWidth: 1) }
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(BojiPressStyle()).disabled(busy).accessibilityIdentifier("rejectAgentChange")
                Button(action: onAccept) {
                    HStack(spacing: 6) {
                        if busy { ProgressView().tint(BojiStyle.iron).scaleEffect(0.8) }
                        else { Image(systemName: "checkmark") }
                        Text(busy ? "正在合并同步…" : "同意并同步")
                    }
                        .font(.subheadline.weight(.bold)).foregroundStyle(BojiStyle.iron)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(BojiStyle.signal, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                }.buttonStyle(BojiPressStyle()).disabled(busy).accessibilityIdentifier("acceptAgentChange")
            }
        }
        .padding(12)
        .bojiSurface(.plate, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(BojiStyle.signal.opacity(0.65), lineWidth: 1.4) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("agentChangeProposalCard")
    }
}

struct ExerciseTrainingCard: View {
    @Binding var exercise: Exercise
    @Binding var expandedSetID: String?
    var activeSet: ActiveSetRun? = nil
    var manualEditSetIDs: Set<String> = []
    var restControls: RestTrayView? = nil
    var allowsTiming = true
    var canMoveUp = false
    var canMoveDown = false
    var onMoveUp: () -> Void = {}
    var onMoveDown: () -> Void = {}
    var onQuickEdit: (String) -> Void = { _ in }
    var onReplace: () -> Void
    var onRemove: () -> Void
    var onAddSet: () -> Void
    var onRemoveLastSet: () -> Void
    var onDeleteSet: (String) -> Void = { _ in }
    var onAskSet: ((String) -> Void)?
    var guideSetID: String?
    var onCompleted: (TrainingSet) -> Void
    var onStartSet: (String) -> Void = { _ in }
    var onStopSet: () -> Void = {}
    var onInteraction: () -> Void = {}
    var onConfirmEdit: (String) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDemo = false
    @State private var showEditExercise = false
    @State private var showRemoveConfirmation = false
    @State private var confirmDeleteExercise = false
    private var loggedSets: Int { exercise.sets.filter(\.hasActualValues).count }
    private var activeSets: [TrainingSet] { exercise.sets.filter { $0.skipped != true } }
    private var canReplace: Bool { exercise.sets.contains { !$0.completed && $0.skipped != true } }
    private var progress: Double {
        let sets = activeSets
        return sets.isEmpty ? 0 : Double(sets.filter(\.completed).count) / Double(sets.count)
    }
    private var exerciseFinished: Bool { progress == 1 }
    var body: some View {
        card
        .alert("删除整个动作「\(exercise.name)」？", isPresented: $confirmDeleteExercise) {
            Button("取消", role: .cancel) {}
            Button("删除整个动作", role: .destructive) { onRemove() }.accessibilityIdentifier("confirmDeleteExercise")
        } message: {
            Text(loggedSets > 0 ? "共 \(exercise.sets.count) 组，其中 \(loggedSets) 组已有记录，会一起删除。" : "共 \(exercise.sets.count) 组，都还没有记录。")
        }
        .sheet(isPresented: $showEditExercise) {
            ExerciseQuickEditSheet(exercise: $exercise)
        }
    }
    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    onInteraction()
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { showDemo.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        ExerciseVisual(catalogID: exercise.catalogID, name: exercise.name).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(exercise.name).font(.headline).foregroundStyle(BojiStyle.chalk).lineLimit(1).minimumScaleFactor(0.85).accessibilityIdentifier("selectedExerciseName")
                                Text("\(exercise.sets.count) 组").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash).accessibilityIdentifier("exerciseSetCount")
                            }
                            HStack(spacing: 4) {
                                Text(exercise.equipmentLabel).font(.caption2).foregroundStyle(BojiStyle.ash).lineLimit(1)
                                if let targets = exercise.targets {
                                    Text("· 目标 " + targetsSummary(targets, kind: exercise.kind, load: exercise.loadMode))
                                        .font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash).lineLimit(1)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if exerciseFinished {
                            Label("完成", systemImage: "checkmark").font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .foregroundStyle(BojiStyle.signal).background(BojiStyle.signal.opacity(0.12), in: Capsule())
                                .accessibilityIdentifier("exerciseCompletedBadge")
                        }
                        Image(systemName: showDemo ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(BojiPressStyle()).accessibilityLabel(exercise.name + "动作示范").accessibilityIdentifier("showWorkoutDemo_" + exercise.id)
                    .accessibilityValue((exerciseFinished ? "已完成，" : "") + (showDemo ? "展开" : "收起"))
                    .accessibilityAction(named: "删除整个动作") { confirmDeleteExercise = true }
                if canReplace {
                    Button(action: onReplace) {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.chalk.opacity(0.85))
                            .frame(width: 34, height: 34)
                            .bojiSurface(.plate, in: Circle())
                    }
                    .buttonStyle(BojiPressStyle())
                    .accessibilityLabel("更换动作")
                    .accessibilityIdentifier("quickReplaceExercise_\(exercise.id)")
                }
                Menu {
                    Button("更换动作", systemImage: "arrow.left.arrow.right", action: onReplace).disabled(!canReplace).accessibilityIdentifier("replaceExercise")
                    Button("编辑动作与目标", systemImage: "slider.horizontal.3") { showEditExercise = true }.accessibilityIdentifier("editExerciseTargets")
                    if canMoveUp {
                        Button("上移一位", systemImage: "arrow.up", action: onMoveUp).accessibilityIdentifier("moveExerciseUp")
                    }
                    if canMoveDown {
                        Button("下移一位", systemImage: "arrow.down", action: onMoveDown).accessibilityIdentifier("moveExerciseDown")
                    }
                    Button("再加一组", systemImage: "plus", action: onAddSet).disabled(exercise.sets.count >= 50)
                    Button("减少一组", systemImage: "minus", role: .destructive) {
                        if exercise.sets.last?.hasActualValues == true { showRemoveConfirmation = true } else { onRemoveLastSet() }
                    }.disabled(exercise.sets.count <= 1)
                    Button("删除整个动作", systemImage: "trash", role: .destructive) { confirmDeleteExercise = true }.accessibilityIdentifier("deleteExercise")
                } label: { Image(systemName: "ellipsis").foregroundStyle(BojiStyle.chalk).frame(width: 36, height: 44) }
                    .accessibilityLabel("动作选项").accessibilityIdentifier("setOptions_\(exercise.id)")
            }.padding(.horizontal, 6).padding(.vertical, 4)
                .background(alignment: .leading) {
                    BojiProgressFill(fraction: progress, color: exerciseFinished ? BojiStyle.signal.opacity(0.14) : BojiStyle.chalk.opacity(0.08),
                                     radius: 12,
                                     motion: .spring(response: 0.48, dampingFraction: 0.76))
                }
            if showDemo { ExerciseDemonstration(exercise: exercise).transition(.opacity) }
            if let note = exercise.replacementNote { Text(note).font(.caption2).foregroundStyle(BojiStyle.ash) }
            VStack(spacing: 5) {
                ForEach($exercise.sets) { $set in
                    let index = exercise.sets.firstIndex(where: { $0.id == set.id }) ?? 0
                    TrainingSetCard(set: $set, exerciseName: exercise.name, kind: exercise.kind, load: exercise.loadMode, number: index + 1, targets: exercise.targets,
                                    previous: exercise.sets[..<index].last { $0.completed && $0.skipped != true },
                                    expandedSetID: $expandedSetID,
                                    activeStartedAt: activeSet?.setID == set.id ? activeSet?.startedAt : nil,
                                    manualEdit: manualEditSetIDs.contains(set.id), restControls: expandedSetID == set.id ? restControls : nil, allowsTiming: allowsTiming,
                                    onQuickEdit: { onQuickEdit(set.id) },
                                    onCompleted: onCompleted, onConfirmEdit: onConfirmEdit,
                                    onStartSet: { onStartSet(set.id) }, onStopSet: onStopSet,
                                    onInteraction: onInteraction,
                                    onlySet: exercise.sets.count == 1,
                                    onDelete: { [key = set.id] in onDeleteSet(key) },
                                    onAsk: onAskSet, guideRow: guideSetID == set.id).id(trainingSetAnchor(exerciseID: exercise.id, setID: set.id))
                }
            }
            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                onAddSet()
            } label: {
                Label(exercise.sets.count >= 50 ? "已达到 50 组上限" : "再加一组", systemImage: "plus")
                    .font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36).foregroundStyle(BojiStyle.ash).contentShape(Rectangle())
            }.buttonStyle(BojiPressStyle()).disabled(exercise.sets.count >= 50).accessibilityIdentifier("addTrainingSet_\(exercise.id)")
        }.padding(11)
            .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(exerciseFinished ? BojiStyle.signal.opacity(0.38) : BojiStyle.ironLine, lineWidth: 1) }
            .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.76), value: exerciseFinished)
            .alert("减少一组？", isPresented: $showRemoveConfirmation) {
                Button("取消", role: .cancel) {}
                Button("删除最后一组", role: .destructive, action: onRemoveLastSet)
            } message: {
                Text("减少一组会删除最后一组已有的记录。")
            }
    }
}
/// 纸面风格的动作名称与目标快速编辑弹窗。
private struct ExerciseQuickEditSheet: View {
    @Binding var exercise: Exercise
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var targetWeight = ""
    @State private var targetReps = ""
    @State private var targetSeconds = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    BojiSectionCard(title: "动作名称") {
                        TextField("动作名称", text: $name)
                            .bojiInputField()
                    }
                    BojiSectionCard(title: "默认目标（可选）", footer: "修改后会作为未完成组的预填参考。") {
                        VStack(spacing: 12) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("目标重量 (\(BojiMass.current.rawValue))").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                                    TextField("例如 60", text: $targetWeight)
                                        .keyboardType(.decimalPad)
                                        .bojiInputField()
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("目标次数").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                                    TextField("例如 8", text: $targetReps)
                                        .keyboardType(.numberPad)
                                        .bojiInputField()
                                }
                            }
                            if exercise.loadMode == "timed" || exercise.targets?.durationSeconds != nil {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("目标时长 (秒)").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                                    TextField("例如 45", text: $targetSeconds)
                                        .keyboardType(.numberPad)
                                        .bojiInputField()
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .pageCanvas()
            .navigationTitle("编辑动作与目标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { exercise.name = trimmed }
                        let original = exercise.targets?.weightKg
                        let w = targetWeight == original?.massNumber ? original :
                            Double(targetWeight.replacingOccurrences(of: ",", with: ".")).map(BojiMass.current.kilograms)
                        let r = Int(targetReps)
                        let s = Double(targetSeconds.replacingOccurrences(of: ",", with: "."))
                        if w != nil || r != nil || s != nil || exercise.targets?.distanceKm != nil {
                            exercise.targets = ExerciseTargets(reps: r, weightKg: w, durationSeconds: s, distanceKm: exercise.targets?.distanceKm)
                        } else {
                            exercise.targets = nil
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                name = exercise.name
                targetWeight = exercise.targets?.weightKg?.massNumber ?? ""
                targetReps = exercise.targets?.reps.map(String.init) ?? ""
                targetSeconds = exercise.targets?.durationSeconds?.short ?? ""
            }
        }
        .paperSheet()
    }
}

private struct TrainingSetCard: View {
    @Binding var set: TrainingSet
    var exerciseName: String, kind: String
    var load: String? = nil
    var number: Int
    var targets: ExerciseTargets?
    var previous: TrainingSet?
    @Binding var expandedSetID: String?
    var activeStartedAt: Date? = nil
    var manualEdit = false
    var restControls: RestTrayView? = nil
    var allowsTiming = true
    var onQuickEdit: () -> Void = {}
    var onCompleted: (TrainingSet) -> Void
    var onConfirmEdit: (String) -> Void = { _ in }
    var onStartSet: () -> Void = {}
    var onStopSet: () -> Void = {}
    var onInteraction: () -> Void = {}
    /// 这是动作唯一的一组：删除会连同动作一起移除。
    var onlySet = false
    var onDelete: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    var onAsk: ((String) -> Void)?
    var guideRow = false
    @GestureState private var dragX: CGFloat = 0
    @State private var confirmDelete = false
    @State private var swipedAt = Date.distantPast
    private var expanded: Bool { expandedSetID == set.id }
    private var isPerforming: Bool { activeStartedAt != nil && !set.completed && set.skipped != true }
    private var standby: Bool { allowsTiming && !manualEdit && !isPerforming && !set.completed && set.skipped != true }
    private var standbyControls: some View {
        let reference = set.useTargetValues == false ? nil : suggestedTargets(previous: previous, targets: targets, kind: kind, load: load, preferTargetWeight: set.useTargetValues == true)
        let preview = reference.map { targetsSummary($0, kind: kind, load: load) } ?? ""
        let source = set.hasLoggedValues ? "已填写" : preview.isEmpty ? "自由记录" :
            set.prefillSource(previous: previous, targets: targets)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(source).font(.caption).foregroundStyle(BojiStyle.ash)
                    if set.hasLoggedValues || !preview.isEmpty {
                        Text(set.hasLoggedValues ? actualSummary : preview)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.chalk)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onQuickEdit) {
                    Text("直接录入").font(.subheadline.weight(.medium)).foregroundStyle(BojiStyle.signal)
                        .frame(minWidth: 72, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("quickEditSet\(number)")
            }
            if let restControls {
                restControls.transition(reduceMotion ? .identity : .opacity)
            } else {
                Button(action: onStartSet) {
                    Label("开始第 \(number) 组", systemImage: "play.fill")
                        .font(.subheadline.bold()).foregroundStyle(BojiStyle.iron)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(BojiStyle.signal, in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("startSet\(number)")
            }
        }.padding(.bottom, 8)
    }
    var body: some View {
        card
        .alert("删除第 \(number) 组？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button(onlySet ? "删除这组和整个动作" : "删除这一组", role: .destructive, action: onDelete).accessibilityIdentifier("confirmDeleteSet")
        } message: {
            Text([set.hasActualValues ? "这组已有的记录会一起删除。" : "这组还没有记录。",
                  onlySet ? "这是\(exerciseName)唯一的一组，整个动作会一起移除。" : nil].compactMap { $0 }.joined(separator: ""))
        }
    }
    private func requestDelete() { confirmDelete = true }
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 13, coordinateSpace: .global)
            .updating($dragX) { value, delta, _ in
                guard onAsk != nil else { return }
                delta = SetReplyMotion.distance(value.translation)
            }
            .onEnded { value in
                swipedAt = Date()
                guard SetReplyMotion.distance(value.translation) >= SetReplyMotion.threshold,
                      let onAsk else { return }
                onAsk(set.id)
            }
    }
    private var header: some View {
        let key = set.id
        return ZStack(alignment: .leading) {
            if dragX > 0 {
                SetReplyReveal()
            }
            Button {
                guard abs(dragX) <= 4, Date().timeIntervalSince(swipedAt) > 0.4 else { return }
                onInteraction()
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { expandedSetID = expanded ? nil : set.id }
            } label: {
                HStack(spacing: 8) {
                    statusMark
                    Text("第 \(number) 组").font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.chalk).accessibilityIdentifier("trainingSetLabel\(number)")
                    if !expanded {
                        Text(actualSummary).font(.caption).foregroundStyle(BojiStyle.ash).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if isPerforming, let startedAt = activeStartedAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            HStack(spacing: 4) {
                                Circle().fill(BojiStyle.signal).frame(width: 6, height: 6)
                                Text("动作中 " + sessionClock(context.date.timeIntervalSince(startedAt)))
                                    .font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.signal)
                            }
                        }
                    } else {
                        Text(set.skipped == true ? "已替换" : set.completed ? "已完成" : expanded ? (restControls?.period.counting == true ? "休息中" : standby ? "待开始" : "正在记录") : "待完成")
                            .font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                    }
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }.frame(maxWidth: .infinity, minHeight: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .background(expanded ? BojiStyle.iron : BojiStyle.plate, in: RoundedRectangle(cornerRadius: 9))
                .offset(x: dragX)
                .accessibilityIdentifier("setHeader_\(key)")
                .accessibilityValue(expanded ? "展开" : "收起")
                .accessibilityHint(onAsk == nil ? "长按管理这一组" : "右滑问 AI，长按管理这一组")
                .accessibilityActions {
                    if let onAsk { Button("问 AI") { onAsk(key) } }
                    Button("删除这一组") { requestDelete() }
                }
                .simultaneousGesture(swipe)
                .contextMenu {
                    if let onAsk {
                        Button("问 AI", systemImage: "sparkles") { onAsk(key) }
                            .accessibilityIdentifier("askSetFromMenu")
                    }
                    Button("删除这一组", systemImage: "trash", role: .destructive) { requestDelete() }
                        .accessibilityIdentifier("deleteSetFromMenu")
                }
            if dragX >= SetReplyMotion.threshold {
                Text("松开提问").font(.caption.bold()).foregroundStyle(BojiStyle.signal)
                    .padding(.horizontal, 8).frame(maxHeight: .infinity)
                    .background(expanded ? BojiStyle.iron : BojiStyle.plate)
                    .frame(maxWidth: .infinity, alignment: .trailing).allowsHitTesting(false)
            }
        }
        .clipped()
        .anchorPreference(key: ReplyRowAnchor.self, value: .bounds) { guideRow ? $0 : nil }
        .sensoryFeedback(.impact(weight: .light), trigger: dragX >= SetReplyMotion.threshold) { _, ready in ready }
    }
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if expanded {
                VStack(alignment: .leading, spacing: 0) { expandedBody }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }.padding(.horizontal, 10).padding(.vertical, 4)
            .background {
                if expanded {
                    Color.clear.bojiSurface(
                        isPerforming ? .activeSet : .iron,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BojiStyle.plate)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: expanded ? 14 : 12, style: .continuous)
                    .stroke(isPerforming ? BojiStyle.signal.opacity(0.85) : expanded ? Color.white.opacity(0.22) : BojiStyle.ironLine, lineWidth: isPerforming ? 1.5 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: expanded ? 14 : 12, style: .continuous))
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.78), value: expanded)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: isPerforming)
    }
    @ViewBuilder private var expandedBody: some View {
                // 动作名在卡片标题、组号在这一组的标题里已经显示；这里只给辅助功能保留完整说明，不再重复显示。
                Color.clear.frame(height: 1).accessibilityElement().accessibilityLabel("\(exerciseName) · 第 \(number) 组")
                    .accessibilityAddTraits(.isStaticText).accessibilityIdentifier("activeTrainingSet")
                if set.skipped == true {
                    Text("已替换 · 原先输入的数据保留在这里").font(.caption).foregroundStyle(BojiStyle.ash).padding(.top, 4)
                    Text(actualSummary + (set.notes.map { " · " + $0 } ?? "")).font(.caption).foregroundStyle(BojiStyle.chalk).padding(.bottom, 4)
                } else if standby {
                    standbyControls
                } else {
                    if let restControls { restControls.padding(.vertical, 6) }
                    TrainingSetRow(set: $set, kind: kind, load: load, number: number, targets: targets, previous: previous,
                                   activeStartedAt: activeStartedAt, allowsTiming: allowsTiming && restControls == nil, onCompleted: onCompleted,
                                   onConfirmEdit: { onConfirmEdit(set.id) },
                                   onStartSet: onStartSet,
                                   onStopSet: onStopSet)
                }
    }

    @ViewBuilder private var statusMark: some View {
        ZStack {
            if set.completed {
                Circle().fill(BojiStyle.signal).transition(.scale(scale: 0.4).combined(with: .opacity))
                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(BojiStyle.iron)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            } else if set.skipped == true {
                Circle().strokeBorder(BojiStyle.ash, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            } else {
                Circle().strokeBorder(isPerforming ? BojiStyle.signal : expanded ? BojiStyle.chalk.opacity(0.65) : BojiStyle.ironLine, lineWidth: 1.5)
                Text("\(number)").font(.numeral(13, weight: .semibold)).foregroundStyle(isPerforming ? BojiStyle.signal : expanded ? BojiStyle.chalk : BojiStyle.ash)
            }
        }.frame(width: 24, height: 24).accessibilityHidden(true)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.55), value: set.completed)
    }
    private var actualSummary: String {
        self.set.replySummary(load: load) ?? "实际数据待记录"
    }
}
/// The same fields keep their focus and gesture state across width changes. Measure each
/// field once at its actual column width, without instantiating both candidate layouts.
private struct TrainingNumberLayout: Layout {
    let stack: Bool
    private let gap: CGFloat = 8
    private let cardWidth: CGFloat = 44 + 56 + 44 + 8

    private func columns(_ width: CGFloat, count: Int) -> Bool {
        !stack && count == 2 && width >= cardWidth * 2 + gap
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? (cardWidth * 2 + gap)
        let sideBySide = columns(width, count: subviews.count)
        let field = ProposedViewSize(width: sideBySide ? (width - gap) / 2 : width, height: nil)
        var height: CGFloat = 0
        for view in subviews {
            let h = view.sizeThatFits(field).height
            height = sideBySide ? max(height, h) : height + h
        }
        if !sideBySide && subviews.count > 1 { height += gap }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sideBySide = columns(bounds.width, count: subviews.count)
        let width = sideBySide ? (bounds.width - gap) / 2 : bounds.width
        let height = !sideBySide && subviews.count == 2 ? max(0, (bounds.height - gap) / 2) : bounds.height
        for (i, view) in subviews.enumerated() {
            let x = bounds.minX + (sideBySide ? CGFloat(i) * (width + gap) : 0)
            let y = bounds.minY + (sideBySide ? 0 : CGFloat(i) * (height + gap))
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

struct TrainingSetRow: View {
    @Binding var set: TrainingSet
    var kind: String
    var load: String? = nil
    var number: Int
    var targets: ExerciseTargets?
    var previous: TrainingSet? = nil
    var activeStartedAt: Date? = nil
    var allowsTiming = true
    var onCompleted: (TrainingSet) -> Void
    var onConfirmEdit: () -> Void = {}
    var onStartSet: () -> Void = {}
    var onStopSet: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 已完成组展开时的数值；之后改动了就显示「确认修改」。
    @State private var baseline: SetValues?
    private var edited: Bool { self.set.completed && baseline != nil && SetValues(self.set) != baseline }
    private var suggestion: ExerciseTargets? { suggestedTargets(previous: previous, targets: targets, kind: kind, load: load, preferTargetWeight: set.useTargetValues == true) }
    private var prefillLabel: String { self.set.prefillSource(previous: previous, targets: targets) }
    var displayedTargets: ExerciseTargets? { return set.useTargetValues == false || set.completed ? nil : suggestion }
    @State private var showNotes = false
    @State private var addingLoad = false
    /// 自重和计时动作默认不记重量；有目标重量、已记过或点了「加负重」时才显示。
    private var optionalLoad: Bool { load == "bodyweight" || load == "timed" }
    private var showsLoad: Bool { addingLoad || set.weightKg != nil || targets?.weightKg != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TrainingNumberLayout(stack: typeSize.isAccessibilitySize) { numberInputs }
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .foregroundStyle(BojiStyle.signal).accessibilityHidden(true)
                Text("上下滑动数字微调，点按输入")
                    .accessibilityIdentifier("setNumberHint\(number)")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(BojiStyle.chalk.opacity(0.8))
            if kind == "strength" && optionalLoad && !showsLoad {
                Button { addingLoad = true } label: {
                    Label("自重 · 加负重", systemImage: "plus").font(.caption2).frame(minHeight: 28)
                }.buttonStyle(.borderless).foregroundStyle(BojiStyle.ash).accessibilityIdentifier("addLoad\(number)")
            }
            exertionPicker
            if showNotes {
                TextField("感受到哪里？这组感觉怎么样？", text: Binding(get: { set.notes ?? "" }, set: { set.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
                    .font(.caption).foregroundStyle(BojiStyle.chalk).lineLimit(2...4).padding(9)
                    .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("setNotes\(number)")
            } else if let notes = set.notes, !notes.isEmpty {
                Text(notes).font(.caption2).foregroundStyle(BojiStyle.ash).lineLimit(2)
            }
            if edited {
                HStack(spacing: 8) {
                    Button { baseline?.restore(into: &set) } label: {
                        Text("还原").font(.caption.weight(.medium)).frame(minWidth: 64, minHeight: 42)
                            .overlay { RoundedRectangle(cornerRadius: 11).stroke(BojiStyle.ironLine, lineWidth: 1) }
                    }.buttonStyle(BojiPressStyle()).foregroundStyle(BojiStyle.ash).accessibilityIdentifier("revertSetEdit\(number)")
                    Button { baseline = SetValues(set); onConfirmEdit() } label: {
                        Label("确认修改", systemImage: "checkmark").font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .foregroundStyle(BojiStyle.iron).background(BojiStyle.signal, in: RoundedRectangle(cornerRadius: 11))
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("confirmSetEdit\(number)")
                }
            } else if set.completed {
                Button { toggleCompleted() } label: {
                    Label("已完成 · 点击取消", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
                        .overlay { RoundedRectangle(cornerRadius: 11).stroke(BojiStyle.signal.opacity(0.65), lineWidth: 1) }
                        .contentShape(Rectangle())
                }.buttonStyle(BojiPressStyle()).foregroundStyle(BojiStyle.signal).accessibilityIdentifier("completeSet\(number)")
            } else {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    if let startedAt = activeStartedAt {
                        Button { onStopSet() } label: {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                HStack(spacing: 6) {
                                    BojiPulse(color: BojiStyle.signal, size: 7, pulsing: true)
                                    Text(sessionClock(context.date.timeIntervalSince(startedAt)))
                                        .font(.numeral(17, weight: .bold)).foregroundStyle(BojiStyle.signal)
                                }
                                .frame(minWidth: 96, minHeight: 44).padding(.horizontal, 12)
                                .bojiSurface(.activeSet, in: Capsule())
                                .contentShape(Capsule())
                            }
                        }.buttonStyle(BojiPressStyle())
                            .accessibilityLabel("停止动作计时").accessibilityIdentifier("activeSetTimer\(number)")
                    } else if allowsTiming {
                        Button { onStartSet() } label: {
                            Label("计本组", systemImage: "play.fill")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .foregroundStyle(BojiStyle.chalk)
                                .frame(minWidth: 84, minHeight: 44).padding(.horizontal, 12)
                                .bojiSurface(.plate, in: Capsule())
                                .contentShape(Capsule())
                        }.buttonStyle(BojiPressStyle())
                            .accessibilityLabel("开始第 \(number) 组计时").accessibilityIdentifier("startSet\(number)")
                    }
                    BojiActionButton(
                        title: "完成第 \(number) 组",
                        icon: "checkmark",
                        tone: .signal,
                        height: 44
                    ) { toggleCompleted() }
                    .accessibilityIdentifier("completeSet\(number)")
                }
            }
        }.padding(.top, 4).padding(.bottom, 6)
            .onAppear { baseline = set.completed ? SetValues(set) : nil }
            .onChange(of: set.completed) { _, done in baseline = done ? SetValues(set) : nil }
    }
    @ViewBuilder private var numberInputs: some View {
        if kind == "strength" && (load == "timed" || targets?.durationSeconds != nil || set.durationSeconds != nil) {
            secondsInput
            if showsLoad { weightInput }
        } else if kind == "strength" && load == "bodyweight" {
            repsInput
            if showsLoad { weightInput }
        } else if kind == "strength" {
            weightInput; repsInput
        } else {
            minutesInput; distanceInput
        }
    }
    private var weightInput: some View {
        SetNumberInput(title: load == "assisted" ? "辅助重量" : optionalLoad ? "附加重量" : "重量", identifier: "重量", suffix: BojiMass.current.rawValue, text: Binding(get: { (set.weightKg ?? displayedTargets?.weightKg)?.massNumber ?? "" }, set: { beginEditingNumbers(); set.weightKg = Double($0.replacingOccurrences(of: ",", with: ".")).map(BojiMass.current.kilograms) }),
                       prefilled: set.weightKg == nil, prefillLabel: prefillLabel, step: BojiMass.current.step) { delta in
            let base = set.weightKg ?? (set.completed ? nil : suggestion?.weightKg) ?? 0
            beginEditingNumbers(); set.weightKg = max(0, base + BojiMass.current.kilograms(delta))
        }
    }
    private var repsInput: some View {
        SetNumberInput(title: "次数", suffix: "次", text: Binding(get: { (set.reps ?? displayedTargets?.reps).map(String.init) ?? "" }, set: { beginEditingNumbers(); set.reps = Int($0) }),
                       integer: true, prefilled: set.reps == nil, prefillLabel: prefillLabel, step: 1) { delta in
            let base = set.reps ?? (set.completed ? nil : suggestion?.reps) ?? 0
            beginEditingNumbers(); set.reps = max(0, base + Int(delta))
        }
    }
    private var secondsInput: some View {
        SetNumberInput(title: "时间", suffix: "秒", text: Binding(get: { (set.durationSeconds ?? displayedTargets?.durationSeconds)?.short ?? "" }, set: { beginEditingNumbers(); set.durationSeconds = Double($0.replacingOccurrences(of: ",", with: ".")) }),
                       prefilled: set.durationSeconds == nil, prefillLabel: prefillLabel, step: 5) { delta in
            let base = set.durationSeconds ?? (set.completed ? nil : suggestion?.durationSeconds) ?? 0
            beginEditingNumbers(); set.durationSeconds = max(0, base + delta)
        }
    }
    private var minutesInput: some View {
        SetNumberInput(title: "时间", suffix: "分", text: Binding(get: { (set.durationSeconds ?? displayedTargets?.durationSeconds).map { ($0 / 60).short } ?? "" }, set: { beginEditingNumbers(); set.durationSeconds = Double($0).map { $0 * 60 } }),
                       prefilled: set.durationSeconds == nil, prefillLabel: prefillLabel, step: 1) { delta in
            let base = set.durationSeconds ?? (set.completed ? nil : suggestion?.durationSeconds) ?? 0
            beginEditingNumbers(); set.durationSeconds = max(0, base + delta * 60)
        }
    }
    private var distanceInput: some View {
        SetNumberInput(title: "距离", suffix: "km", text: Binding(get: { (set.distanceKm ?? displayedTargets?.distanceKm)?.short ?? "" }, set: { beginEditingNumbers(); set.distanceKm = Double($0) }),
                       prefilled: set.distanceKm == nil, prefillLabel: prefillLabel, step: 0.5) { delta in
            let base = set.distanceKm ?? (set.completed ? nil : suggestion?.distanceKm) ?? 0
            beginEditingNumbers(); set.distanceKm = max(0, base + delta)
        }
    }
    private var exertionPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("力竭指数").font(.caption).foregroundStyle(BojiStyle.ash)
                if set.exertion != nil {
                    Button("清除") { set.exertion = nil }
                        .font(.caption2).foregroundStyle(BojiStyle.ash).padding(.horizontal, 5).frame(minHeight: 32)
                        .buttonStyle(BojiPressStyle()).accessibilityLabel("清除力竭指数").accessibilityIdentifier("clearExertion\(number)")
                }
                Spacer(minLength: 4)
                Button { showNotes.toggle() } label: {
                    Label(showNotes ? "收起备注" : "备注", systemImage: set.notes?.isEmpty == false ? "text.bubble.fill" : "square.and.pencil")
                        .font(.caption2).frame(minHeight: 32)
                }.foregroundStyle(set.notes?.isEmpty == false || showNotes ? BojiStyle.chalk : BojiStyle.ash).buttonStyle(.borderless)
                    .accessibilityIdentifier("addSetNotes\(number)").accessibilityValue(showNotes ? "展开" : "收起")
            }
            ExertionTachometer(value: $set.exertion, number: number)
        }
    }
    func toggleCompleted() {
        let before = set
        if !set.completed {
            if let startedAt = activeStartedAt,
               kind == "strength", (load == "timed" || targets?.durationSeconds != nil),
               set.durationSeconds == nil {
                set.durationSeconds = max(1, Date().timeIntervalSince(startedAt).rounded())
            }
            if set.useTargetValues != false { fillSuggestion() }
        }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { set.completed.toggle() }
        onCompleted(before)
    }
    func beginEditingNumbers() {
        guard set.useTargetValues != false else { return }
        // 修改重量或次数前先保留其他未改动项的预填值，避免关闭预填开关后把其他项清空归零。
        fillSuggestion()
        set.useTargetValues = false
    }
    fileprivate func fillSuggestion() {
        let value = suggestion
        set.weightKg = set.weightKg ?? value?.weightKg; set.reps = set.reps ?? value?.reps
        set.durationSeconds = set.durationSeconds ?? value?.durationSeconds; set.distanceKm = set.distanceKm ?? value?.distanceKm
    }
}
// MARK: - Exertion tachometer
enum ExertionDialScale {
    static func level(x: Double, y: Double) -> Int? {
        guard x.isFinite, y.isFinite, hypot(x, y) >= 6 else { return nil }
        let angle = atan2(x, max(0, -y))
        return min(10, max(0, Int(((angle / .pi + 0.5) * 10).rounded())))
    }
}

// MARK: - Exertion tachometer presentation
private struct ExertionTachometer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var value: Double?
    let number: Int
    @State private var feedback = UISelectionFeedbackGenerator()

    private let width = 116.0
    private let height = 66.0
    private let center = CGPoint(x: 58, y: 59)
    private let labels = [
        ("空气杠铃", "刚才是在比划动作吧？"),
        ("散步级", "连呼吸频率都没变。"),
        ("轻飘飘", "肌肉刚收到开机通知。"),
        ("礼貌发力", "边推边讲段子都没问题。"),
        ("渐入佳境", "铁片开始有点存在感了。"),
        ("稳如老狗", "节奏刚好，再来五次也不慌。"),
        ("有点意思", "最后两下开始认真了。"),
        ("黄金甜区", "余力 3 次，增肌雷达已锁定。"),
        ("眉头紧锁", "表情管理下线，还能硬挤 2 下。"),
        ("转速红线", "再加 1 次就要叫保护了！"),
        ("灵魂出窍", "恭喜触发人类极限，快放杠！")
    ]

    private var displayedValue: Double { min(10, max(0, value?.isFinite == true ? value ?? 0 : 0)) }
    private var tone: Color {
        if displayedValue == 0 { return BojiStyle.chalk }
        if displayedValue == 7 { return BojiStyle.signal }
        if displayedValue == 9 { return BojiStyle.warn }
        let anchors = [
            (0.0, UInt32(0xF1F0EA)), (1, 0xD4D6CE), (3, 0xD4D6CE), (5, 0xDCE88A), (7, 0xD2F53C),
            (8, 0xE8D838), (9, 0xE2803A), (10, 0xE8453C)
        ]
        for (left, right) in zip(anchors, anchors.dropFirst()) where displayedValue <= right.0 {
            let weight = CGFloat((displayedValue - left.0) / (right.0 - left.0))
            func channel(_ shift: Int) -> Double {
                let lo = Double((left.1 >> shift) & 255) / 255
                let hi = Double((right.1 >> shift) & 255) / 255
                return lo + (hi - lo) * weight
            }
            return Color(red: channel(16), green: channel(8), blue: channel(0))
        }
        return BojiStyle.muscle
    }
    private var reading: String { value.map { "\($0.short) / 10" } ?? "待记录" }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            dial
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    stepButton(-1)
                    Text(value.map { "\($0.short)/10" } ?? "待记录").font(.numeral(25)).lineLimit(1)
                        .minimumScaleFactor(0.62).foregroundStyle(value == nil ? BojiStyle.ash : tone)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(reading).accessibilityIdentifier("exertionValue\(number)")
                    stepButton(1)
                }
                if value != nil {
                    let copy = labels[Int(displayedValue.rounded())]
                    Text(copy.0).font(.subheadline.bold()).foregroundStyle(tone)
                        .accessibilityIdentifier("exertionStatus\(number)")
                    Text(copy.1).font(.caption2).foregroundStyle(BojiStyle.ash)
                } else {
                    Text("拨动表盘记录力竭感").font(.caption).foregroundStyle(BojiStyle.ash)
                        .accessibilityIdentifier("exertionStatus\(number)")
                }
            }
        }
    }

    private var dial: some View {
        let track = Path { path in
            path.addArc(center: center, radius: 49, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
        }
        return ZStack {
            track.stroke(BojiStyle.ironLine, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            if value != nil {
                track.trim(from: 0, to: max(0.006, displayedValue / 10))
                    .stroke(tone, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            Path { path in
                for tick in 0...10 {
                    let theta = (Double(tick) / 10 - 0.5) * .pi
                    let inner = tick.isMultiple(of: 5) ? 37.0 : 40.0
                    path.move(to: CGPoint(x: center.x + 43 * sin(theta), y: center.y - 43 * cos(theta)))
                    path.addLine(to: CGPoint(x: center.x + inner * sin(theta), y: center.y - inner * cos(theta)))
                }
            }.stroke(BojiStyle.ash.opacity(0.55), lineWidth: 1)
            if value != nil {
                Capsule().fill(tone).frame(width: 2.5, height: 39)
                    .rotationEffect(.degrees(displayedValue * 18 - 90), anchor: .bottom)
                    .position(x: center.x, y: center.y - 19.5)
            }
            Circle().fill(value == nil ? BojiStyle.ash : tone).frame(width: 8, height: 8).position(center)
        }.frame(width: width, height: height).contentShape(Rectangle())
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: value)
            .onTapGesture(coordinateSpace: .local, perform: setLevel)
            .gesture(ExertionDialPan(onPosition: setLevel))
            .accessibilityElement(children: .ignore).accessibilityLabel("力竭指数表盘").accessibilityValue(reading)
            .accessibilityIdentifier("exertionDial\(number)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
    }

    private func setLevel(at point: CGPoint) {
        guard let level = ExertionDialScale.level(x: point.x - center.x, y: point.y - center.y) else { return }
        update(Double(level))
    }

    private func step(_ delta: Int) {
        update(min(10, max(0, displayedValue.rounded() + Double(delta))))
    }

    private func update(_ level: Double) {
        guard value != level else { return }
        value = level
        feedback.selectionChanged()
        feedback.prepare()
    }

    private func stepButton(_ delta: Int) -> some View {
        Button { step(delta) } label: {
            Image(systemName: delta < 0 ? "minus" : "plus").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(BojiStyle.chalk).frame(width: 44, height: 44)
                .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(BojiPressStyle())
            .disabled(value != nil && (delta < 0 ? displayedValue <= 0 : displayedValue >= 10))
            .accessibilityLabel(delta < 0 ? "降低力竭指数" : "提高力竭指数")
            .accessibilityIdentifier(delta < 0 ? "exertionMinus\(number)" : "exertionPlus\(number)")
    }
}

/// Decline vertical drags before recognition so the surrounding ScrollView keeps its native pan.
private struct ExertionDialPan: UIGestureRecognizerRepresentable {
    let onPosition: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed, .ended: onPosition(context.converter.localLocation)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let movement = pan.velocity(in: pan.view)
            return abs(movement.y) <= abs(movement.x) * 1.6
        }
    }
}

/// 紧凑数字步进卡：支持左右并排，两侧加减按钮，中间可直接输入，也可轻按住数字上下滑动微调。显示预填值时数字变淡。
private struct SetNumberInput: View {
    var title: String
    /// 界面测试用的标识；默认与标题相同。
    var identifier: String? = nil
    var suffix: String
    @Binding var text: String
    var integer = false
    var prefilled = false
    var prefillLabel = "目标预填"
    var step: Double
    var onStep: (Double) -> Void
    @State private var draft = ""
    @State private var scrubbing = false
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 3) {
            Text(scrubbing ? "\(title) · 每格 \(step.short) \(suffix)" : prefilled && !text.isEmpty ? "\(title) · \(prefillLabel)" : "\(title) (\(suffix))")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(scrubbing ? BojiStyle.signal : BojiStyle.ash)
                .lineLimit(1)
            HStack(spacing: 0) {
                stepButton(-step, systemImage: "minus", label: "减少")
                VStack(spacing: 0) {
                    TextField("–", text: $draft).keyboardType(integer ? .numberPad : .decimalPad).focused($focused)
                    .font(.numeral(36)).multilineTextAlignment(.center)
                    .foregroundStyle(scrubbing ? BojiStyle.signal : prefilled ? BojiStyle.chalk.opacity(0.52) : BojiStyle.chalk)
                    .frame(minWidth: 56, maxWidth: .infinity).minimumScaleFactor(0.55).accessibilityIdentifier(identifier ?? title)
                    .accessibilityHint("上滑增加，下滑减少，每次 \(step.short) \(suffix)，也可点按输入")
                    .onAppear { draft = text }
                    .onChange(of: draft) { _, value in if focused { text = value } }
                    .onChange(of: text) { _, value in if !focused { draft = value } }
                    .onChange(of: focused) { _, active in if !active { draft = text } }
                    .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { notification in
                        guard let field = notification.object as? UITextField else { return }
                        DispatchQueue.main.async { if focused { field.selectAll(nil) } }
                    }
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(BojiStyle.signal)
                        .accessibilityHidden(true)
                }
                .frame(minWidth: 56, maxWidth: .infinity, minHeight: 56)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .gesture(
                        NumberVerticalScrubGesture(
                            onActiveChanged: { active in
                                if active { focused = false }
                                scrubbing = active
                            },
                            onStepDirection: { direction in
                                onStep(step * Double(direction))
                                draft = text
                            }
                        )
                    )
                stepButton(step, systemImage: "plus", label: "增加")
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 88)
        .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).stroke(scrubbing || focused ? BojiStyle.signal.opacity(0.75) : BojiStyle.ironLine, lineWidth: scrubbing ? CGFloat(1.5) : CGFloat(1)) }
        .overlay(alignment: .top) {
            if scrubbing {
                Text("\(draft.isEmpty ? "0" : draft) \(suffix)")
                    .font(.numeral(18, weight: .bold))
                    .foregroundStyle(BojiStyle.iron)
                    .contentTransition(.numericText())
                    .animation(BojiMotion.morph, value: draft)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(BojiStyle.signal, in: Capsule())
                    .shadow(color: BojiStyle.iron.opacity(0.45), radius: 8, y: 4)
                    .offset(y: -36)
                    .allowsHitTesting(false)
                    .transition(.scale(scale: 0.82).combined(with: .opacity))
            }
        }
        .animation(BojiMotion.jellyY, value: scrubbing)
    }
    private func stepButton(_ delta: Double, systemImage: String, label: String) -> some View {
        Button { focused = false; onStep(delta); draft = text } label: {
            Image(systemName: systemImage).font(.caption.weight(.bold)).foregroundStyle(BojiStyle.chalk)
                .frame(width: 44, height: 44)
                .bojiSurface(.iron, in: Circle()).contentShape(Rectangle())
        }.buttonStyle(BojiPressStyle(haptic: true, intensity: 0.78, strength: 1.25))
            .accessibilityLabel("\(title)\(label) \(step.short) \(suffix)").accessibilityIdentifier((identifier ?? title) + (delta < 0 ? "Minus" : "Plus"))
    }
}

/// 零延迟垂直方向锁定滑动微调：在数字区上下拖立即调参并弹出放大读数，轻点正常唤起键盘，横向滑动不受干扰。
struct NumberVerticalScrubGesture: UIGestureRecognizerRepresentable {
    var onActiveChanged: (Bool) -> Void
    var onStepDirection: (Int) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        let y = pan.location(in: pan.view).y
        switch pan.state {
        case .began:
            coordinator.anchorY = y
            coordinator.selection.prepare()
            onActiveChanged(true)
        case .changed:
            let stepDistance: CGFloat = 14
            let delta = coordinator.anchorY - y // 向上滑为正（增加），向下滑为负（减少）
            let ticks = Int(delta / stepDistance)
            if ticks != 0 {
                coordinator.anchorY -= CGFloat(ticks) * stepDistance
                // A fast drag can cross multiple ticks in a frame. Publish just one model mutation.
                onStepDirection(ticks)
                coordinator.selection.selectionChanged()
                coordinator.selection.prepare()
            }
        case .ended, .cancelled, .failed:
            onActiveChanged(false)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var anchorY: CGFloat = 0
        let selection = UISelectionFeedbackGenerator()

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.y) > abs(v.x) * 1.4
        }
    }
}
/// 一次休息。建议时长只是参考：到点后不自动结束，改为正数计时，完成下一组或点「结束休息」才结束。
/// 结束时间固定，切到后台再回来仍然准确。
struct RestPeriod: Equatable {
    var id = UUID().uuidString
    var setID: String
    var startedAt: Date
    var endsAt: Date
    var total: TimeInterval
    /// 做完一个动作、下一组换动作时的休息，建议时长更长。
    var betweenExercises = false
    /// 已经过了建议时长。
    var reached = false
    /// 触发本次休息的那组力竭指数及智能调整秒数（可选，仅用于界面提示）。
    var sourceExertion: Double? = nil
    var exertionDelta: TimeInterval? = nil
    init(setID: String, seconds: TimeInterval, betweenExercises: Bool = false, sourceExertion: Double? = nil, exertionDelta: TimeInterval? = nil) {
        self.setID = setID; startedAt = Date(); endsAt = startedAt.addingTimeInterval(seconds); total = seconds; self.betweenExercises = betweenExercises
        self.sourceExertion = sourceExertion; self.exertionDelta = exertionDelta
    }
    init(receipt: WorkoutRestReceipt) {
        id = receipt.id; setID = receipt.setID; startedAt = receipt.startedAt; endsAt = receipt.endsAt
        total = receipt.total; betweenExercises = receipt.betweenExercises; reached = endsAt <= Date()
        sourceExertion = receipt.sourceExertion; exertionDelta = receipt.exertionDelta
    }
    func receipt(recordID: String) -> WorkoutRestReceipt {
        .init(id: id, recordID: recordID, setID: setID, startedAt: startedAt, endsAt: endsAt, total: total,
              betweenExercises: betweenExercises, sourceExertion: sourceExertion, exertionDelta: exertionDelta)
    }
    /// 还在建议时长内倒数。
    var counting: Bool { !reached }
    mutating func extend(by seconds: TimeInterval) {
        var changed = receipt(recordID: ""); changed.adjust(by: seconds)
        endsAt = changed.endsAt; total = changed.total; reached = endsAt <= Date()
    }
    func elapsed(at date: Date) -> TimeInterval { max(0, date.timeIntervalSince(startedAt)) }
    func overtime(at date: Date) -> TimeInterval { max(0, date.timeIntervalSince(endsAt)) }
    // TimelineView 的首帧时间可能略早于休息创建时间，限制范围以免进度条出现负宽度。
    func remaining(at date: Date) -> TimeInterval { max(0, min(total, endsAt.timeIntervalSince(date))) }
}
func restClock(_ seconds: TimeInterval) -> String {
    let value = Int(seconds.rounded(.up)); return "\(value / 60):" + String(format: "%02d", value % 60)
}
/// 倒计时只刷新休息控件，避免整张训练卡每秒布局。
struct RestTrayView: View {
    let period: RestPeriod
    let expanded: Bool
    let onExpanded: (Bool) -> Void
    let heartRate: (Date) -> Int?
    let onAdd: () -> Void
    let onSubtract: () -> Void
    let onSkip: () -> Void
    let onPreset: (Int) -> Void
    @AppStorage("bojiRestSeconds") private var setPreset = RestPresets.defaultSets
    @AppStorage("bojiExerciseRestSeconds") private var exercisePreset = RestPresets.defaultExercises
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var clockSize: CGFloat = 30
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    private var smartAdjustmentText: String {
        guard let exertion = period.sourceExertion else { return "可调整休息时长，或跳过休息开始下一组。" }
        let label = RestPresets.label(Int(period.total.rounded()))
        return exertion >= 9 ? "力竭 \(exertion.short) · 高强度保留 \(label)" : "力竭 \(exertion.short) · 智能匹配 \(label)"
    }

    var body: some View {
        TimelineView(.periodic(from: period.startedAt, by: 1)) { context in
            let left = period.remaining(at: context.date)
            let over = period.reached || left <= 0
            let accent = over ? BojiStyle.warn : BojiStyle.signal
            let progress = over || period.total <= 0 ? 1.0 : max(0, min(1, 1 - left / period.total))
            VStack(alignment: .leading, spacing: 2) {
                detailsToggle
                if expanded {
                    details(at: context.date).transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        clock(left: left, elapsed: period.elapsed(at: context.date), over: over).fixedSize()
                        Spacer(minLength: 0)
                        controls(over: over).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        clock(left: left, elapsed: period.elapsed(at: context.date), over: over)
                        controls(over: over)
                    }
                }
                if over {
                    Text("休息时间已到，随时开始下一组")
                        .font(.caption2).foregroundStyle(BojiStyle.ash).padding(.top, 2).accessibilityIdentifier("restOvertime")
                }
            }.padding(.horizontal, 10).padding(.top, 5).padding(.bottom, 9)
                .background {
                    BojiProgressFill(fraction: progress, color: accent.opacity(0.14), radius: 22, motion: .linear(duration: 1))
                }
                .bojiSurface(
                    over ? .overtime : .raised,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay(alignment: .topLeading) {
                    GeometryReader { geo in
                        Capsule().fill(accent.opacity(over ? 0.9 : 0.85))
                            .frame(width: geo.size.width * progress, height: 2.5)
                            .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
                    }.frame(height: 2.5).padding(.horizontal, 14).allowsHitTesting(false)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [over ? BojiStyle.warn.opacity(0.7) : Color.white.opacity(0.24), Color.white.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                        .allowsHitTesting(false)
                }
                .accessibilityElement(children: .contain).accessibilityIdentifier("restTray")
                .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
                    let vertical = value.translation.height
                    guard abs(vertical) > 24, abs(vertical) > abs(value.translation.width) else { return }
                    onExpanded(vertical < 0)
                })
        }
    }

    private func controls(over: Bool) -> some View {
        HStack(spacing: 5) {
            presetMenu
            if !over {
                control("−30s", label: "−30 秒", id: "restSubtract30", action: onSubtract)
                control("+30s", label: "+30 秒", id: "restAdd30", action: onAdd)
            }
            control(over ? "结束休息" : "跳过", label: over ? "结束休息" : "跳过休息",
                    id: "restSkip", highlighted: over, action: onSkip)
        }
    }

    private var detailsToggle: some View {
        Button { onExpanded(!expanded) } label: {
            HStack(spacing: 5) {
                Text(expanded ? "收起详情" : "休息详情")
                Image(systemName: expanded ? "chevron.down" : "chevron.up")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(BojiStyle.chalk.opacity(0.82))
            .frame(maxWidth: .infinity, minHeight: 30).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起休息详情" : "展开休息详情").accessibilityIdentifier("restTrayToggle")
    }

    private func clock(left: TimeInterval, elapsed: TimeInterval, over: Bool) -> some View {
        let accent = over ? BojiStyle.warn : BojiStyle.signal
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                BojiPulse(color: accent, size: 6, pulsing: !over)
                Text(restClock(over ? elapsed : left)).font(.numeral(clockSize))
                    .foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(reduceMotion ? .identity : .numericText(countsDown: !over))
                    .animation(reduceMotion ? nil : .default, value: Int(over ? elapsed : left))
                    .accessibilityLabel(over ? "已休息 \(Int(elapsed)) 秒，建议时间已到" : "休息剩余 \(Int(left.rounded(.up))) 秒")
                    .accessibilityIdentifier("restRemaining")
            }
            if !over {
                Text(period.betweenExercises ? "换动作休息" : "组间休息")
                    .accessibilityIdentifier("restKind")
                    .font(.caption2).foregroundStyle(BojiStyle.ash)
            }
        }.frame(minWidth: 44, minHeight: 40, alignment: .leading)
            .overlay {
                Color.clear.contentShape(Rectangle()).onTapGesture { onExpanded(!expanded) }.accessibilityHidden(true)
            }
    }

    private func details(at date: Date) -> some View {
        let presets = period.betweenExercises ? [150, 180, 210, 240] : [60, 90, 120, 180]
        return VStack(alignment: .leading, spacing: 6) {
            Text(smartAdjustmentText).font(.caption.weight(.medium)).foregroundStyle(BojiStyle.ash)
                .accessibilityIdentifier("restSmartAdjustment")
            if let bpm = heartRate(date) {
                Label("\(bpm) 次/分", systemImage: "heart.fill").font(.caption.weight(.semibold))
                    .foregroundStyle(BojiStyle.chalk)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
            layout {
                ForEach(presets, id: \.self) { seconds in
                    Button { onPreset(seconds) } label: {
                        Text(restClock(TimeInterval(seconds))).font(.numeral(15))
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Capsule())
                            .foregroundStyle(BojiStyle.chalk)
                            .bojiSurface(.plate, in: Capsule())
                    }.buttonStyle(BojiPressStyle()).accessibilityLabel(RestPresets.label(seconds))
                        .accessibilityIdentifier("restQuickPreset_\(seconds)")
                }
            }
        }.padding(.bottom, 6)
    }

    private func control(_ title: String, label: String, id: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(highlighted ? BojiStyle.iron : BojiStyle.chalk)
                .padding(.horizontal, id == "restSkip" ? 10 : 7).frame(minWidth: 46, minHeight: 46)
                .bojiSurface(
                    highlighted
                        ? .warning
                        : (id == "restSkip" ? .plate : .iron),
                    in: Capsule()
                )
                .contentShape(Capsule())
        }.buttonStyle(BojiPressStyle()).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private var presetMenu: some View {
        let preset = period.betweenExercises ? $exercisePreset : $setPreset
        return Menu {
            Picker(period.betweenExercises ? "换动作休息时长" : "组间休息时长", selection: preset) {
                ForEach(period.betweenExercises ? RestPresets.exercises : RestPresets.sets, id: \.self) { Text(RestPresets.label($0)).tag($0) }
            }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: "timer").font(.caption2.weight(.semibold))
                Text(RestPresets.label(preset.wrappedValue)).font(.system(size: 10, weight: .medium)).multilineTextAlignment(.center)
            }.foregroundStyle(BojiStyle.ash).frame(minWidth: 40, minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel("建议 " + RestPresets.label(preset.wrappedValue)).accessibilityIdentifier("restPreset")
    }
}
/// 导航栏计时入口可找回并展开休息控件。
struct RestChip: View {
    var period: RestPeriod
    var onTap: () -> Void
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let over = period.reached || period.remaining(at: context.date) <= 0
            let clock = restClock(over ? period.elapsed(at: context.date) : period.remaining(at: context.date))
            Button(action: onTap) {
                HStack(spacing: 5) {
                    Image(systemName: over ? "stopwatch" : "timer").font(.caption2.weight(.semibold))
                        .foregroundStyle(over ? BojiStyle.warn : BojiStyle.ash)
                    Text(clock)
                        .font(.numeral(15, weight: .semibold))
                        .foregroundStyle(over ? BojiStyle.warn : BojiStyle.chalk)
                }.padding(.horizontal, 8).frame(minHeight: 32)
                    .bojiSurface(over ? .overtime : .plate, in: Capsule())
                    .frame(minHeight: 44).contentShape(Capsule())
            }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("restChip")
                .accessibilityLabel((over ? "已休息 " : "休息剩余 ") + clock)
        }
    }
}
extension TrainingSet {
    var hasActualValues: Bool { completed || reps != nil || weightKg != nil || durationSeconds != nil || distanceKm != nil || exertion != nil || notes?.isEmpty == false }
    func prefillSource(previous: TrainingSet?, targets: ExerciseTargets?) -> String {
        if useTargetValues == true, targets?.weightKg != nil { return "本次目标重量" }
        if previous?.hasLoggedValues == true { return "沿用上一组" }
        return targets != nil ? "目标预填" : "默认建议"
    }
}
func targetsSummary(_ target: ExerciseTargets, kind: String, load: String? = nil) -> String {
    if kind == "strength", load == "bodyweight" || load == "assisted", target.durationSeconds == nil {
        let weight = target.weightKg.map { (load == "assisted" ? "辅助 " : "+") + "\($0.massText)" } ?? "自重"
        return weight + " · " + (target.reps.map { "\($0) 次" } ?? "次数待定")
    }
    if kind == "strength", let seconds = target.durationSeconds {
        return seconds.short + " 秒" + (target.weightKg.map { " · \($0.massText)" } ?? "")
    }
    if kind == "cardio" {
        return [target.durationSeconds.map { "\(($0 / 60).short) 分钟" }, target.distanceKm.map { "\($0.short) km" }].compactMap { $0 }.joined(separator: " · ")
    }
    return "\(target.weightKg.map { "\($0.massText)" } ?? "重量待定") · \(target.reps.map { "\($0) 次" } ?? "次数待定")"
}

/// 一组的实际数值，用来判断已完成的组是否被改过。
struct SetValues: Equatable {
    var reps: Int?, weightKg: Double?, durationSeconds: Double?, distanceKm: Double?, exertion: Double?, notes: String?
    init(_ set: TrainingSet) {
        reps = set.reps; weightKg = set.weightKg; durationSeconds = set.durationSeconds; distanceKm = set.distanceKm; exertion = set.exertion; notes = set.notes
    }
    func restore(into set: inout TrainingSet) {
        set.reps = reps; set.weightKg = weightKg; set.durationSeconds = durationSeconds; set.distanceKm = distanceKm; set.exertion = exertion; set.notes = notes
    }
}
struct RestOverEvent: Identifiable, Equatable { let id = newID(); var exercise: String; var number: Int? }
/// 休息结束时从顶部落下的提示，比导航栏里的倒计时消失更醒目；点按回到当前组。
struct RestOverBanner: View {
    var event: RestOverEvent
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                Image(systemName: "bell.fill").font(.title3.weight(.bold)).foregroundStyle(BojiStyle.signal)
                    .frame(width: 44, height: 44).background(BojiStyle.iron, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("建议休息时间到").font(.title3.bold())
                    Text(([event.number.map { "准备好就开始第 \($0) 组" }, event.exercise.isEmpty ? nil : event.exercise].compactMap { $0 }).joined(separator: " · "))
                        .font(.subheadline.weight(.medium)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.subheadline.weight(.bold))
            }.foregroundStyle(BojiStyle.chalk).padding(.horizontal, 16).padding(.vertical, 12)
                .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: BojiStyle.radiusCard))
                .overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusCard).stroke(BojiStyle.signal.opacity(0.55), lineWidth: 1) }
                .shadow(color: BojiStyle.iron.opacity(0.55), radius: 16, y: 8)
        }.buttonStyle(BojiPressStyle()).padding(.horizontal, 12).padding(.top, 4)
            .accessibilityElement(children: .combine).accessibilityIdentifier("restOverBanner")
    }
}
