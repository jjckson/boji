import SwiftUI

struct TrainingActionCard: View {
    var exercise: TemplateExercise
    var number: Int
    var prescription: TrainingPlanContent.Prescription?
    var expanded: Bool
    var onOpen: () -> Void
    var onExpand: () -> Void
    var onReplace: () -> Void
    /// 保留参数以兼容调用点；当前统一使用长按菜单与展开抽屉进行更换。
    var showSwipeHint = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var targetText: String {
        if let prescription {
            if let value = prescription.value, let unit = prescription.unit { return "\(exercise.setCount) × \(value) \(unit)" }
            return prescription.original
        }
        let load = ExerciseCatalog.load(id: exercise.catalogID)
        if exercise.kind == "strength", load == "bodyweight" || load == "assisted", exercise.targetDurationSeconds == nil {
            let reps = "\(exercise.setCount) × \(exercise.targetReps.map(String.init) ?? "—") 次"
            return reps + " · " + (exercise.targetWeightKg.map { (load == "assisted" ? "辅助 " : "+") + "\($0.short) kg" } ?? "自重")
        }
        if exercise.kind == "strength", exercise.targetDurationSeconds == nil {
            return "\(exercise.setCount) × \(exercise.targetReps.map(String.init) ?? "—") / " + (exercise.targetWeightKg.map { "\($0.short) kg" } ?? "— kg")
        }
        return "\(exercise.setCount) × \(exercise.planTarget.value) \(exercise.planTarget.unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onExpand) {
                HStack(spacing: 10) {
                    Text(String(format: "%02d", number + 1))
                        .font(.numeral(20, weight: .medium))
                        .foregroundStyle(BojiStyle.graphite)
                        .frame(width: 26, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiStyle.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .accessibilityIdentifier("planExerciseName\(number + 1)")
                        Text(exercise.planEquipment)
                            .font(.caption)
                            .foregroundStyle(BojiStyle.graphite)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(targetText)
                        .font(.numeral(15, weight: .semibold))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(BojiStyle.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityIdentifier("planExerciseTarget\(number + 1)")
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.bold())
                        .foregroundStyle(BojiStyle.muted)
                }
                .frame(minHeight: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(BojiPressStyle())
            .accessibilityIdentifier("openPlanExercise\(number + 1)")
            .accessibilityValue(expanded ? "展开" : "收起")
            .accessibilityAction(named: "更换动作", onReplace)
            .contextMenu {
                Button(action: onOpen) {
                    Label("直接记录这个动作", systemImage: "pencil")
                }
                Button(action: onReplace) {
                    Label("更换动作", systemImage: "arrow.left.arrow.right")
                }
            }

            if expanded {
                VStack(spacing: 10) {
                    ExerciseDemonstration(exercise: exercise.asExercise)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { trayActions }.fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: 6) { trayActions }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(12)
                .background(BojiStyle.sunk.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .clipped()
                .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
    }
    @ViewBuilder private var trayActions: some View {
        Button(action: onOpen) { trayLabel("记录这个动作", icon: "pencil", primary: true) }
            .accessibilityIdentifier("recordPlanExercise\(number + 1)")
        Button(action: onReplace) { trayLabel("更换", icon: "arrow.left.arrow.right") }
            .accessibilityIdentifier("replacePlanExercise\(number + 1)")
        NavigationLink { ExerciseHistoryView(key: TrainingAnalytics.key(of: exercise.asExercise)) } label: {
            trayLabel("历史", icon: "chart.line.uptrend.xyaxis")
        }.accessibilityLabel("历史与纪录").accessibilityIdentifier("historyPlanExercise\(number + 1)")
    }
    private func trayLabel(_ title: String, icon: String, primary: Bool = false) -> some View {
        Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
            .foregroundStyle(primary ? BojiStyle.chalk : BojiStyle.ink)
            .padding(.horizontal, 10).frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            .background(primary ? BojiStyle.ink : BojiStyle.card, in: Capsule())
            .overlay { Capsule().strokeBorder(primary ? BojiStyle.ink : BojiStyle.line, lineWidth: 1) }
            .contentShape(Capsule())
    }
}
