import SwiftUI

struct RememberWorkoutChanges: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var workout: Workout
    @State private var error: String?
    private var record: LocalRecord? { workout.planID.flatMap { store.record($0) } }
    private var template: TrainingTemplate? {
        guard let page = record?.decoded(Page.self) else { return nil }
        return page.trainingProgram?.days.first { $0.id == workout.planDayID }?.template ?? page.trainingTemplate
    }
    private var changes: [Exercise] {
        workout.exercises.filter { exercise in
            exercise.replacesExerciseID != nil && exercise.sourceExerciseIndex != nil && !workout.exercises.contains { $0.replacesExerciseID == exercise.id }
        }
    }
    var body: some View {
        List {
            Section {
                Text("将这些替换保存到来源计划，之后从计划开始训练会使用新动作。")
                Text("保留原计划组数与其他动作；新器械的重量留空。已完成训练记录不变。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(changes) { exercise in
                if let index = exercise.sourceExerciseIndex, let template, template.exercises.indices.contains(index) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(template.exercises[index].name).foregroundStyle(.secondary)
                        Label(exercise.name, systemImage: "arrow.down.right").font(.headline)
                        Text("\(template.exercises[index].setCount) 组 · 重量重新设置").font(.caption)
                    }
                }
            }
            Section {
                Button("保存到来源计划") { apply() }.disabled(changes.isEmpty).accessibilityIdentifier("applyPermanentReplacement")
            }
            ErrorNotice(message: error)
        }.navigationTitle("以后也这样练").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
    }
    private func apply() {
        do {
            guard let record, var page = record.decoded(Page.self), var template,
                  let version = workout.planVersion, record.serverVersion == version, !store.isPending(record.id), !record.archived else {
                throw APIError(message: "来源计划已有变化或尚未同步。请先查看最新计划再调整，本次训练的替换仍已保存。")
            }
            for exercise in changes {
                guard let index = exercise.sourceExerciseIndex, template.exercises.indices.contains(index) else { throw APIError(message: "来源动作位置已变化，请重新查看计划。") }
                template.exercises[index] = TemplateExercise(exercise: exercise, count: template.exercises[index].setCount)
            }
            if var program = page.trainingProgram, let index = program.days.firstIndex(where: { $0.id == workout.planDayID }) {
                program.days[index].template = template; page.trainingProgram = program
            } else if page.trainingProgram == nil { page.trainingTemplate = template }
            else { throw APIError(message: "来源训练日已不存在。") }
            try store.save(page, id: record.id); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
