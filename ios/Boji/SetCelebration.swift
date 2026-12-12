import SwiftUI

struct SetCelebrationEvent: Identifiable, Equatable {
    enum Kind { case set, exerciseComplete, workoutComplete }
    let id = UUID()
    var kind: Kind
    var name: String
    var number: Int
    var workoutCompleted: Int
    var workoutTotal: Int
    var exerciseCompleted: Int
    var exerciseTotal: Int
    var exerciseVolume: Double
    var exerciseReps: Int
    var nextExerciseName: String?
    var metReference: Bool

    var title: String {
        switch kind {
        case .exerciseComplete: return "\(name) 全部拿下！"
        case .workoutComplete: return "全部组已完成！"
        case .set:
            if workoutCompleted == 1 { return "开门红，进入状态！" }
            if exerciseTotal - exerciseCompleted == 1 { return "还剩最后 1 组，顶住！" }
            if metReference { return "稳稳拿下目标！" }
            return ["稳住节奏。", "漂亮，又拿下一组！", "每一组都算数。"][workoutCompleted % 3]
        }
    }
    var detail: String {
        switch kind {
        case .set: return "\(name) · 第 \(number) 组已记录"
        case .exerciseComplete:
            var items = ["\(exerciseCompleted) 组"]
            if exerciseVolume > 0 { items.append("容量 \(exerciseVolume.short) kg") }
            else if exerciseReps > 0 { items.append("\(exerciseReps) 次") }
            if let nextExerciseName { items.append("下一项 \(nextExerciseName)") }
            return items.joined(separator: " · ")
        case .workoutComplete: return "每一组都已记录，可以结束训练了。"
        }
    }
    var duration: Duration { kind == .set ? .seconds(2.2) : .seconds(2.8) }
}

struct SetCelebration: View {
    var event: SetCelebrationEvent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    var body: some View {
        ZStack {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(BojiStyle.iron).frame(width: 44, height: 44)
                    .background(BojiStyle.signal, in: Circle()).scaleEffect(appeared ? 1 : (reduceMotion ? 1 : 0.4))
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.headline).foregroundStyle(BojiStyle.chalk)
                    Text(event.detail).font(.caption).foregroundStyle(BojiStyle.ash)
                }
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    Text("\(event.workoutCompleted)").font(.numeral(28)).foregroundStyle(BojiStyle.signal)
                    Text("/\(event.workoutTotal)").font(.numeral(17, weight: .semibold)).foregroundStyle(BojiStyle.ash)
                }
            }.padding(14).background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: BojiStyle.radiusCard))
                .overlay(alignment: .bottomLeading) {
                    // 信号色扫过底边，代替多色彩纸。
                    Capsule().fill(BojiStyle.signal).frame(height: 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .scaleEffect(x: appeared || reduceMotion ? 1 : 0, anchor: .leading)
                        .padding(.horizontal, 18)
                        .animation(reduceMotion ? nil : .easeOut(duration: 1.6).delay(0.15), value: appeared)
                }
                .overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusCard).stroke(event.kind == .set ? BojiStyle.ironLine : BojiStyle.signal.opacity(0.78), lineWidth: 1) }
                .shadow(color: event.kind == .set ? BojiStyle.iron.opacity(0.6) : BojiStyle.signal.opacity(0.22), radius: 14, y: 5)
                .offset(y: appeared || reduceMotion ? 0 : -18)
                .opacity(appeared || reduceMotion ? 1 : 0)
                .animation(reduceMotion ? .none : .spring(response: 0.36, dampingFraction: 0.7), value: appeared)
        }.padding(.horizontal, 16).padding(.top, 6).allowsHitTesting(false)
            .accessibilityElement(children: .ignore).accessibilityLabel(event.title + " " + event.detail)
            .accessibilityIdentifier("setCelebration")
            .onAppear { appeared = true }
    }
}
