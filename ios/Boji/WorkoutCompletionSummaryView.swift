import SwiftUI

struct WorkoutCompletionSummary: Identifiable {
    struct Record: Identifiable {
        let id: String
        let name: String
        let improvements: [String]
    }

    let id: String
    let workout: Workout
    let records: [Record]
    let streak: Int
    let duration: TimeInterval?
    let volume: Double
    let reps: Int
    let exerciseDuration: TimeInterval
    let distance: Double

    init(current: TrainingAnalytics.Entry, history: [TrainingAnalytics.Entry], now: Date) {
        id = current.id
        workout = current.workout
        let allEntries = history + [current]
        records = TrainingAnalytics.recordBreaks(current: current, history: history, now: now).map {
            Record(id: $0.key, name: $0.name, improvements: $0.labels)
        }

        streak = ProfileActivity(workouts: allEntries.filter { !$0.archived }.map(\.workout), now: now).currentStreak
        duration = TrainingAnalytics.recordedDuration(current.workout)
        let sets = current.workout.exercises.flatMap(\.analyticsSets).filter(TrainingAnalytics.counted)
        volume = sets.map(TrainingAnalytics.volume).reduce(0, +)
        reps = sets.compactMap(\.reps).reduce(0, +)
        exerciseDuration = sets.compactMap(\.durationSeconds).reduce(0, +)
        distance = sets.compactMap(\.distanceKm).reduce(0, +)
    }

    var closingLine: String {
        if !records.isEmpty { return "今天，你把自己的纪录往前推了一步。" }
        if streak > 1 { return "连续第 \(streak) 天，把训练留在了日历上。" }
        if workout.completedSets == workout.totalSets { return "计划里的每一组，都练到了。" }
        return "今天练到这里，完成的每一组都算数。"
    }
}

struct WorkoutCompletionSummaryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let summary: WorkoutCompletionSummary
    @Binding var heartSummary: HealthBridge.HeartSummary?
    @State private var appeared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 9) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 48, weight: .semibold))
                        .foregroundStyle(BojiStyle.signal).accessibilityHidden(true)
                    Text(summary.workout.title).font(.largeTitle.bold()).foregroundStyle(BojiStyle.chalk)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("workoutCompletionSummary")
                    Text(summary.closingLine).font(.subheadline).foregroundStyle(BojiStyle.ash)
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 14)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    if let duration = summary.duration { metric("总用时", sessionClock(duration)) }
                    metric("完成组数", "\(summary.workout.completedSets) / \(summary.workout.totalSets)")
                    if summary.volume > 0 { metric("总容量 · " + BojiMass.current.rawValue, summary.volume.massNumber) }
                    else {
                        if summary.reps > 0 { metric("总次数", "\(summary.reps)") }
                        if summary.distance > 0 { metric("总距离 · km", summary.distance.short) }
                        if summary.exerciseDuration > 0 { metric("动作总时长", sessionClock(summary.exerciseDuration)) }
                    }
                    if let heartSummary {
                        metric("平均心率 · 次/分", "\(heartSummary.average)")
                        metric("最高心率 · 次/分", "\(heartSummary.maximum)")
                    }
                }

                if !summary.records.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("本次新纪录", systemImage: "trophy").font(.headline).accessibilityAddTraits(.isHeader)
                        ForEach(summary.records) { record in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.name).font(.subheadline.bold())
                                Text(record.improvements.joined(separator: " · ")).font(.caption).foregroundStyle(BojiStyle.ash)
                            }.accessibilityElement(children: .combine)
                        }
                    }.summaryPanel().accessibilityIdentifier("workoutSummaryRecords")
                }

                CollaborationEntry(source: "review", context: .init(workoutID: summary.id), title: "请 Agent 复盘", suggestion: "请结合历史复盘这次训练。")
                if summary.streak > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("连续坚持", systemImage: "calendar.badge.checkmark").font(.subheadline.weight(.semibold))
                        Text("\(summary.streak) 天").font(.numeral(30))
                    }.summaryPanel()
                        .accessibilityElement(children: .combine).accessibilityIdentifier("workoutSummaryStreak")
                        .offset(y: reduceMotion || appeared ? 0 : 12)
                        .opacity(reduceMotion || appeared ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: appeared)
                }
            }.padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 16)
                .foregroundStyle(BojiStyle.chalk)
        }.safeAreaInset(edge: .bottom, spacing: 0) {
            Button("收工") { dismiss() }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                .accessibilityIdentifier("dismissWorkoutSummary")
                .padding(.horizontal, 20).padding(.vertical, 12).background(BojiStyle.iron)
        }.ironCanvas().presentationBackground(BojiStyle.iron).onAppear { appeared = true }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(BojiStyle.ash)
            Text(value).font(.numeral(30)).minimumScaleFactor(0.65).lineLimit(1)
        }.summaryPanel().accessibilityElement(children: .combine)
    }
}

private extension View {
    func summaryPanel() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(BojiStyle.plate, in: RoundedRectangle(cornerRadius: BojiStyle.radiusControl))
            .overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusControl).stroke(BojiStyle.ironLine, lineWidth: 1) }
    }
}
