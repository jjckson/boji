import Foundation
import SwiftData

@main struct ValidateWorkoutLogic {
    @MainActor static func main() throws {
        func require(_ value: Bool) { precondition(value) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), now = Date().addingTimeInterval(-10)
        let suite = "boji-workout-validation-" + UUID().uuidString, prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        require(RestPresets.seconds(betweenExercises: false, defaults: prefs) == 120)
        require(RestPresets.seconds(betweenExercises: true, defaults: prefs) == 210)
        prefs.set(150, forKey: "bojiRestSeconds"); prefs.set(240, forKey: "bojiExerciseRestSeconds")
        require(RestPresets.seconds(betweenExercises: false, defaults: prefs) == 150)
        require(RestPresets.seconds(betweenExercises: true, defaults: prefs) == 240)
        prefs.set(-30, forKey: "bojiRestSeconds"); require(RestPresets.seconds(betweenExercises: false, defaults: prefs) == 120)
        let journal = WorkoutCommandJournal(url: root.appendingPathComponent("commands.json"))
        let target = try journal.target(recordID: "A", exerciseID: "press", setID: "a1", epoch: "session")
        let command = try journal.submit(target, at: now)
        for _ in 0..<10 { require(try journal.submit(target).id == command.id) }
        require(try journal.pending().count == 1)
        let reopened = WorkoutCommandJournal(url: journal.url)
        require(try reopened.pending().first?.id == command.id)
        try journal.failed(id: command.id, message: "synthetic failure")
        require(try journal.submit(target).id == command.id)
        let b = try journal.target(recordID: "B", exerciseID: "row", setID: "b1", epoch: "other")
        do { _ = try journal.submit(target); fatalError("Old target accepted") } catch is WorkoutCommandError {}
        require(try journal.pending(recordID: "B").isEmpty)
        _ = try journal.submit(b)
        try journal.invalidate(recordID: "B", setID: "b1", cancelPending: true)
        require(try journal.pending(recordID: "B").isEmpty)
        let b2 = try journal.target(recordID: "B", exerciseID: "row", setID: "b1", epoch: "other")
        require(b2.token != b.token)
        let unwritable = WorkoutCommandJournal(url: journal.url, writer: { _, _ in throw WorkoutCommandError(message: "disk full") })
        do { _ = try unwritable.submit(b2); fatalError("Write failure ignored") } catch is WorkoutCommandError {}
        require(try journal.pending(recordID: "B").isEmpty)
        var workout = Workout(title: "合成训练", exercises: [
            Exercise(id: "press", name: "推胸", sets: [TrainingSet(id: "a1"), TrainingSet(id: "a2")], targets: ExerciseTargets(reps: 10, weightKg: 40)),
            Exercise(id: "row", name: "划船", sets: [TrainingSet(id: "b1")])], startedAt: isoDate(now))
        do {
            var started = workout
            started.exercises[0].sets[0].setStartedAt = isoDate(now)
            let copy = try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(started))
            require(copy.runningSet?.id == "a1")
            require(!copy.matchesPersistedContent(workout))
            require(copy.finishedAtLastInteraction(now: now)?.runningSet == nil)
            var other = workout
            other.exercises[1].sets[0].reps = 10
            let merge = mergeWorkouts(base: workout, local: started, remote: other)
            require(!merge.hadTrueConflicts && merge.merged.runningSet?.id == "a1")
            other.exercises[1].sets[0].setStartedAt = isoDate(now)
            require(mergeWorkouts(base: workout, local: started, remote: other).hadTrueConflicts)
            started.exercises[0].sets[0].completed = true
            started.clearSetTimer()
            require(started.runningSet == nil)
        }
        do {
            var local = workout
            local.exercises[0].sets = [TrainingSet(completed: true), TrainingSet(skipped: true),
                TrainingSet(weightKg: 42), TrainingSet(notes: "已手填"), TrainingSet(useTargetValues: false),
                TrainingSet(firstCompletedAt: isoDate(now)), TrainingSet(id: "fresh")]
            let guardSet = ReplySetGuard(epoch: local.startedAt!, run: ActiveSetRun(setID: "fresh", startedAt: now))
            require(guardSet.restore(in: local)?.setID == "fresh")
            var next = local
            next.exercises[0].targets?.weightKg = 35
            var change = WorkoutProposal(id: "p", recordID: "A", baseVersion: 1, data: try JSONValue.value(next),
                summary: "", actorID: "a", actorName: "agent", status: "pending", createdAt: isoDate(now))
            require(ReplyWeight(change, current: local)?.numbers == [7])
            next.exercises[0].targets?.reps = 8
            change.data = try JSONValue.value(next)
            require(ReplyWeight(change, current: local) == nil)
            local.exercises[0].sets[6].completed = true
            require(guardSet.restore(in: local) == nil)
            local.exercises[0].sets[6].completed = false
            local.startedAt = isoDate(now.addingTimeInterval(10))
            require(guardSet.restore(in: local) == nil)
            func reply(_ state: String, cursor: Int) -> CollaborationItem {
                CollaborationItem(id: "r", title: "", status: state, assignedActorID: "a", mode: "advice",
                    source: "workout_editor", revision: 1, cursor: cursor, updatedAt: isoDate(now), latestAgentMessageID: 11)
            }
            require(reply("completed", cursor: 11).replyID == 11)
            require(reply("completed", cursor: 12).replyID == nil) // acceptance is not another reply
            require(reply("awaiting_approval", cursor: 12).replyID == 11) // rebase keeps the message
            require(reply("needs_input", cursor: 11).waiting)
            require(reply("expired", cursor: 12).replyID == nil)
        }
        require(workout.restAfterCompleting(setID: "a1", at: now, recordID: "A", defaults: prefs)?.total == 120)
        require(workout.restAfterCompleting(setID: "a2", at: now, recordID: "A", defaults: prefs)?.betweenExercises == false) // unfinished a1 wraps within the exercise
        require(workout.pendingFocus(preferredSetID: "a2")?.set == 1)
        workout.exercises[0].sets[1].completed = true
        require(workout.pendingFocus(preferredSetID: "a2")?.set == 0)
        workout.exercises[0].sets[1].completed = false
        workout.exercises[0].sets[0].completed = true
        require(workout.restAfterCompleting(setID: "a2", at: now, recordID: "A", defaults: prefs)?.total == 240)
        workout.exercises[0].sets[1].completed = true
        require(workout.restAfterCompleting(setID: "b1", at: now, recordID: "A", defaults: prefs) == nil)
        workout.exercises[0].sets[0].completed = false; workout.exercises[0].sets[1].completed = false
        let schema = Schema([LocalRecord.self, PendingMutation.self, LocalAttachment.self, PendingPhoneReceipt.self, TrainingProgramDraft.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: root.appendingPathComponent("test.store")))
        container.mainContext.insert(try LocalRecord(.init(id: "A", kind: "workout", data: try JSONValue.value(workout), version: 1, archived: false, createdAt: isoDate(), updatedAt: isoDate())))
        try container.mainContext.save()
        let store = AppStore(container.mainContext), original = store.record("A")!.payload
        // Unsaved values in another set must survive a Live Activity completion.
        workout.exercises[1].sets[0].notes = "unsaved draft retained"
        let invalid = try journal.target(recordID: "A", exerciseID: "press", setID: "deleted", epoch: workout.startedAt!)
        let deleted = try journal.submit(invalid)
        do { _ = try store.applyWorkoutCommand(deleted, workout: workout, original: original, journal: journal); fatalError("Deleted set accepted") }
        catch let error as WorkoutCommandError { require(error.terminal) }
        require(store.pending.isEmpty && store.record("A")!.decoded(Workout.self)!.completedSets == 0)
        try journal.invalidate(recordID: "A", setID: "deleted", cancelPending: true)
        let cancelledTarget = try journal.target(recordID: "A", exerciseID: "press", setID: "a1", epoch: workout.startedAt!)
        let cancelled = try journal.submit(cancelledTarget)
        try journal.invalidate(recordID: "A", setID: "a1", cancelPending: true)
        do { _ = try store.applyWorkoutCommand(cancelled, workout: workout, original: original, journal: journal); fatalError("Cancelled command accepted") }
        catch let error as WorkoutCommandError { require(error.terminal) }
        require(store.pending.isEmpty)
        let oldSession = try journal.target(recordID: "A", exerciseID: "press", setID: "a1", epoch: "previous-session")
        let oldRequest = try journal.submit(oldSession)
        do { _ = try store.applyWorkoutCommand(oldRequest, workout: workout, original: original, journal: journal); fatalError("Previous workout session accepted") }
        catch let error as WorkoutCommandError { require(error.terminal) }
        require(store.pending.isEmpty && store.record("A")!.decoded(Workout.self)!.completedSets == 0)
        try journal.invalidate(recordID: "A", setID: "a1", cancelPending: true)
        let engineJournal = WorkoutCommandJournal(url: root.appendingPathComponent("engine.json"))
        let live = try engineJournal.target(recordID: "A", exerciseID: "press", setID: "a1", epoch: workout.startedAt!)
        let request = try engineJournal.submit(live, at: now)
        do { _ = try store.applyWorkoutCommand(request, workout: workout, original: original, journal: engineJournal, beforeCommit: { throw APIError(message: "save failed") }); fatalError("Expected failed save") } catch is APIError {}
        try engineJournal.failed(id: request.id, message: "save failed")
        require(store.record("A")!.decoded(Workout.self)!.completedSets == 0 && store.pending.isEmpty)
        require(try engineJournal.pending().count == 1)
        let retry = try engineJournal.submit(live)
        let result = try store.applyWorkoutCommand(retry, workout: workout, original: original, journal: engineJournal)
        require(result.workout.completedSets == 1 && result.rest?.total == 120 && store.pending.count == 1)
        require(result.workout.exercises[1].sets[0].notes == "unsaved draft retained")
        let firstAt = result.workout.exercises[0].sets[0].firstCompletedAt
        _ = try store.applyWorkoutCommand(request, workout: result.workout, original: original, journal: engineJournal)
        require(store.pending.count == 1 && store.record("A")!.decoded(Workout.self)!.exercises[0].sets[0].firstCompletedAt == firstAt)
        // Fail acknowledgement after the real SwiftData commit, then recover without another mutation.
        let nextTarget = try engineJournal.target(recordID: "A", exerciseID: "press", setID: "a2", epoch: workout.startedAt!)
        let nextRequest = try engineJournal.submit(nextTarget, at: now + 1)
        let ackFailure = WorkoutCommandJournal(url: engineJournal.url, writer: { data, url in
            let state = try JSONDecoder().decode(WorkoutCommandJournal.Contents.self, from: data)
            if state.commands.contains(where: { $0.id == nextRequest.id && $0.status == "applied" }) { throw APIError(message: "ack failed") }
            try data.write(to: url, options: .atomic)
        })
        let beforeSecondCommit = store.record("A")!.payload
        do { _ = try store.applyWorkoutCommand(nextRequest, workout: result.workout, original: store.record("A")!.payload, journal: ackFailure); fatalError("Expected ack failure") } catch is APIError {}
        require(store.record("A")!.decoded(Workout.self)!.completedSets == 2 && store.pending.count == 2)
        require(try engineJournal.pending()[0].rest?.total == 210)
        // The user can skip rest after the commit even while its acknowledgement is pending.
        try engineJournal.setRest(nil, recordID: "A")
        var recoveryDraft = result.workout; recoveryDraft.exercises[1].sets[0].notes = "edited after acknowledgement failed"
        let recovered = try store.applyWorkoutCommand(try engineJournal.pending()[0], workout: recoveryDraft, original: beforeSecondCommit, journal: engineJournal)
        require(recovered.workout.completedSets == 2 && recovered.workout.exercises[1].sets[0].notes == "edited after acknowledgement failed")
        require(store.pending.count == 2 && recovered.rest == nil)
        try engineJournal.setRest(nil, recordID: "A")
        try engineJournal.applied(id: nextRequest.id)
        require(try engineJournal.rest(recordID: "A") == nil)
        let thirdTarget = try engineJournal.target(recordID: "A", exerciseID: "row", setID: "b1", epoch: workout.startedAt!)
        let thirdRequest = try engineJournal.submit(thirdTarget, at: now + 2)
        let beforeThirdCommit = store.record("A")!.payload
        do { _ = try store.applyWorkoutCommand(thirdRequest, workout: recovered.workout, original: beforeThirdCommit, journal: engineJournal, beforeCommit: { throw APIError(message: "save failed again") }); fatalError("Expected prepared save failure") } catch is APIError {}
        var changedDraft = recovered.workout
        changedDraft.exercises[1].sets[0].reps = 7
        changedDraft.exercises[1].sets[0].notes = "edited after failed save"
        let thirdAckFailure = WorkoutCommandJournal(url: engineJournal.url, writer: { data, url in
            let state = try JSONDecoder().decode(WorkoutCommandJournal.Contents.self, from: data)
            if state.commands.contains(where: { $0.id == thirdRequest.id && $0.status == "applied" }) { throw APIError(message: "retry ack failed") }
            try data.write(to: url, options: .atomic)
        })
        do { _ = try store.applyWorkoutCommand(thirdRequest, workout: changedDraft, original: beforeThirdCommit, journal: thirdAckFailure); fatalError("Expected retry acknowledgement failure") } catch is APIError {}
        let lastInput = isoDate(Date())
        changedDraft.lastInteractionAt = lastInput
        let afterEditedRetry = try store.applyWorkoutCommand(thirdRequest, workout: changedDraft, original: beforeThirdCommit, journal: engineJournal)
        require(afterEditedRetry.workout.exercises[1].sets[0].reps == 7 && afterEditedRetry.workout.lastInteractionAt == lastInput)
        require(store.pending.count == 3 && afterEditedRetry.workout.completedSets == 3)
        let checkAt = dateFromISO(isoDate(Date()))
        var idle = Workout(title: "闲置训练", exercises: [Exercise(id: "idle-exercise", name: "腿举", sets: [TrainingSet(id: "idle-set")])], startedAt: isoDate(checkAt - 7200), lastInteractionAt: isoDate(checkAt - 3900))
        let lastClick = checkAt - 3600
        require(idle.finishedAtLastInteraction(now: checkAt - 0.01, localInteraction: lastClick, onlyIfInactive: true) == nil)
        let closed = idle.finishedAtLastInteraction(now: checkAt, localInteraction: lastClick, onlyIfInactive: true)!
        require(closed.endedAt == isoDate(lastClick) && closed.lastInteractionAt == isoDate(lastClick))
        require(closed.completedSets == 0 && closed.totalSets == 1 && closed.status == "completed")
        require(closed.sessionIsClosed && !idle.sessionIsClosed)
        require(HealthIntervals.interval(of: closed)?.duration == 3600)
        require(closed.finishedAtLastInteraction(now: checkAt + 10, onlyIfInactive: true) == nil)
        require(idle.finishedAtLastInteraction(now: checkAt, localInteraction: checkAt - 30, onlyIfInactive: true) == nil)
        require(idle.finishedAtLastInteraction(now: checkAt, localInteraction: checkAt + 30, onlyIfInactive: true)?.endedAt == idle.lastInteractionAt)
        var planned = idle; planned.status = "planned"
        require(planned.finishedAtLastInteraction(now: checkAt, onlyIfInactive: true) == nil)
        var historical = idle; historical.status = "completed"; historical.startedAt = nil
        require(historical.finishedAtLastInteraction(now: checkAt, onlyIfInactive: true) == nil)
        var malformed = idle; malformed.startedAt = "bad-time"; malformed.occurredAt = isoDate(checkAt - 7200)
        require(malformed.finishedAtLastInteraction(now: checkAt, onlyIfInactive: true)?.startedAt == malformed.occurredAt)
        idle.recordInteraction(at: checkAt - 20); idle.recordInteraction(at: checkAt - 30)
        require(idle.lastInteractionAt == isoDate(checkAt - 20))
        let manuallyClosed = idle.finishedAtLastInteraction(now: checkAt)!
        require(manuallyClosed.endedAt == isoDate(checkAt - 20))
        var zeroDuration = manuallyClosed; zeroDuration.endedAt = zeroDuration.startedAt
        require(HealthIntervals.interval(of: zeroDuration) == nil)
        let idleJournal = WorkoutCommandJournal(url: root.appendingPathComponent("idle.json"))
        try idleJournal.touch(recordID: "idle", epoch: idle.startedAt!, at: lastClick)
        require(try idleJournal.interaction(recordID: "idle", epoch: "different-session") == nil)
        try idleJournal.touch(recordID: "clock-check", epoch: "session", at: Date() + 7200)
        try idleJournal.touch(recordID: "clock-check", epoch: "session", at: checkAt)
        require(try idleJournal.interaction(recordID: "clock-check", epoch: "session") == checkAt)
        var savedIdle = idle; savedIdle.lastInteractionAt = isoDate(checkAt - 3900)
        for (id, value) in [("idle",savedIdle),("active",savedIdle),("planned",planned),("historical",historical),("visible",savedIdle)] {
            container.mainContext.insert(try LocalRecord(.init(id: id, kind: "workout", data: try JSONValue.value(value), version: 1, archived: false, createdAt: isoDate(), updatedAt: isoDate())))
        }
        try container.mainContext.save(); store.reload()
        try idleJournal.touch(recordID: "active", epoch: savedIdle.startedAt!, at: checkAt - 20)
        var visibleChecked = false
        store.workoutInactivityHandler = ("visible", { _ in visibleChecked = true })
        let pendingBeforeClose = store.pending.count
        store.finishInactiveWorkouts(at: checkAt, journal: idleJournal)
        require(visibleChecked && store.finishedIDs == ["idle"])
        require(store.pending.count == pendingBeforeClose + 1)
        require(store.record("idle")!.decoded(Workout.self)!.endedAt == isoDate(lastClick))
        require(store.record("active")!.decoded(Workout.self)!.endedAt == nil)
        store.finishInactiveWorkouts(at: checkAt, journal: idleJournal)
        require(store.pending.count == pendingBeforeClose + 1 && store.finishedIDs == ["idle"])
        var rest = WorkoutRestReceipt(id: "adjust", recordID: "A", setID: "a1", startedAt: checkAt, endsAt: checkAt + 120, total: 120, betweenExercises: false)
        rest.adjust(by: -30); require(rest.total == 90 && rest.endsAt == checkAt + 90)
        rest.adjust(by: -300); require(rest.total == 0 && rest.endsAt == checkAt)
        rest.adjust(by: 30); require(rest.total == 30 && rest.endsAt == checkAt + 30)

        // 1. matchesPersistedContent ignores lastInteractionAt heartbeat but detects real business edits.
        var touched = idle
        let idleData = try JSONEncoder().encode(try JSONValue.value(idle))
        let savedWorkout = try JSONDecoder().decode(Workout.self, from: idleData)
        require(!idle.matchesPersistedContent(nil))
        touched.recordInteraction(at: checkAt - 5)
        require(touched.matchesPersistedContent(savedWorkout))
        touched.exercises[0].sets[0].reps = 10
        require(!touched.matchesPersistedContent(savedWorkout))

        // 2. Smart rest duration adapts to exertion (9-10: 2:00, 7-8: 1:40, -20s per 2-point step down to 0:20).
        require(RestPresets.adjustedSeconds(base: 120, exertion: nil) == (120, 0))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 10) == (120, 0))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 9) == (120, 0))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 8) == (100, -20))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 7) == (100, -20))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 6) == (80, -40))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 5) == (80, -40))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 4) == (60, -60))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 3) == (60, -60))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 2) == (40, -80))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 1) == (40, -80))
        require(RestPresets.adjustedSeconds(base: 120, exertion: 0) == (20, -100))
        let smartWorkout = Workout(title: "智能休息测试", exercises: [
            Exercise(id: "e1", name: "深蹲", sets: [TrainingSet(id: "s1", reps: 12, exertion: 8, completed: true), TrainingSet(id: "s2")])
        ], startedAt: isoDate(now))
        prefs.set(120, forKey: "bojiRestSeconds")
        let smartRest = smartWorkout.restAfterCompleting(setID: "s1", at: now, recordID: "SMART", defaults: prefs)
        require(smartRest?.total == 100 && smartRest?.exertionDelta == -20 && smartRest?.sourceExertion == 8)

        // 3. Default 12 reps for untargeted strength exercises, and Live Activity carries over previous reps + exertion.
        require(suggestedTargets(previous: nil, targets: nil, kind: "strength", load: nil)?.reps == 12)
        require(suggestedTargets(previous: nil, targets: nil, kind: "strength", load: "timed") == nil)
        require(suggestedTargets(previous: nil, targets: nil, kind: "cardio", load: nil) == nil)
        let smartRecord = Workout(title: "灵动岛沿用测试", exercises: [
            Exercise(id: "lat", name: "侧平举", sets: [TrainingSet(id: "l1"), TrainingSet(id: "l2")])
        ], startedAt: isoDate(now))
        container.mainContext.insert(try LocalRecord(.init(id: "LIVE", kind: "workout", data: try JSONValue.value(smartRecord), version: 1, archived: false, createdAt: isoDate(), updatedAt: isoDate())))
        try container.mainContext.save(); store.reload()
        let liveJournal = WorkoutCommandJournal(url: root.appendingPathComponent("live-carry.json"))
        let t1 = try liveJournal.target(recordID: "LIVE", exerciseID: "lat", setID: "l1", epoch: smartRecord.startedAt!)
        let cmd1 = try liveJournal.submit(t1, at: now)
        let res1 = try store.applyWorkoutCommand(cmd1, workout: smartRecord, original: store.record("LIVE")!.payload, journal: liveJournal)
        require(res1.workout.exercises[0].sets[0].reps == 12 && res1.workout.exercises[0].sets[0].exertion == nil)
        // Suppose user logged set 1 as 15 reps, RPE 8.5, then completes set 2 from Live Activity.
        var editedSet1 = res1.workout
        editedSet1.exercises[0].sets[0].reps = 15
        editedSet1.exercises[0].sets[0].exertion = 8.5
        try store.save(editedSet1, id: "LIVE")
        let t2 = try liveJournal.target(recordID: "LIVE", exerciseID: "lat", setID: "l2", epoch: smartRecord.startedAt!)
        let cmd2 = try liveJournal.submit(t2, at: now + 60)
        let res2 = try store.applyWorkoutCommand(cmd2, workout: editedSet1, original: store.record("LIVE")!.payload, journal: liveJournal)
        require(res2.workout.exercises[0].sets[1].reps == 15 && res2.workout.exercises[0].sets[1].exertion == 8.5)
        require(liveActivitySetDetail(exercise: editedSet1.exercises[0], setIndex: 1).contains("15 次"))
        require(liveActivitySetDetail(exercise: editedSet1.exercises[0], setIndex: 1).contains("力竭 8.5"))

        let previous = TrainingSet(id: "done", reps: 9, weightKg: 60, completed: true)
        let reducedGoal = ExerciseTargets(reps: 10, weightKg: 55)
        require(suggestedTargets(previous: previous, targets: reducedGoal)?.weightKg == 60)
        let adjusted = suggestedTargets(previous: previous, targets: reducedGoal, preferTargetWeight: true)
        require(adjusted?.weightKg == 55 && adjusted?.reps == 9)
        let adjustedExercise = Exercise(id: "pull", name: "高位下拉",
            sets: [previous, TrainingSet(id: "next", useTargetValues: true)], targets: reducedGoal)
        require(liveActivitySetDetail(exercise: adjustedExercise, setIndex: 1).contains("55"))
        let lighter = Workout(exercises: [adjustedExercise], startedAt: isoDate(now))
        var baseline = lighter
        baseline.exercises[0].targets?.weightKg = 60
        baseline.exercises[0].sets += [TrainingSet(id: "second", completed: true), TrainingSet(id: "last"), TrainingSet(id: "skip", skipped: true)]
        var rebased = baseline
        rebased.exercises[0].targets?.weightKg = 55
        let headline = workoutProposalHeadline(current: baseline, proposed: rebased)
        require(headline.contains("已完成 2 组，剩余 2 组") && headline.contains("55"))
        rebased.exercises[0].sets[3].useTargetValues = false
        require(workoutProposalHeadline(current: baseline, proposed: rebased).contains("1 组可调整"))
        rebased.exercises[0].sets[1].firstCompletedAt = isoDate(now)
        require(!workoutProposalHeadline(current: baseline, proposed: rebased).contains("55"))
        container.mainContext.insert(try LocalRecord(.init(id: "ADJUSTED", kind: "workout", data: try JSONValue.value(lighter), version: 1, archived: false, createdAt: isoDate(), updatedAt: isoDate())))
        try container.mainContext.save(); store.reload()
        let weightTarget = try liveJournal.target(recordID: "ADJUSTED", exerciseID: "pull", setID: "next", epoch: lighter.startedAt!)
        let weightCmd = try liveJournal.submit(weightTarget, at: now)
        let weightResult = try store.applyWorkoutCommand(weightCmd, workout: lighter, original: store.record("ADJUSTED")!.payload, journal: liveJournal)
        require(weightResult.workout.exercises[0].sets[0] == previous)
        require(weightResult.workout.exercises[0].sets[1].weightKg == 55)

        // 4. Agent diff summary detects reordered exercises, modified sets, and newly added exercises.
        let localDraft = Workout(title: "推 A", exercises: [
            Exercise(id: "ex1", name: "蝴蝶机夹胸", sets: [TrainingSet(id: "s1", reps: 12, weightKg: 40, completed: true)]),
            Exercise(id: "ex2", name: "杠铃卧推", sets: [TrainingSet(id: "s2", reps: 8, weightKg: 70, completed: true)])
        ])
        let remoteAgent = Workout(title: "推 A", exercises: [
            Exercise(id: "ex2", name: "杠铃卧推", sets: [TrainingSet(id: "s2", reps: 8, weightKg: 80, completed: true)]),
            Exercise(id: "ex1", name: "蝴蝶机夹胸", sets: [TrainingSet(id: "s1", reps: 12, weightKg: 40, completed: true)]),
            Exercise(id: "ex3", name: "哑铃侧平举", sets: [TrainingSet(id: "s3")])
        ])
        let diffLines = summarizeAgentWorkoutDiff(local: localDraft, remote: remoteAgent)
        require(diffLines.contains { $0.contains("新增动作：哑铃侧平举") })
        require(diffLines.contains { $0.contains("调整了动作排列顺序") })
        require(diffLines.contains { $0.contains("杠铃卧推") })

        // 5. True 3-way merge with base: disjoint phone & Agent edits auto-merge with zero true conflicts.
        let baseWorkout = Workout(title: "推 A", exercises: [
            Exercise(id: "ex-chest", name: "蝴蝶机夹胸", sets: [TrainingSet(id: "c1", reps: 15, weightKg: 60, completed: true)]),
            Exercise(id: "ex-bench", name: "杠铃卧推", sets: [TrainingSet(id: "b1", reps: 12, weightKg: 35, completed: true), TrainingSet(id: "b4", reps: 10, completed: true)]),
            Exercise(id: "ex-triceps", name: "绳索下压", sets: [TrainingSet(id: "t1", reps: 12, weightKg: 36, completed: true), TrainingSet(id: "t3")])
        ])
        var phoneEdit = baseWorkout
        phoneEdit.exercises[2].sets[1] = TrainingSet(id: "t3", reps: 12, weightKg: 36, exertion: 7, completed: true)
        var agentEdit = baseWorkout
        agentEdit.exercises[0].sets[0] = TrainingSet(id: "c1", reps: 12, weightKg: 35, completed: true)
        agentEdit.exercises[1].sets[1] = TrainingSet(id: "b4", reps: 10, weightKg: 80, completed: true)
        let cleanMerge = mergeWorkouts(base: baseWorkout, local: phoneEdit, remote: agentEdit)
        require(!cleanMerge.hadTrueConflicts)
        require(cleanMerge.merged.exercises[0].sets[0].weightKg == 35)
        require(cleanMerge.merged.exercises[1].sets[1].weightKg == 80)
        require(cleanMerge.merged.exercises[2].sets[1].completed && cleanMerge.merged.exercises[2].sets[1].weightKg == 36 && cleanMerge.merged.exercises[2].sets[1].exertion == 7)
        require(cleanMerge.preservedLocalSetCount == 1)

        // 6. True 3-way merge with same-set conflicting edits flags hadTrueConflicts = true.
        var conflictingPhone = baseWorkout
        conflictingPhone.exercises[1].sets[1].weightKg = 75
        let conflictMerge = mergeWorkouts(base: baseWorkout, local: conflictingPhone, remote: agentEdit, preferRemoteOnConflict: true)
        require(conflictMerge.hadTrueConflicts && conflictMerge.merged.exercises[1].sets[1].weightKg == 80)

        // 7. No-base fallback merge (reproducing real 12.8 conflict): adopts remote v23 AND preserves phone's completed set 3.
        let noBaseMerge = mergeWorkouts(base: nil, local: phoneEdit, remote: agentEdit, preferRemoteOnConflict: true)
        require(noBaseMerge.hadTrueConflicts)
        require(noBaseMerge.merged.exercises[0].sets[0].weightKg == 35)
        require(noBaseMerge.merged.exercises[1].sets[1].weightKg == 80)
        require(noBaseMerge.merged.exercises[2].sets[1].completed && noBaseMerge.merged.exercises[2].sets[1].weightKg == 36)
        require(noBaseMerge.preservedLocalSetCount == 1)

        var shortened = baseWorkout
        shortened.exercises[2].sets.removeLast()
        let reduced = mergeWorkouts(base: baseWorkout, local: phoneEdit, remote: shortened)
        require(reduced.hadTrueConflicts && reduced.merged.completedSets == phoneEdit.completedSets)
        require((try? shortened.checkProposalPreserves(phoneEdit)) == nil)
        var added = phoneEdit
        added.exercises.append(Exercise(id: "added", name: "本机新增", sets: [TrainingSet(id: "new", reps: 10, completed: true)]))
        let fallback = mergeWorkouts(base: nil, local: added, remote: agentEdit)
        require(fallback.merged.exercises.contains { $0.id == "added" })
        require((try? conflictMerge.merged.checkProposalPreserves(conflictingPhone)) == nil)
        // Pause protects the persisted record across journal reopen and suspended time.
        let pauseStart = dateFromISO(isoDate(checkAt - 12_000))
        var pausedWorkout = savedIdle
        pausedWorkout.startedAt = isoDate(pauseStart)
        pausedWorkout.lastInteractionAt = isoDate(pauseStart + 180)
        let epoch = pausedWorkout.startedAt!
        let pauseJournal = WorkoutCommandJournal(url: root.appendingPathComponent("paused.json"))
        let pendingTarget = try pauseJournal.target(recordID: "PAUSED", exerciseID: "e", setID: "s", epoch: epoch)
        let oldCommand = try pauseJournal.submit(pendingTarget, at: pauseStart + 179)
        try pauseJournal.setRest(.init(id: "old-rest", recordID: "PAUSED", setID: "s", startedAt: pauseStart + 170,
                                      endsAt: pauseStart + 290, total: 120, betweenExercises: false), recordID: "PAUSED")
        do {
            let failing = WorkoutCommandJournal(url: pauseJournal.url, writer: { _, _ in throw APIError(message: "disk full") })
            try failing.setPaused(true, recordID: "PAUSED", epoch: epoch, at: pauseStart + 180)
            fatalError("Failed write unexpectedly paused")
        } catch is APIError {}
        require(try pauseJournal.pauseState(recordID: "PAUSED", epoch: epoch) == nil)
        require(try pauseJournal.pending(recordID: "PAUSED").count == 1)
        let frozen = try pauseJournal.setPaused(true, recordID: "PAUSED", epoch: epoch, at: pauseStart + 180)
        require(frozen.elapsed(from: pauseStart, at: checkAt) == 180)
        let reopenedPause = WorkoutCommandJournal(url: pauseJournal.url)
        require(try reopenedPause.pauseState(recordID: "PAUSED", epoch: epoch) == frozen)
        require(try reopenedPause.pauseState(recordID: "PAUSED", epoch: "old") == nil)
        require(try reopenedPause.rest(recordID: "PAUSED", now: pauseStart + 181) == nil)
        require(try reopenedPause.pending(recordID: "PAUSED").isEmpty)
        try reopenedPause.applied(id: oldCommand.id)
        require(try reopenedPause.read().commands.first?.status == "cancelled")
        do { _ = try reopenedPause.submit(pendingTarget); fatalError("Paused target accepted") } catch is WorkoutCommandError {}
        container.mainContext.insert(try LocalRecord(.init(id: "PAUSED", kind: "workout", data: try JSONValue.value(pausedWorkout), version: 1,
                                                           archived: false, createdAt: isoDate(), updatedAt: isoDate())))
        try container.mainContext.save(); store.reload()
        store.finishInactiveWorkouts(at: checkAt, journal: reopenedPause)
        require(store.record("PAUSED")!.decoded(Workout.self)!.endedAt == nil)
        let resumedAt = pauseStart + 600
        let resumed = try reopenedPause.setPaused(false, recordID: "PAUSED", epoch: epoch, at: resumedAt)
        require(resumed.pausedAt == nil && resumed.accumulatedSeconds == 420)
        require(try reopenedPause.interaction(recordID: "PAUSED", epoch: epoch) == resumedAt)
        require(resumed.elapsed(from: pauseStart, at: resumedAt + 30) == 210)
        let again = try reopenedPause.setPaused(true, recordID: "PAUSED", epoch: epoch, at: resumedAt + 30)
        let settledWorkout = pausedWorkout.finishedAtLastInteraction(now: checkAt, localInteraction: checkAt, pause: again)!
        require(settledWorkout.endedAt == isoDate(checkAt) && settledWorkout.occurredAt == pausedWorkout.occurredAt)
        require(dateFromISO(settledWorkout.endedAt!).timeIntervalSince(dateFromISO(settledWorkout.startedAt!)) == 210)
        require(settledWorkout.completedSets == pausedWorkout.completedSets)
        let payload = try JSONEncoder().encode(settledWorkout)
        let fields = try JSONSerialization.jsonObject(with: payload) as! [String: Any]
        require(fields["pausedAt"] == nil && fields["pausedSeconds"] == nil && fields["accumulatedSeconds"] == nil)
        try payload.write(to: root.appendingPathComponent("pause-settlement.json"))
        try reopenedPause.clearSession(recordID: "PAUSED")
        require(try reopenedPause.pauseState(recordID: "PAUSED", epoch: epoch) == nil)
        let ids = pausedWorkout.exercises.flatMap(\.sets).map(\.id)
        pausedWorkout.resetSession()
        require(pausedWorkout.startedAt == nil && pausedWorkout.lastInteractionAt == nil && pausedWorkout.endedAt == nil)
        require(pausedWorkout.status == "in_progress" && pausedWorkout.exercises.flatMap(\.sets).map(\.id) == ids)
        require(pausedWorkout.exercises.flatMap(\.sets).allSatisfy { !$0.hasLoggedValues && !$0.completed && $0.firstCompletedAt == nil })
        print("Pause checks passed: atomic local journal, epoch isolation, stale command cancellation, inactivity protection, resume, effective settlement, restart")

        print("Workout checks passed: shared rests and focus, durable duplicate/stale/cross-record protection, enqueue/save/ack retry, preserved drafts/timestamps, idle boundary/last click/manual finish/legacy records, one auto-close mutation, rest +/-30 and zero clamp, conflict heartbeat match, smart RPE rest, default 12 reps & Live Activity carry-over")
    }
}
