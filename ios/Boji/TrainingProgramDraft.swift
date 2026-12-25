import Foundation

struct TrainingProgramDraftContent: Codable {
    var page = Page(title: "我的训练计划", category: "training_plan", active: true)
    var program = TrainingProgram()
    var original: Data?
    var path: [String] = []
    var encoded: Data? {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(self)
    }
}

extension TemplateExercise {
    var loadMode: String? { ExerciseCatalog.find(id: catalogID, name: name)?.load }
    var recordsTime: Bool { kind == "cardio" || loadMode == "timed" || targetDurationSeconds != nil }
    var optionalWeight: Bool { loadMode == "bodyweight" || loadMode == "timed" || recordsTime }
    /// Different equipment must not inherit a load; different measurement modes must not inherit targets.
    mutating func replaceForPlan(with exercise: Exercise) {
        let count = setCount
        let old = ExerciseCatalog.find(id: catalogID, name: name)
        let next = exercise.catalogEntry
        let sameMovement = old?.movement != nil && old?.movement == next?.movement && kind == exercise.kind && loadMode == next?.load
        let reps = sameMovement ? targetReps : nil
        let duration = sameMovement ? targetDurationSeconds : nil
        let distance = sameMovement && kind == "cardio" ? targetDistanceKm : nil
        self = TemplateExercise(exercise: exercise, count: count)
        targetReps = reps; targetDurationSeconds = duration; targetDistanceKm = distance
        targetWeightKg = nil
    }
    var planTargetSummary: String {
        var parts = ["\(setCount) 组"]
        if recordsTime {
            if let seconds = targetDurationSeconds { parts.append(kind == "cardio" ? "\((seconds / 60).short) 分钟" : "\(seconds.short) 秒") }
            else { parts.append("时间选填") }
        } else if let reps = targetReps { parts.append("\(reps) 次") }
        else { parts.append("次数选填") }
        if let weight = targetWeightKg { parts.append((loadMode == "assisted" ? "辅助 " : optionalWeight ? "附加 " : "") + "\(weight.massText)") }
        else if loadMode == "bodyweight" { parts.append("自重") }
        if let distance = targetDistanceKm { parts.append("\(distance.short) km") }
        return parts.joined(separator: " · ")
    }
}

struct TrainingProgramValidationIssue {
    var message: String
    var dayID: String?
}

extension TrainingProgram {
    func validationIssue(title: String) -> TrainingProgramValidationIssue? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.count > 300 { return .init(message: "请填写计划名称（最多 300 字）。") }
        if days.isEmpty || days.count > 60 { return .init(message: "请添加 1–60 个训练日或休息日。") }
        for day in days {
            let prefix = day.title.isEmpty ? "未命名训练日" : day.title
            if day.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || day.title.count > 300 { return .init(message: "请填写训练日名称（最多 300 字）。", dayID: day.id) }
            if schedule == "weekdays" && day.template.weekdays.isEmpty { return .init(message: "「\(prefix)」还没有选择星期。", dayID: day.id) }
            if !day.rest && day.template.exercises.isEmpty { return .init(message: "请为「\(prefix)」添加至少一个动作。", dayID: day.id) }
            if day.template.exercises.count > 100 { return .init(message: "「\(prefix)」最多添加 100 个动作。", dayID: day.id) }
            for exercise in day.template.exercises {
                let values = [(exercise.targetWeightKg, 2000.0), (exercise.targetDurationSeconds, 604800.0), (exercise.targetDistanceKm, 10000.0)]
                if exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || exercise.name.count > 200 || !(1...50).contains(exercise.setCount) || !(0...10000).contains(exercise.targetReps ?? 0) || values.contains(where: { value, limit in value.map { !$0.isFinite || $0 < 0 || $0 > limit } ?? false }) {
                    return .init(message: "请检查「\(prefix) · \(exercise.name)」的目标：组数 1–50，次数 0–10000，重量 0–\(BojiMass.current.label(2000))，时间 0–604800 秒，距离 0–10000 km。", dayID: day.id)
                }
            }
        }
        return nil
    }
}
