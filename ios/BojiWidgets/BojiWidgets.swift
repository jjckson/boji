import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct BojiWidgets: WidgetBundle {
    var body: some Widget { WorkoutLiveActivityWidget() }
}

/// 与 App 内「铁与粉笔」一致的色值；扩展里无法引用 BojiStyle。
private enum Iron {
    static let iron = Color(red: 13 / 255, green: 14 / 255, blue: 12 / 255)
    static let plate = Color(red: 25 / 255, green: 27 / 255, blue: 24 / 255)
    static let line = Color(red: 42 / 255, green: 45 / 255, blue: 40 / 255)
    static let chalk = Color(red: 241 / 255, green: 240 / 255, blue: 234 / 255)
    static let ash = Color(red: 155 / 255, green: 158 / 255, blue: 150 / 255)
    static let warn = Color(red: 226 / 255, green: 128 / 255, blue: 58 / 255)
    static let signal = Color(red: 210 / 255, green: 245 / 255, blue: 60 / 255)
}
private extension Font {
    static func numeral(_ size: CGFloat, weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight).width(.compressed).monospacedDigit() }
    static let label = Font.system(size: 12, weight: .semibold).width(.condensed)
}
private typealias State = WorkoutActivityAttributes.ContentState

struct WorkoutLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(title: context.attributes.title, recordID: context.attributes.recordID, state: context.state, stale: context.isStale)
                .activityBackgroundTint(Iron.iron).activitySystemActionForegroundColor(Iron.chalk)
        } dynamicIsland: { context in
            let state = context.state, resting = state.resting
            // 休息倒计时走完但 App 还没刷新时，实时活动已过期：明确提示该开始下一组。
            let restOver = !resting && state.restEndsAt != nil
            let recordID = context.attributes.recordID
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.pausedElapsed != nil ? "已暂停" : state.inactive ? "1 小时无操作" : resting ? (state.restBetweenExercises == true ? "换动作休息" : "组间休息") : restOver ? "休息结束 · 开始下一组" : state.nextSetNumber == nil ? "全部完成" : "训练中")
                            .font(.label)
                            .foregroundStyle(state.pausedElapsed != nil ? Iron.warn : resting || restOver || state.nextSetNumber == nil ? Iron.signal : Iron.ash)
                        Text(state.exercise).font(.headline).foregroundStyle(Iron.chalk).lineLimit(1)
                    }.padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Clock(state: state, resting: resting, size: 40)
                        HeartRate(state: state, stale: context.isStale)
                    }.padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        Progress(state: state, resting: resting)
                        HStack(spacing: 8) {
                            Text(state.detail).font(.caption).foregroundStyle(Iron.ash).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 4)
                            ActionControls(recordID: recordID, state: state, resting: resting, compact: true)
                        }
                    }.padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: state.pausedElapsed != nil ? "pause.fill" : resting ? "timer" : restOver ? "bell.fill" : "dumbbell.fill")
                    .foregroundStyle(state.pausedElapsed != nil ? Iron.warn : resting || restOver ? Iron.signal : Iron.chalk)
            } compactTrailing: {
                if let elapsed = state.pausedElapsed {
                    Text(sessionClock(elapsed)).font(.numeral(16, weight: .semibold)).foregroundStyle(Iron.warn)
                        .lineLimit(1).minimumScaleFactor(0.7)
                } else if resting, let end = state.restEndsAt {
                    RestCountdown(end: end, minimal: false)
                } else {
                    Text("\(state.completedSets)/\(state.totalSets)").font(.numeral(16, weight: .semibold)).foregroundStyle(Iron.chalk)
                }
            } minimal: {
                if resting, let end = state.restEndsAt {
                    RestCountdown(end: end, minimal: true)
                } else {
                    Image(systemName: state.pausedElapsed == nil ? "dumbbell.fill" : "pause.fill")
                        .foregroundStyle(state.pausedElapsed == nil ? Iron.chalk : Iron.warn)
                }
            }
            .keylineTint(Iron.signal)
        }
    }
}

/// Let the system run the numeric clock even when another activity shares the island.
private struct RestCountdown: View {
    let end: Date
    let minimal: Bool

    var body: some View {
        let now = Date()
        Text(timerInterval: now...max(now, end), countsDown: true, showsHours: false)
            .font(.numeral(minimal ? 14 : 16, weight: .semibold))
            .monospacedDigit().foregroundStyle(Iron.signal)
            .lineLimit(1).minimumScaleFactor(0.65)
            .multilineTextAlignment(minimal ? .center : .trailing)
            .frame(width: minimal ? 30 : 44)
    }
}

private struct LockScreenView: View {
    var title: String
    var recordID: String?
    var state: State
    var stale: Bool
    var body: some View {
        let resting = state.resting
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.pausedElapsed != nil ? "已暂停" : state.inactive ? "1 小时无操作" : resting ? (state.restBetweenExercises == true ? "换动作休息" : "组间休息") : (state.restEndsAt != nil ? "休息结束 · 开始下一组" : state.nextSetNumber == nil ? "全部完成" : title))
                        .font(.label).foregroundStyle(state.pausedElapsed != nil ? Iron.warn : resting || stale || state.nextSetNumber == nil ? Iron.signal : Iron.ash).lineLimit(1)
                    Text(state.exercise).font(.title3.bold()).foregroundStyle(Iron.chalk).lineLimit(1)
                    Text(state.detail).font(.subheadline).foregroundStyle(Iron.ash).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
                    Clock(state: state, resting: resting, size: 48)
                    HeartRate(state: state, stale: stale)
                }
            }
            Progress(state: state, resting: resting)
            HStack {
                Spacer(minLength: 0)
                ActionControls(recordID: recordID, state: state, resting: resting, compact: false)
            }
        }.padding(16)
    }
}

/// 休息时倒计时，其余时间显示本次训练已进行多久。
private struct Clock: View {
    var state: State
    var resting: Bool
    var size: CGFloat
    var body: some View {
        if resting, let end = state.restEndsAt {
            Text(timerInterval: Date()...max(end, Date()), countsDown: true).font(.numeral(size)).foregroundStyle(Iron.signal)
                .multilineTextAlignment(.trailing).frame(maxWidth: size * 2.2, alignment: .trailing)
        } else {
            VStack(alignment: .trailing, spacing: 0) {
                Group {
                    if let paused = state.pausedElapsed {
                        Text(sessionClock(paused))
                    } else if state.inactive, let last = state.lastInteractionAt {
                        Text(sessionClock(max(0, last.timeIntervalSince(state.startedAt))))
                    } else {
                        Text(timerInterval: state.startedAt...max(state.startedAt, state.inactivityDeadline ?? Date.distantFuture), countsDown: false)
                    }
                }.font(.numeral(size * 0.7)).foregroundStyle(state.pausedElapsed == nil ? Iron.chalk : Iron.warn).multilineTextAlignment(.trailing)
                Text("\(state.completedSets) / \(state.totalSets) 组").font(.label).foregroundStyle(Iron.ash)
            }.frame(maxWidth: size * 2.4, alignment: .trailing)
        }
    }
}

/// 休息时是倒计时进度条，训练中是已完成组数的刻度。
private struct Progress: View {
    var state: State
    var resting: Bool
    var body: some View {
        if resting, let start = state.restStartedAt, let end = state.restEndsAt {
            ProgressView(timerInterval: start...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(Iron.signal)
        } else {
            HStack(spacing: 3) {
                ForEach(0..<max(state.totalSets, 1), id: \.self) { index in
                    Capsule().fill(index < state.completedSets ? Iron.chalk : Iron.line).frame(height: 5)
                }
            }
        }
    }
}

/// 全周期四态控制栏：暂停态（继续+结束）、休息态（暂停±30s/跳过）、全部完成态（暂停+结束本次训练）、进行中（暂停+完成第 N 组）。
private struct ActionControls: View {
    var recordID: String?
    var state: State
    var resting: Bool
    var compact: Bool
    private var epoch: String? { state.completionEpoch }

    var body: some View {
        if state.inactive {
            EmptyView()
        } else if state.pausedElapsed != nil, let recordID, let epoch {
            HStack(spacing: 6) {
                Button(intent: ResumeWorkoutIntent(recordID: recordID, epoch: epoch)) {
                    Label("继续训练", systemImage: "play.fill")
                        .font((compact ? Font.caption : Font.subheadline).weight(.bold))
                        .lineLimit(1).fixedSize()
                }
                .tint(Iron.signal).foregroundStyle(Iron.iron)
                Button(intent: FinishWorkoutIntent(recordID: recordID, epoch: epoch)) {
                    Label("结束", systemImage: "stop.fill")
                        .font((compact ? Font.caption : Font.subheadline).weight(.semibold))
                        .lineLimit(1).fixedSize()
                }
                .tint(Iron.plate).foregroundStyle(Iron.chalk)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).fixedSize()
        } else if resting {
            HStack(spacing: 6) {
                if let recordID, let epoch {
                    PauseButton(recordID: recordID, epoch: epoch)
                }
                RestButtons(state: state, compact: compact)
            }
        } else if let next = state.nextSetNumber {
            HStack(spacing: 6) {
                if let recordID, let epoch {
                    PauseButton(recordID: recordID, epoch: epoch)
                }
                CompleteButton(number: next, state: state, compact: compact)
            }
        } else if let recordID, let epoch {
            HStack(spacing: 6) {
                PauseButton(recordID: recordID, epoch: epoch)
                Button(intent: FinishWorkoutIntent(recordID: recordID, epoch: epoch)) {
                    Label("结束本次训练", systemImage: "checkmark")
                        .font((compact ? Font.caption : Font.subheadline).weight(.bold))
                        .lineLimit(1).fixedSize()
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .tint(Iron.signal).foregroundStyle(Iron.iron).fixedSize()
            }
        }
    }
}

private struct PauseButton: View {
    var recordID: String
    var epoch: String
    var body: some View {
        Button(intent: PauseWorkoutIntent(recordID: recordID, epoch: epoch)) {
            Image(systemName: "pause.fill")
                .font(.caption.weight(.bold))
                .frame(minWidth: 16, minHeight: 16)
        }
        .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        .tint(Iron.plate).foregroundStyle(Iron.chalk)
        .accessibilityLabel("暂停训练")
    }
}

/// 不休息时直接在灵动岛和锁屏完成当前这一组，不用打开 App。
private struct CompleteButton: View {
    var number: Int
    var state: State
    var compact: Bool = false
    var body: some View {
        if let target = state.completionTarget, !state.inactive {
            Button(intent: CompleteSetIntent(target: target)) {
                Label(state.completionStatus == "pending" ? "正在记录…" : state.completionStatus == "failed" ? "重试第 \(number) 组" : "完成第 \(number) 组", systemImage: state.completionStatus == "failed" ? "arrow.clockwise" : "checkmark")
                    .font((compact ? Font.caption : Font.subheadline).weight(.bold)).lineLimit(1).fixedSize()
            }.disabled(state.completionStatus == "pending").buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Iron.signal).foregroundStyle(Iron.iron).fixedSize()
        }
    }
}
private struct RestButtons: View {
    var state: State
    var compact: Bool = false
    var body: some View {
        if let target = state.completionTarget, let restID = state.restID, !state.inactive {
            HStack(spacing: 5) {
                Button(intent: ReduceRestIntent(recordID: target.recordID, restID: restID)) {
                    Text("−30s").font((compact ? Font.caption : Font.subheadline).weight(.semibold)).lineLimit(1).fixedSize()
                }.accessibilityLabel("−30 秒").tint(Iron.plate)
                Button(intent: ExtendRestIntent(recordID: target.recordID, restID: restID)) {
                    Text("+30s").font((compact ? Font.caption : Font.subheadline).weight(.semibold)).lineLimit(1).fixedSize()
                }.accessibilityLabel("+30 秒").tint(Iron.plate)
                Button(intent: SkipRestIntent(recordID: target.recordID, restID: restID)) {
                    Text("跳过").font((compact ? Font.caption : Font.subheadline).weight(.semibold)).lineLimit(1).fixedSize()
                }.tint(Iron.signal).foregroundStyle(Iron.iron)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).foregroundStyle(Iron.chalk).fixedSize()
        }
    }
}

/// Compact island keeps set count/rest countdown; expanded and lock screen show HR.
private struct HeartRate: View {
    var state: State
    var stale: Bool
    var body: some View {
        if state.heartRateAt != nil || state.heartRate != nil {
            let fresh = state.heartRate != nil && !stale && (state.heartRateAt.map { Date().timeIntervalSince($0) <= 30 } ?? false)
            Label(fresh ? state.heartRate.map(String.init) ?? "—" : "—", systemImage: "heart.fill")
                .font(.numeral(20)).foregroundStyle(fresh ? Iron.chalk : Iron.ash)
                .accessibilityLabel(fresh ? "心率 " + (state.heartRate.map(String.init) ?? "暂无") : "暂无实时心率")
        }
    }
}
