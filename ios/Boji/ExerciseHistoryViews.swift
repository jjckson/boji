import SwiftUI
import Charts

/// 动作纪录列表：每个练过的动作一行，显示估算 1RM 与最大重量。
struct PersonalRecordsView: View {
    @Environment(AppStore.self) private var store
    @State private var query = ""
    private var rows: [(record: TrainingAnalytics.PersonalRecord, last: Date)] {
        let entries = store.analyticsEntries, now = Date()
        let active = TrainingAnalytics.active(entries, now: now)
        var latest: [String: Date] = [:]
        for entry in active {
            for exercise in entry.workout.exercises where exercise.sets.contains(where: TrainingAnalytics.counted) {
                latest[TrainingAnalytics.key(of: exercise)] = dateFromISO(entry.workout.occurredAt)
            }
        }
        let key = query.trimmingCharacters(in: .whitespaces).lowercased()
        return TrainingAnalytics.personalRecords(entries, now: now)
            .filter { $0.heaviest != nil || $0.bestEstimated1RM != nil }
            .filter { key.isEmpty || $0.name.lowercased().contains(key) }
            .map { ($0, latest[$0.key] ?? .distantPast) }
            .sorted { $0.last > $1.last }
    }
    var body: some View {
        let rows = rows
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("估算 1RM 按 Epley 公式从 1–12 次的组推算，不是实测；热身组不计入纪录。")
                    .font(.caption).foregroundStyle(BojiStyle.graphite).padding(.bottom, 12)
                if rows.isEmpty {
                    EmptyCard(icon: "trophy", title: query.isEmpty ? "还没有可统计的力量训练" : "没有找到这个动作",
                              detail: "完成填写了重量和次数的组后，这里会列出每个动作的纪录。")
                }
                ForEach(rows, id: \.record.key) { row in
                    NavigationLink { ExerciseHistoryView(key: row.record.key) } label: { recordRow(row.record, last: row.last) }
                        .buttonStyle(.plain).accessibilityIdentifier("personalRecord_" + row.record.key)
                }
            }.padding(18)
        }.pageCanvas().navigationTitle("动作纪录").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索动作")
    }
    private func recordRow(_ record: TrainingAnalytics.PersonalRecord, last: Date) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(record.name).font(.headline).foregroundStyle(BojiStyle.ink)
                Text("最近 " + last.formatted(.dateTime.month().day())
                     + (record.heaviest.map { " · 最大 \($0.weightKg.massText)" + ($0.reps.map { " × \($0)" } ?? "") } ?? ""))
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            Spacer(minLength: 8)
            if let best = record.bestEstimated1RM {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(best.valueKg.massNumber).font(.numeral(26)).foregroundStyle(BojiStyle.ink)
                    Text("估算 1RM · " + BojiMass.current.rawValue.uppercased()).font(.caption2).foregroundStyle(BojiStyle.graphite)
                }
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
        }.padding(.vertical, 12).frame(minHeight: 56).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
            .accessibilityElement(children: .combine)
    }
}

/// 单个动作的历史：纪录卡、估算 1RM 曲线（没有可估算的组时显示容量）和每次训练。
struct ExerciseHistoryView: View {
    @Environment(AppStore.self) private var store
    var key: String
    var body: some View {
        let entries = store.analyticsEntries, now = Date()
        let history = TrainingAnalytics.history(entries, key: key, now: now, limit: 200)
        let record = TrainingAnalytics.personalRecords(entries, now: now).first { $0.key == key }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(history.total) 次训练").font(.bojiLabel).tracking(1.5).foregroundStyle(BojiStyle.graphite)
                    Text(history.exercise.name).font(.system(size: 30, weight: .bold)).foregroundStyle(BojiStyle.ink)
                        .accessibilityIdentifier("exerciseHistoryTitle")
                }
                if let record { recordCards(record) }
                if history.sessions.count >= 2 { chart(history.sessions) }
                VStack(alignment: .leading, spacing: 0) {
                    Text("每次训练").font(.title3.bold()).foregroundStyle(BojiStyle.ink).padding(.bottom, 8)
                    if history.sessions.isEmpty {
                        EmptyCard(icon: "clock", title: "还没有完成的组", detail: "完成这个动作的组后，这里会显示每次训练。")
                    }
                    ForEach(history.sessions) { session in
                        NavigationLink { RecordDestination(id: session.workoutID) } label: { sessionRow(session, record: record) }
                            .buttonStyle(.plain).accessibilityIdentifier("exerciseSession_" + session.workoutID)
                    }
                }
                Text("只统计已完成、未跳过的组；热身组计入组数与容量，但不计入纪录和估算 1RM。估算 1RM 按 Epley 公式从 1–12 次的组推算，不是实测。")
                    .font(.caption).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
            }.padding(18)
        }.pageCanvas().navigationTitle("动作历史").navigationBarTitleDisplayMode(.inline)
    }
    private func recordCards(_ record: TrainingAnalytics.PersonalRecord) -> some View {
        HStack(spacing: 10) {
            card("估算 1RM", value: record.bestEstimated1RM.map { $0.valueKg.massNumber }, unit: BojiMass.current.rawValue,
                 detail: record.bestEstimated1RM.map { "\($0.weightKg.massNumber) × \($0.reps)" })
            card("最大重量", value: record.heaviest.map { $0.weightKg.massNumber }, unit: BojiMass.current.rawValue,
                 detail: record.heaviest.map { h in h.reps.map { "× \($0) 次" } ?? "" })
            card("单组容量", value: record.bestSetVolume.map { $0.volumeKg.massNumber }, unit: BojiMass.current.rawValue,
                 detail: record.bestSetVolume.map { "\($0.weightKg.massNumber) × \($0.reps)" })
        }.accessibilityElement(children: .contain).accessibilityIdentifier("exerciseRecordCards")
    }
    private func card(_ title: String, value: String?, unit: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(BojiStyle.ash)
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value ?? "—").font(.numeral(26)).foregroundStyle(BojiStyle.chalk).minimumScaleFactor(0.6).lineLimit(1)
                if value != nil { Text(unit).font(.caption2).foregroundStyle(BojiStyle.ash) }
            }
            Text(detail ?? " ").font(.caption2).foregroundStyle(BojiStyle.ash).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(BojiStyle.ink, in: RoundedRectangle(cornerRadius: BojiStyle.radiusControl))
            .accessibilityElement(children: .combine)
    }
    @ViewBuilder private func chart(_ sessions: [TrainingAnalytics.Session]) -> some View {
        let ordered = sessions.reversed().map { (date: dateFromISO($0.occurredAt), estimate: $0.estimated1RMKg?.displayMass, volume: $0.volumeKg.displayMass) }
        let useEstimate = ordered.filter { $0.estimate != nil }.count >= 2
        VStack(alignment: .leading, spacing: 8) {
            Text(useEstimate ? "估算 1RM 变化" : "每次训练容量").font(.title3.bold()).foregroundStyle(BojiStyle.ink)
            Chart {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, point in
                    if useEstimate, let estimate = point.estimate {
                        LineMark(x: .value("日期", point.date), y: .value("估算 1RM", estimate)).foregroundStyle(BojiStyle.ink)
                        PointMark(x: .value("日期", point.date), y: .value("估算 1RM", estimate)).foregroundStyle(BojiStyle.ink)
                    } else if !useEstimate {
                        BarMark(x: .value("日期", point.date, unit: .day), y: .value("容量", point.volume)).foregroundStyle(BojiStyle.graphite)
                    }
                }
            }.chartYScale(domain: .automatic(includesZero: !useEstimate))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month().day()); AxisGridLine() } }
                .frame(height: 180).accessibilityLabel(useEstimate ? "估算 1RM 随时间的变化" : "每次训练容量")
        }.padding(16).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(BojiStyle.line, lineWidth: 1) }
            .accessibilityIdentifier("exerciseHistoryChart")
    }
    private func sessionRow(_ session: TrainingAnalytics.Session, record: TrainingAnalytics.PersonalRecord?) -> some View {
        let isRecord = record?.bestEstimated1RM?.workoutID == session.workoutID || record?.heaviest?.workoutID == session.workoutID
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(dateFromISO(session.occurredAt).formatted(.dateTime.day())).font(.numeral(28)).foregroundStyle(BojiStyle.ink)
                Text(dateFromISO(session.occurredAt).formatted(.dateTime.year().month())).font(.caption2).foregroundStyle(BojiStyle.graphite)
            }.frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.bestSet.map { "\($0.weightKg.massText)" + ($0.reps.map { " × \($0)" } ?? "") } ?? "无重量记录")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                    if isRecord { LabelPill(text: "纪录", color: BojiStyle.ink) }
                }
                Text("\(session.completedSets) 组" + (session.volumeKg > 0 ? " · 容量 \(session.volumeKg.massText)" : ""))
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            Spacer(minLength: 8)
            if let estimate = session.estimated1RMKg {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(estimate.short).font(.numeral(20, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                    Text("估算 1RM").font(.caption2).foregroundStyle(BojiStyle.graphite)
                }
            }
        }.padding(.vertical, 10).frame(minHeight: 56).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
            .accessibilityElement(children: .combine)
    }
}

/// 「我的」页：近 12 周每周完成组数，点进动作纪录。
struct WeeklyVolumeCard: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        let weeks = TrainingAnalytics.weeklyVolume(store.analyticsEntries, weeks: 12, now: Date(), timeZone: .current)
        let thisWeek = weeks.last, lastWeek = weeks.dropLast().last
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("近 12 周训练量").font(.headline).foregroundStyle(BojiStyle.ink)
                Spacer()
                Text("本周 \(thisWeek?.completedSets ?? 0) 组 · 上周 \(lastWeek?.completedSets ?? 0) 组").font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            Chart(weeks) { week in
                BarMark(x: .value("周", week.weekStart), y: .value("完成组数", week.completedSets))
                    .foregroundStyle(week.id == thisWeek?.id ? BojiStyle.ink : BojiStyle.graphite.opacity(0.55))
            }.chartXAxis(.hidden).chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
                .frame(height: 96).accessibilityLabel("近 12 周每周完成组数，本周 \(thisWeek?.completedSets ?? 0) 组")
            NavigationLink { PersonalRecordsView() } label: {
                HStack {
                    Label("动作纪录与估算 1RM", systemImage: "trophy").font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                }.foregroundStyle(BojiStyle.ink).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("openPersonalRecords")
        }.padding(14).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(BojiStyle.line, lineWidth: 1) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("weeklyVolumeCard")
    }
}
