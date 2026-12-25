import Foundation
import CryptoKit

extension Workout {
    var completionDigest: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? ""
    }
    func nextPendingSet(after setID: String) -> (exercise: Int, set: Int)? {
        guard let ei = exercises.firstIndex(where: { $0.sets.contains { $0.id == setID } }), let si = exercises[ei].sets.firstIndex(where: { $0.id == setID }) else { return nil }
        let open: (TrainingSet) -> Bool = { !$0.completed && $0.skipped != true && $0.id != setID }
        let sets = exercises[ei].sets
        if let index = sets.indices.dropFirst(si + 1).first(where: { open(sets[$0]) }) ?? sets.indices.prefix(si).first(where: { open(sets[$0]) }) { return (ei, index) }
        for index in exercises.indices.dropFirst(ei + 1) { if let set = exercises[index].sets.firstIndex(where: open) { return (index, set) } }
        for index in exercises.indices { if let set = exercises[index].sets.firstIndex(where: open) { return (index, set) } }
        return nil
    }
    func pendingFocus(preferredSetID: String?) -> (exercise: Int, set: Int)? {
        if let preferredSetID {
            for (ei, exercise) in exercises.enumerated() {
                if let si = exercise.sets.firstIndex(where: { $0.id == preferredSetID && !$0.completed && $0.skipped != true }) { return (ei, si) }
            }
            if let next = nextPendingSet(after: preferredSetID) { return next }
        }
        for (ei, exercise) in exercises.enumerated() {
            if let si = exercise.sets.firstIndex(where: { !$0.completed && $0.skipped != true }) { return (ei, si) }
        }
        return nil
    }
    func restAfterCompleting(setID: String, at date: Date, recordID: String, restID: String = UUID().uuidString, defaults: UserDefaults = .standard) -> WorkoutRestReceipt? {
        guard let source = exercises.firstIndex(where: { $0.sets.contains { $0.id == setID } }),
              let completedSet = exercises[source].sets.first(where: { $0.id == setID }),
              let next = nextPendingSet(after: setID) else { return nil }
        let switching = source != next.exercise
        let base = RestPresets.seconds(betweenExercises: switching, defaults: defaults)
        let smart = RestPresets.adjustedSeconds(base: base, exertion: completedSet.exertion)
        return .init(id: restID, recordID: recordID, setID: setID, startedAt: date, endsAt: date.addingTimeInterval(smart.seconds),
                     total: smart.seconds, betweenExercises: switching,
                     sourceExertion: completedSet.exertion, exertionDelta: smart.delta == 0 ? nil : smart.delta)
    }
    /// 比较当前草稿与已持久化载荷的内容是否一致，忽略仅作活跃心跳的 `lastInteractionAt`。
    /// 这样用户在界面上点按展开/切组/休息等轻量交互不会阻塞服务端或 Agent 同步后的热刷新。
    func matchesPersistedContent(_ saved: Workout?) -> Bool {
        guard var baseline = saved else { return false }
        baseline.lastInteractionAt = lastInteractionAt
        return self == baseline
    }
}

/// Summarize the rebased proposal. A model may have counted the sets before the last tap.
func workoutProposalHeadline(current: Workout, proposed: Workout) -> String {
    let changed = proposed.exercises.filter { next in
        current.exercises.first { $0.id == next.id } != next
    }
    let removed = current.exercises.filter { old in !proposed.exercises.contains { $0.id == old.id } }
    if changed.count == 1, let next = changed.first {
        if let before = current.exercises.first(where: { $0.id == next.id }), removed.isEmpty {
            if before.name != next.name { return "\(before.name) → \(next.name)" }
            let done = before.sets.filter { $0.completed && $0.skipped != true }.count
            let open = next.sets.filter { !$0.completed && $0.skipped != true }
            let eligible = open.filter { !$0.hasAnyRecordedData && $0.firstCompletedAt == nil && $0.useTargetValues != false }
            let remaining = open.count == eligible.count ? "剩余 \(open.count) 组" : "\(eligible.count) 组可调整"
            let progress = "已完成 \(done) 组，" + remaining
            var changes: [String] = []
            if let new = next.targets?.weightKg, new != before.targets?.weightKg {
                let old = before.targets?.weightKg.map { $0.massNumber + " → " } ?? ""
                changes.append(old + new.massText)
            }
            if let new = next.targets?.reps, new != before.targets?.reps {
                let old = before.targets?.reps.map { "\($0) → " } ?? ""
                changes.append(old + "\(new) 次")
            }
            if !changes.isEmpty {
                guard !eligible.isEmpty else { return "\(next.name) · 没有可自动调整的组，请核对详情" }
                return "\(next.name) · \(progress) · " + changes.joined(separator: "，")
            }
            let previousCount = before.sets.filter { !$0.completed && $0.skipped != true }.count
            if previousCount != open.count {
                return "\(next.name) · 已完成 \(done) 组，剩余 \(previousCount) → \(open.count) 组"
            }
        } else if let prior = removed.first, removed.count == 1 {
            return "\(prior.name) → \(next.name)"
        }
    }
    return summarizeAgentWorkoutDiff(local: current, remote: proposed).joined(separator: " · ")
}

/// 对比本地草稿与 Agent/服务端最新版本，生成简洁可读的变更摘要（供训练页内确认卡片展示）。
func summarizeAgentWorkoutDiff(local: Workout, remote: Workout) -> [String] {
    var lines: [String] = []
    if local.title != remote.title {
        lines.append("训练名称改为「\(remote.title)」")
    }
    let localByID = Dictionary(uniqueKeysWithValues: local.exercises.map { ($0.id, $0) })
    let remoteByID = Dictionary(uniqueKeysWithValues: remote.exercises.map { ($0.id, $0) })
    let added = remote.exercises.filter { localByID[$0.id] == nil }
    let removed = local.exercises.filter { remoteByID[$0.id] == nil }
    if !added.isEmpty {
        lines.append("新增动作：" + added.prefix(2).map(\.name).joined(separator: "、") + (added.count > 2 ? " 等 \(added.count) 项" : ""))
    }
    if !removed.isEmpty {
        lines.append("移除动作：" + removed.prefix(2).map(\.name).joined(separator: "、") + (removed.count > 2 ? " 等 \(removed.count) 项" : ""))
    }
    let sharedLocalOrder = local.exercises.filter { remoteByID[$0.id] != nil }.map(\.id)
    let sharedRemoteOrder = remote.exercises.filter { localByID[$0.id] != nil }.map(\.id)
    if sharedLocalOrder != sharedRemoteOrder && !sharedLocalOrder.isEmpty {
        lines.append("调整了动作排列顺序")
    }
    var modifiedNames: [String] = []
    for remoteEx in remote.exercises {
        guard let localEx = localByID[remoteEx.id] else { continue }
        if (try? JSONValue.value(localEx)) != (try? JSONValue.value(remoteEx)) {
            let before = localEx.sets.filter { $0.skipped != true }.count
            let after = remoteEx.sets.filter { $0.skipped != true }.count
            if before != after { lines.append("\(remoteEx.name) · \(before) 组 → \(after) 组") }
            else { modifiedNames.append(remoteEx.name) }
        }
    }
    if !modifiedNames.isEmpty {
        lines.append("更新了「" + modifiedNames.prefix(2).joined(separator: "」「") + "」" + (modifiedNames.count > 2 ? "等 \(modifiedNames.count) 个动作的记录" : "的记录"))
    }
    if lines.isEmpty {
        lines.append("更新了训练记录内容")
    }
    return Array(lines.prefix(3))
}

extension Workout {
    // One-tap proposals may change future work. Corrections to recorded facts require manual review.
    func checkProposalPreserves(_ previous: Workout) throws {
        for exercise in previous.exercises {
            let recorded = exercise.sets.filter { $0.hasAnyRecordedData || $0.skipped == true || $0.firstCompletedAt != nil }
            guard !recorded.isEmpty else { continue }
            guard let updated = exercises.first(where: { $0.id == exercise.id }),
                  updated.catalogID == exercise.catalogID, updated.name == exercise.name,
                  recorded.allSatisfy({ updated.sets.contains($0) }) else {
                throw APIError(message: "这项调整会改变「\(exercise.name)」已记录的组。请保留本机记录，手动核对后再纠正。")
            }
        }
    }
}

struct WorkoutMergeResult {
    var merged: Workout
    var hadTrueConflicts: Bool
    var preservedLocalSetCount: Int
}

private extension TrainingSet {
    var hasAnyRecordedData: Bool {
        setStartedAt != nil || completed || reps != nil || weightKg != nil || durationSeconds != nil || distanceKm != nil || exertion != nil || notes?.isEmpty == false
    }
}

private func mergeField<T: Equatable>(base: T, local: T, remote: T, preferRemote: Bool, conflict: inout Bool) -> T {
    if local == remote { return local }
    if local == base { return remote }
    if remote == base { return local }
    conflict = true
    return preferRemote ? remote : local
}

private func mergeSet(base: TrainingSet?, local: TrainingSet, remote: TrainingSet, preferRemote: Bool, conflict: inout Bool) -> (set: TrainingSet, preservedLocal: Bool) {
    if (try? JSONValue.value(local)) == (try? JSONValue.value(remote)) { return (remote, false) }
    guard let base else {
        // 无共同祖先时：若远端这组仍是空白未完成而本地已有完成/输入，保留本地数据以免丢组。
        if !remote.completed && !remote.hasAnyRecordedData && remote.skipped != true && (local.completed || local.hasAnyRecordedData) {
            return (local, true)
        }
        conflict = true
        return (preferRemote ? remote : local, !preferRemote)
    }
    if (try? JSONValue.value(local)) == (try? JSONValue.value(base)) { return (remote, false) }
    if (try? JSONValue.value(remote)) == (try? JSONValue.value(base)) { return (local, true) }
    var merged = preferRemote ? remote : local
    merged.reps = mergeField(base: base.reps, local: local.reps, remote: remote.reps, preferRemote: preferRemote, conflict: &conflict)
    merged.weightKg = mergeField(base: base.weightKg, local: local.weightKg, remote: remote.weightKg, preferRemote: preferRemote, conflict: &conflict)
    merged.durationSeconds = mergeField(base: base.durationSeconds, local: local.durationSeconds, remote: remote.durationSeconds, preferRemote: preferRemote, conflict: &conflict)
    merged.distanceKm = mergeField(base: base.distanceKm, local: local.distanceKm, remote: remote.distanceKm, preferRemote: preferRemote, conflict: &conflict)
    merged.exertion = mergeField(base: base.exertion, local: local.exertion, remote: remote.exertion, preferRemote: preferRemote, conflict: &conflict)
    merged.notes = mergeField(base: base.notes, local: local.notes, remote: remote.notes, preferRemote: preferRemote, conflict: &conflict)
    merged.completed = mergeField(base: base.completed, local: local.completed, remote: remote.completed, preferRemote: preferRemote, conflict: &conflict)
    merged.skipped = mergeField(base: base.skipped, local: local.skipped, remote: remote.skipped, preferRemote: preferRemote, conflict: &conflict)
    merged.useTargetValues = mergeField(base: base.useTargetValues, local: local.useTargetValues, remote: remote.useTargetValues, preferRemote: preferRemote, conflict: &conflict)
    merged.setStartedAt = mergeField(base: base.setStartedAt, local: local.setStartedAt, remote: remote.setStartedAt, preferRemote: preferRemote, conflict: &conflict)
    merged.firstCompletedAt = mergeField(base: base.firstCompletedAt, local: local.firstCompletedAt, remote: remote.firstCompletedAt, preferRemote: preferRemote, conflict: &conflict)
    let localChangedSomething = (try? JSONValue.value(merged)) != (try? JSONValue.value(remote))
    return (merged, localChangedSomething)
}

private func mergeExercise(base: Exercise?, local: Exercise, remote: Exercise, preferRemote: Bool, conflict: inout Bool, preservedSets: inout Int) -> Exercise {
    if (try? JSONValue.value(local)) == (try? JSONValue.value(remote)) { return remote }
    if let base {
        if (try? JSONValue.value(local)) == (try? JSONValue.value(base)) { return remote }
        if (try? JSONValue.value(remote)) == (try? JSONValue.value(base)) {
            let baseByID = Dictionary(uniqueKeysWithValues: base.sets.map { ($0.id, $0) })
            preservedSets += local.sets.filter { set in
                guard let b = baseByID[set.id] else { return set.hasAnyRecordedData }
                return (try? JSONValue.value(set)) != (try? JSONValue.value(b))
            }.count
            return local
        }
    }
    var merged = preferRemote ? remote : local
    if let base {
        merged.name = mergeField(base: base.name, local: local.name, remote: remote.name, preferRemote: preferRemote, conflict: &conflict)
        merged.kind = mergeField(base: base.kind, local: local.kind, remote: remote.kind, preferRemote: preferRemote, conflict: &conflict)
        merged.catalogID = mergeField(base: base.catalogID, local: local.catalogID, remote: remote.catalogID, preferRemote: preferRemote, conflict: &conflict)
        merged.equipment = mergeField(base: base.equipment, local: local.equipment, remote: remote.equipment, preferRemote: preferRemote, conflict: &conflict)
        merged.bodyPart = mergeField(base: base.bodyPart, local: local.bodyPart, remote: remote.bodyPart, preferRemote: preferRemote, conflict: &conflict)
        merged.replacementNote = mergeField(base: base.replacementNote, local: local.replacementNote, remote: remote.replacementNote, preferRemote: preferRemote, conflict: &conflict)
        merged.replacesExerciseID = mergeField(base: base.replacesExerciseID, local: local.replacesExerciseID, remote: remote.replacesExerciseID, preferRemote: preferRemote, conflict: &conflict)
        let baseTargets = try? JSONValue.value(base.targets)
        let localTargets = try? JSONValue.value(local.targets)
        let remoteTargets = try? JSONValue.value(remote.targets)
        if localTargets != remoteTargets {
            if localTargets == baseTargets { merged.targets = remote.targets }
            else if remoteTargets == baseTargets { merged.targets = local.targets }
            else { conflict = true; merged.targets = preferRemote ? remote.targets : local.targets }
        }
    }
    let baseSets = Dictionary(uniqueKeysWithValues: (base?.sets ?? []).map { ($0.id, $0) })
    let localSets = Dictionary(uniqueKeysWithValues: local.sets.map { ($0.id, $0) })
    let remoteSets = Dictionary(uniqueKeysWithValues: remote.sets.map { ($0.id, $0) })
    var seen = Set<String>()
    var out: [TrainingSet] = []
    let primaryOrder = preferRemote ? remote.sets.map(\.id) : local.sets.map(\.id)
    let secondaryOrder = preferRemote ? local.sets.map(\.id) : remote.sets.map(\.id)
    for setID in primaryOrder + secondaryOrder where seen.insert(setID).inserted {
        switch (baseSets[setID], localSets[setID], remoteSets[setID]) {
        case (let b, let l?, let r?):
            let res = mergeSet(base: b, local: l, remote: r, preferRemote: preferRemote, conflict: &conflict)
            out.append(res.set)
            if res.preservedLocal { preservedSets += 1 }
        case (nil, let l?, nil):
            // 本地新增的组
            out.append(l)
            if l.hasAnyRecordedData { preservedSets += 1 }
        case (nil, nil, let r?):
            // 远端新增的组
            out.append(r)
        case (.some(let b), let l?, nil):
            // 远端删除了这组：若本地改过则记冲突，否则随远端删除
            if (try? JSONValue.value(l)) != (try? JSONValue.value(b)) {
                conflict = true
                if !preferRemote || l.hasAnyRecordedData { out.append(l); preservedSets += 1 }
            }
        case (.some(let b), nil, let r?):
            // 本地删除了这组：若远端改过则记冲突，否则随本地删除
            if (try? JSONValue.value(r)) != (try? JSONValue.value(b)) {
                conflict = true
                if preferRemote { out.append(r) }
            }
        case (_, nil, nil):
            break
        }
    }
    merged.sets = out
    return merged
}

/// 动作/组字段级三方合并（3-Way Merge）：
/// - 有共同祖先 `base` 时：按动作 ID 和组 ID 逐字段合并，双方改了不同组/不同动作时无冲突自动合并（`hadTrueConflicts == false`）。
/// - 无 `base`（例如历史遗留冲突）时：以 `remote` 为基础并自动保留 `local` 中已记录/已完成、但 `remote` 仍为空白未完成的组，确保零丢组。
func mergeWorkouts(base: Workout?, local: Workout, remote: Workout, preferRemoteOnConflict: Bool = true) -> WorkoutMergeResult {
    var conflict = (base == nil)
    var preservedSets = 0
    var merged = preferRemoteOnConflict ? remote : local
    if let base {
        merged.title = mergeField(base: base.title, local: local.title, remote: remote.title, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.notes = mergeField(base: base.notes, local: local.notes, remote: remote.notes, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.occurredAt = mergeField(base: base.occurredAt, local: local.occurredAt, remote: remote.occurredAt, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.startedAt = mergeField(base: base.startedAt, local: local.startedAt, remote: remote.startedAt, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.endedAt = mergeField(base: base.endedAt, local: local.endedAt, remote: remote.endedAt, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.planID = mergeField(base: base.planID, local: local.planID, remote: remote.planID, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.planDayID = mergeField(base: base.planDayID, local: local.planDayID, remote: remote.planDayID, preferRemote: preferRemoteOnConflict, conflict: &conflict)
        merged.planVersion = mergeField(base: base.planVersion, local: local.planVersion, remote: remote.planVersion, preferRemote: preferRemoteOnConflict, conflict: &conflict)
    }
    if let lAt = local.lastInteractionAt, let rAt = remote.lastInteractionAt {
        merged.lastInteractionAt = dateFromISO(lAt) >= dateFromISO(rAt) ? lAt : rAt
    } else {
        merged.lastInteractionAt = local.lastInteractionAt ?? remote.lastInteractionAt
    }

    let baseByID = Dictionary(uniqueKeysWithValues: (base?.exercises ?? []).map { ($0.id, $0) })
    let localByID = Dictionary(uniqueKeysWithValues: local.exercises.map { ($0.id, $0) })
    let remoteByID = Dictionary(uniqueKeysWithValues: remote.exercises.map { ($0.id, $0) })

    let baseOrder = base?.exercises.map(\.id) ?? []
    let localOrder = local.exercises.map(\.id)
    let remoteOrder = remote.exercises.map(\.id)
    let chosenPrimaryOrder: [String]
    let chosenSecondaryOrder: [String]
    if base != nil {
        let localReordered = localOrder.filter { baseByID[$0] != nil } != baseOrder.filter { localByID[$0] != nil }
        let remoteReordered = remoteOrder.filter { baseByID[$0] != nil } != baseOrder.filter { remoteByID[$0] != nil }
        if localReordered && !remoteReordered {
            chosenPrimaryOrder = localOrder; chosenSecondaryOrder = remoteOrder
        } else if remoteReordered && !localReordered {
            chosenPrimaryOrder = remoteOrder; chosenSecondaryOrder = localOrder
        } else {
            if localReordered && remoteReordered && localOrder != remoteOrder { conflict = true }
            chosenPrimaryOrder = preferRemoteOnConflict ? remoteOrder : localOrder
            chosenSecondaryOrder = preferRemoteOnConflict ? localOrder : remoteOrder
        }
    } else {
        chosenPrimaryOrder = preferRemoteOnConflict ? remoteOrder : localOrder
        chosenSecondaryOrder = preferRemoteOnConflict ? localOrder : remoteOrder
    }

    var seen = Set<String>()
    var exercises: [Exercise] = []
    for exID in chosenPrimaryOrder + chosenSecondaryOrder where seen.insert(exID).inserted {
        switch (baseByID[exID], localByID[exID], remoteByID[exID]) {
        case (let b, let l?, let r?):
            exercises.append(mergeExercise(base: b, local: l, remote: r, preferRemote: preferRemoteOnConflict, conflict: &conflict, preservedSets: &preservedSets))
        case (nil, let l?, nil):
            if base != nil {
                // 本地新增的动作
                exercises.append(l)
                preservedSets += l.sets.filter(\.hasAnyRecordedData).count
            } else if !preferRemoteOnConflict || l.sets.contains(where: \.hasAnyRecordedData) {
                exercises.append(l)
                preservedSets += l.sets.filter(\.hasAnyRecordedData).count
            }
        case (nil, nil, let r?):
            exercises.append(r)
        case (.some(let b), let l?, nil):
            // 远端删除了此动作：若本地修改过则记冲突，否则随远端删除
            if (try? JSONValue.value(l)) != (try? JSONValue.value(b)) {
                conflict = true
                if !preferRemoteOnConflict || l.sets.contains(where: \.hasAnyRecordedData) { exercises.append(l) }
            }
        case (.some(let b), nil, let r?):
            // 本地删除了此动作：若远端修改过则记冲突，否则随本地删除
            if (try? JSONValue.value(r)) != (try? JSONValue.value(b)) {
                conflict = true
                if preferRemoteOnConflict { exercises.append(r) }
            }
        case (_, nil, nil):
            break
        }
    }
    merged.exercises = exercises
    if merged.endedAt == nil && merged.status != "planned" {
        merged.status = (merged.totalSets > 0 && merged.completedSets == merged.totalSets) ? "completed" : "in_progress"
    }
    let timers = merged.exercises.flatMap(\.sets).filter { $0.setStartedAt != nil }
    if timers.count > 1 || timers.contains(where: { $0.completed || $0.skipped == true || merged.sessionIsClosed }) {
        conflict = true
    }
    return WorkoutMergeResult(merged: merged, hadTrueConflicts: conflict, preservedLocalSetCount: preservedSets)
}

enum WorkoutDefaults {
    /// 力量非计时动作在无计划目标和上一组记录时的默认预填次数。
    static let strengthReps = 12
}

extension TrainingSet {
    var hasLoggedValues: Bool { weightKg != nil || reps != nil || durationSeconds != nil || distanceKm != nil }
}
/// 预填建议：沿用本动作上一组实际做到的数值，没有时用计划目标；
/// 采纳新的目标重量后，未填写组优先使用该重量，其余字段仍然沿用上一组。
/// 力量非计时动作在无上一组和目标次数时，默认预填 12 次。
func suggestedTargets(previous: TrainingSet?, targets: ExerciseTargets?, kind: String = "strength", load: String? = nil, preferTargetWeight: Bool = false) -> ExerciseTargets? {
    let usesDefaultReps = kind == "strength" && load != "timed" && targets?.durationSeconds == nil && previous?.durationSeconds == nil
    let defaultReps = usesDefaultReps ? WorkoutDefaults.strengthReps : nil
    if let previous, previous.hasLoggedValues {
        return ExerciseTargets(reps: previous.reps ?? targets?.reps ?? defaultReps,
                               weightKg: preferTargetWeight ? (targets?.weightKg ?? previous.weightKg) : (previous.weightKg ?? targets?.weightKg),
                               durationSeconds: previous.durationSeconds ?? targets?.durationSeconds,
                               distanceKm: previous.distanceKm ?? targets?.distanceKm)
    }
    if let targets {
        if targets.reps == nil, let defaultReps {
            var merged = targets
            merged.reps = defaultReps
            return merged
        }
        return targets
    }
    return defaultReps.map { ExerciseTargets(reps: $0) }
}

/// 灵动岛当前组副标题：优先展示将要沿用的上一组或计划目标（含上一组力竭），方便直接点完成。
func liveActivitySetDetail(exercise: Exercise, setIndex: Int) -> String {
    let total = exercise.sets.filter { $0.skipped != true }.count
    let previous = exercise.sets[..<setIndex].last { $0.completed && $0.skipped != true }
    let value = suggestedTargets(previous: previous, targets: exercise.targets, kind: exercise.kind, load: exercise.loadMode,
                                 preferTargetWeight: exercise.sets[setIndex].useTargetValues == true)
    var parts = ["第 \(setIndex + 1)/\(total) 组"]
    if let value {
        if exercise.kind == "cardio" {
            if let seconds = value.durationSeconds { parts.append("\((seconds / 60).short) 分钟") }
            if let distance = value.distanceKm { parts.append("\(distance.short) km") }
        } else if exercise.loadMode == "timed" || value.durationSeconds != nil {
            if let seconds = value.durationSeconds { parts.append("\(seconds.short) 秒") }
            if let weight = value.weightKg { parts.append("\(weight.massText)") }
        } else {
            if let weight = value.weightKg {
                parts.append((exercise.loadMode == "assisted" ? "辅助 " : exercise.loadMode == "bodyweight" ? "+" : "") + "\(weight.massText)")
            } else if exercise.loadMode == "bodyweight" {
                parts.append("自重")
            }
            if let reps = value.reps { parts.append("\(reps) 次") }
        }
    }
    if let exertion = previous?.exertion {
        parts.append("力竭 \(exertion.short)")
    }
    return parts.joined(separator: " · ")
}

struct WorkoutCommandResult {
    var workout: Workout
    var firstCompletion: Bool
    var rest: WorkoutRestReceipt?
}

extension Workout {
    func validateForSaving() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError(message: "请填写训练名称。") }
        guard exercises.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw APIError(message: "请为每个动作选择名称。") }
        for set in exercises.flatMap(\.sets) {
            let numbers = [(set.weightKg, 2000.0), (set.durationSeconds, 604800.0), (set.distanceKm, 10000.0), (set.exertion, 10.0)]
            guard (0...10000).contains(set.reps ?? 0), numbers.allSatisfy({ value, limit in value.map { $0.isFinite && $0 >= 0 && $0 <= limit } ?? true }) else { throw APIError(message: "请检查训练数值；力竭指数范围为 0–10。") }
        }
    }
}

@MainActor extension AppStore {
    /// The editor supplies its current draft so a locked-screen action never discards unsaved numbers.
    func applyWorkoutCommand(_ proposed: WorkoutSetCommand, workout draft: Workout, original: Data?, journal: WorkoutCommandJournal? = nil, beforeCommit: (() throws -> Void)? = nil) throws -> WorkoutCommandResult {
        let journal = journal ?? .shared
        guard let command = try journal.read().commands.first(where: { $0.id == proposed.id }), command.target == proposed.target else { throw WorkoutCommandError(message: "记录请求已失效。", terminal: true) }
        let id = command.target.recordID
        guard command.status != "cancelled" else { throw WorkoutCommandError(message: "这一组的请求已取消。", terminal: true) }
        guard let local = record(id), !local.archived, let current = local.decoded(Workout.self) else { throw WorkoutCommandError(message: "训练已不存在，未记录这一组。", terminal: true) }
        if let savedCommand = try journal.read().commands.first(where: { $0.id == command.id }), savedCommand.status == "applied" {
            return .init(workout: current, firstCompletion: false, rest: try journal.rest(recordID: id))
        }
        guard try journal.pauseState(recordID: id, epoch: command.target.epoch)?.pausedAt == nil else {
            throw WorkoutCommandError(message: "训练已暂停，请继续后记录。", terminal: true)
        }
        guard let ei = draft.exercises.firstIndex(where: { $0.id == command.target.exerciseID }),
              let si = draft.exercises[ei].sets.firstIndex(where: { $0.id == command.target.setID }), draft.exercises[ei].sets[si].skipped != true else { throw WorkoutCommandError(message: "这一组已被删除或替换，未记录其他组。", terminal: true) }
        // A crash after local commit but before acknowledgement must not create another mutation.
        if let saved = current.exercises.first(where: { $0.id == command.target.exerciseID })?.sets.first(where: { $0.id == command.target.setID }), saved.completed {
            let sameBase = original.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } == local.value
            guard sameBase || command.workoutDigest == current.completionDigest else { throw APIError(message: "这一组已保存，但训练又有新修改。当前输入已保留，请重新打开训练核对后重试。") }
            if !command.prepared { try journal.prepare(id: command.id, rest: try journal.rest(recordID: id), workoutDigest: current.completionDigest) }
            try journal.applied(id: command.id)
            var recovered = draft
            recovered.exercises[ei].sets[si].completed = true
            recovered.exercises[ei].sets[si].setStartedAt = nil
            recovered.exercises[ei].sets[si].firstCompletedAt = saved.firstCompletedAt
            if recovered.exercises[ei].sets[si].useTargetValues != false {
                recovered.exercises[ei].sets[si].weightKg = recovered.exercises[ei].sets[si].weightKg ?? saved.weightKg
                recovered.exercises[ei].sets[si].reps = recovered.exercises[ei].sets[si].reps ?? saved.reps
                recovered.exercises[ei].sets[si].durationSeconds = recovered.exercises[ei].sets[si].durationSeconds ?? saved.durationSeconds
                recovered.exercises[ei].sets[si].distanceKm = recovered.exercises[ei].sets[si].distanceKm ?? saved.distanceKm
                recovered.exercises[ei].sets[si].exertion = recovered.exercises[ei].sets[si].exertion ?? saved.exertion
            }
            recovered.startedAt = current.startedAt; recovered.endedAt = current.endedAt
            if let last = current.lastInteractionAt { recovered.recordInteraction(at: dateFromISO(last)) }
            recovered.status = recovered.completedSets == recovered.totalSets ? "completed" : "in_progress"
            return .init(workout: recovered, firstCompletion: false, rest: try journal.rest(recordID: id))
        }
        guard current.endedAt == nil, current.status != "planned", (current.status != "completed" || current.startedAt != nil), command.target.epoch == (current.startedAt ?? ""), current.startedAt.map({ Date().timeIntervalSince(dateFromISO($0)) < 12 * 3600 }) ?? true else { throw WorkoutCommandError(message: "训练阶段已经改变，请重新打开训练后再记录。", terminal: true) }
        try ensureUnchanged(id: id, original: original)
        var next = draft
        let before = next.exercises[ei].sets[si]
        if before.useTargetValues != false {
            let previous = next.exercises[ei].sets[..<si].last { $0.completed && $0.skipped != true }
            let value = suggestedTargets(previous: previous, targets: next.exercises[ei].targets, kind: next.exercises[ei].kind, load: next.exercises[ei].loadMode,
                                         preferTargetWeight: before.useTargetValues == true)
            next.exercises[ei].sets[si].weightKg = before.weightKg ?? value?.weightKg
            next.exercises[ei].sets[si].reps = before.reps ?? value?.reps
            next.exercises[ei].sets[si].durationSeconds = before.durationSeconds ?? value?.durationSeconds
            next.exercises[ei].sets[si].distanceKm = before.distanceKm ?? value?.distanceKm
            next.exercises[ei].sets[si].exertion = before.exertion ?? previous?.exertion
        }
        next.exercises[ei].sets[si].completed = true
        let first = before.firstCompletedAt == nil
        if first { next.exercises[ei].sets[si].firstCompletedAt = isoDate(command.requestedAt) }
        if next.startedAt == nil { next.startedAt = isoDate(command.requestedAt) }
        next.recordInteraction(at: command.requestedAt)
        next.status = next.completedSets == next.totalSets ? "completed" : "in_progress"
        let receipt: WorkoutRestReceipt?
        if command.prepared { receipt = command.rest }
        else if first { receipt = next.restAfterCompleting(setID: command.target.setID, at: command.requestedAt, recordID: id, restID: command.id) }
        else { receipt = try journal.rest(recordID: id) }
        next.clearSetTimer()
        try next.validateForSaving()
        // Keep the original rest and request time, but acknowledge the exact payload of this attempt.
        try journal.prepare(id: command.id, rest: receipt, workoutDigest: next.completionDigest)
        try beforeCommit?()
        #if DEBUG
        if failNextWorkoutCommandSave { failNextWorkoutCommandSave = false; throw APIError(message: "合成验收：模拟本机保存失败") }
        #endif
        try save(next, id: id)
        try journal.applied(id: command.id)
        return .init(workout: next, firstCompletion: first, rest: try journal.rest(recordID: id))
    }
    func processWorkoutCommands() {
        guard !processingWorkoutCommands else { return }
        processingWorkoutCommands = true
        defer { processingWorkoutCommands = false }
        let journal = WorkoutCommandJournal.shared
        do {
            var commands = try journal.pending()
            if let handler = workoutCommandHandler, commands.contains(where: { $0.target.recordID == handler.id }) {
                handler.handle()
                commands = try journal.pending()
            }
            for command in commands where command.target.recordID != workoutCommandHandler?.id {
                do {
                    guard let record = record(command.target.recordID), let workout = record.decoded(Workout.self) else {
                        try journal.invalidate(recordID: command.target.recordID, cancelPending: true); continue
                    }
                    let result = try applyWorkoutCommand(command, workout: workout, original: record.payload)
                    Task { await self.publishWorkoutActivity(result.workout, recordID: command.target.recordID, preferredSetID: command.target.setID) }
                } catch {
                    if (error as? WorkoutCommandError)?.terminal == true { try? journal.invalidate(recordID: command.target.recordID, setID: command.target.setID, cancelPending: true) }
                    else { try? journal.failed(id: command.id, message: error.localizedDescription) }
                    Task { await WorkoutLiveActivity.publishCommandStatus(failure: error.localizedDescription, targetToken: command.target.token) }
                }
            }
        } catch { notice = "未能读取训练记录请求：" + error.localizedDescription }
    }
    func publishWorkoutActivity(_ workout: Workout, recordID: String, preferredSetID: String?) async {
        guard let activity = WorkoutLiveActivity.current, activity.attributes.recordID == recordID else { return }
        let workout = self.record(recordID)?.decoded(Workout.self) ?? workout
        let receipt = try? WorkoutCommandJournal.shared.rest(recordID: recordID)
        let focus = workout.pendingFocus(preferredSetID: preferredSetID)
        var state = activity.content.state
        state.completedSets = workout.completedSets; state.totalSets = workout.totalSets
        state.restEndsAt = receipt.flatMap { $0.endsAt > Date() ? $0.endsAt : nil }; state.restTotal = receipt?.total ?? 0
        state.restID = receipt?.id; state.restBetweenExercises = receipt?.betweenExercises
        state.completionTarget = nil; state.completionStatus = nil; state.completionFailure = nil
        state.completionEpoch = workout.startedAt ?? ""
        if let focus {
            let exercise = workout.exercises[focus.0], set = exercise.sets[focus.1]
            state.exercise = exercise.name; state.nextExerciseID = exercise.id; state.nextSetID = set.id; state.nextSetNumber = focus.1 + 1
            state.detail = liveActivitySetDetail(exercise: exercise, setIndex: focus.1)
        } else { state.nextExerciseID = nil; state.nextSetID = nil; state.nextSetNumber = nil; state.detail = "全部完成，记得结束训练" }
        if let started = workout.startedAt { state.startedAt = dateFromISO(started) }
        let local = try? WorkoutCommandJournal.shared.interaction(recordID: recordID, epoch: workout.startedAt ?? "")
        let timing = workout.sessionTiming(localInteraction: local)
        state.lastInteractionAt = timing?.lastInteractionAt; state.inactivityDeadline = timing?.inactivityDeadline
        await WorkoutLiveActivity.sync(title: workout.title, state: state, recordID: recordID)
    }
    func restoreWorkoutActivity() async {
        guard let activity = WorkoutLiveActivity.current, let id = activity.attributes.recordID,
              let record = record(id), !record.archived, let workout = record.decoded(Workout.self), workout.endedAt == nil,
              workout.status != "planned", workout.totalSets > 0,
              workout.startedAt != nil || workout.completedSets > 0 else { await WorkoutLiveActivity.endAll(); return }
        let pause = try? WorkoutCommandJournal.shared.pauseState(recordID: id, epoch: workout.startedAt ?? "")
        guard pause?.pausedAt != nil || (workout.startedAt.map { Date().timeIntervalSince(dateFromISO($0)) - (pause?.accumulatedSeconds ?? 0) < 12 * 3600 } ?? true) else {
            await WorkoutLiveActivity.endAll(); return
        }
        processWorkoutCommands()
        if let latest = self.record(id)?.decoded(Workout.self) { await publishWorkoutActivity(latest, recordID: id, preferredSetID: activity.content.state.nextSetID) }
    }
}
