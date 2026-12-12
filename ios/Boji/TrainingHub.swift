import SwiftUI

@MainActor
private enum TrainingHubCache {
    static var calendarKey: (rev: Int, dayStart: TimeInterval)?
    static var calendarModel: TrainingCalendarModel?

    static var preFlightKey: String?
    static var preFlightValue: WorkoutPreFlightEstimate?

    static func calendar(store: AppStore, now: Date) -> TrainingCalendarModel {
        let dayStart = Calendar.current.startOfDay(for: now).timeIntervalSinceReferenceDate
        let key = (store.recordsRevision, dayStart)
        if let cachedKey = calendarKey, cachedKey == key, let model = calendarModel {
            return model
        }
        let model = TrainingCalendarModel(entries: store.analyticsEntries, now: now)
        calendarKey = key
        calendarModel = model
        return model
    }
}

struct TrainingHub: View {
    @Environment(AppStore.self) private var store
    @State private var scheduledPreview: ScheduledWorkout?
    @State private var scheduledRoute: PlannedWorkoutRoute?
    @State private var scheduleError: String?
    @State private var showTemplates = false
    @State private var discussTraining = false
    @State private var showLibrary = false
    @State private var selectedLegacyID: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()
    @State private var selectedCalendarDate: Date?
    @State private var showFullCalendar = false
    @AppStorage("bojiCalendarOnlyTrainingDays") private var onlyTrainingDays = false
    @AppStorage("bojiLastOpenedWorkout") private var lastOpenedWorkout = ""
    @State private var showBuilder = false
    @State private var showCatalog = false
    @State private var pendingLibraryExercise: Exercise?
    @State private var libraryExercise: Exercise?
    private var plans: [LocalRecord] { store.visible("page").filter { $0.decoded(Page.self)?.category == "training_plan" } }
    private var primary: LocalRecord? { plans.first { $0.id == store.profile.activeTrainingProgramID } }
    private var legacy: [LocalRecord] { legacyTrainingPlans(plans) }
    private var legacySelection: TrainingHomeSelection {
        TrainingHomeSelection.resolve(plans: legacy.compactMap { record in record.decoded(Page.self).map { (record.id, $0) } },
                                      workouts: trainingHomeWorkouts(store), now: Date(), calendar: .current, lastOpenedID: lastOpenedWorkout)
    }
    private var featured: LocalRecord? {
        if let primary { return primary }
        if let chosen = legacy.first(where: { $0.id == selectedLegacyID }) { return chosen }
        if let scheduled = legacy.first(where: { $0.id == legacySelection.planID }) { return scheduled }
        let activePlans = plans.filter { $0.decoded(Page.self)?.active == true }
        let recent = store.record(lastOpenedWorkout)?.decoded(Workout.self) ?? store.visible("workout").first?.decoded(Workout.self)
        return activePlans.first { $0.id == recent?.planID } ?? legacy.first ?? activePlans.first
    }
    var body: some View {
        let calendar = TrainingHubCache.calendar(store: store, now: now)
        let currentDate = selectedCalendarDate ?? calendar.today
        let scheduled = ScheduledWorkout.on(currentDate, calendar: calendar.calendar, workouts: trainingHomeWorkouts(store))
        VStack(alignment: .leading, spacing: 0) {
            if !scheduled.isEmpty && (currentDate == calendar.tomorrow || (currentDate == calendar.today && !showTemplates)) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if currentDate == calendar.today {
                            ForEach(store.openWorkoutSessions, id: \.id) { item in
                                NavigationLink { WorkoutEditor(record: item) } label: {
                                    Label("继续训练 · " + item.title, systemImage: "play.fill")
                                }.buttonStyle(BojiPrimaryButtonStyle())
                            }
                        }
                        ForEach(scheduled) { item in
                            scheduledCard(item, today: currentDate == calendar.today)
                        }
                        if currentDate == calendar.tomorrow {
                            Button("回到今天") { selectedCalendarDate = nil }
                        } else {
                            Button("查看常规计划") { showTemplates = true }
                        }
                    }.padding(18)
                }
            } else if currentDate != calendar.today {
                if currentDate == calendar.tomorrow {
                    tomorrowView(calendar)
                } else {
                    TrainingCalendarHistoryDay(date: currentDate, data: calendar.days[currentDate]) { selectedCalendarDate = nil }
                }
            } else {
                if !scheduled.isEmpty { Button("返回今日单次安排") { showTemplates = false } }
                if primary == nil, legacy.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(legacy) { record in legacyChoice(record) }
                        }.padding(.horizontal, 18).padding(.top, 8)
                    }.scrollIndicators(.hidden)
                }
                if store.programDrafts.contains(where: { $0.id == "new-training-program" }) {
                    Button("继续编辑草稿", systemImage: "square.and.pencil") { showBuilder = true }
                        .accessibilityIdentifier("resumeProgramDraft").padding(.horizontal, 18).padding(.vertical, 6)
                }
                if !lastOpenedWorkout.isEmpty, let free = store.record(lastOpenedWorkout),
                   free.kind == "workout", !free.archived, let workout = free.decoded(Workout.self),
                   !workout.sessionIsClosed, workout.status != "planned", workout.planID == nil, workout.startedAt != nil {
                    NavigationLink { WorkoutEditor(record: free) } label: {
                        Label("继续训练 · " + workout.title, systemImage: "play.fill")
                    }.buttonStyle(BojiSecondaryButtonStyle()).accessibilityIdentifier("resumeFreeWorkout")
                        .padding(.horizontal, 18).padding(.vertical, 6)
                }
                if let featured {
                    TrainingDayContent(recordID: featured.id, legacyPlans: primary == nil ? legacy : [], now: now,
                                       programTitle: featured.title,
                                       onOpenLibrary: { showLibrary = true },
                                       onSelectLegacy: { selectedLegacyID = $0 })
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Button { showLibrary = true } label: {
                            HStack(spacing: 8) {
                                Text("选择计划 · 自由安排").font(BojiType.cardTitle).foregroundStyle(BojiStyle.ink)
                                Spacer(); Text("计划库").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                                Image(systemName: "chevron.down").font(.caption2).foregroundStyle(BojiStyle.graphite)
                            }.padding(.vertical, 4)
                        }.buttonStyle(.plain).accessibilityIdentifier("openProgramLibrary")
                        EmptyCard(icon: "figure.strengthtraining.traditional", title: "准备好今天的第一练", detail: "可以从计划库选择计划，也可以新建一个。")
                        Button("建立我的计划") { showBuilder = true }.buttonStyle(BojiPrimaryButtonStyle())
                    }.padding(18)
                    Spacer()
                }
            }
        }.pageCanvas(.trainingReady).navigationTitle("训练").navigationBarTitleDisplayMode(.inline)
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = Date() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { now = Date() } }
            .onChange(of: Calendar.current.startOfDay(for: now)) { _, _ in
                selectedLegacyID = nil
                if selectedCalendarDate == calendar.today { selectedCalendarDate = nil }
            }
            .onChange(of: onlyTrainingDays) { _, enabled in
                if enabled, currentDate < calendar.today, calendar.days[currentDate] == nil { selectedCalendarDate = nil }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        NavigationLink { WorkoutEditor() } label: { Label("自由训练", systemImage: "dumbbell") }
                        Button("动作库", systemImage: "figure.stand") { showCatalog = true }
                        Button("新建计划", systemImage: "plus") { showBuilder = true }
                        if store.inbox.ready {
                            Button("协作安排训练", systemImage: "bubble.left") { discussTraining = true }
                                .accessibilityIdentifier("collaborationTrainingHome")
                        }
                    } label: { Image(systemName: "plus").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("添加训练或计划").accessibilityIdentifier("trainingOptions")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showFullCalendar = true } label: {
                        HStack(spacing: 5) {
                            Circle().fill(calendar.days[currentDate] != nil ? BojiStyle.signal : BojiStyle.graphite.opacity(0.35)).frame(width: 6, height: 6)
                            Text(currentDate == calendar.today ? currentDate.formatted(.dateTime.month().day()) + " · 日历" : currentDate.formatted(.dateTime.month().day()))
                                .font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                        }.padding(.horizontal, 11).frame(minHeight: 34)
                            .bojiLiquidGlass(.frost(interactive: true), in: Capsule())
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("openFullCalendar")
                }
            }
            .sheet(isPresented: $showFullCalendar) {
                TrainingCalendarView(model: calendar, date: currentDate, onlyTrainingDays: $onlyTrainingDays) { selectCalendarDate($0, model: calendar) }
            }
            .onChange(of: scheduled.map(\.id)) { _, _ in showTemplates = false }
            .sheet(isPresented: $discussTraining) {
                let item = scheduled.count == 1 ? scheduled.first : nil
                CollaborationSheet(source: "training_home", context: .init(workoutID: item?.id, planID: item?.workout.planID ?? featured?.id,
                    planDayID: item?.workout.planDayID), suggestion: "请帮我安排下一次训练。", proposal: true)
            }
            .sheet(item: $scheduledPreview) { item in
                let open = Set(store.openWorkoutSessions.map(\.id))
                TrainingStartPreviewSheet(draft: item.workout, closesOldSessions: !open.isEmpty) {
                    scheduledPreview = nil
                    do {
                        let id = try store.startScheduled(item, closing: open)
                        lastOpenedWorkout = id
                        scheduledRoute = PlannedWorkoutRoute(recordID: id)
                    } catch { scheduleError = error.localizedDescription }
                }
            }
            .navigationDestination(item: $scheduledRoute) { route in
                if let id = route.recordID, let item = store.record(id) { WorkoutEditor(record: item) }
            }
            .alert("暂时无法开始", isPresented: Binding(get: { scheduleError != nil }, set: { if !$0 { scheduleError = nil } })) {
                Button("知道了") { scheduleError = nil }
            } message: { Text(scheduleError ?? "") }
            .sheet(isPresented: $showLibrary) { NavigationStack { TrainingProgramLibrary() } }
            .sheet(isPresented: $showBuilder) { TrainingProgramEditor() }
            .sheet(isPresented: $showCatalog, onDismiss: {
                libraryExercise = pendingLibraryExercise; pendingLibraryExercise = nil
            }) {
                NavigationStack { ExercisePicker { pendingLibraryExercise = $0; showCatalog = false } }
            }
            .sheet(item: $libraryExercise) { exercise in NavigationStack { WorkoutEditor(initialExercise: exercise) } }
    }
    private func scheduledCard(_ item: ScheduledWorkout, today: Bool) -> some View {
        let workout = item.workout
        return VStack(alignment: .leading, spacing: 12) {
            Text((today ? "今日" : "明日") + "单次安排 · " + dateFromISO(workout.occurredAt).formatted(date: .omitted, time: .shortened))
                .font(.caption).foregroundStyle(BojiStyle.graphite)
            Text(workout.title).font(BojiType.cardTitle)
            if let id = workout.planID, let version = workout.planVersion, store.record(id)?.serverVersion != version {
                Text("来源计划已变更，本次仍按这份单次安排执行。").font(.caption).foregroundStyle(BojiStyle.warn)
            }
            if !workout.notes.isEmpty { Text(workout.notes).font(.subheadline) }
            ForEach(workout.exercises) { exercise in
                HStack {
                    Text(exercise.name)
                    Spacer()
                    Text("\(exercise.sets.filter { $0.skipped != true }.count) 组")
                    if let t = exercise.targets { Text(targetsSummary(t, kind: exercise.kind, load: exercise.loadMode)).font(.caption) }
                }
            }
            ForEach(store.workoutProposals.filter { $0.recordID == item.id }) { proposal in
                WorkoutProposalReview(proposal: proposal)
            }
            CollaborationEntry(source: "training_home", context: .init(workoutID: item.id, planID: workout.planID, planDayID: workout.planDayID),
                title: "调整本次安排", suggestion: "请只调整本次训练。", proposal: true)
            if today {
                Button("开始本次训练") { scheduledPreview = item }
                    .buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("startScheduledWorkout_" + item.id)
            }
        }.padding(16).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private func selectCalendarDate(_ date: Date, model: TrainingCalendarModel) {
        selectedCalendarDate = date == model.today ? nil : date
    }

    private func tomorrowView(_ model: TrainingCalendarModel) -> some View {
        let records = primary == nil && !legacy.isEmpty ? legacy : featured.map { [$0] } ?? []
        let pages = records.compactMap { record in record.decoded(Page.self).map { (id: record.id, page: $0) } }
        let finished = trainingHomeWorkouts(store).filter { $0.workout.sessionIsClosed }
        let next = TrainingHomeSelection.resolve(plans: pages, workouts: finished, now: model.tomorrow, calendar: model.calendar)
        let day = pages.first { $0.id == next.planID }?.page.trainingDays.first { $0.id == next.dayID }
        return ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("明天预告").font(.bojiLabel).tracking(1).foregroundStyle(BojiStyle.graphite)
                if let day, !day.rest {
                    Text(day.title).font(.largeTitle.bold()).foregroundStyle(BojiStyle.ink)
                    ForEach(Array(day.template.exercises.enumerated()), id: \.offset) { index, exercise in
                        HStack(spacing: 10) {
                            Text(String(format: "%02d", index + 1)).font(.numeral(24)).foregroundStyle(BojiStyle.graphite)
                            Text(exercise.name).font(.headline)
                            Spacer()
                            Text("\(exercise.setCount) 组").font(.bojiLabel).foregroundStyle(BojiStyle.graphite)
                        }.padding(.vertical, 6)
                            .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
                    }
                } else {
                    EmptyCard(icon: "leaf", title: day?.title ?? "明天未安排训练", detail: "可以回到今天查看当前进度。")
                }
                Button("回到今天") { selectedCalendarDate = nil }.buttonStyle(BojiSecondaryButtonStyle())
                    .accessibilityIdentifier("calendarBackToToday")
            }.padding(18)
        }
    }
    private func legacyChoice(_ record: LocalRecord) -> some View {
        let title: String = record.decoded(Page.self)?.planShortTitle ?? record.title
        let selected = featured?.id == record.id
        let progress = legacySelection
        let completed: Bool = if case .completedToday = progress.state { progress.planID == record.id } else { false }
        return Button { selectedLegacyID = record.id } label: {
            HStack(spacing: 5) {
                if completed { Image(systemName: "checkmark.circle.fill").foregroundStyle(selected ? BojiStyle.signal : BojiStyle.green) }
                Text(title)
            }.font(.subheadline.weight(.medium)).padding(.horizontal, 15).padding(.vertical, 9)
                .foregroundStyle(selected ? BojiStyle.chalk : BojiStyle.green)
                .background(selected ? BojiStyle.green : BojiStyle.card, in: Capsule())
        }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("selectPlan_" + record.id)
            .accessibilityLabel(title + (completed ? "，今日已完成" : ""))
    }

}

@MainActor private func latestAgentPreWorkoutMemo(_ store: AppStore, draft: Workout) -> WorkoutPreFlightEstimate.PreWorkoutMemo? {
    let recent = store.tasks
        .filter { $0.status == "succeeded" && $0.purpose != "identify_equipment" && ($0.result?.isEmpty == false) }
        .sorted { $0.updatedAt > $1.updatedAt }
    for task in recent.prefix(12) {
        guard let result = AgentEditorialResult(task.result),
              dateFromISO(task.updatedAt) >= Date().addingTimeInterval(-14 * 86400),
              result.recordIDs.contains(where: { id in
                  guard let record = store.record(id), !record.archived, record.kind == "workout",
                        let source = record.decoded(Workout.self) else { return false }
                  if source.status == "planned" { return source == draft }
                  return draft.planID != nil && source.planID == draft.planID && source.planDayID == draft.planDayID
              }) else { continue }
        let candidateText = result.summary
        if let extracted = WorkoutPreFlightEstimate.PreWorkoutMemoParser.extract(from: candidateText) {
            return WorkoutPreFlightEstimate.PreWorkoutMemo(source: "Personal Agent 备忘", text: extracted, isAgent: true)
        }
    }
    return nil
}

@MainActor func trainingHomeWorkouts(_ store: AppStore) -> [(id: String, workout: Workout)] {
    store.visible("workout").compactMap { record in record.decoded(Workout.self).map { (record.id, $0) } }
}

/// Old standalone days remain separate records. The selector only groups them for browsing.
func legacyTrainingPlans(_ plans: [LocalRecord]) -> [LocalRecord] {
    plans.filter {
        guard let page = $0.decoded(Page.self) else { return false }
        return page.category == "training_plan" && page.active && page.trainingProgram == nil
    }.sorted { (dateFromISO($0.createdAt), $0.id) < (dateFromISO($1.createdAt), $1.id) }
}

private struct TrainingDayChoice: Identifiable {
    let recordID: String
    let day: TrainingDay
    var id: String { recordID + "/" + day.id }
}

private struct TrainingDaySelection {
    let choice: TrainingDayChoice
    var exercise: Int? = nil
}

private struct PlannedWorkoutRoute: Identifiable, Hashable {
    let id = UUID()
    var recordID: String? = nil
    var draft: Workout? = nil
    var closingSessionIDs: Set<String> = []
    var focus: Int? = nil
    var opensReview = false

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct TrainingDayContent: View {
    @Environment(AppStore.self) private var store
    var recordID: String
    var legacyPlans: [LocalRecord] = []
    var now = Date()
    var showsPlanStrip = true
    var programTitle: String? = nil
    var onOpenLibrary: (() -> Void)? = nil
    var onSelectLegacy: ((String) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var dayStripHeight: CGFloat = 68
    @State private var selectedDayID: String?
    @AppStorage("bojiLastOpenedWorkout") private var lastOpenedWorkout = ""
    @State private var pendingStart: (() -> Void)?
    @State private var confirmedWorkoutIDs: Set<String> = []
    private var otherSessions: [LocalRecord] { store.openWorkoutSessions.filter { $0.id != ongoing?.id } }
    private func confirmStart(_ action: @escaping () -> Void) {
        confirmedWorkoutIDs = ongoing == nil ? Set(otherSessions.map(\.id)) : []
        if confirmedWorkoutIDs.isEmpty { action() }
        else { pendingStart = action }
    }
    @State private var workoutRoute: PlannedWorkoutRoute?
    @State private var startPreview: PlannedWorkoutRoute?
    @State private var error: String?
    @State private var expandedExercise: Int?
    @State private var expandedDayID: String?
    @State private var showNotes = false
    @State private var showDayOverview = false
    @State private var pendingSelection: TrainingDaySelection?
    @State private var scrollRequest = UUID()
    @State private var scrollExercise: Int?
    @State private var planReplacement: PlanReplacement?
    @AppStorage("bojiSwipeReplaceLearned") private var swipeLearned = false
    private var record: LocalRecord? { store.record(recordID) }
    private var page: Page? { record?.decoded(Page.self) }
    private var selection: TrainingHomeSelection {
        TrainingHomeSelection.resolve(plans: page.map { [(recordID, $0)] } ?? [], workouts: trainingHomeWorkouts(store),
                                      now: Date(), calendar: .current, lastOpenedID: lastOpenedWorkout)
    }
    private var day: TrainingDay? {
        let days = page?.trainingDays ?? []
        return days.first { $0.id == selectedDayID } ?? days.first { $0.id == selection.dayID }
    }
    private var completedTodayID: String? {
        if case let .completedToday(id) = selection.state { return id }
        return nil
    }
    private var isViewingCompletedDay: Bool { completedTodayID != nil && day?.id == selection.dayID }
    private var dayChoices: [TrainingDayChoice] {
        guard let page else { return [] }
        if page.trainingProgram != nil {
            return page.trainingDays.map { TrainingDayChoice(recordID: recordID, day: $0) }
        }
        if onSelectLegacy != nil, legacyPlans.contains(where: { $0.id == recordID }) {
            return legacyPlans.compactMap { plan in
                guard let source = plan.decoded(Page.self), var day = source.trainingDays.first else { return nil }
                day.title = source.planShortTitle
                return TrainingDayChoice(recordID: plan.id, day: day)
            }
        }
        return page.trainingDays.map { TrainingDayChoice(recordID: recordID, day: $0) }
    }
    private var dayOverviewTitle: String {
        if let program = page?.trainingProgram { return program.schedule == "cycle" ? "循环总览" : "训练日总览" }
        return dayChoices.count > 1 ? "训练日总览" : "动作总览"
    }
    private var wrapsDaySelection: Bool {
        page?.trainingProgram?.schedule == "cycle" || (page?.trainingProgram == nil && dayChoices.count > 1)
    }
    private func adjacentDay(to day: TrainingDay, offset: Int) -> TrainingDayChoice? {
        let choices = dayChoices
        guard choices.count > 1, let index = choices.firstIndex(where: { $0.recordID == recordID && $0.day.id == day.id }) else { return nil }
        let next = index + offset
        return choices[safe: wrapsDaySelection ? (next + choices.count) % choices.count : next]
    }
    private func select(_ choice: TrainingDayChoice, exercise: Int? = nil, scroll: Bool = true) {
        if choice.recordID != recordID { onSelectLegacy?(choice.recordID) }
        selectedDayID = choice.day.id
        expandedExercise = exercise
        expandedDayID = choice.id
        showNotes = false
        error = nil
        if scroll {
            scrollExercise = exercise
            scrollRequest = UUID()
        }
    }
    private var ongoing: LocalRecord? {
        guard let day else { return nil }
        if case let .ongoing(id) = selection.state, selection.dayID == day.id { return store.record(id) }
        return store.visible("workout").first { record in
            guard let workout = record.decoded(Workout.self) else { return false }
            return workout.planID == recordID && workout.planDayID == (page?.trainingProgram != nil ? day.id : nil)
                && workout.isOngoingTraining(on: Date(), calendar: .current)
        }
    }
    var body: some View {
        Group {
        if let page, let day {
            ScrollViewReader { proxy in
            ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 计划切换条 + 总览收拢为单行（移除重复的上一天/下一天横条）
                HStack(spacing: 8) {
                    if let onOpenLibrary {
                        Button(action: onOpenLibrary) {
                            HStack(spacing: 6) {
                                Text(programTitle ?? page.title).font(BojiType.cardTitle).foregroundStyle(BojiStyle.ink).lineLimit(1)
                                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                            }.frame(minHeight: 36).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("openProgramLibrary")
                    }
                    Spacer(minLength: 6)
                    Button { showDayOverview = true } label: {
                        Label(dayOverviewTitle, systemImage: "list.bullet")
                            .font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                            .padding(.horizontal, 11).frame(minHeight: 34)
                            .bojiLiquidGlass(.frost(interactive: true), in: Capsule())
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("trainingDayOverview")
                }
                if showsPlanStrip, let program = page.trainingProgram { dayStrip(program, selected: day) }
                if isViewingCompletedDay, let id = completedTodayID, let workout = store.record(id)?.decoded(Workout.self) {
                    StampedSessionReceiptCard(recordID: id, workout: workout) { workoutRoute = PlannedWorkoutRoute(recordID: id, opensReview: true) }
                        .id(id).transition(.opacity)
                } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(day.title).font(.system(size: 28, weight: .bold)).foregroundStyle(BojiStyle.ink)
                            .accessibilityIdentifier("trainingPlanTitle")
                        Spacer(minLength: 4)
                        if !day.rest {
                            Text("\(day.template.exercises.count) 动作 · \(day.setCount) 组")
                                .font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                        }
                        Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { showNotes.toggle() } } label: {
                            Image(systemName: "info.circle").font(.subheadline).foregroundStyle(BojiStyle.graphite).frame(width: 34, height: 34)
                        }.accessibilityLabel("查看完整计划说明")
                    }
                    if day.rest {
                        Text("留出恢复的时间").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                    } else if let preview = homePreFlightEstimate {
                        readinessBento(preview)
                    }
                    if let workout = ongoing?.decoded(Workout.self) {
                        SetTicks(completed: workout.completedSets, total: workout.totalSets)
                        Text("本次已完成 \(workout.completedSets) / \(workout.totalSets) 组").font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                }
                if showNotes {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(page.programSummary).font(.subheadline.bold())
                        if !page.body.isEmpty { Text(page.body).font(.subheadline).textSelection(.enabled) }
                        if day.notes != page.body && !day.notes.isEmpty { Text(day.notes).font(.subheadline) }
                        if page.trainingProgram == nil, !(page.trainingTemplate?.weekdays ?? []).isEmpty { PlanWeekStrip(weekdays: page.trainingTemplate?.weekdays ?? []) }
                        NavigationLink { HistoryView(recordID: recordID) } label: { Label("计划修改历史", systemImage: "clock.arrow.circlepath") }.font(.caption)
                    }.bojiCard().accessibilityIdentifier("planOverview")
                }
                if day.rest {
                    Label("今天可以休息，也可以手动选择另一个训练日。", systemImage: "leaf.fill").font(.subheadline).bojiCard()
                    if page.trainingProgram?.schedule == "cycle", !isViewingCompletedDay {
                        Button("完成休息日，进入下一天") {
                            do {
                                var rest = Workout(); rest.title = "休息 · " + day.title; rest.status = "completed"
                                rest.planID = recordID; rest.planDayID = day.id; rest.planVersion = record?.serverVersion
                                rest.notes = "已完成计划中的休息日"; try store.save(rest)
                            } catch { self.error = error.localizedDescription; return }
                            if let next = adjacentDay(to: day, offset: 1) { select(next) }
                        }.buttonStyle(BojiSecondaryButtonStyle())
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("今日动作").font(BojiType.eyebrow).foregroundStyle(BojiStyle.graphite).padding(.bottom, 4)
                        ForEach(Array(day.template.exercises.enumerated()), id: \.offset) { index, exercise in
                            exerciseCard(exercise, number: index, day: day)
                                .id("exercise-\(index)")
                        }
                    }
                }
                }
                ErrorNotice(message: error)
            }.id("day-top").padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 32)
            }.refreshable { await store.sync() }
            .bojiSoftScrollEdges()
            .onChange(of: scrollRequest) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    if let scrollExercise {
                        proxy.scrollTo("exercise-\(scrollExercise)", anchor: .bottom)
                    } else {
                        proxy.scrollTo("day-top", anchor: .top)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isViewingCompletedDay, let id = completedTodayID {
                    receiptDock(id: id, day: day)
                } else if !day.rest && !day.template.exercises.isEmpty {
                    BojiDropletActionButton(
                        title: ongoing == nil ? "开始训练" : "继续训练",
                        icon: "play.fill",
                        tone: .ink,
                        height: 54
                    ) { previewStart() }
                    .accessibilityIdentifier("workoutFromPlan")
                    .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 10)
                }
            }
            }
        } else if let program = page?.trainingProgram, selection.state == .unscheduledRest {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if showsPlanStrip { dayStrip(program, selected: nil) }
                    else {
                        Button("训练日总览", systemImage: "list.bullet") { showDayOverview = true }
                            .buttonStyle(BojiSecondaryButtonStyle()).accessibilityIdentifier("trainingDayOverview")
                    }
                    EmptyCard(icon: "leaf.fill", title: "今天未安排训练", detail: "好好恢复，也可以从上方选择任意一天加练。")
                        .accessibilityIdentifier("trainingUnscheduledRest")
                }.padding(.horizontal, 18).padding(.bottom, 24)
            }.refreshable { await store.sync() }
        }
        }
            .onChange(of: Calendar.current.startOfDay(for: now)) { _, _ in selectedDayID = nil }
            .alert("还有未完成的训练", isPresented: Binding(get: { pendingStart != nil }, set: { if !$0 { pendingStart = nil } })) {
                Button("取消", role: .cancel) { pendingStart = nil }
                Button("结束旧训练并开始") { let action = pendingStart; pendingStart = nil; action?() }
            } message: { Text("开始新的训练会结束旧训练，已记录的组会保留。") }
            .sheet(isPresented: $showDayOverview, onDismiss: {
                if let selection = pendingSelection {
                    pendingSelection = nil
                    select(selection.choice, exercise: selection.exercise)
                }
            }) {
                if let page {
                    TrainingDayOverview(title: dayOverviewTitle, summary: page.trainingProgram != nil ? page.title : nil,
                                        choices: dayChoices, selectedID: day.map { TrainingDayChoice(recordID: recordID, day: $0).id } ?? "") { selection in
                        pendingSelection = selection
                        showDayOverview = false
                    }.paperSheet()
                }
            }.sheet(item: $planReplacement) { request in
                NavigationStack {
                    ExerciseReplacementPicker(exercise: request.exercise, excluded: request.excluded) { chosen, _ in
                        // 等换动作页关闭后再进入训练页，避免两个转场叠在一起。
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { applyReplacement(request, with: chosen) }
                    }
                }.paperSheet()
            }
            .sheet(item: $startPreview) { route in
                if let draft = route.draft {
                    TrainingStartPreviewSheet(draft: draft, closesOldSessions: !route.closingSessionIDs.isEmpty) {
                        BojiHaptics.tap()
                        startPreview = nil
                        workoutRoute = route
                    }
                }
            }
            .navigationDestination(item: $workoutRoute) { route in
                if let id = route.recordID, let record = store.record(id) {
                    if route.opensReview { WorkoutReviewView(recordID: id) }
                    else { WorkoutEditor(record: record, exerciseIndex: route.focus) }
                } else if let draft = route.draft {
                    WorkoutEditor(exerciseIndex: route.focus, planDraft: draft, closingSessionIDs: route.closingSessionIDs, autoStart: true)
                }
            }
    }
    private func receiptDock(id: String, day: TrainingDay) -> some View {
        BojiGlassContainer(spacing: 12) {
            HStack(spacing: 8) {
                Button("完整回顾") { workoutRoute = PlannedWorkoutRoute(recordID: id, opensReview: true) }
                    .lineLimit(1)
                    .padding(.horizontal, 14).frame(minHeight: 46).foregroundStyle(BojiStyle.chalk)
                    .bojiLiquidGlass(.inkTint(interactive: true), in: Capsule())
                    .accessibilityIdentifier("reviewCompletedWorkout")
                if let next = adjacentDay(to: day, offset: 1) {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { select(next) }
                    } label: {
                        Label("预览下一天 · " + next.day.title, systemImage: "arrow.right")
                            .lineLimit(1).minimumScaleFactor(0.82)
                            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(BojiStyle.iron)
                            .bojiLiquidGlass(.signalTint(interactive: true), in: Capsule())
                    }.accessibilityIdentifier("previewNextTrainingDay")
                    if !day.rest {
                        Button { previewStart() } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BojiStyle.chalk)
                                .frame(width: 46, height: 46)
                                .bojiLiquidGlass(.inkTint(interactive: true), in: Circle())
                                .contentShape(Circle())
                        }.accessibilityLabel("重新开始今天训练").accessibilityIdentifier("restartTodayTraining")
                    }
                } else if !day.rest {
                    Button { previewStart() } label: {
                        Text("再练一次").padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(BojiStyle.iron)
                            .bojiLiquidGlass(.signalTint(interactive: true), in: Capsule())
                    }.accessibilityIdentifier("workoutFromPlan")
                }
            }
            .font(.subheadline.weight(.bold)).buttonStyle(BojiPressStyle())
        }
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 10)
    }
    private var homePreFlightEstimate: WorkoutPreFlightEstimate? {
        let dayStart = Calendar.current.startOfDay(for: now).timeIntervalSinceReferenceDate
        let taskSig = "\(store.tasks.count):\(store.tasks.first?.id ?? ""):\(store.tasks.first?.updatedAt ?? "")"
        let restSig = "\(Int(RestPresets.seconds(betweenExercises: false)))-\(Int(RestPresets.seconds(betweenExercises: true)))"
        let cacheKey = "\(store.recordsRevision)|\(recordID)|\(day?.id ?? "")|\(taskSig)|\(restSig)|\(Int(dayStart))"
        if TrainingHubCache.preFlightKey == cacheKey {
            return TrainingHubCache.preFlightValue
        }
        guard let draft = try? makeDraft(), !draft.exercises.isEmpty else {
            TrainingHubCache.preFlightKey = cacheKey
            TrainingHubCache.preFlightValue = nil
            return nil
        }
        let bodyWeight = store.visible("body").compactMap { $0.decoded(BodyMeasurement.self) }
            .filter { $0.weightKg != nil && dateFromISO($0.occurredAt) <= now && dateFromISO($0.occurredAt) != .distantPast }
            .max { dateFromISO($0.occurredAt) < dateFromISO($1.occurredAt) }?.weightKg
        let computed = WorkoutPreFlightEstimate(
            draft: draft,
            history: trainingHomeWorkouts(store).map(\.workout),
            entries: store.analyticsEntries,
            agentMemo: latestAgentPreWorkoutMemo(store, draft: draft),
            latestWeightKg: bodyWeight,
            setRestSeconds: Int(RestPresets.seconds(betweenExercises: false)),
            exerciseRestSeconds: Int(RestPresets.seconds(betweenExercises: true)),
            now: now
        )
        TrainingHubCache.preFlightKey = cacheKey
        TrainingHubCache.preFlightValue = computed
        return computed
    }

    /// 首页高点击感战前状态 Bento 双卡 + 精致练前备忘胶囊。
    @ViewBuilder private func readinessBento(_ estimate: WorkoutPreFlightEstimate) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        VStack(alignment: .leading, spacing: 9) {
            layout {
                // 左卡：墨黑本次计划容量 / 预计用时卡
                Button { previewStart() } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(estimate.battle?.targetVolumeKg != nil ? "本次计划容量" : "本次训练预估")
                                .font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right").font(.caption2.bold())
                                .foregroundStyle(BojiStyle.signal)
                                .frame(width: 22, height: 22)
                                .background(BojiStyle.signal.opacity(0.16), in: Circle())
                        }
                        if let battle = estimate.battle, let target = battle.targetVolumeKg {
                            HStack(alignment: .lastTextBaseline, spacing: 3) {
                                Text(target.formatted(.number.precision(.fractionLength(0)))).font(.numeral(28)).foregroundStyle(BojiStyle.chalk)
                                    .minimumScaleFactor(0.7).lineLimit(1)
                                Text("kg").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                            }
                            Text("上次 \(battle.volumeKg.formatted(.number.precision(.fractionLength(0))))" + (battle.averageRPE.map { " · RPE \($0.short)" } ?? ""))
                                .font(.caption2).foregroundStyle(BojiStyle.ash).lineLimit(1)
                        } else {
                            HStack(alignment: .lastTextBaseline, spacing: 3) {
                                Text("~\(estimate.minutes)").font(.numeral(28)).foregroundStyle(BojiStyle.chalk)
                                Text("分钟").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                            }
                            Text(estimate.intensity.rawValue).font(.caption2).foregroundStyle(BojiStyle.ash).lineLimit(1)
                        }
                        if let prHint = estimate.battle?.prHint {
                            Text(prHint).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(BojiStyle.signal)
                                .lineLimit(1).padding(.horizontal, 6).padding(.vertical, 3)
                                .background(BojiStyle.signal.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }.frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
                        .bojiFocusGlassCard(radius: 18, inset: 12, dark: true, tint: BojiStyle.ink.opacity(0.80), interactive: true)
                }.buttonStyle(BojiPressStyle())

                // 右卡：暖白目标肌群恢复度环形仪
                Button { previewStart() } label: {
                    let lead = estimate.recoveries.first
                    let others = Array(estimate.recoveries.dropFirst().prefix(2))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("恢复估算").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(BojiStyle.graphite)
                                .frame(width: 22, height: 22).background(BojiStyle.sunk, in: Circle())
                        }
                        if let lead {
                            HStack(spacing: 9) {
                                ZStack {
                                    Circle().stroke(BojiStyle.sunk, lineWidth: 4)
                                    Circle().trim(from: 0, to: Double(lead.meter) / 100)
                                        .stroke(lead.isFatigued ? BojiStyle.warn : BojiStyle.ink, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                    Text(lead.percentText).font(.system(size: 10, weight: .bold)).monospacedDigit()
                                        .foregroundStyle(BojiStyle.ink).minimumScaleFactor(0.75).lineLimit(1)
                                }.frame(width: 42, height: 42)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(lead.title).font(.caption.bold()).foregroundStyle(BojiStyle.ink).lineLimit(1)
                                    Text("\(lead.statusText) · \(lead.weeklySets)/\(lead.weeklyTarget) 组").font(.caption2).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                                }
                            }
                            if !others.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(others) { item in
                                        HStack(spacing: 3) {
                                            Circle().fill(item.isFatigued ? BojiStyle.warn : BojiStyle.ink).frame(width: 5, height: 5)
                                            Text("\(item.title) \(item.percentText)").font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(BojiStyle.graphite).lineLimit(1).minimumScaleFactor(0.8)
                                        }
                                    }
                                }
                            }
                        } else {
                            Text("暂无记录").font(.subheadline.bold()).foregroundStyle(BojiStyle.ink)
                            Text("点击查看战前简报").font(.caption2).foregroundStyle(BojiStyle.graphite)
                        }
                    }.frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
                        .bojiFocusGlassCard(radius: 18, inset: 12, dark: false, interactive: true)
                }.buttonStyle(BojiPressStyle())
            }

            if let memo = estimate.memo {
                Button { previewStart() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: memo.isAgent ? "sparkles" : "note.text")
                            .font(.caption.bold()).foregroundStyle(BojiStyle.ink)
                            .frame(width: 26, height: 26).background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 8))
                        Text(memo.text).font(.caption.weight(.medium)).foregroundStyle(BojiStyle.ink)
                            .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(BojiStyle.graphite)
                    }.padding(.horizontal, 12).padding(.vertical, 9)
                        .bojiLiquidGlass(.frost(tint: BojiStyle.card.opacity(0.58), interactive: true), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }.buttonStyle(BojiPressStyle())
            }
        }
    }
    private func dayStrip(_ program: TrainingProgram, selected: TrainingDay?) -> some View {
        let progress = selection
        let completedDayID: String? = if case .completedToday = progress.state { progress.dayID } else { nil }
        return GeometryReader { geometry in
            let count = program.days.count
            let available = max(0, geometry.size.width - CGFloat(max(0, count - 1)) * 6)
            if count > 5 || dynamicTypeSize.isAccessibilitySize || available < 46 * CGFloat(count) + 60 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        dayStripRow(program, selectedID: selected?.id, progressID: progress.dayID, completedID: completedDayID,
                                    collapsedWidth: 50, expandedWidth: 156)
                    }.scrollIndicators(.hidden).scrollClipDisabled()
                        .onAppear { if let selected { proxy.scrollTo(selected.id, anchor: .center) } }
                        .onChange(of: selected?.id) { _, id in
                            guard let id else { return }
                            withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.74)) {
                                proxy.scrollTo(id, anchor: .center)
                            }
                        }
                }
            } else {
                let neighbors = CGFloat(max(count - 1, 1))
                let expanded = selected == nil ? available / CGFloat(max(1, count))
                    : min(170, available - 46 * CGFloat(max(0, count - 1)), available * 2.8 / (neighbors + 2.8))
                dayStripRow(program, selectedID: selected?.id, progressID: progress.dayID, completedID: completedDayID,
                            collapsedWidth: max(46, (available - expanded) / neighbors), expandedWidth: expanded)
            }
        }.frame(height: dayStripHeight).accessibilityElement(children: .contain).accessibilityIdentifier("trainingDayStrip")
    }

    private func dayStripRow(_ program: TrainingProgram, selectedID: String?, progressID: String?, completedID: String?,
                             collapsedWidth: CGFloat, expandedWidth: CGFloat) -> some View {
        BojiGlassContainer(spacing: 10) {
        HStack(spacing: 6) {
            ForEach(Array(program.days.enumerated()), id: \.element.id) { index, day in
                let selected = day.id == selectedID
                let current = day.id == progressID
                let complete = day.id == completedID
                let number = program.schedule == "cycle" ? String(format: "%02d", index + 1)
                    : day.template.weekdays.compactMap { ["一","二","三","四","五","六","日"][safe: $0 - 1] }.joined(separator: "/")
                let tileShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                Button {
                    if !selected && !reduceMotion { BojiHaptics.tick() }
                    withAnimation(reduceMotion ? nil : BojiMotion.segment) {
                        select(TrainingDayChoice(recordID: recordID, day: day), scroll: false)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 2) {
                            Text(number.isEmpty ? String(format: "%02d", index + 1) : number)
                                .font(.numeral(16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                            Spacer(minLength: 0)
                            if complete {
                                Image(systemName: "checkmark").font(.caption2.bold())
                                    .foregroundStyle(selected ? BojiStyle.signal : BojiStyle.ink)
                            } else {
                                Circle().fill(selected || current ? BojiStyle.signal : BojiStyle.line).frame(width: 7, height: 7)
                            }
                        }
                        if selected {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(day.title).font(.caption.bold()).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                Text(day.rest ? "休息日" : "\(day.template.exercises.count) 动作 · \(day.setCount) 组")
                                    .font(.caption2).foregroundStyle(BojiStyle.ash).fixedSize(horizontal: true, vertical: false)
                            }.frame(width: expandedWidth - 16, alignment: .leading)
                                .transition(reduceMotion ? .identity : .asymmetric(
                                    insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.08)),
                                    removal: .opacity.animation(.easeOut(duration: 0.10))))
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 8).padding(.vertical, 8)
                        .frame(width: selected ? expandedWidth : collapsedWidth, height: dayStripHeight, alignment: .topLeading)
                        .clipped().foregroundStyle(selected ? BojiStyle.chalk : BojiStyle.ink)
                        .bojiLiquidGlass(selected ? .inkTint(interactive: true) : .frost(tint: BojiStyle.card.opacity(0.62), interactive: true), in: tileShape)
                        .contentShape(tileShape)
                }.buttonStyle(BojiPressStyle(haptic: false, strength: 0.95)).id(day.id)
                    .accessibilityIdentifier("trainingDay_" + day.id)
                    .accessibilityLabel("第 \(index + 1) 天，" + day.title + (complete ? "，今日已完成" : current ? "，当前进度" : ""))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        }
    }
    private func exerciseCard(_ exercise: TemplateExercise, number: Int, day: TrainingDay) -> some View {
        let choiceID = TrainingDayChoice(recordID: recordID, day: day).id
        let expanded = expandedDayID == choiceID && expandedExercise == number
        return TrainingActionCard(exercise: exercise, number: number,
                           prescription: page?.trainingProgram == nil ? page.map { TrainingPlanContent(page: $0).prescriptions[number] } ?? nil : nil,
                           expanded: expanded,
                           onOpen: { start(focus: number) },
                           onExpand: {
                               withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
                                   expandedDayID = choiceID
                                   expandedExercise = expanded ? nil : number
                               }
                           },
                           onReplace: { openReplacement(number) }, showSwipeHint: number == 0 && !swipeLearned)
    }
    /// 在计划页直接打开换动作，不先进入训练页。确认后才建立（或沿用）这次训练并换掉对应动作，然后进入训练、定位到新动作。
    private func openReplacement(_ index: Int) {
        guard let template = day?.template.exercises[safe: index] else { return }
        swipeLearned = true
        let current = ongoing?.decoded(Workout.self)?.exercises.first { $0.sourceExerciseIndex == index && $0.sets.contains { !$0.completed && $0.skipped != true } }
        let others = Set(day?.template.exercises.enumerated().filter { $0.offset != index }.compactMap(\.element.catalogID) ?? [])
        planReplacement = PlanReplacement(index: index, exercise: current ?? template.asExercise, excluded: others, planID: recordID, dayID: day?.id)
    }
    private func applyReplacement(_ request: PlanReplacement, with chosen: Exercise) {
        guard request.planID == recordID, request.dayID == day?.id else { return }
        confirmStart { applyConfirmedReplacement(request, with: chosen) }
    }
    private func applyConfirmedReplacement(_ request: PlanReplacement, with chosen: Exercise) {
        do {
            let current = ongoing
            var workout = try current?.decoded(Workout.self) ?? makeDraft()
            guard let target = workout.exercises.first(where: { $0.sourceExerciseIndex == request.index && $0.sets.contains { !$0.completed && $0.skipped != true } })
            else { throw APIError(message: "这个动作已经完成，无法更换。") }
            _ = try workout.replaceExercise(id: target.id, with: chosen, reason: "")
            try workout.validateForSaving()
            let id = if let current { try store.save(workout, id: current.id) }
                     else { try store.createWorkout(workout, closing: confirmedWorkoutIDs) }
            workoutRoute = PlannedWorkoutRoute(recordID: id, focus: request.index)
        } catch { self.error = error.localizedDescription }
    }
    private func makeDraft() throws -> Workout {
        guard let record else { throw APIError(message: "来源计划已找不到，请返回训练主页。") }
        return try store.workoutDraft(from: record, dayID: page?.trainingProgram == nil ? nil : day?.id)
    }
    private func previewStart() {
        if let ongoing { workoutRoute = PlannedWorkoutRoute(recordID: ongoing.id); return }
        do {
            startPreview = PlannedWorkoutRoute(draft: try makeDraft(), closingSessionIDs: Set(otherSessions.map(\.id)))
        } catch { self.error = error.localizedDescription }
    }
    private func start(focus: Int) {
        if let ongoing { workoutRoute = PlannedWorkoutRoute(recordID: ongoing.id, focus: focus); return }
        do {
            let route = PlannedWorkoutRoute(draft: try makeDraft(), closingSessionIDs: Set(otherSessions.map(\.id)), focus: focus)
            confirmStart { workoutRoute = route }
        } catch { self.error = error.localizedDescription }
    }
}

private struct TrainingStartPreviewSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let draft: Workout
    let closesOldSessions: Bool
    let onStart: () -> Void
    @State private var appeared = false
    @State private var pulse = false

    var body: some View {
        let now = Date()
        let bodyWeight = store.visible("body").compactMap { $0.decoded(BodyMeasurement.self) }
            .filter { reading in reading.weightKg != nil && dateFromISO(reading.occurredAt) <= now && dateFromISO(reading.occurredAt) != .distantPast }
            .max { dateFromISO($0.occurredAt) < dateFromISO($1.occurredAt) }?.weightKg
        let estimate = WorkoutPreFlightEstimate(draft: draft, history: trainingHomeWorkouts(store).map(\.workout),
                                               entries: store.analyticsEntries, agentMemo: latestAgentPreWorkoutMemo(store, draft: draft),
                                               latestWeightKg: bodyWeight,
                                               setRestSeconds: Int(RestPresets.seconds(betweenExercises: false)),
                                               exerciseRestSeconds: Int(RestPresets.seconds(betweenExercises: true)), now: now)
        let sheetMood: BojiAmbientMood = estimate.recoveries.contains(where: \.isFatigued) ? .trainingFatigued : .trainingReady
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                cockpit(estimate)
                if !estimate.recoveries.isEmpty { recoveryCard(estimate.recoveries) }
                if let memo = estimate.memo { memoCard(memo) }
                route
            }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 28)
        }
        .defaultScrollAnchor(.top).scrollBounceBehavior(.basedOnSize)
        .bojiSoftScrollEdges()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                if closesOldSessions {
                    Label {
                        Text("开始本次训练将自动结束旧训练（已有记录会保留）").foregroundStyle(BojiStyle.ink)
                    } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(BojiStyle.warn) }
                        .font(.footnote)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .bojiLiquidGlass(.frost(tint: BojiStyle.warn.opacity(0.14), interactive: false), in: Capsule())
                }
                BojiGlassContainer(spacing: 14) {
                    HStack(spacing: 10) {
                        Button("先不练") { dismiss() }
                            .buttonStyle(BojiSecondaryButtonStyle())
                            .accessibilityIdentifier("cancelStartWorkout")
                            .frame(width: 92)
                        BojiSlideToConfirm(
                            title: closesOldSessions ? "滑动结束旧练并开练" : "滑动开始本次训练",
                            confirmedTitle: "准备出发",
                            icon: "play.fill",
                            onConfirm: onStart
                        )
                        .accessibilityIdentifier("confirmStartWorkout")
                    }
                }
            }.bojiStickyDock()
        }
        .paperSheet()
        .presentationBackground { BojiAmbientCanvas(mood: sheetMood) }
        .presentationDetents([.large]).presentationDragIndicator(.visible)
        .onAppear { appeared = true; pulse = true }
    }

    private func cockpit(_ estimate: WorkoutPreFlightEstimate) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    BojiPulse(color: BojiStyle.signal, size: 7, pulsing: true)
                    Text("准备就绪 · 预计 \(estimate.minutes) 分钟").font(BojiType.caption.weight(.bold))
                        .accessibilityIdentifier("trainingPreFlight")
                }.foregroundStyle(BojiStyle.signal)
                Spacer()
                Text("\(draft.exercises.count) 动作 · \(draft.totalSets) 组").font(BojiType.caption).foregroundStyle(BojiStyle.ash)
            }
            Text(draft.title).font(.system(size: 26, weight: .bold)).foregroundStyle(BojiStyle.chalk)
                .accessibilityAddTraits(.isHeader)

            Rectangle().fill(BojiStyle.ironLine).frame(height: 1)

            if let battle = estimate.battle, battle.volumeKg > 0 {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(battle.daysAgo == 0 ? "上次同日 · 今天" : "上次同日 · \(battle.daysAgo) 天前")
                            .font(.caption2).foregroundStyle(BojiStyle.ash)
                        HStack(alignment: .lastTextBaseline, spacing: 3) {
                            Text(battle.volumeKg.formatted(.number.precision(.fractionLength(0)))).font(.numeral(28)).foregroundStyle(BojiStyle.chalk)
                            Text("kg").font(.caption2).foregroundStyle(BojiStyle.ash)
                        }
                        Text("\(battle.completedSets)/\(battle.totalSets) 组" + (battle.averageRPE.map { " · 均 RPE \($0.short)" } ?? ""))
                            .font(.caption2).foregroundStyle(BojiStyle.ash)
                    }.frame(maxWidth: .infinity, alignment: .leading)

                    if let target = battle.targetVolumeKg {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("本次计划容量").font(.caption2.weight(.bold)).foregroundStyle(BojiStyle.signal)
                            Text("\(target.formatted(.number.precision(.fractionLength(0)))) kg")
                                .font(.numeral(24)).foregroundStyle(BojiStyle.signal).minimumScaleFactor(0.75).lineLimit(1)
                            if let prHint = battle.prHint {
                                Text(prHint).font(.caption2).foregroundStyle(BojiStyle.chalk).fixedSize(horizontal: false, vertical: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(BojiStyle.signal.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(BojiStyle.signal.opacity(0.32), lineWidth: 1) }
                    }
                }
            } else {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("强度评估").font(.caption2).foregroundStyle(BojiStyle.ash)
                        Text(estimate.intensity.rawValue).font(.headline).foregroundStyle(BojiStyle.chalk)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("预估消耗").font(.caption2).foregroundStyle(BojiStyle.ash)
                        Text("\(estimate.calories.lowerBound)–\(estimate.calories.upperBound) kcal").font(.numeral(22)).foregroundStyle(BojiStyle.signal)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .bojiFocusGlassCard(radius: 22, inset: 16, dark: true, tint: BojiStyle.ink.opacity(0.80))
    }

    private func recoveryCard(_ items: [WorkoutPreFlightEstimate.MuscleRecovery]) -> some View {
        let columnCount = items.count == 3 ? 3 : min(2, max(1, items.count))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: columnCount)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("肌群恢复估算与本周组数").font(BojiType.cardTitle).foregroundStyle(BojiStyle.ink)
                Spacer()
                Text("近 7 天细分推算").font(.caption2).foregroundStyle(BojiStyle.graphite)
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(items) { item in
                    muscleRecoveryDial(item, compact: columnCount == 3)
                }
            }
        }.bojiFocusGlassCard(radius: 20, inset: 14, dark: false)
    }

    private func muscleRecoveryDial(_ item: WorkoutPreFlightEstimate.MuscleRecovery, compact: Bool) -> some View {
        let ringSize: CGFloat = compact ? 52 : 60
        let ringColor: Color = item.isFatigued ? BojiStyle.warn : (item.meter >= 95 ? BojiStyle.green : BojiStyle.ink)
        let weeklyFraction = min(1.0, Double(item.weeklySets) / Double(max(1, item.weeklyTarget)))
        return VStack(spacing: 7) {
            ZStack {
                // 外圈：恢复度圆盘轨道与进度弧
                Circle()
                    .stroke(BojiStyle.sunk, lineWidth: compact ? 5.5 : 6.5)
                Circle()
                    .trim(from: 0, to: CGFloat(item.meter) / 100)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: compact ? 5.5 : 6.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                // 内圈：本周容量完成度微环
                Circle()
                    .stroke(BojiStyle.line.opacity(0.6), lineWidth: 2.5)
                    .padding(compact ? 7 : 8.5)
                Circle()
                    .trim(from: 0, to: weeklyFraction)
                    .stroke(BojiStyle.ink.opacity(0.45), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(compact ? 7 : 8.5)
                Text(item.percentText)
                    .font(.numeral(compact ? 14 : 16, weight: .bold))
                    .foregroundStyle(item.isFatigued ? BojiStyle.warn : BojiStyle.ink)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
            }
            .frame(width: ringSize, height: ringSize)

            VStack(spacing: 2) {
                Text(item.title)
                    .font(.caption.bold())
                    .foregroundStyle(BojiStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("本周 \(item.weeklySets)/\(item.weeklyTarget) 组")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(item.isFatigued ? BojiStyle.warn : BojiStyle.graphite)
                    .lineLimit(1)
                Text(item.detailText)
                    .font(.system(size: 10))
                    .foregroundStyle(BojiStyle.graphite)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(BojiStyle.card.opacity(0.68), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.55), lineWidth: 0.85) }
        .accessibilityElement(children: .combine)
    }

    private func memoCard(_ memo: WorkoutPreFlightEstimate.PreWorkoutMemo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: memo.isAgent ? "sparkles" : "note.text")
                .font(.caption.bold()).foregroundStyle(BojiStyle.ink)
                .frame(width: 28, height: 28).background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(memo.source).font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                Text(memo.text).font(BojiType.subbody.weight(.medium)).foregroundStyle(BojiStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).bojiFocusGlassCard(radius: 16, inset: 13, dark: false)
    }

    private var route: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("今日动作顺序 · \(draft.exercises.count) 动作")
                .font(BojiType.eyebrow).foregroundStyle(BojiStyle.graphite).accessibilityIdentifier("trainingPreFlightRoute")
            VStack(spacing: 0) {
                ForEach(Array(draft.exercises.enumerated()), id: \.element.id) { index, exercise in
                    HStack(alignment: .center, spacing: 10) {
                        Text(String(format: "%02d", index + 1)).font(.numeral(16)).foregroundStyle(BojiStyle.graphite).frame(width: 22, alignment: .leading)
                        Text(exercise.name).font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                        Spacer(minLength: 6)
                        let target = exercise.targets.map { targetsSummary($0, kind: exercise.kind, load: exercise.loadMode) } ?? ""
                        Text("\(exercise.sets.count) 组" + (target.isEmpty ? "" : " · " + target))
                            .font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                    }.padding(.vertical, 8).accessibilityElement(children: .combine)
                    if index < draft.exercises.count - 1 { Divider() }
                }
            }.bojiCard(radius: 16, inset: 12)
        }.foregroundStyle(BojiStyle.ink)
    }
}

private struct TrainingDayOverview: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    var summary: String?
    var choices: [TrainingDayChoice]
    var selectedID: String
    var onSelect: (TrainingDaySelection) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let summary { Text(summary).font(.subheadline).foregroundStyle(BojiStyle.graphite) }
                    Text("选一天查看安排，也可以直接打开某个动作。").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        section(choice, number: index + 1)
                    }
                }.padding(18)
            }.pageCanvas().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }

    private func section(_ choice: TrainingDayChoice, number: Int) -> some View {
        let selected = choice.id == selectedID
        return VStack(alignment: .leading, spacing: 0) {
            Button { onSelect(TrainingDaySelection(choice: choice)) } label: {
                HStack(spacing: 10) {
                    Text(String(format: "%02d", number)).font(.numeral(24)).foregroundStyle(BojiStyle.graphite)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(choice.day.title).font(.headline)
                        Text(choice.day.rest ? "休息日" : "\(choice.day.template.exercises.count) 个动作 · \(choice.day.setCount) 组")
                            .font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(BojiPressStyle())
                .accessibilityIdentifier("overviewDay\(number)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            if !choice.day.rest {
                ForEach(Array(choice.day.template.exercises.enumerated()), id: \.offset) { index, exercise in
                    Divider()
                    Button { onSelect(TrainingDaySelection(choice: choice, exercise: index)) } label: {
                        HStack(spacing: 10) {
                            Text(exercise.name).font(.subheadline)
                            Spacer()
                            Text("\(exercise.setCount) 组").font(.caption).foregroundStyle(BojiStyle.graphite)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(BojiStyle.muted).accessibilityHidden(true)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("overviewDay\(number)Exercise\(index + 1)")
                }
            }
        }.foregroundStyle(BojiStyle.ink).bojiCard()
    }
}

struct TrainingProgramLibrary: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showBuilder = false
    @State private var error: String?
    @State private var resumedDraft: ProgramDraftRoute?
    private var plans: [LocalRecord] { store.visible("page").filter { $0.decoded(Page.self)?.category == "training_plan" } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("你的每一种练法，都留在这里。") .font(.subheadline).foregroundStyle(.secondary)
                Button { showBuilder = true } label: { Label("新建计划", systemImage: "plus") }
                    .buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("newTrainingProgram")
                ForEach(store.programDrafts) { draft in
                    Button {
                        resumedDraft = ProgramDraftRoute(id: draft.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("继续编辑草稿", systemImage: "square.and.pencil").font(.headline)
                            Text((try? JSONDecoder().decode(TrainingProgramDraftContent.self, from: draft.payload))?.page.title ?? "未完成的计划").font(.subheadline)
                            Text(draft.updatedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(BojiStyle.graphite)
                        }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
                    }.buttonStyle(.plain).accessibilityIdentifier("libraryDraft_" + draft.id)
                }
                ForEach(plans) { record in
                    if let page = record.decoded(Page.self) {
                        VStack(alignment: .leading, spacing: 12) {
                            NavigationLink { TrainingPlanView(recordID: record.id) } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack { Text(page.title).font(.headline); Spacer(); Image(systemName: "chevron.right").font(.caption) }
                                    Text(page.programSummary).font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("libraryPlan_" + record.id)
                            HStack {
                                LabelPill(text: store.profile.activeTrainingProgramID == record.id ? "当前计划" : page.active ? "备选" : "历史 / 特殊安排")
                                Spacer()
                                if store.profile.activeTrainingProgramID != record.id {
                                    Button("设为当前") {
                                        do { var profile = store.profile; profile.activeTrainingProgramID = record.id; try store.save(profile, id: "profile"); dismiss() }
                                        catch { self.error = error.localizedDescription }
                                    }.font(.caption.weight(.semibold)).accessibilityIdentifier("activateProgram_" + record.id)
                                }
                            }
                        }.bojiCard()
                    }
                }
                Text("打开旧计划临时练一次，不会切换当前计划。").font(.caption).foregroundStyle(.secondary)
                ErrorNotice(message: error)
            }.padding(18)
        }.pageCanvas().navigationTitle("计划库").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(isPresented: $showBuilder) { TrainingProgramEditor() }
            .sheet(item: $resumedDraft) { route in TrainingProgramEditor(recordID: route.recordID) }
    }
}

private struct ProgramDraftRoute: Identifiable {
    var id: String
    var recordID: String? { id == "new-training-program" ? nil : id }
}

struct PlanReplacement: Identifiable {
    let id = newID()
    var index: Int
    var exercise: Exercise
    var excluded: Set<String>
    var planID: String
    var dayID: String?
}
extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor extension AppStore {
    func prepareDaySelectionValidation(legacy: Bool) throws {
        let days = [
            TrainingDay(id: "push", title: "推日", template: TrainingTemplate(exercises: [TemplateExercise(name: "俯卧撑", catalogID: "push-up")])),
            TrainingDay(id: "pull", title: "拉日", template: TrainingTemplate(exercises: [TemplateExercise(name: "引体向上", catalogID: "pull-up")])),
            TrainingDay(id: "rest", title: "休息日", rest: true),
            TrainingDay(id: "legs", title: "腿日", template: TrainingTemplate(exercises: [
                TemplateExercise(name: "杠铃深蹲", catalogID: "barbell-squat"),
                TemplateExercise(name: "腿举", catalogID: "leg-press")
            ]))
        ]
        if legacy {
            guard record("validation-legacy-pull") == nil else { return }
            for (index, day) in days.enumerated() where !day.rest {
                let id = try save(Page(title: day.title + "｜六动作增肌计划", category: "training_plan", active: true,
                                       trainingTemplate: day.template), id: "validation-legacy-" + day.id)
                record(id)?.createdAt = isoDate(Date(timeIntervalSince1970: Double(index)))
            }
            try save(Workout(title: "拉日", status: "completed", planID: "validation-legacy-pull"), id: "validation-last-pull")
        } else {
            let id = "validation-cycle"
            guard record(id) == nil else { return }
            try save(Page(title: "测试循环", category: "training_plan", active: true,
                          trainingProgram: TrainingProgram(days: days)), id: id)
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date() - 86400
            let done = Exercise(name: "俯卧撑", sets: [TrainingSet(reps: 8, completed: true)], catalogID: "push-up")
            try save(Workout(title: "推日", occurredAt: isoDate(yesterday), status: "completed", exercises: [done], planID: id, planDayID: "push"), id: "validation-last-push")
            let oldPlanID = "validation-inactive-pull"
            try save(Page(title: "拉日｜旧计划", category: "training_plan",
                          trainingTemplate: days[1].template), id: oldPlanID)
            let lastOpenedID = "validation-last-inactive-pull"
            try save(Workout(title: "拉日｜旧计划", status: "completed", planID: oldPlanID), id: lastOpenedID)
            UserDefaults.standard.set(lastOpenedID, forKey: "bojiLastOpenedWorkout")
            var profile = self.profile
            profile.activeTrainingProgramID = id
            try save(profile, id: "profile")
        }
    }
    func prepareReviewReportValidation() throws {
        let id = "validation-review-sixteen"
        guard record(id) == nil else { return }
        let end = Date()
        let start = end.addingTimeInterval(-52 * 60)
        let names = ["杠铃卧推", "坐姿划船", "杠铃深蹲", "哑铃弯举"]
        let catalog = ["barbell-bench-press", "seated-cable-row", "barbell-squat", "dumbbell-curl"]
        let muscles = ["chest", "back", "legs", "arms"]
        let exercises = names.indices.map { index in
            Exercise(name: names[index], sets: (0..<4).map { set in
                TrainingSet(reps: 8, weightKg: Double(35 + index * 5 + set * 5), exertion: 8.5, completed: true)
            }, catalogID: catalog[index], bodyPart: muscles[index])
        }
        try save(Workout(title: "拉日 · 十六组", occurredAt: isoDate(start), status: "completed", exercises: exercises,
                         startedAt: isoDate(start), endedAt: isoDate(end), planID: "validation-cycle", planDayID: "pull"), id: id)
    }

}
#endif
