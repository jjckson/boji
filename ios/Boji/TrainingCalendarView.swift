import Foundation

struct TrainingCalendarModel {
    struct Day {
        let date: Date
        let workouts: [TrainingAnalytics.Entry]
        let totalSets: Int
        let totalVolumeKg: Double

        var shortTitle: String {
            let title = workouts.last?.workout.title ?? ""
            let first = title.components(separatedBy: ["·", "｜", "|"].first(where: title.contains) ?? "|").first ?? title
            return String(first.trimmingCharacters(in: .whitespaces).prefix(5))
        }
        var intensityLevel: Int { TrainingCalendarModel.intensityLevel(totalSets: totalSets, checkedIn: !workouts.isEmpty) }
    }

    let days: [Date: Day]
    let calendar: Calendar
    let today: Date
    var tomorrow: Date { calendar.date(byAdding: .day, value: 1, to: today) ?? today }

    init(entries: [TrainingAnalytics.Entry], now: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        let eligible = TrainingAnalytics.active(entries, now: now).filter { entry in
            let workout = entry.workout
            let isRest = workout.exercises.isEmpty && workout.sessionIsClosed && workout.status == "completed" && workout.planDayID != nil
            return entry.occurredAt != .distantPast &&
                (isRest || workout.exercises.contains { $0.sets.contains(where: TrainingAnalytics.counted) })
        }
        let grouped = Dictionary(grouping: eligible) { calendar.startOfDay(for: $0.occurredAt) }
        days = Dictionary(uniqueKeysWithValues: grouped.map { date, entries in
            var count = 0
            var volume = 0.0
            for entry in entries {
                for exercise in entry.workout.exercises {
                    for set in exercise.analyticsSets where TrainingAnalytics.counted(set) {
                        count += 1
                        volume += TrainingAnalytics.volume(set)
                    }
                }
            }
            return (date, Day(date: date, workouts: entries,
                              totalSets: count, totalVolumeKg: volume))
        })
    }

    static func intensityLevel(totalSets: Int, checkedIn: Bool = false) -> Int {
        switch totalSets {
        case 1...8: 1
        case 9...15: 2
        case 16...22: 3
        case 23...: 4
        default: checkedIn ? 1 : 0
        }
    }

    func stripDates(onlyTrainingDays: Bool, including selected: Date? = nil) -> [Date] {
        if onlyTrainingDays { return days.keys.filter { $0 < today }.sorted() + [today, tomorrow] }
        let recent = calendar.date(byAdding: .day, value: -60, to: today) ?? today
        let start = selected.map { min(recent, calendar.startOfDay(for: $0)) } ?? recent
        let count = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        return (0...(count + 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func monthDates(containing date: Date) -> [Date] {
        guard let start = calendar.dateInterval(of: .month, for: date)?.start,
              let range = calendar.range(of: .day, in: .month, for: date) else { return [] }
        return range.indices.enumerated().compactMap { offset, _ in calendar.date(byAdding: .day, value: offset, to: start) }
    }

    func monthTrainingDates(containing date: Date) -> [Date] {
        monthDates(containing: date).filter { days[$0] != nil || $0 == today }
    }
}

// MARK: - Calendar presentation
import SwiftUI

struct TrainingCalendarFilter: View {
    @Binding var enabled: Bool

    var body: some View {
        Button { enabled.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(enabled ? BojiStyle.signal : BojiStyle.graphite.opacity(0.45)).frame(width: 6, height: 6)
                Text("只显示训练日").font(.caption.weight(.semibold))
            }.padding(.horizontal, 10).frame(minHeight: 29)
                .foregroundStyle(enabled ? BojiStyle.chalk : BojiStyle.graphite)
                .background(enabled ? BojiStyle.ink : BojiStyle.sunk, in: Capsule())
        }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("toggleOnlyTrainingDays")
            .accessibilityValue(enabled ? "已开启" : "已关闭")
    }
}

struct TrainingCalendarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: TrainingCalendarModel
    @Binding var onlyTrainingDays: Bool
    let showOnHome: (Date) -> Void
    @State private var selected: Date
    @State private var month: Date

    init(model: TrainingCalendarModel, date: Date, onlyTrainingDays: Binding<Bool>, showOnHome: @escaping (Date) -> Void) {
        self.model = model
        _onlyTrainingDays = onlyTrainingDays
        self.showOnHome = showOnHome
        _selected = State(initialValue: date)
        _month = State(initialValue: model.calendar.dateInterval(of: .month, for: date)?.start ?? date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    monthHeader
                    if onlyTrainingDays { list } else { grid; dayReport }
                }.padding(.horizontal, 18).padding(.bottom, 24)
            }.pageCanvas().navigationTitle("训练月历").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("关闭") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { TrainingCalendarFilter(enabled: $onlyTrainingDays) }
                }
        }.paperSheet().presentationBackground(BojiStyle.paper)
    }

    private var monthHeader: some View {
        let days = model.monthDates(containing: month).compactMap { model.days[$0] }
        let sets = days.reduce(0) { $0 + $1.totalSets }
        let volume = days.reduce(0) { $0 + $1.totalVolumeKg }
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                monthStep(-1)
                Text(month.formatted(.dateTime.year().month(.wide))).font(.title3.bold()).frame(maxWidth: .infinity)
                    .accessibilityIdentifier("trainingCalendarMonth")
                monthStep(1)
            }
            Text("\(days.count) 天出勤 · \(sets) 组 · \(volume.massText)").font(.subheadline.weight(.semibold))
            HStack(spacing: 5) {
                Spacer()
                Text("少")
                ForEach(1...4, id: \.self) { level in calendarHeat(level: level).frame(width: 13, height: 9) }
                Text("多")
            }.font(.caption2).foregroundStyle(BojiStyle.ash).accessibilityLabel("由浅到深，四档训练量")
        }.padding(12).foregroundStyle(BojiStyle.chalk).background(BojiStyle.ink)
    }

    private func monthStep(_ direction: Int) -> some View {
        Button {
            guard let next = model.calendar.date(byAdding: .month, value: direction, to: month) else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.23)) {
                month = next
                selected = model.calendar.isDate(next, equalTo: model.today, toGranularity: .month) ? model.today : next
            }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 38)
        }.buttonStyle(BojiPressStyle()).accessibilityLabel(direction < 0 ? "上一个月" : "下一个月")
    }

    private var grid: some View {
        let dates = model.monthDates(containing: month)
        let blanks = (model.calendar.component(.weekday, from: dates.first ?? month) + 5) % 7
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5) {
            ForEach(Array("一二三四五六日"), id: \.self) { Text(String($0)).font(.caption2).foregroundStyle(BojiStyle.graphite) }
            ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 41).accessibilityHidden(true) }
            ForEach(dates, id: \.self) { date in
                let isToday = date == model.today
                let info = model.days[date]
                Button { selected = date } label: {
                    VStack(spacing: 2) {
                        Text(model.calendar.component(.day, from: date).formatted()).font(.numeral(18, weight: date == selected ? .heavy : .semibold))
                        Text(info?.shortTitle ?? " ").font(.system(size: 9, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
                    }.frame(maxWidth: .infinity, minHeight: 41)
                        .foregroundStyle(isToday ? BojiStyle.signal : date == selected ? BojiStyle.chalk : BojiStyle.ink)
                        .background(isToday || date == selected ? BojiStyle.ink : calendarHeat(for: info),
                                    in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(BojiPressStyle()).accessibilityLabel(calendarAccessibility(date, model: model))
                    .accessibilityIdentifier(calendarID("trainingMonthDate", date, model.calendar))
                    .accessibilityAddTraits(selected == date ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("trainingCalendarMonthGrid")
    }

    private var dayReport: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(BojiStyle.ink).frame(height: 2)
            Text(selected.formatted(.dateTime.month().day())).font(.headline)
            if let info = model.days[selected] {
                Text("\(info.workouts.count) 场记录 · \(info.totalSets) 组").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                ForEach(info.workouts.reversed(), id: \.id) { item in reviewLink(item) }
            } else { Text("没有训练记录").font(.subheadline).foregroundStyle(BojiStyle.graphite) }
            Button("在首页查看这一天") { pick(selected) }
                .buttonStyle(BojiSecondaryButtonStyle()).accessibilityIdentifier("calendarShowDayOnHome")
        }.foregroundStyle(BojiStyle.ink)
    }

    private var list: some View {
        let dates = model.monthTrainingDates(containing: month).reversed()
        return LazyVStack(alignment: .leading, spacing: 9) {
            if dates.isEmpty { Text("本月没有训练记录").font(.subheadline).foregroundStyle(BojiStyle.graphite) }
            ForEach(Array(dates), id: \.self) { day in
                HStack(alignment: .top, spacing: 10) {
                    Text(day == model.today ? "今" : model.calendar.component(.day, from: day).formatted())
                        .font(.numeral(21)).frame(width: 37, height: 39)
                        .background(calendarHeat(for: model.days[day]), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        if let info = model.days[day] {
                            ForEach(info.workouts.reversed(), id: \.id) { item in reviewLink(item) }
                        } else {
                            Button("回到今天") { pick(day) }.buttonStyle(.plain).frame(minHeight: 39)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.foregroundStyle(BojiStyle.ink)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("trainingCalendarMonthList")
    }

    private func reviewLink(_ item: TrainingAnalytics.Entry) -> some View {
        NavigationLink { WorkoutReviewView(recordID: item.id) } label: {
            HStack {
                Text(item.workout.title).font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.caption2)
            }.frame(minHeight: 39).contentShape(Rectangle())
        }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("calendarReview_" + item.id)
    }

    private func pick(_ date: Date) { showOnHome(date); dismiss() }
}

struct TrainingCalendarHistoryDay: View {
    let date: Date
    let data: TrainingCalendarModel.Day?
    let backToToday: () -> Void
    @State private var selectedWorkout: String?
    @State private var review: String?

    var body: some View {
        let entry = data?.workouts.first { $0.id == selectedWorkout } ?? data?.workouts.last
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                if let data, let entry {
                    if data.workouts.count > 1 {
                        Menu {
                            ForEach(data.workouts.reversed(), id: \.id) { item in
                                Button(item.workout.title + " · " + item.occurredAt.formatted(date: .omitted, time: .shortened)) {
                                    selectedWorkout = item.id
                                }
                            }
                        } label: { Label("切换当日训练 · \(data.workouts.count) 场", systemImage: "chevron.down").font(.subheadline.bold()) }
                            .accessibilityIdentifier("calendarSwitchWorkout")
                    }
                    StampedSessionReceiptCard(recordID: entry.id, workout: entry.workout, isToday: false) { review = entry.id }.id(entry.id)
                } else {
                    EmptyCard(icon: "calendar", title: date.formatted(.dateTime.month().day()) + " 没有训练记录",
                              detail: "可以换一天查看，或返回今日计划。").accessibilityIdentifier("calendarEmptyDay")
                }
            }.padding(.horizontal, 18).padding(.vertical, 10)
        }.safeAreaInset(edge: .bottom) {
            HStack(spacing: 6) {
                if let entry {
                    Button("完整回顾") { review = entry.id }.padding(.horizontal, 9)
                        .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(BojiStyle.chalk)
                        .accessibilityIdentifier("reviewCalendarWorkout")
                }
                Button("回到今天", action: backToToday)
                    .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(BojiStyle.ink)
                    .background(BojiStyle.signal, in: Capsule()).accessibilityIdentifier("calendarBackToToday")
            }.font(.subheadline.bold()).buttonStyle(BojiPressStyle())
                .padding(6).background(BojiStyle.ink, in: Capsule()).padding(.horizontal, 18).padding(.vertical, 6)
        }.foregroundStyle(BojiStyle.ink)
            .onChange(of: date) { _, _ in selectedWorkout = nil }
            .navigationDestination(item: $review) { WorkoutReviewView(recordID: $0) }
    }
}

private func calendarHeat(for day: TrainingCalendarModel.Day?) -> Color {
    let volumeAccent = (day?.totalVolumeKg ?? 0) >= 5000 ? 0.05 : 0
    return calendarHeat(level: day?.intensityLevel ?? 0, accent: volumeAccent)
}

private func calendarHeat(level: Int, accent: Double = 0) -> Color {
    switch level {
    case 1: BojiStyle.signal.opacity(0.24 + accent)
    case 2: BojiStyle.signal.opacity(0.55 + accent)
    case 3: BojiStyle.signal.opacity(0.88 + accent)
    case 4: BojiStyle.signal
    default: .clear
    }
}

private func calendarID(_ prefix: String, _ date: Date, _ calendar: Calendar) -> String {
    let d = calendar.dateComponents([.year, .month, .day], from: date)
    return prefix + String(format: "_%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
}

private func calendarAccessibility(_ date: Date, model: TrainingCalendarModel) -> String {
    let label = date == model.today ? "今天" : date == model.tomorrow ? "明天" : date.formatted(.dateTime.month().day())
    if let day = model.days[date] { return label + "，\(day.workouts.count) 场，\(day.totalSets) 组，热力 \(day.intensityLevel) 档" }
    return label + "，没有训练记录"
}
