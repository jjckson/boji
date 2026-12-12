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
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("同步至来源计划", systemImage: "calendar.badge.checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiStyle.graphite)
                    Text("以后也这样练").font(BojiType.pageTitle)
                    Text("保留原计划组数与其他动作，新器械的重量留空；已完成训练记录不变。")
                        .font(.subheadline)
                        .foregroundStyle(BojiStyle.graphite)
                }

                if changes.isEmpty {
                    EmptyCard(icon: "arrow.left.arrow.right", title: "暂无可同步的替换", detail: "本次训练中的动作替换已经同步或暂不可用。")
                }

                ForEach(changes) { exercise in
                    if let index = exercise.sourceExerciseIndex, let template, template.exercises.indices.contains(index) {
                        let old = template.exercises[index]
                        HStack(spacing: 9) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("原动作").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                                Text(old.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(BojiStyle.graphite)
                                    .strikethrough()
                                Text("\(old.setCount) 组").font(.caption2).foregroundStyle(BojiStyle.graphite)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(BojiStyle.sunk.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(BojiStyle.graphite)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("新动作").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                                Text(exercise.name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(BojiStyle.ink)
                                Text("\(old.setCount) 组 · 重量重设").font(.caption2).foregroundStyle(BojiStyle.graphite)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 14).padding(.trailing, 11).padding(.vertical, 11)
                            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(alignment: .leading) {
                                Capsule().fill(BojiStyle.signal).frame(width: 3.5).padding(.vertical, 7).padding(.leading, 4)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 0.9)
                            }
                        }
                        .bojiFocusGlassCard(radius: 18, inset: 12, dark: false)
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 32)
        }
        .pageCanvas(.trainingReady)
        .navigationTitle("以后也这样练")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                BojiHaptics.pop()
                apply()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(BojiStyle.signal)
                    Text("保存到来源计划")
                }
            }
            .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
            .disabled(changes.isEmpty)
            .accessibilityIdentifier("applyPermanentReplacement")
            .bojiStickyDock()
        }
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
