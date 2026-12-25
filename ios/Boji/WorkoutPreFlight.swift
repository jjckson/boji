import Foundation

struct WorkoutPreFlightEstimate {
    enum Intensity: String {
        case recovery = "轻松恢复", moderate = "中等偏强", hard = "高强度硬仗"
        var progress: Double {
            switch self {
            case .recovery: 0.32
            case .moderate: 0.65
            case .hard: 0.92
            }
        }
    }

    struct LastBattle {
        let daysAgo: Int
        let volumeKg: Double
        let averageRPE: Double?
        let completedSets: Int
        let totalSets: Int
        let targetVolumeKg: Double?
        let prHint: String?
    }

    /// 解剖级细分肌群：用于战前简报圆盘雷达与周容量统计，比 8 大部位更贴合真实训练感受。
    enum SpecificMuscle: String, CaseIterable, Identifiable {
        case chest, upperChest
        case lats, upperBack, lowerBack
        case frontDelt, sideDelt, rearDelt
        case biceps, triceps, forearm
        case quads, hamstrings, glutes, abductors, calves
        case abs

        var id: String { rawValue }

        var title: String {
            switch self {
            case .chest: "胸大肌"
            case .upperChest: "上胸"
            case .lats: "背阔肌"
            case .upperBack: "上背斜方"
            case .lowerBack: "下背竖脊"
            case .frontDelt: "三角肌前束"
            case .sideDelt: "三角肌中束"
            case .rearDelt: "三角肌后束"
            case .biceps: "肱二头肌"
            case .triceps: "肱三头肌"
            case .forearm: "前臂"
            case .quads: "股四头肌"
            case .hamstrings: "腘绳肌"
            case .glutes: "臀大肌"
            case .abductors: "臀中肌"
            case .calves: "小腿"
            case .abs: "核心腹肌"
            }
        }

        var bodyPart: BodyPart {
            switch self {
            case .chest, .upperChest: .chest
            case .lats, .upperBack, .lowerBack: .back
            case .frontDelt, .sideDelt, .rearDelt: .shoulders
            case .biceps, .triceps, .forearm: .arms
            case .quads, .hamstrings, .calves: .legs
            case .glutes, .abductors: .glutes
            case .abs: .core
            }
        }

        var weeklyTarget: Int {
            switch self {
            case .chest, .lats, .quads, .glutes: 12
            case .upperChest, .upperBack, .hamstrings, .sideDelt, .biceps, .triceps: 10
            case .frontDelt, .rearDelt, .lowerBack, .abductors, .calves, .abs, .forearm: 8
            }
        }

        static func classify(_ exercise: Exercise) -> (primary: [SpecificMuscle], secondary: [SpecificMuscle]) {
            let entry = exercise.catalogEntry
            let id = entry?.id ?? exercise.catalogID ?? ""
            // 特殊动作精确覆盖（与 generate-exercise-vectors.py 完全一致）
            switch id {
            case "barbell-deadlift": return ([.glutes, .hamstrings, .lowerBack], [.quads, .upperBack])
            case "barbell-row": return ([.upperBack, .lats], [.biceps, .rearDelt, .lowerBack])
            case "front-squat": return ([.quads], [.glutes, .abs, .upperBack])
            case "goblet-squat": return ([.quads, .glutes], [.abs])
            case "ab-wheel": return ([.abs], [.lats, .frontDelt])
            case "dead-bug": return ([.abs], [.quads])
            case "bird-dog": return ([.abs, .lowerBack], [.glutes, .frontDelt])
            case "dumbbell-pullover": return ([.lats], [.chest, .triceps])
            default: break
            }

            switch entry?.movement {
            case "horizontal-press": return ([.chest], [.frontDelt, .triceps])
            case "incline-press": return ([.upperChest], [.frontDelt, .triceps])
            case "chest-fly": return ([.chest], [.frontDelt])
            case "vertical-pull": return ([.lats], [.biceps, .rearDelt, .upperBack])
            case "horizontal-row": return ([.upperBack, .lats], [.biceps, .rearDelt])
            case "shoulder-extension": return ([.lats], [.triceps, .rearDelt])
            case "shrug": return ([.upperBack], [.forearm])
            case "back-extension": return ([.lowerBack, .glutes], [.hamstrings])
            case "vertical-press": return ([.frontDelt, .sideDelt], [.triceps, .upperBack])
            case "shoulder-abduction": return ([.sideDelt], [.upperBack])
            case "shoulder-flexion": return ([.frontDelt], [.upperChest, .sideDelt])
            case "rear-delt": return ([.rearDelt], [.upperBack])
            case "elbow-flexion": return ([.biceps], [.forearm])
            case "elbow-extension": return ([.triceps], [])
            case "dip": return ([.triceps, .chest], [.frontDelt])
            case "knee-dominant": return ([.quads, .glutes], [.hamstrings, .lowerBack])
            case "split-squat", "step-up": return ([.quads, .glutes], [.hamstrings])
            case "knee-extension": return ([.quads], [])
            case "knee-flexion": return ([.hamstrings], [.calves])
            case "calf": return ([.calves], [])
            case "hip-extension": return ([.glutes], [.hamstrings])
            case "hip-abduction": return ([.abductors], [])
            case "hip-hinge": return ([.hamstrings, .glutes], [.lowerBack, .upperBack])
            case "anti-extension": return ([.abs], [.frontDelt])
            case "trunk-flexion", "rotation": return ([.abs], [])
            case "hip-flexion-core": return ([.abs], [.forearm])
            case "anti-lateral-flexion": return ([.abs], [.abductors, .sideDelt])
            case "anti-rotation": return ([.abs], [.glutes, .frontDelt])
            case "cardio": return ([], [])
            default: break
            }

            // 自定义动作按 bodyPart 回退到最具代表性的细分肌群
            switch BodyPart(rawValue: TrainingAnalytics.muscle(of: exercise)) {
            case .chest: return ([.chest], [])
            case .back: return ([.lats], [])
            case .shoulders: return ([.sideDelt], [])
            case .arms: return ([.biceps], [])
            case .legs: return ([.quads], [])
            case .glutes: return ([.glutes], [])
            case .core: return ([.abs], [])
            case .cardio, .none: return ([], [])
            }
        }
    }

    struct MuscleRecovery: Identifiable {
        let muscle: SpecificMuscle
        let percent: Int?
        var meter: Int { percent ?? 0 }
        var percentText: String { percent.map { "\($0)%" } ?? "—" }
        let hoursSinceLast: Int?
        var intervalText: String {
            guard let hours = hoursSinceLast else { return "近 7 天无记录" }
            return hours == 0 ? "不足 1 小时" : "\(hours) 小时前"
        }
        let weeklySets: Int
        let weeklyTarget: Int
        let recentSets: Int
        var part: BodyPart { muscle.bodyPart }
        var title: String { muscle.title }
        var id: String { muscle.rawValue }
        var isFatigued: Bool { percent.map { $0 < 80 } ?? false }
    }

    struct PreWorkoutMemo {
        let source: String
        let text: String
        let isAgent: Bool
    }

    /// 练前备忘规范格式解析器：
    /// 只采纳 Agent 按约定格式注入的备忘文本，避免无关工具日志（如同步回执）污染战前简报。
    /// 支持格式：
    /// 1. `[练前备忘]...[/练前备忘]` 或 `[PRE_WORKOUT_MEMO]...[/PRE_WORKOUT_MEMO]`
    /// 2. 单行 `【练前备忘】...` 或 `练前备忘：...` / `练前备忘: ...`（支持行首带 `>` / `- ` / `* ` / `**`）
    enum PreWorkoutMemoParser {
        static func extract(from raw: String?) -> String? {
            guard let raw, !raw.isEmpty else { return nil }
            let blockPatterns = [
                #"\[练前备忘\]([\s\S]*?)\[/练前备忘\]"#,
                #"\[PRE_WORKOUT_MEMO\]([\s\S]*?)\[/PRE_WORKOUT_MEMO\]"#
            ]
            for pattern in blockPatterns {
                if let match = firstCapture(pattern: pattern, in: raw) {
                    return clean(match)
                }
            }
            let linePatterns = [
                #"(?m)^[\s>\-*•·]*\*{0,2}【练前备忘】\*{0,2}\s*[:：]?\s*(.+)$"#,
                #"(?m)^[\s>\-*•·]*\*{0,2}练前备忘\*{0,2}\s*[:：]\s*(.+)$"#
            ]
            for pattern in linePatterns {
                if let match = firstCapture(pattern: pattern, in: raw) {
                    return clean(match)
                }
            }
            return nil
        }

        private static func firstCapture(pattern: String, in text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }

        private static func clean(_ text: String) -> String? {
            let normalized = text
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { return nil }
            if normalized.count > 120 {
                return String(normalized.prefix(119)) + "…"
            }
            return normalized
        }
    }

    struct Comparison {
        let date: Date
        let value: Double
    }
    struct Movement {
        let name: String
        let seconds: [Int]
        let workSeconds: [Int]
        let history: [Comparison]
        let lastRPE: [Double?]
        let setRPE: [Double?]
        var predictedRPE: Double? { WorkoutPreFlightEstimate.mean(history.map(\.value)) }
    }
    let timeHistory: [Comparison]
    let movements: [Movement]
    var unallocatedSeconds: Int {
        minutes * 60 - movements.reduce(0) { $0 + $1.seconds.reduce(0, +) }
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    let minutes: Int
    let historicalSessions: Int
    let intensity: Intensity
    let intensityBasis: String
    let calories: ClosedRange<Int>
    let assumedWeight: Bool
    let muscles: [BodyPart]
    let lastPracticeDays: Int?
    let battle: LastBattle?
    let recoveries: [MuscleRecovery]
    let memo: PreWorkoutMemo?

    var timeSource: String { historicalSessions > 0 ? "按你近 \(historicalSessions) 次记录" : "按组数与休息预估" }
    var lastPractice: String {
        guard let lastPracticeDays else { return "首次按此日训练" }
        return lastPracticeDays == 0 ? "上次练习：今天" : "上次练习：\(lastPracticeDays) 天前"
    }

    init(draft: Workout, history: [Workout], entries: [TrainingAnalytics.Entry] = [], agentMemo: PreWorkoutMemo? = nil,
         latestWeightKg: Double?, setRestSeconds: Int, exerciseRestSeconds: Int,
         now: Date, calendar: Calendar = .current) {
        let prior = history.compactMap { workout -> (workout: Workout, at: Date)? in
            guard let plan = draft.planID, workout.planID == plan, workout.planDayID == draft.planDayID,
                  workout.sessionIsClosed, workout.status != "planned",
                  workout.exercises.flatMap(\.sets).contains(where: TrainingAnalytics.counted) else { return nil }
            let at = dateFromISO(workout.endedAt ?? workout.occurredAt)
            return at != .distantPast && at <= now ? (workout, at) : nil
        }.sorted { $0.at > $1.at }
        lastPracticeDays = prior.first.flatMap {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.at), to: calendar.startOfDay(for: now)).day
        }
        timeHistory = prior.lazy.compactMap { session -> Comparison? in
            guard let seconds = TrainingAnalytics.recordedDuration(session.workout),
                  (600...10_800).contains(seconds) else { return nil }
            return Comparison(date: session.at, value: seconds / 60)
        }.prefix(3).reversed()
        let durations = timeHistory.map { $0.value * 60 }.sorted()
        historicalSessions = durations.count

        let compound: Set<String> = ["horizontal-press", "incline-press", "vertical-press", "horizontal-row",
                                     "vertical-pull", "knee-dominant", "split-squat", "hip-hinge", "step-up", "dip"]
        var strengthSeconds: Double = 0
        var cardioSeconds: Double = 0
        var compoundSets = 0
        var counts: [String: Int] = [:]
        var exerciseCount = 0
        let setRest = max(0, setRestSeconds)
        for exercise in draft.exercises {
            let count = exercise.sets.filter { $0.skipped != true }.count
            guard count > 0 else { continue }
            exerciseCount += 1
            if exercise.kind == "cardio" {
                let target = exercise.targets?.durationSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 900
                cardioSeconds += Double(count) * target
            } else {
                strengthSeconds += Double(count) * (45 + Double(setRest))
                counts[TrainingAnalytics.muscle(of: exercise), default: 0] += count
                if let movement = exercise.catalogEntry?.movement, compound.contains(movement) { compoundSets += count }
            }
        }
        let switchSeconds = Double(max(0, exerciseCount - 1)) * Double(max(0, exerciseRestSeconds - setRest))
        let plannedSeconds = strengthSeconds + cardioSeconds + switchSeconds
        if durations.isEmpty {
            minutes = Int(max(2, min(2880, (plannedSeconds / 300).rounded()))) * 5
        } else {
            let middle = durations.count / 2
            let median = durations.count.isMultiple(of: 2) ? (durations[middle - 1] + durations[middle]) / 2 : durations[middle]
            minutes = Int((median / 60).rounded())
        }

        movements = Self.breakdown(draft: draft, prior: prior, minutes: minutes, setRest: setRest,
                                    exerciseRestSeconds: exerciseRestSeconds)

        let effort = prior.first?.workout.exercises.flatMap(\.sets).filter(TrainingAnalytics.counted)
            .compactMap(\.exertion).filter { $0.isFinite && (0...10).contains($0) } ?? []
        let average = effort.isEmpty ? nil : effort.reduce(0, +) / Double(effort.count)
        let compoundShare = Double(compoundSets) / Double(max(1, draft.totalSets))
        let score = min(24, Double(draft.totalSets)) * 0.30 + compoundShare * 2.2 + (average ?? 5) * 0.36
        intensity = score >= 8.5 ? .hard : score >= 4.5 ? .moderate : .recovery
        var basis = ["\(draft.totalSets) 组"]
        if compoundSets > 0 { basis.append("复合动作 \(Int((compoundShare * 100).rounded()))%") }
        if let average { basis.append("上次均 RPE \(average.short)") }
        intensityBasis = basis.joined(separator: " · ")

        let weight = latestWeightKg.flatMap { $0.isFinite && (10...1000).contains($0) ? $0 : nil }
        assumedWeight = weight == nil
        let factor = (weight ?? 70) * Double(minutes) / 60
        let cardioShare = plannedSeconds > 0 ? cardioSeconds / plannedSeconds : 0
        let low = (4.2 + (6.0 - 4.2) * cardioShare) * factor
        let high = (5.8 + (8.0 - 5.8) * cardioShare) * factor
        calories = (Int(floor(low / 10)) * 10)...(Int(ceil(high / 10)) * 10)
        let resolvedMuscles = Array(counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .compactMap { BodyPart(rawValue: $0.key) }.prefix(3))
        muscles = resolvedMuscles

        // 1. 上次同日对战与渐进超负荷目标
        var prHint: String? = nil
        if !entries.isEmpty {
            let prs = Dictionary(uniqueKeysWithValues: TrainingAnalytics.personalRecords(entries, now: now).map { ($0.key, $0) })
            for exercise in draft.exercises {
                let key = TrainingAnalytics.key(of: exercise)
                if let pr = prs[key]?.heaviest, let targetKg = exercise.targets?.weightKg, targetKg > 0 {
                    let gap = pr.weightKg - targetKg
                    if gap >= 0 && gap <= 5 {
                        prHint = gap == 0 ? "\(exercise.name)追平历史最重 \(pr.weightKg.massText)"
                            : "\(exercise.name)距最重纪录仅差 \(gap.massText)"
                        break
                    }
                }
            }
        }
        if let latest = prior.first {
            let countedSets = latest.workout.exercises.flatMap(\.sets).filter(TrainingAnalytics.counted)
            let prevVol = latest.workout.exercises.flatMap(\.analyticsSets).filter(TrainingAnalytics.counted).map(TrainingAnalytics.volume).reduce(0, +)
            // Only display an explicit external-load prescription. Unknown targets stay unknown.
            let weighted = draft.exercises.filter { $0.kind == "strength" && $0.loadMode == nil && $0.sets.contains { $0.skipped != true } }
            let volumes = weighted.compactMap { exercise -> Double? in
                guard let kg = exercise.targets?.weightKg, let reps = exercise.targets?.reps else { return nil }
                return kg * Double(reps * exercise.sets.filter { $0.skipped != true }.count)
            }
            let targetVol: Double? = !weighted.isEmpty && weighted.count == volumes.count ? volumes.reduce(0, +) : nil
            battle = LastBattle(
                daysAgo: lastPracticeDays ?? 0,
                volumeKg: prevVol,
                averageRPE: average,
                completedSets: countedSets.count,
                totalSets: max(countedSets.count, latest.workout.totalSets),
                targetVolumeKg: targetVol,
                prHint: prHint
            )
        } else {
            battle = nil
        }

        // 2. 细分目标肌群恢复度圆盘 & 本周容量缺口
        var plannedSpecific: [SpecificMuscle: Double] = [:]
        for exercise in draft.exercises {
            let count = exercise.sets.filter { $0.skipped != true }.count
            guard count > 0, exercise.kind != "cardio" else { continue }
            let classified = SpecificMuscle.classify(exercise)
            for m in classified.primary { plannedSpecific[m, default: 0] += Double(count) }
            for m in classified.secondary { plannedSpecific[m, default: 0] += Double(count) * 0.35 }
        }
        let targetSpecific = Array(
            plannedSpecific
                .filter { $0.value >= 1.5 }
                .sorted { $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value }
                .map(\.key)
                .prefix(4)
        )

        var localCal = calendar
        localCal.firstWeekday = 2
        let weekInterval = localCal.dateInterval(of: .weekOfYear, for: now)
        let sevenDaysAgo = localCal.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86400)
        var weeklyCounts: [SpecificMuscle: Int] = [:]
        var recentCounts: [SpecificMuscle: Int] = [:]
        var lastTrainedAt: [SpecificMuscle: Date] = [:]
        for workout in history where workout.status != "planned" {
            let at = dateFromISO(workout.endedAt ?? workout.occurredAt)
            guard at != .distantPast, at <= now, at >= sevenDaysAgo else { continue }
            for exercise in workout.exercises {
                let c = exercise.sets.filter(TrainingAnalytics.counted).count
                guard c > 0 else { continue }
                let classified = SpecificMuscle.classify(exercise)
                for m in classified.primary {
                    recentCounts[m, default: 0] += c
                    if weekInterval?.contains(at) == true { weeklyCounts[m, default: 0] += c }
                    if lastTrainedAt[m] == nil || at > lastTrainedAt[m]! { lastTrainedAt[m] = at }
                }
                let secondaryCredit = max(1, Int((Double(c) * 0.5).rounded()))
                for m in classified.secondary {
                    recentCounts[m, default: 0] += secondaryCredit
                    if weekInterval?.contains(at) == true { weeklyCounts[m, default: 0] += secondaryCredit }
                    if lastTrainedAt[m] == nil || at > lastTrainedAt[m]! { lastTrainedAt[m] = at }
                }
            }
        }
        recoveries = targetSpecific.map { muscle in
            let last = lastTrainedAt[muscle]
            let hours = last.map { max(0, now.timeIntervalSince($0) / 3600) }
            let recent = recentCounts[muscle, default: 0]
            let pct: Int?
            if let hours {
                if hours >= 72 { pct = 100 }
                else if hours >= 48 { pct = recent >= 8 ? 85 : 95 }
                else if hours >= 24 { pct = recent >= 6 ? 70 : 75 }
                else { pct = 50 }
            } else {
                pct = nil
            }
            return MuscleRecovery(muscle: muscle, percent: pct, hoursSinceLast: hours.map { Int($0) },
                                  weeklySets: weeklyCounts[muscle, default: 0],
                                  weeklyTarget: muscle.weeklyTarget, recentSets: recent)
        }

        // 3. 练前一句话备忘（优先 Agent 最新评价首句，其次上次同日训练备注）
        if let agentMemo {
            memo = agentMemo
        } else if let note = prior.first?.workout.notes.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            memo = PreWorkoutMemo(source: "上次训练备注", text: note, isAgent: false)
        } else {
            memo = nil
        }
    }

    private static func breakdown(draft: Workout, prior: [(workout: Workout, at: Date)], minutes: Int,
                                  setRest: Int, exerciseRestSeconds: Int) -> [Movement] {
        // Split the displayed total by planned work and breaks. Carry rounding
        // across rows so that every second is accounted for exactly once.
        let active = draft.exercises.filter { $0.sets.contains { $0.skipped != true } }
        let weights = active.enumerated().map { index, exercise in
            let count = exercise.sets.filter { $0.skipped != true }.count
            return (0..<count).map { slot -> Double in
                let cardio = exercise.kind == "cardio"
                let work = cardio ? (exercise.targets?.durationSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 900) : 45
                if slot + 1 < count { return work + (cardio ? 0 : Double(setRest)) }
                return work + (index + 1 < active.count ? Double(max(0, exerciseRestSeconds)) : 0)
            }
        }
        let total = weights.joined().reduce(0, +)
        var elapsed = 0.0, assigned = 0
        // A long session can include unlogged breaks. Never inflate set durations.
        let budget = min(Double(minutes * 60), total.rounded())
        var ratings: [String: [(Comparison, [Double?])]] = [:]
        var needed = Set(active.map(TrainingAnalytics.key))
        for session in prior {
            if needed.isEmpty { break }
            var sessionRatings: [String: [Double?]] = [:]
            for exercise in session.workout.exercises {
                let key = TrainingAnalytics.key(of: exercise)
                guard needed.contains(key) else { continue }
                let values = exercise.sets.map { set -> Double? in
                    guard TrainingAnalytics.counted(set), let rpe = set.exertion, (0...10).contains(rpe) else { return nil }
                    return rpe
                }
                sessionRatings[key, default: []].append(contentsOf: values)
            }
            for (key, values) in sessionRatings {
                guard let value = Self.mean(values.compactMap { $0 }) else { continue }
                ratings[key, default: []].append((Comparison(date: session.at, value: value), values))
                if ratings[key]?.count == 3 { needed.remove(key) }
            }
        }
        return zip(active, weights).map { exercise, slots in
            let samples = ratings[TrainingAnalytics.key(of: exercise)] ?? []
            var workSeconds: [Int] = []
            let seconds = slots.map { weight in
                elapsed += weight
                let end = total.isFinite && total > 0 ? Int((elapsed / total * budget).rounded()) : assigned
                let work = exercise.kind == "cardio" ? (exercise.targets?.durationSeconds ?? 900) : 45
                let ratio = work.isFinite && work > 0 ? min(1, work / weight) : 1
                workSeconds.append(Int((Double(end - assigned) * ratio).rounded()))
                defer { assigned = end }
                return end - assigned
            }
            let indices = exercise.sets.indices.filter { exercise.sets[$0].skipped != true }
            let last = indices.map { index -> Double? in
                guard let values = samples.first?.1, values.indices.contains(index) else { return nil }
                return values[index]
            }
            let rpe = indices.map { index in
                Self.mean(samples.compactMap { $0.1.indices.contains(index) ? $0.1[index] : nil })
            }
            return Movement(name: exercise.name, seconds: seconds, workSeconds: workSeconds,
                            history: samples.reversed().map { $0.0 }, lastRPE: last, setRPE: rpe)
        }
    }
}
