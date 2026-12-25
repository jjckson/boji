import SwiftUI

enum TrainingInsight: String, Identifiable {
    case forecast = "本次训练预估"
    case recovery = "肌群恢复参考"
    var id: String { rawValue }
}

private typealias Estimate = WorkoutPreFlightEstimate

struct TrainingInsightView: View {
    @Environment(\.dismiss) private var dismiss
    let estimate: WorkoutPreFlightEstimate
    let page: TrainingInsight
    let dayName: String
    @State private var effort = false
    @State private var selected = 0
    @State private var expanded: Set<Int> = [0]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(page.rawValue).font(BojiType.pageTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body).frame(width: 34, height: 34)
                        .overlay { Circle().stroke(BojiStyle.line) }.frame(width: 44, height: 44)
                }.accessibilityLabel("关闭").accessibilityIdentifier("closeInsight")
            }.padding(.horizontal, 18).padding(.top, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if page == .forecast { forecast }
                    else { RecoveryInsights(items: estimate.recoveries, dayName: dayName) }
                }.padding(.horizontal, 16).padding(.bottom, 28)
            }
        }
        .buttonStyle(BojiPressStyle()).foregroundStyle(BojiStyle.ink)
        .background(BojiStyle.paper).paperSheet().presentationDragIndicator(.visible)
    }

    private func tab(_ name: String, active: Bool) -> some View {
        Button { effort = active } label: {
            Text(name).font(BojiType.cardTitle).foregroundStyle(effort == active ? BojiStyle.ink : BojiStyle.graphite)
                .frame(minHeight: 44)
                .overlay(alignment: .bottom) {
                    if effort == active { Capsule().frame(height: 3) }
                }
        }.accessibilityAddTraits(effort == active ? .isSelected : [])
    }

    @ViewBuilder private var forecast: some View {
        let index = estimate.movements.indices.contains(selected) ? selected : 0
        HStack(spacing: 15) {
            tab("用时", active: false)
            tab("动作强度", active: true)
            Spacer(minLength: 0)
            if effort, !estimate.movements.isEmpty {
                Menu {
                    ForEach(estimate.movements.indices, id: \.self) { i in
                        Button(estimate.movements[i].name) { selected = i }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(estimate.movements[index].name).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }.frame(minHeight: 44)
                }.accessibilityIdentifier("chooseMovement")
            } else {
                Text("\(dayName) · \(estimate.movements.count) 动作").lineLimit(1)
            }
        }.font(BojiType.subbody)
        let current = effort && !estimate.movements.isEmpty ? estimate.movements[index] : nil
        HistoryPanel(history: current?.history ?? estimate.timeHistory,
                     prediction: current == nil ? Double(estimate.minutes) : current?.predictedRPE,
                     effort: current != nil)
        if let current {
            EffortBreakdown(item: current)
        } else {
            HStack {
                Text("逐组时间预算").font(BojiType.sectionTitle)
                Spacer()
                Text("\(estimate.movements.reduce(0) { $0 + $1.seconds.count }) 组")
                    .font(BojiType.subbody).foregroundStyle(BojiStyle.graphite)
            }
            ForEach(estimate.movements.indices, id: \.self) { i in
                TimeBreakdown(item: estimate.movements[i], index: i, expanded: expanded.contains(i)) {
                    if expanded.remove(i) == nil { expanded.insert(i) }
                }
            }
            if estimate.unallocatedSeconds > 0 {
                HStack {
                    Text("未分配时间")
                    Spacer()
                    Text(sessionClock(Double(estimate.unallocatedSeconds))).monospacedDigit()
                }.font(BojiType.subbody)
            }
            Text(estimate.timeHistory.isEmpty ? "暂无有效计时，按计划组数和休息设置预估。" :
                 "按同一训练日最近 \(estimate.historicalSessions) 次有效用时的中位数预估。")
                .font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
        }
    }
}

private func scoreLabel(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(1)))
}

private struct HistoryPanel: View {
    let history: [Estimate.Comparison]
    let prediction: Double?
    let effort: Bool

    var body: some View {
        let ceiling = effort ? 10 : max(1, history.map(\.value).max() ?? 0, prediction ?? 0)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().frame(width: 7, height: 7)
                Text(effort ? "预计费力程度" : "预计用时").font(BojiType.cardTitle)
            }.foregroundStyle(BojiStyle.signal)
            if let prediction {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(effort ? scoreLabel(prediction) : prediction.short).font(.numeral(64)).minimumScaleFactor(0.6).lineLimit(1)
                    Text(effort ? "RPE" : "分钟").font(BojiType.sectionTitle)
                    Spacer()
                    if effort {
                        Text("10 分制").foregroundStyle(BojiStyle.ash)
                    } else if let last = history.last {
                        let delta = Int((prediction - last.value).rounded())
                        Text(delta == 0 ? "与上次相同" : "较上次 \(delta > 0 ? "+" : "")\(delta) 分钟")
                            .foregroundStyle(BojiStyle.ash)
                    }
                }.font(BojiType.subbody)
                Rectangle().fill(BojiStyle.graphite).frame(height: 0.5)
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(history.indices, id: \.self) { i in
                        let point = history[i]
                        bar(point.value, ceiling, point.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                    }
                    bar(prediction, ceiling, "本次", planned: true)
                }.overlay(alignment: .bottom) {
                    Rectangle().fill(BojiStyle.ash).frame(height: 1).offset(y: -23)
                }
            } else {
                Text("暂无评分").font(BojiType.pageTitle)
                Text("训练时给完成的组记录 RPE，下次就能对比。")
                    .font(BojiType.body).accessibilityIdentifier("noEffortHistory")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(BojiStyle.chalk).bojiCard(surface: .ink)
    }

    private func bar(_ value: Double, _ maximum: Double, _ label: String, planned: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(effort ? scoreLabel(value) : value.short).font(.numeral(19))
            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                .fill(planned ? BojiStyle.signal : BojiStyle.ash)
                .frame(maxWidth: 46).frame(height: max(1, 69 * value / maximum))
            Text(label).font(BojiType.caption).frame(height: 19)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label)，\(value.short) \(effort ? "RPE" : "分钟")")
    }
}

private struct WorkSegment: Shape {
    let fraction: CGFloat
    func path(in rect: CGRect) -> Path {
        Capsule().path(in: CGRect(origin: rect.origin, size: CGSize(width: rect.width * fraction, height: rect.height)))
    }
}

private struct TimeBreakdown: View {
    let item: Estimate.Movement
    let index: Int
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 9) {
                    Text(String(format: "%02d", index + 1)).font(.numeral(21)).foregroundStyle(BojiStyle.ash)
                    Text(item.name).font(BojiType.cardTitle).lineLimit(2)
                    Text("\(item.seconds.count) 组").font(BojiType.caption).fixedSize()
                    Spacer(minLength: 0)
                    Text(sessionClock(Double(item.seconds.reduce(0,+)))).font(.numeral(23))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("movementTime_\(index)").accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded {
                Divider()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3), spacing: 14) {
                    ForEach(item.seconds.indices, id: \.self) { i in
                        let seconds = item.seconds[i]
                        let work = item.workSeconds[i]
                        VStack(spacing: 7) {
                            Text("第 \(i + 1) 组").font(BojiType.eyebrow)
                            Capsule().fill(BojiStyle.line).overlay(alignment: .leading) {
                                WorkSegment(fraction: CGFloat(work) / CGFloat(max(seconds, 1))).fill(BojiStyle.ink)
                            }.frame(height: 9)
                            Text(sessionClock(Double(seconds))).font(.numeral(21))
                        }.accessibilityValue("动作 \(work) 秒，休息或换项 \(seconds - work) 秒")
                    }
                }.padding(.vertical, 5)
                HStack(spacing: 6) {
                    Circle().frame(width: 8, height: 8)
                    if let work = item.workSeconds.first, item.workSeconds.allSatisfy({ $0 == work }) {
                        let duration = work < 60 ? "\(work) 秒" : sessionClock(Double(work))
                        Text("动作 \(duration)")
                    } else { Text("动作") }
                    Circle().fill(BojiStyle.line).frame(width: 8, height: 8).padding(.leading, 12)
                    Text("休息或换项")
                }.font(BojiType.caption).padding(.bottom, 8)
            }
        }.padding(.horizontal, 9).bojiCard(radius: 16, inset: 5)
    }
}

private struct EffortBreakdown: View {
    let item: Estimate.Movement
    private var ticks: [Int] {
        let minimum = (item.lastRPE + item.setRPE).compactMap { $0 }.min() ?? 0
        return minimum < 6 ? [0, 2, 4, 6, 8, 10] : [6, 7, 8, 9, 10]
    }
    private var change: (message: String, icon: String)? {
        let differences = zip(item.lastRPE, item.setRPE).compactMap { old, new -> Double? in
            guard let old, let new else { return nil }
            return new - old
        }
        guard let first = differences.first else { return nil }
        let uniform = differences.count == item.setRPE.count && differences.allSatisfy { abs($0 - first) < 0.01 }
        let delta = differences.reduce(0,+) / Double(differences.count)
        if abs(delta) < 0.05 { return ("可比组平均强度与上次持平", "equal") }
        let message = "\(uniform ? "每组" : "可比组平均")预计比上次\(delta < 0 ? "低" : "高") \(abs(delta).short) 级"
        return (message, delta < 0 ? "arrow.down.right" : "arrow.up.right")
    }

    var body: some View {
        HStack {
            Text("逐组强度").font(BojiType.sectionTitle)
            Spacer()
            dot(false)
            Text("上次")
            dot(true).padding(.leading, 6)
            Text("本次")
        }.font(BojiType.caption)
        VStack(spacing: 12) {
            let scale = ticks
            Canvas { context, size in
                for tick in scale {
                    let x = scorePosition(Double(tick), size.width, scale)
                    context.draw(Text(String(tick)).font(BojiType.caption).foregroundColor(BojiStyle.ink),
                                 at: CGPoint(x: x, y: 7))
                }
            }.padding(.leading, 66).frame(height: 14).accessibilityHidden(true)
            ForEach(item.setRPE.indices, id: \.self) { i in
                EffortRow(number: i + 1, old: item.lastRPE[i], value: item.setRPE[i], scale: scale).equatable()
            }
            if let change {
                HStack(spacing: 8) {
                    Image(systemName: change.icon)
                        .accessibilityHidden(true)
                    Text(change.message)
                }.font(BojiType.cardTitle).frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(BojiStyle.signal.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
            }
        }.bojiCard()
        Text("RPE 越高，动作越费力。按同一训练日最近最多 3 次有记录的训练估算，逐组比较相同组序。")
            .font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
    }

    private func dot(_ current: Bool) -> some View {
        Circle().fill(current ? BojiStyle.signal : BojiStyle.card)
            .overlay { Circle().strokeBorder(BojiStyle.ink, lineWidth: current ? 3 : 1) }
            .frame(width: 13, height: 13)
    }
}

private func scorePosition(_ value: Double, _ width: CGFloat, _ scale: [Int]) -> CGFloat {
    let low = Double(scale[0])
    return 12 + CGFloat((max(low, value) - low) / (10 - low)) * (width - 24)
}

// Draw one fixed-height track per set. SwiftUI still owns the row's text
// and VoiceOver semantics, but no longer lays out each tick or dot.
private struct EffortRow: View, Equatable {
    let number: Int
    let old: Double?
    let value: Double?
    let scale: [Int]

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("第 \(number) 组").font(BojiType.eyebrow)
                Text(value.map(scoreLabel) ?? "—").font(.numeral(27))
            }.frame(width: 60, alignment: .leading)
            Canvas { context, size in
                let width = size.width
                let x = scorePosition(value ?? 0, width, scale)
                let y = scorePosition(old ?? 0, width, scale)
                context.fill(Path(CGRect(x: 12, y: 19, width: max(0, width - 24), height: 2)), with: .color(BojiStyle.line))
                var marks = Path()
                for tick in scale {
                    marks.addRect(CGRect(x: scorePosition(Double(tick), width, scale) - 0.5, y: 15, width: 1, height: 10))
                }
                context.fill(marks, with: .color(BojiStyle.ash))
                if let old {
                    let band = CGRect(x: min(x, y), y: 17, width: abs(x-y), height: 6)
                    context.fill(Path(roundedRect: band, cornerRadius: 3), with: .color(BojiStyle.signal))
                    marker(&context, x: y, planned: false)
                    label(&context, old, x: y, y: 39)
                }
                if let value {
                    marker(&context, x: x, planned: true)
                    if old == nil || abs(x-y) > 32 {
                        label(&context, value, x: x, y: 39)
                    } else if abs(x-y) > 0.5 {
                        label(&context, value, x: x, y: 5)
                    }
                }
            }.frame(height: 48)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("第 \(number) 组，上次 \(old?.short ?? "无记录")，预计 \(value?.short ?? "未知")")
    }

    private func marker(_ context: inout GraphicsContext, x: CGFloat, planned: Bool) {
        let rect = CGRect(x: x-6.5, y: 13.5, width: 13, height: 13)
        let inset: CGFloat = planned ? 3 : 1
        context.fill(Path(ellipseIn: rect), with: .color(BojiStyle.ink))
        context.fill(Path(ellipseIn: rect.insetBy(dx: inset, dy: inset)),
                     with: .color(planned ? BojiStyle.signal : BojiStyle.card))
    }

    private func label(_ context: inout GraphicsContext, _ n: Double, x: CGFloat, y: CGFloat) {
        context.draw(Text(scoreLabel(n)).font(BojiType.caption).foregroundColor(BojiStyle.ink),
                     at: CGPoint(x: x, y: y))
    }
}

private struct RecoveryInsights: View {
    let items: [Estimate.MuscleRecovery]
    let dayName: String
    @State private var selected: String?
    @State private var showMethod = false

    var body: some View {
        HStack {
            Text("\(dayName) · 目标肌群")
            Spacer()
            Text("近 7 天")
        }.font(BojiType.body).frame(minHeight: 44)
        if let focus = items.first(where: { $0.id == selected }) ?? items.first {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Circle().frame(width: 7, height: 7)
                        Text(focus.title).font(BojiType.cardTitle).accessibilityIdentifier("focusMuscle")
                    }.foregroundStyle(BojiStyle.signal)
                    Text("距上次训练").font(BojiType.subbody).foregroundStyle(BojiStyle.ash)
                    elapsed(focus, large: true)
                    Rectangle().fill(BojiStyle.graphite).frame(height: 1)
                    Text("近 7 天　\(focus.recentSets) 组").font(BojiType.body)
                }
                MuscleDiagram(muscle: focus.muscle).frame(maxWidth: .infinity).frame(height: 196)
            }.foregroundStyle(BojiStyle.chalk).bojiCard(surface: .ink)
            HStack {
                Text("训练间隔").font(BojiType.sectionTitle)
                Spacer()
                Text("近 7 天组数").font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
            }
            ForEach(items) { item in
                let active = item.id == focus.id
                Button { selected = item.id } label: {
                    HStack(spacing: 8) {
                        MuscleDiagram(muscle: item.muscle, small: true).frame(width: 29, height: 34)
                        Text(item.title).font(BojiType.cardTitle).lineLimit(2)
                        Spacer(minLength: 0)
                        elapsed(item, large: false)
                        Text("\(item.recentSets) 组").font(BojiType.subbody).frame(minWidth: 44, alignment: .trailing)
                    }.frame(minHeight: 39).bojiCard(radius: 16, inset: 12)
                        .overlay {
                            if active { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(BojiStyle.ink) }
                        }.overlay(alignment: .topTrailing) {
                            if active {
                                Image(systemName: "checkmark").font(.caption2.bold()).frame(width: 20, height: 20)
                                    .background(BojiStyle.signal, in: Circle()).offset(x: -4, y: -5)
                            }
                        }
                }.accessibilityIdentifier("muscle_\(item.id)").accessibilityAddTraits(active ? .isSelected : [])
            }
        } else {
            Text("暂无适用肌群。有氧动作不计入，力量动作需要可识别的肌群并达到 1.5 折算组。").bojiCard()
        }
        Button { showMethod.toggle() } label: {
            HStack {
                Image(systemName: "info.circle")
                Text("如何估算恢复？").font(BojiType.cardTitle)
                Spacer()
                Image(systemName: showMethod ? "chevron.up" : "chevron.down").font(.caption)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("recoveryMethod")
        if showMethod {
            Text("按计划选出最多 4 个肌群，主练每组计 1 组，辅助计 0.35 组。过去 7 天的辅助组数按每个动作已完成组数的一半四舍五入。")
                .accessibilityIdentifier("recoveryFormula")
            ForEach(items) { item in
                Text("\(item.title)　\(item.percentText) · 本周 \(item.weeklySets) 组")
            }
            Text("间隔不足 24 小时按 50% 估算。满 24 小时按 75%，近 7 天达到 6 组时按 70%。满 48 小时按 95%，达到 8 组时按 85%。满 72 小时按 100%。近 7 天无记录时不估算。")
        }
        Text("仅按训练间隔和组数推算，不能反映身体实际恢复程度。")
            .font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
    }

    @ViewBuilder private func elapsed(_ item: Estimate.MuscleRecovery, large: Bool) -> some View {
        if let hours = item.hoursSinceLast {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(hours == 0 ? "<1" : "\(hours)").font(.numeral(large ? 62 : 25))
                Text("小时").font(large ? BojiType.cardTitle : BojiType.caption)
            }.fixedSize()
        } else {
            Text("暂无记录").font(large ? BojiType.sectionTitle : BojiType.caption)
        }
    }
}
