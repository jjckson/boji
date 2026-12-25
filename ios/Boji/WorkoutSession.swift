import Foundation

struct WorkoutSessionTiming {
    let startedAt: Date
    let lastInteractionAt: Date
    var inactivityDeadline: Date { lastInteractionAt.addingTimeInterval(3600) }
}

extension Workout {
    var runningSet: TrainingSet? {
        for exercise in exercises {
            if let set = exercise.sets.first(where: { $0.setStartedAt != nil }) { return set }
        }
        return nil
    }

    mutating func clearSetTimer(force: Bool = false) {
        for i in exercises.indices {
            for j in exercises[i].sets.indices {
                let set = exercises[i].sets[j]
                if set.setStartedAt != nil && (force || set.completed || set.skipped == true ||
                    status != "in_progress" || endedAt != nil || startedAt == nil) {
                    exercises[i].sets[j].setStartedAt = nil
                }
            }
        }
    }

    var sessionIsClosed: Bool { endedAt != nil || (status == "completed" && startedAt == nil) }

    func isOngoingTraining(on now: Date, calendar: Calendar) -> Bool {
        guard status != "planned", !sessionIsClosed else { return false }
        return startedAt != nil || completedSets > 0 || calendar.isDate(dateFromISO(occurredAt), inSameDayAs: now)
    }
    /// Passive refreshes, heart-rate samples and opening a page are deliberately excluded.
    func sessionTiming(at now: Date = Date(), localInteraction: Date? = nil) -> WorkoutSessionTiming? {
        guard status != "planned" else { return nil }
        func valid(_ text: String?) -> Date? {
            guard let text else { return nil }
            let date = dateFromISO(text)
            return date != .distantPast && date <= now ? date : nil
        }
        var earliest: Date?
        var latest: Date?
        for exercise in exercises {
            for set in exercise.sets {
                guard let time = valid(set.firstCompletedAt) else { continue }
                earliest = min(earliest ?? time, time)
                latest = max(latest ?? time, time)
            }
        }
        // Completed legacy imports are history, not an unclosed session.
        guard let start = valid(startedAt) ?? (status == "in_progress" ? earliest ?? valid(occurredAt) : nil) else { return nil }
        var last = max(start, latest ?? start, valid(lastInteractionAt) ?? start)
        if let localInteraction, localInteraction <= now { last = max(last, localInteraction) }
        return .init(startedAt: start, lastInteractionAt: last)
    }
    mutating func recordInteraction(at date: Date = Date()) {
        guard endedAt == nil, status != "planned", let startedAt,
              dateFromISO(startedAt) != .distantPast, dateFromISO(startedAt) <= date else { return }
        let previous = lastInteractionAt.map(dateFromISO).flatMap { $0 <= Date() ? $0 : nil } ?? date
        lastInteractionAt = isoDate(max(date, previous))
    }
    mutating func resetSession() {
        startedAt = nil; lastInteractionAt = nil; endedAt = nil; status = "in_progress"
        for exerciseIndex in exercises.indices {
            for setIndex in exercises[exerciseIndex].sets.indices {
                let old = exercises[exerciseIndex].sets[setIndex]
                exercises[exerciseIndex].sets[setIndex] = TrainingSet(id: old.id, skipped: old.skipped)
            }
        }
    }
    func finishedAtLastInteraction(now: Date = Date(), localInteraction: Date? = nil, onlyIfInactive: Bool = false,
                                   pause: WorkoutPauseReceipt? = nil) -> Workout? {
        let localPause = pause?.epoch == (startedAt ?? "") ? pause : nil
        guard endedAt == nil, let timing = sessionTiming(at: now, localInteraction: localInteraction),
              !onlyIfInactive || (localPause?.pausedAt == nil && now >= timing.inactivityDeadline) else { return nil }
        var result = self
        // Preserve the actual finish time and workout date. Move the start of the
        // stored interval forward by the excluded time so analytics read active seconds.
        let end = timing.lastInteractionAt
        let effective = localPause?.elapsed(from: timing.startedAt, at: end) ?? end.timeIntervalSince(timing.startedAt)
        result.startedAt = isoDate(end.addingTimeInterval(-effective))
        result.lastInteractionAt = isoDate(timing.lastInteractionAt)
        result.endedAt = result.lastInteractionAt
        result.status = "completed"
        result.clearSetTimer()
        return result
    }
}

struct ScheduledWorkout: Identifiable {
    let id: String
    let workout: Workout
    static func on(_ date: Date, calendar: Calendar, workouts: [(id: String, workout: Workout)]) -> [Self] {
        workouts.compactMap { id, w in
            guard w.status == "planned", w.startedAt == nil, w.endedAt == nil,
                  calendar.isDate(dateFromISO(w.occurredAt), inSameDayAs: date) else { return nil }
            return Self(id: id, workout: w)
        }.sorted { (dateFromISO($0.workout.occurredAt), $0.id) < (dateFromISO($1.workout.occurredAt), $1.id) }
    }
}

struct TrainingHomeSelection: Equatable {
    enum State: Equatable {
        case ongoing(String), completedToday(String), scheduled, unscheduledRest
    }

    var planID: String?
    var dayID: String?
    var state: State

    /// Pass a single program or the ordered standalone training days shown on the home screen.
    static func resolve(plans: [(id: String, page: Page)], workouts: [(id: String, workout: Workout)], now: Date, calendar: Calendar, lastOpenedID: String? = nil) -> Self {
        typealias Day = (planID: String, dayID: String, workoutDayID: String?, rest: Bool, weekdays: [Int])
        let days = plans.flatMap { plan -> [Day] in
            guard let program = plan.page.trainingProgram else { return [(plan.id, "legacy", nil, false, [])] }
            return program.days.map { (plan.id, $0.id, $0.id, $0.rest, $0.template.weekdays) }
        }
        let matching = workouts.compactMap { entry -> (id: String, workout: Workout, index: Int)? in
            guard let index = days.firstIndex(where: {
                $0.planID == entry.workout.planID && entry.workout.planDayID == $0.workoutDayID
            }) else { return nil }
            return (entry.id, entry.workout, index)
        }
        func selection(_ index: Int, _ state: State) -> Self {
            .init(planID: days[index].planID, dayID: days[index].dayID, state: state)
        }
        let ongoing = matching.filter { $0.workout.isOngoingTraining(on: now, calendar: calendar) }
        if let entry = ongoing.first(where: { $0.id == lastOpenedID }) ?? ongoing.first {
            return selection(entry.index, .ongoing(entry.id))
        }
        let finished = matching.compactMap { entry -> (id: String, index: Int, date: Date)? in
            let workout = entry.workout
            guard workout.sessionIsClosed, workout.status == "completed",
                  workout.completedSets > 0 || (days[entry.index].rest && workout.exercises.isEmpty) else { return nil }
            let date = dateFromISO(workout.endedAt ?? workout.occurredAt)
            return date != .distantPast && date <= now ? (entry.id, entry.index, date) : nil
        }.max { ($0.date, $0.id) < ($1.date, $1.id) }
        if let finished, calendar.isDate(finished.date, inSameDayAs: now) {
            return selection(finished.index, .completedToday(finished.id))
        }
        if plans.first?.page.trainingProgram?.schedule == "weekdays" {
            let weekday = (calendar.component(.weekday, from: now) + 5) % 7 + 1
            if let index = days.firstIndex(where: { $0.weekdays.contains(weekday) }) {
                return selection(index, .scheduled)
            }
            return .init(planID: plans.first?.id, dayID: nil, state: .unscheduledRest)
        }
        guard !days.isEmpty else { return .init(planID: plans.first?.id, dayID: nil, state: .scheduled) }
        return selection(finished.map { ($0.index + 1) % days.count } ?? 0, .scheduled)
    }
}

@MainActor extension AppStore {
    /// The visible editor closes its own draft; every other record is closed from its saved version.
    func finishInactiveWorkouts(at now: Date = Date(), journal: WorkoutCommandJournal? = nil) {
        let journal = journal ?? .shared
        workoutInactivityHandler?.handle(now)
        for (recordID, workout) in recordIndex.workouts where recordID != workoutInactivityHandler?.id {
            guard !workout.sessionIsClosed, workout.status != "planned", let record = record(recordID) else { continue }
            do {
                let epoch = workout.startedAt ?? ""
                let local = try journal.interaction(recordID: record.id, epoch: epoch)
                let pause = try journal.pauseState(recordID: record.id, epoch: epoch)
                guard let closed = workout.finishedAtLastInteraction(now: now, localInteraction: local, onlyIfInactive: true, pause: pause) else { continue }
                try closed.validateForSaving()
                try ensureUnchanged(id: record.id, original: record.payload)
                let id = try save(closed, id: record.id)
                didFinishWorkout(closed, recordID: id)
            } catch { notice = "未能自动结束训练，已有记录已保留：" + error.localizedDescription }
        }
    }
    func didFinishWorkout(_ workout: Workout, recordID: String) {
        do {
            try WorkoutCommandJournal.shared.clearSession(recordID: recordID)
        } catch { notice = "训练已结束，未能清理操作状态：" + error.localizedDescription }
        Task {
            await WorkoutLiveActivity.end(recordID: recordID)
            await WatchWorkoutBridge.shared.finish(recordID: recordID, at: workout.endedAt.map(dateFromISO))
            await HealthBridge.shared.recordIfNeeded(workout, recordID: recordID)
        }
    }
}

#if DEBUG
@MainActor extension AppStore {
    /// Synthetic fixtures are only reachable through the dedicated UI-test launch argument.
    func prepareSessionValidation() throws {
        guard record("validation-idle") == nil else { return }
        let now = Date(), started = isoDate(now - 7200)
        let exercise = Exercise(id: "validation-press", name: "腿举", sets: [
            TrainingSet(id: "validation-done", reps: 8, completed: true, firstCompletedAt: isoDate(now - 4200)),
            TrainingSet(id: "validation-pending")], catalogID: "leg-press")
        let idle = Workout(title: "一小时无操作验收", occurredAt: started, exercises: [exercise], startedAt: started, lastInteractionAt: isoDate(now - 4200))
        try save(idle, id: "validation-idle")
        try WorkoutCommandJournal.shared.touch(recordID: "validation-idle", epoch: started, at: now - 3600)
        var active = idle; active.title = "仍在操作的训练"; active.lastInteractionAt = isoDate(now - 30)
        try save(active, id: "validation-active")
        var planned = idle; planned.title = "未开始计划验收"; planned.status = "planned"; planned.startedAt = nil; planned.lastInteractionAt = nil
        try save(planned, id: "validation-planned")
        var legacy = idle; legacy.title = "历史已完成验收"; legacy.status = "completed"; legacy.startedAt = nil; legacy.lastInteractionAt = nil
        try save(legacy, id: "validation-historical")
    }
}
#endif
