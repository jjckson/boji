import Foundation

struct TrainingProgram: Codable {
    var schedule = "cycle"
    var days: [TrainingDay] = []
}
struct TrainingDay: Codable, Identifiable {
    var id = newID()
    var title = "训练日"
    var rest = false
    var notes = ""
    var template = TrainingTemplate()
    var sourcePageID: String?
    var setCount: Int { template.exercises.reduce(0) { $0 + $1.setCount } }
}
extension TemplateExercise {
    var asExercise: Exercise {
        let entry = ExerciseCatalog.find(id: catalogID, name: name)
        return Exercise(name: entry?.name ?? name, kind: kind,
                        sets: (0..<setCount).map { _ in TrainingSet() },
                        catalogID: entry?.id ?? catalogID, equipment: equipment ?? entry?.equipment,
                        bodyPart: bodyPart ?? entry?.bodyParts.first,
                        targets: ExerciseTargets(reps: targetReps, weightKg: targetWeightKg,
                                                 durationSeconds: targetDurationSeconds, distanceKm: targetDistanceKm))
    }
    init(exercise: Exercise, count: Int? = nil) {
        name = exercise.name; kind = exercise.kind; setCount = count ?? max(1, exercise.sets.filter { $0.skipped != true }.count)
        catalogID = exercise.catalogID; equipment = exercise.equipment; bodyPart = exercise.bodyPart
        targetReps = exercise.targets?.reps; targetWeightKg = exercise.targets?.weightKg
        targetDurationSeconds = exercise.targets?.durationSeconds; targetDistanceKm = exercise.targets?.distanceKm
    }
}
extension Workout {
    /// Completed sets and unfinished drafts keep their original exercise identity.
    /// Drafts are retained as skipped records; new equipment never inherits actuals or weight.
    mutating func replaceExercise(id: String, with chosen: Exercise, reason: String) throws -> String {
        guard let index = exercises.firstIndex(where: { $0.id == id }) else { throw APIError(message: "动作已改变，请重新打开。") }
        let old = exercises[index]
        let count = old.sets.filter { !$0.completed && $0.skipped != true }.count
        guard count > 0 else { throw APIError(message: "这个动作已完成；可以另加补充动作。") }
        var next = chosen
        next.id = newID(); next.sets = (0..<count).map { _ in TrainingSet() }
        next.sourceExerciseIndex = old.sourceExerciseIndex ?? (old.replacesExerciseID == nil ? index : nil)
        next.replacesExerciseID = old.id; next.replacementNote = "替换 \(old.name)" + (reason.isEmpty ? "" : " · \(reason)")
        if old.catalogEntry?.movement == chosen.catalogEntry?.movement, old.kind == chosen.kind {
            next.targets = ExerciseTargets(reps: old.targets?.reps, durationSeconds: old.targets?.durationSeconds)
        } else { next.targets = nil }
        var retained = old
        retained.sets = old.sets.filter(\.hasActualValues).map { set in
            var value = set
            if !value.completed { value.skipped = true }
            return value
        }
        exercises.replaceSubrange(index...index, with: retained.sets.isEmpty ? [next] : [retained, next])
        return next.id
    }
}

extension Page {
    var trainingDays: [TrainingDay] {
        trainingProgram?.days ?? [TrainingDay(id: "legacy", title: title, notes: body, template: trainingTemplate ?? TrainingTemplate())]
    }
    var programSummary: String {
        guard let program = trainingProgram else { return "独立训练日 · \(planExerciseCount) 个动作" }
        let count = program.days.filter { !$0.rest }.count
        return "\(count) 个训练日 · " + (program.schedule == "cycle" ? "按顺序循环" : "按星期安排")
    }
}
