import SwiftUI

struct TrainingPlanView: View {
    @Environment(AppStore.self) private var store
    var recordID: String
    @State private var showEditor = false
    @State private var selectedLegacyID: String?
    private var displayedID: String { selectedLegacyID ?? recordID }
    var body: some View {
        TrainingDayContent(recordID: displayedID, legacyPlans: legacyTrainingPlans(store.visible("page")),
                           onSelectLegacy: { selectedLegacyID = $0 })
            .pageCanvas().navigationTitle("训练计划").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("编辑") { showEditor = true }.accessibilityIdentifier("editTrainingPlan")
            } }
            .sheet(isPresented: $showEditor) {
                if store.record(displayedID)?.decoded(Page.self)?.trainingProgram != nil {
                    TrainingProgramEditor(recordID: displayedID)
                } else if let record = store.record(displayedID) { NavigationStack { PageEditor(record: record) } }
            }
    }
}

struct PlanWeekStrip: View {
    var weekdays: [Int]
    private var today: Int { (Calendar.current.component(.weekday, from: Date()) + 5) % 7 + 1 }
    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in dayCell(day) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("trainingPlanWeekdays")
    }
    private func dayCell(_ day: Int) -> some View {
        let planned = weekdays.contains(day)
        let isToday = day == today
        let name = ["一", "二", "三", "四", "五", "六", "日"][day - 1]
        let detail = isToday ? "今天" : (planned ? "训练" : "—")
        let label = "周" + name + (planned ? "，计划训练" : "，未安排")
        return VStack(spacing: 9) {
            Text(name).font(.caption.weight(.medium))
            Image(systemName: planned ? "dumbbell.fill" : "minus").font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 10, weight: .medium))
        }.frame(maxWidth: .infinity).padding(.vertical, 12)
            .foregroundStyle(planned ? BojiStyle.chalk : BojiStyle.muted)
            .background(planned ? BojiStyle.green : BojiStyle.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(isToday ? BojiStyle.lime : Color.clear, lineWidth: 2) }
            .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}

struct WorkoutSummaryCard: View {
    var record: LocalRecord
    var body: some View {
        if let workout = record.decoded(Workout.self) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(String(Calendar.current.component(.day, from: dateFromISO(workout.occurredAt)))).font(.numeral(40))
                    Text(dateFromISO(workout.occurredAt).formatted(.dateTime.year().month())).font(.caption2).foregroundStyle(BojiStyle.graphite)
                }.frame(width: 70, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    Text(workout.title).font(.headline).foregroundStyle(BojiStyle.ink)
                    Text(["planned": "计划", "in_progress": "进行中", "completed": "已完成"][workout.status] ?? workout.status)
                        .font(.caption).foregroundStyle(BojiStyle.graphite)
                    if !workout.exercises.isEmpty {
                        Text(workout.exercises.prefix(2).map(\.name).joined(separator: " · ")).font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(workout.completedSets)/\(workout.totalSets)").font(.numeral(26)).foregroundStyle(BojiStyle.ink)
                    Text("完成 / 总组数").font(.caption2).foregroundStyle(BojiStyle.graphite)
                    if record.conflict != nil { Image(systemName: "exclamationmark.circle").foregroundStyle(BojiStyle.warn) }
                }
            }.foregroundStyle(BojiStyle.ink).padding(.vertical, 14)
                .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
        }
    }
}
