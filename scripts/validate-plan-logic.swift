import Foundation
import SwiftData

@main struct ValidatePlanLogic {
    @MainActor static func main() throws {
        precondition(ExerciseCatalog.entries.count == 86)
        for entry in ExerciseCatalog.entries {
            precondition(ExerciseCatalog.find(id: entry.id, name: "未知")?.id == entry.id)
            for name in [entry.name] + entry.aliases {
                let key = ExerciseCatalog.normalize(name)
                let expected = ExerciseCatalog.entries.first { candidate in
                    ([candidate.name] + candidate.aliases).contains { ExerciseCatalog.normalize($0) == key }
                }
                precondition(ExerciseCatalog.find(id: nil, name: name)?.id == expected?.id)
                precondition(ExerciseCatalog.find(id: "missing-id", name: name)?.id == expected?.id)
            }
        }
        precondition(ExerciseCatalog.find(id: nil, name: "未收录的自定义动作") == nil)
        print("Exercise lookup passed: IDs, normalized names, aliases and legacy fallback")
        func item(_ id: String) -> Exercise { ExerciseCatalog.entries.first { $0.id == id }!.exercise }
        var strength = TemplateExercise(exercise: item("barbell-squat"))
        strength.setCount = 4; strength.targetWeightKg = 40; strength.targetReps = 8
        strength.replaceForPlan(with: item("plank"))
        precondition(strength.setCount == 4 && strength.recordsTime && strength.optionalWeight)
        precondition(strength.targetWeightKg == nil && strength.targetReps == nil && strength.targetDurationSeconds == nil)
        var bodyweight = TemplateExercise(exercise: item("hanging-knee-raise"))
        precondition(!bodyweight.recordsTime && bodyweight.optionalWeight)
        bodyweight.targetWeightKg = 5; bodyweight.targetReps = 12
        bodyweight.replaceForPlan(with: item("barbell-squat"))
        precondition(!bodyweight.optionalWeight && bodyweight.targetWeightKg == nil && bodyweight.targetReps == nil)
        precondition(TemplateExercise(exercise: item("assisted-pull-up")).loadMode == "assisted")
        var press = TemplateExercise(exercise: item("machine-chest-press")); press.targetWeightKg = 40; press.targetReps = 10
        press.replaceForPlan(with: item("dumbbell-bench-press"))
        precondition(press.targetWeightKg == nil && press.targetReps == 10)
        var program = TrainingProgram()
        precondition(program.validationIssue(title: "测试") != nil)
        let day = TrainingDay(title: "合成训练日", template: TrainingTemplate(exercises: [strength]))
        program.days = [day]
        precondition(program.validationIssue(title: "测试") == nil)
        program.schedule = "weekdays"
        precondition(program.validationIssue(title: "测试")?.dayID == day.id)
        program.days[0].template.weekdays = [1]
        program.days[0].template.exercises[0].targetWeightKg = -1
        precondition(program.validationIssue(title: "测试")?.dayID == day.id)
        program.days[0].template.exercises[0].targetWeightKg = nil
        precondition(program.validationIssue(title: "测试") == nil)
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let payload = Page(title: "原有计划", category: "training_plan", trainingProgram: program)
        try verifyUnknownFields()
        try verifySharedAnalytics(URL(fileURLWithPath: CommandLine.arguments[2]))
        verifyHomeSelection()
        verifyPreFlightAndReport()
        verifyCalendarAndDial()
        // Open a pre-draft schema first, then add the draft model: existing records must survive migration.
        func seedOldDatabase() throws {
            let schema = Schema([LocalRecord.self, PendingMutation.self, LocalAttachment.self, PendingPhoneReceipt.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            container.mainContext.insert(try LocalRecord(.init(id: "plan", kind: "page", data: try JSONValue.value(payload), version: 1, archived: false, createdAt: isoDate(), updatedAt: isoDate())))
            try container.mainContext.save()
        }
        try seedOldDatabase()
        let schema = Schema([LocalRecord.self, PendingMutation.self, LocalAttachment.self, PendingPhoneReceipt.self, TrainingProgramDraft.self])
        try verifyWorkoutIndex(schema)
        try verifyAcknowledgement(schema)
        func open() throws -> ModelContainer { try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url)) }
        var draft = TrainingProgramDraftContent(page: payload, program: program, path: [day.id])
        func writeDraft() throws {
            let container = try open(), store = AppStore(container.mainContext)
            precondition(store.records.count == 1 && store.pending.isEmpty)
            draft.original = store.record("plan")!.payload
            try store.saveProgramDraft(id: "plan", payload: draft.encoded!)
            precondition(store.records.count == 1 && store.pending.isEmpty && store.programDrafts.count == 1)
        }
        try writeDraft()
        let container = try open(), store = AppStore(container.mainContext)
        let restored = try JSONDecoder().decode(TrainingProgramDraftContent.self, from: store.programDrafts[0].payload)
        precondition(restored.path == [day.id] && restored.program.days[0].template.exercises[0].recordsTime)
        // A changed original must reject save while retaining the local draft.
        var changed = payload; changed.title = "外部更新"
        store.record("plan")!.payload = try JSONEncoder().encode(changed); try container.mainContext.save(); store.reload()
        do { try store.ensureUnchanged(id: "plan", original: restored.original); fatalError("Expected conflict") } catch is APIError {}
        precondition(store.programDrafts.count == 1)
        try store.ensureUnchanged(id: "plan", original: store.record("plan")!.payload)
        try store.save(changed, id: "plan", removingProgramDraft: "plan")
        precondition(store.programDrafts.isEmpty && store.records.count == 1 && store.pending.count == 1)
        try store.saveProgramDraft(id: "new", payload: draft.encoded!); try store.discardProgramDraft(id: "new")
        precondition(store.programDrafts.isEmpty && store.records.count == 1 && store.pending.count == 1)
        let beforeDraft = store.pending.count
        var workoutDraft = try store.workoutDraft(from: store.record("plan")!, dayID: day.id)
        precondition(store.visible("workout").isEmpty && store.pending.count == beforeDraft)
        precondition(workoutDraft.planID == "plan" && workoutDraft.planDayID == day.id && workoutDraft.planVersion == 1)
        precondition(workoutDraft.exercises.flatMap(\.sets).allSatisfy { !$0.completed && $0.weightKg == nil && $0.reps == nil })
        workoutDraft.startedAt = isoDate()
        let first = try store.createWorkout(workoutDraft, closing: [])
        let initial = store.record(first)!.payload
        do { _ = try store.createWorkout(from: store.record("plan")!, dayID: day.id); fatalError("Unconfirmed replacement allowed") } catch is APIError {}
        precondition(store.record(first)!.payload == initial && store.openWorkoutSessions.count == 1)
        do { _ = try store.createWorkout(workoutDraft, closing: [first, "disappeared"]); fatalError("Changed open set accepted") } catch is APIError {}
        precondition(store.record(first)!.payload == initial && store.openWorkoutSessions.count == 1)
        let next = try store.createWorkout(from: store.record("plan")!, dayID: day.id, closing: [first])
        precondition(store.record(first)!.decoded(Workout.self)!.status == "completed")
        precondition(store.openWorkoutSessions.map(\.id) == [next])
        precondition(store.record(first)!.decoded(Workout.self)!.exercises.flatMap(\.sets).allSatisfy { !$0.completed })
        do { _ = try store.createWorkout(from: store.record("plan")!, dayID: day.id, closing: [first]); fatalError("Stale confirmation allowed") } catch is APIError {}
        let reopenedContainer = try open()
        let reopened = AppStore(reopenedContainer.mainContext)
        precondition(reopened.openWorkoutSessions.map(\.id) == [next])
        do {
            var template = TemplateExercise(exercise: item("lat-pulldown"), count: 4)
            template.targetWeightKg = 60; template.targetReps = 10
            let upper = TrainingDay(id: "upper", template: TrainingTemplate(exercises: [template]))
            let id = try store.save(Page(title: "Upper", category: "training_plan", trainingProgram: TrainingProgram(days: [upper])))
            template.setCount = 3
            let now = dateFromISO("2026-12-11T11:00:00Z")
            let planned = Workout(title: "Deload", occurredAt: isoDate(now), status: "planned",
                                  exercises: [template.asExercise], planID: id, planDayID: "upper")
            let pid = try store.save(planned)
            let inputs = [(id: pid, workout: planned)]
            let today = ScheduledWorkout.on(now, calendar: .current, workouts: inputs)
            precondition(today.count == 1 && today[0].workout.totalSets == 3)
            precondition(ScheduledWorkout.on(now - 86400, calendar: .current, workouts: inputs).isEmpty)
            var prior = planned
            prior.status = "completed"; prior.occurredAt = isoDate(now - 86400)
            prior.exercises[0].sets = (0..<4).map { _ in TrainingSet(reps: 10, weightKg: 60, completed: true) }
            func brief(_ history: [Workout]) -> WorkoutPreFlightEstimate {
                WorkoutPreFlightEstimate(draft: planned, history: history, latestWeightKg: nil, setRestSeconds: 90, exerciseRestSeconds: 120, now: now)
            }
            precondition(brief([prior]).battle?.targetVolumeKg == 1800)
            precondition(brief([]).recoveries.allSatisfy { $0.percent == nil })
            let started = try store.startScheduled(today[0], closing: [next], now: now)
            precondition(started == pid && store.openWorkoutSessions.map(\.id) == [pid])
            precondition((try? store.startScheduled(today[0], closing: [pid], now: now)) == nil)
            var actual = store.record(pid)!.decoded(Workout.self)!
            precondition(actual.status == "in_progress" && actual.totalSets == 3)
            actual.exercises[0].sets[0].completed = true; actual.exercises[0].sets[1].completed = true
            actual.exercises[0].sets[2].skipped = true
            actual.status = "completed"; actual.endedAt = isoDate(now + 600)
            try store.save(actual, id: pid)
            let following = try store.workoutDraft(from: store.record(id)!, dayID: upper.id)
            precondition(following.totalSets == 4 && store.record(pid)!.decoded(Workout.self)!.completedSets == 2)
            var assisted = item("assisted-pull-up")
            assisted.sets = [TrainingSet(reps: 8, weightKg: 40, completed: true)]
            precondition(assisted.analyticsSets.first?.weightKg == nil && assisted.sets.first?.weightKg == 40)
            print("Scheduled workout passed: template 4 / scheduled 3 / actual 2 / next template 4, stable ID and no duplicate")
        }
        print("Workout transition passed: unconfirmed and stale confirmation rejected, old sets retained, one new session, disk reopen")
        print("Planned workout draft passed: no records or mutations before first save, only targets populated, changed approvals rejected")
        print("Plan checks passed: target cleanup, load modes, validation, schema migration, disk reopen, draft-only writes, conflict retention, atomic promotion, discard")
    }

    @MainActor private static func verifyAcknowledgement(_ schema: Schema) throws {
        let db = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let store = AppStore(db.mainContext)
        store.credentials = .init(id: "fixture")
        store.receiptSupported = true
        var workout = Workout(title: "first", occurredAt: isoDate())
        let id = try store.save(workout, id: "upload")
        let first = store.pending[0]
        var envelope = try RecordEnvelope(id: id, kind: "workout", data: JSONValue.value(workout), version: 1,
                                          archived: false, createdAt: isoDate(), updatedAt: isoDate())
        workout.title = "newer local edit"
        try store.save(workout, id: id)
        try store.commitAcknowledgement(envelope, for: first)
        precondition(store.record(id)?.serverVersion == 1 && store.record(id)?.decoded(Workout.self) == workout)
        precondition(store.pending.count == 1 && store.pending[0].expectedVersion == 1)
        envelope.version = 2
        envelope.data = try JSONValue.value(workout)
        try store.commitAcknowledgement(envelope, for: store.pending[0])
        let reopened = AppStore(ModelContext(db))
        let receipts = try reopened.context.fetch(FetchDescriptor<PendingPhoneReceipt>())
        precondition(reopened.pending.isEmpty && reopened.record(id)?.serverVersion == 2)
        precondition(reopened.record(id)?.decoded(Workout.self) == workout)
        precondition(receipts.map(\.version) == [2])
        print("Atomic acknowledgment passed: newer local edit survives, final receipt persisted")
    }

    @MainActor private static func verifyWorkoutIndex(_ schema: Schema) throws {
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let store = AppStore(container.mainContext)
        var workout = Workout(occurredAt: isoDate())
        let id = try store.save(workout, id: "first")
        let revision = store.recordsRevision
        precondition(store.recordIndex.workouts.first?.workout == workout)
        precondition(store.analyticsEntries.first?.workout == workout)
        workout.title = "同一条记录本机编辑"
        try store.save(workout, id: id)
        precondition(store.recordsRevision != revision)
        precondition(store.recordIndex.workouts.first?.workout == workout)
        precondition(store.analyticsEntries.first?.workout == workout)
        let second = try store.save(Workout(occurredAt: isoDate()), id: "second")
        precondition(store.recordIndex.workouts.map(\.id) == store.visible("workout").map(\.id))
        let other = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let empty = AppStore(other.mainContext)
        precondition(empty.analyticsEntries.isEmpty && empty.recordIndex.workouts.isEmpty)
        store.record(id)!.archived = true
        try container.mainContext.save()
        store.reload()
        precondition(store.recordIndex.workouts.map(\.id) == [second])
        precondition(store.analyticsEntries.first { $0.id == id }?.archived == true)
        var meal = Meal(occurredAt: isoDate(Date().addingTimeInterval(-172_800)))
        let mealID = try store.save(meal, id: "meal")
        precondition(store.todayMeals.isEmpty && store.recordIndex.meals.count == 1)
        meal.occurredAt = isoDate()
        meal.status = "eaten"
        try store.save(meal, id: mealID)
        precondition(store.todayMeals.map(\.record.id) == [mealID] && store.todayMeals.first?.meal.status == "eaten")
        precondition(store.recordIndex.reviewRecordIDs == [id, second, mealID])
        print("Workout index passed: local edit, order, archive, store isolation and meal date change")
    }

    static func verifyHomeSelection() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let today = dateFromISO("2026-11-23T15:59:00Z") // Monday 23:59 in the plan calendar.
        let tomorrow = today.addingTimeInterval(120)
        let first = TrainingDay(id: "first", template: TrainingTemplate(weekdays: [1]))
        let second = TrainingDay(id: "second", template: TrainingTemplate(weekdays: [3]))
        let cycle = Page(category: "training_plan", trainingProgram: TrainingProgram(days: [first, second]))
        var weekdays = cycle; weekdays.trainingProgram?.schedule = "weekdays"
        let legacy = Page(category: "training_plan")
        let doneAt = isoDate(today.addingTimeInterval(-60))
        var done = Workout(occurredAt: doneAt, status: "completed", exercises: [Exercise(sets: [TrainingSet(completed: true)])],
                           startedAt: doneAt, endedAt: doneAt, planID: "cycle", planDayID: first.id)
        func resolve(_ plans: [(String, Page)], _ workouts: [(String, Workout)], at now: Date) -> TrainingHomeSelection {
            TrainingHomeSelection.resolve(plans: plans, workouts: workouts, now: now, calendar: calendar)
        }
        let cyclePlan = [("cycle", cycle)]
        let sameDay = resolve(cyclePlan, [("done", done)], at: today)
        precondition(sameDay.dayID == first.id && sameDay.state == .completedToday("done"), "Cycle keeps the completion receipt on the same day")
        let next = resolve(cyclePlan, [("done", done)], at: tomorrow)
        precondition(next.dayID == second.id && next.state == .scheduled, "Cycle advances after local midnight")
        done.planDayID = second.id
        precondition(resolve(cyclePlan, [("done", done)], at: tomorrow).dayID == first.id, "Cycle wraps after the last day")
        let rest = resolve([("weekdays", weekdays)], [], at: tomorrow)
        precondition(rest.dayID == nil && rest.state == .unscheduledRest, "Unscheduled weekdays are rest days")
        done.planID = "legacy-one"; done.planDayID = nil
        let legacyPlans = [("legacy-one", legacy), ("legacy-two", legacy)]
        let legacyToday = resolve(legacyPlans, [("done", done)], at: today)
        let legacyTomorrow = resolve(legacyPlans, [("done", done)], at: tomorrow)
        precondition(legacyToday.planID == "legacy-one" && legacyToday.state == .completedToday("done") &&
                     legacyTomorrow.planID == "legacy-two" && legacyTomorrow.state == .scheduled, "Standalone plans keep the receipt then advance")
        done.planID = "cycle"; done.planDayID = first.id
        let empty = Workout(occurredAt: doneAt, planID: "cycle", planDayID: first.id)
        precondition(resolve(cyclePlan, [("empty", empty), ("done", done)], at: tomorrow) == next, "An old empty session does not block tomorrow")
        var ongoing = done; ongoing.endedAt = nil
        precondition(resolve(cyclePlan, [("open", ongoing), ("done", done)], at: today).state == .ongoing("open"))
        precondition(ongoing.finishedAtLastInteraction(now: today.addingTimeInterval(3600), onlyIfInactive: true)?.endedAt == doneAt)
        print("Training home passed: same-day receipt, next day, cycle wrap, unscheduled weekday, legacy rollover, stale empty session, ongoing priority and inactivity closure")
    }
    static func verifyPreFlightAndReport() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = dateFromISO("2026-11-28T23:55:00Z")
        func historic(_ offset: Int, minutes: Int, kg: Double? = 40, day: String = "day") -> Workout {
            let date = calendar.date(byAdding: .day, value: -offset, to: now)!
            return Workout(occurredAt: isoDate(date - Double(minutes * 60)), status: "completed",
                           exercises: [Exercise(name: "深蹲", sets: [TrainingSet(id: "winning", reps: 8, weightKg: kg, exertion: 8.2, completed: true),
                                                                        TrainingSet(reps: 200, weightKg: 500),
                                                                        TrainingSet(reps: 200, weightKg: 500, completed: true, skipped: true)],
                                                catalogID: "barbell-squat")],
                           startedAt: isoDate(date - Double(minutes * 60)), endedAt: isoDate(date), planID: "program", planDayID: day)
        }
        let exercise = Exercise(name: "深蹲", sets: (0..<16).map { _ in TrainingSet() }, catalogID: "barbell-squat")
        let draft = Workout(exercises: [exercise], planID: "program", planDayID: "day")
        let history = [historic(1, minutes: 30), historic(2, minutes: 50), historic(3, minutes: 40), historic(4, minutes: 60),
                       historic(0, minutes: 120, day: "other"), historic(0, minutes: 4)]
        let estimate = WorkoutPreFlightEstimate(draft: draft, history: history, latestWeightKg: 80, setRestSeconds: 120,
                                              exerciseRestSeconds: 210, now: now, calendar: calendar)
        precondition(estimate.minutes == 40 && estimate.historicalSessions == 3 && estimate.lastPracticeDays == 0)
        precondition(estimate.timeHistory.map(\.value) == [40, 50, 30])
        precondition(estimate.movements[0].seconds.reduce(0,+) == 2400)
        precondition(estimate.movements[0].history.count == 3 && estimate.movements[0].setRPE[1] == nil)
        precondition(abs((estimate.movements[0].predictedRPE ?? 0) - 8.2) < 0.001)
        precondition(estimate.recoveries.first?.hoursSinceLast == 0)
        let shortDraft = Workout(exercises: [Exercise(name: "深蹲", sets: [TrainingSet(), TrainingSet(), TrainingSet()], catalogID: "barbell-squat")], planID: "program", planDayID: "day")
        let short = WorkoutPreFlightEstimate(draft: shortDraft, history: history, latestWeightKg: nil, setRestSeconds: 120, exerciseRestSeconds: 210, now: now, calendar: calendar)
        precondition(short.movements[0].lastRPE == [8.2, nil, nil])
        precondition(short.movements[0].workSeconds == [45,45,45])
        precondition(short.movements[0].seconds == [165, 165, 45] && short.unallocatedSeconds == 2025)
        precondition(estimate.calories == 220...310 && !estimate.assumedWeight && estimate.intensity == .hard)
        precondition(estimate.intensityBasis.contains("8.2") && estimate.muscles == [.legs])
        let cardio = Workout(exercises: [Exercise(kind: "cardio", sets: [TrainingSet(), TrainingSet()])], planID: "unique")
        let fallback = WorkoutPreFlightEstimate(draft: cardio, history: history, latestWeightKg: nil, setRestSeconds: 90,
                                               exerciseRestSeconds: 180, now: now, calendar: calendar)
        precondition(fallback.movements[0].seconds == [900, 900] && fallback.movements[0].predictedRPE == nil)
        precondition(fallback.minutes == 30 && fallback.assumedWeight && fallback.calories == 210...280 && fallback.lastPracticeDays == nil)
        func entry(_ id: String, _ workout: Workout, archived: Bool = false) -> TrainingAnalytics.Entry {
            .init(id: id, version: 1, archived: archived, workout: workout)
        }
        let old = entry("old", historic(40, minutes: 80, kg: 70))
        let first = entry("first", historic(1, minutes: 35, kg: 60))
        let best = entry("best", historic(0, minutes: 45, kg: 65))
        var planned = best.workout; planned.status = "planned"
        var future = best.workout; future.occurredAt = isoDate(now + 10)
        let report = TrainingReport(entries: [old, first, best, entry("archive", best.workout, archived: true),
                                               entry("plan", planned), entry("future", future)], period: .days30, now: now, calendar: calendar)
        precondition(report.sessions == 2 && report.activeDays == 2 && report.sets == 2 && report.volumeKg == 1000)
        precondition(report.recordedDuration == 4800 && report.currentStreak == 2 && report.longestStreak == 2)
        precondition(report.attendance.count == 30 && report.attendance.suffix(2).allSatisfy { $0 })
        precondition(report.favoriteExercise?.key == "barbell-squat" && report.favoriteExercise?.sessions == 2 &&
                     report.favoriteExercise?.bestEstimated1RM == TrainingAnalytics.estimated1RM(best.workout.exercises[0].sets[0]))
        precondition(report.muscles == ["legs": 2] && report.bestSession?.recordID == "best" && report.commonWeekday != nil)
        precondition(report.goldenHours?.end == 1 && report.comparison == ProfileActivity.comparison(for: 1000))
        precondition(TrainingReport.initialPeriod(entries: [old], now: now, calendar: calendar) == .all)
        precondition(TrainingReport(entries: [old], period: .days90, now: now, calendar: calendar).sessions == 1)
        let pull = Exercise(name: "引体向上", sets: [TrainingSet(reps: 12, completed: true)], catalogID: "pull-up")
        let push = Exercise(name: "俯卧撑", sets: [TrainingSet(reps: 8, completed: true)], catalogID: "push-up")
        var bodyweight = historic(0, minutes: 10, kg: nil); bodyweight.exercises = [push, pull]
        let moreGroups = entry("bodyweight", bodyweight)
        let onlyBodyweight = TrainingReport(entries: [moreGroups, entry("other-bodyweight", historic(1, minutes: 15, kg: nil))],
                                           period: .all, now: now, calendar: calendar)
        precondition(onlyBodyweight.volumeKg == 0 && onlyBodyweight.bestSession?.recordID == "bodyweight")
        precondition(onlyBodyweight.favoriteExercise?.key == "pull-up" && onlyBodyweight.favoriteExercise?.bestEstimated1RM == nil)
        let later = entry("later", historic(-1, minutes: 60, kg: 200))
        let pr = TrainingAnalytics.recordBreaks(current: best, history: [first, later], now: now + 172800)
        precondition(pr.count == 1 && pr[0].setIDs == ["winning"] && pr[0].labels.count == 3)
        precondition(TrainingAnalytics.recordBreaks(current: best, history: [old, first], now: now).isEmpty)
        print("Pre-flight passed: matching median, cardio fallback, RPE, muscle classification, elapsed days and calorie ranges")
        print("Training report passed: windows, eligibility, loads and streak, attendance, favorites, midnight arc, strongest session and strict historical PR")
    }

    static func verifyUnknownFields() throws {
        func value(_ json: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        }
        let original = try value(#"{"future":true,"sets":[{"id":"a","kg":40,"x":1},{"id":"b","x":2},{"id":"removed","x":3}],"unkeyed":[{"a":1,"x":4}]}"#)
        let modeled = try value(#"{"sets":[{"id":"a","kg":40},{"id":"b"},{"id":"removed"}],"unkeyed":[{"a":1}]}"#)
        let edited = try value(#"{"sets":[{"id":"b"},{"id":"added"},{"id":"a"}],"unkeyed":[{"a":2}]}"#)
        let expected = try value(#"{"future":true,"sets":[{"id":"b","x":2},{"id":"added"},{"id":"a","x":1}],"unkeyed":[{"a":2}]}"#)
        precondition(JSONValue.preservingUnknownFields(edited: edited, original: original, roundTrip: modeled) == expected)
        print("Unknown fields passed: stable IDs, reorder, deletion, cleared values and unkeyed arrays")
    }

    static func verifySharedAnalytics(_ url: URL) throws {
        struct Fixture: Decodable {
            struct Row: Decodable {
                let id: String, version: Int, archived: Bool, data: Workout
            }
            struct Expected: Decodable {
                let history: [String: TrainingAnalytics.History]
                let personalRecords: [TrainingAnalytics.PersonalRecord]
                let trainingVolume: [TrainingAnalytics.WeekVolume]
            }
            let asOf: String, timeZone: String, weeks: Int, workouts: [Row], expected: Expected
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let entries = fixture.workouts.map {
            TrainingAnalytics.Entry(id: $0.id, version: $0.version, archived: $0.archived, workout: $0.data)
        }
        let now = dateFromISO(fixture.asOf)
        for (key, history) in fixture.expected.history {
            precondition(TrainingAnalytics.history(entries, key: key, now: now) == history, key)
        }
        precondition(TrainingAnalytics.personalRecords(entries, now: now) == fixture.expected.personalRecords)
        let zone = TimeZone(identifier: fixture.timeZone)!
        precondition(TrainingAnalytics.weeklyVolume(entries, weeks: fixture.weeks, now: now, timeZone: zone) == fixture.expected.trainingVolume)
        print("Shared analytics fixture passed: histories, personal records and weekly totals")
    }

    static func verifyCalendarAndDial() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = dateFromISO("2026-11-29T11:00:00Z")
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
        func entry(_ id: String, offset: Int, count: Int, status: String = "completed", archived: Bool = false,
                   rest: Bool = false) -> TrainingAnalytics.Entry {
            let sets = (0..<count).map { _ in TrainingSet(reps: 8, weightKg: 25, completed: true) }
            let date = day(offset).addingTimeInterval(0.5 * 3600)
            let extras = [TrainingSet(reps: 99, weightKg: 100), TrainingSet(reps: 99, weightKg: 100, completed: true, skipped: true)]
            let workout = Workout(title: "推 A · \(id)", occurredAt: isoDate(date), status: status,
                                  exercises: rest ? [] : [Exercise(name: "卧推", sets: sets + extras)],
                                  planDayID: rest ? "rest" : nil)
            return .init(id: id, version: 1, archived: archived, workout: workout)
        }
        let a = entry("a", offset: -2, count: 9)
        let b = entry("b", offset: -2, count: 7, status: "in_progress")
        let model = TrainingCalendarModel(entries: [a, b, entry("rest", offset: -3, count: 0, rest: true),
                                                   entry("blank", offset: -4, count: 0),
                                                   entry("planned", offset: -5, count: 7, status: "planned"),
                                                   entry("archived", offset: -6, count: 10, archived: true),
                                                   entry("future", offset: 1, count: 25)], now: now, calendar: calendar)
        precondition(model.days.count == 2 && model.days[day(-2)]?.workouts.map(\.id) == ["a", "b"])
        precondition(model.days[day(-2)]?.totalSets == 16 && model.days[day(-2)]?.totalVolumeKg == 3200)
        precondition(model.days[day(-2)]?.shortTitle == "推 A" && model.days[day(-3)]?.intensityLevel == 1)
        let normal = model.stripDates(onlyTrainingDays: false)
        precondition(normal.count == 62 && normal.first == day(-60) && normal.last == day(1))
        precondition(model.stripDates(onlyTrainingDays: false, including: day(-100)).first == day(-100))
        precondition(model.stripDates(onlyTrainingDays: true) == [day(-3), day(-2), today, day(1)])
        precondition(model.monthDates(containing: today).count == 30)
        precondition(model.monthTrainingDates(containing: today) == [day(-3), day(-2), today])
        let thresholds = [0, 1, 8, 9, 15, 16, 22, 23, 80].map { TrainingCalendarModel.intensityLevel(totalSets: $0) }
        precondition(thresholds == [0, 1, 1, 2, 2, 3, 3, 4, 4])
        for index in 0...10 {
            let theta = (Double(index) / 10 - 0.5) * .pi
            precondition(ExertionDialScale.level(x: 42 * sin(theta), y: -42 * cos(theta)) == index)
        }
        precondition(ExertionDialScale.level(x: 0, y: 0) == nil)
        precondition(ExertionDialScale.level(x: -35, y: 8) == 0 && ExertionDialScale.level(x: 35, y: 8) == 10)
        print("Training calendar passed: local days, multiple sessions, counted groups, rest check-ins, strip/month filters and all heat boundaries")
        print("Exertion dial passed: all 11 ticks, center dead zone and arc endpoint clamps")
    }

}
