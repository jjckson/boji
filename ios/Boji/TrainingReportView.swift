import Foundation

struct TrainingReport {
    enum Period: String, CaseIterable, Identifiable {
        case days30 = "近 30 天", days90 = "近 90 天", all = "全部"
        var id: Self { self }
        var days: Int? {
            switch self { case .days30: 30; case .days90: 90; case .all: nil }
        }
    }

    struct Favorite: Identifiable {
        let key: String
        var name: String
        let catalogID: String?
        var sessions = 0
        var sets = 0
        var reps = 0
        var volume = 0.0
        var bestEstimated1RM: Double?
        var id: String { key }
    }

    struct Session {
        let recordID: String
        let title: String
        let date: Date
        let volumeKg: Double
        let completedSets: Int
    }

    struct Hours: Equatable {
        let start: Int
        let end: Int
        var caption: String { String(format: "%02d:00–%02d:00", start, end) }
    }

    let sessions: Int
    let activeDays: Int
    let sets: Int
    let volumeKg: Double
    let recordedDuration: TimeInterval?
    let comparison: String?
    let currentStreak: Int
    let longestStreak: Int
    let attendance: [Bool]
    let favorites: [Favorite]
    var favoriteExercise: Favorite? { favorites.first }
    let muscles: [String: Int]
    let commonWeekday: String?
    let goldenHours: Hours?
    let weeklyFrequency: Double
    let bestSession: Session?

    var muscleAdvice: String {
        guard let lead = muscles.filter({ $0.key != "unclassified" }).max(by: {
            $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
        }), let part = BodyPart(rawValue: lead.key) else { return "记录更多动作后，肌群分布会更完整。" }
        if Double(lead.value) / Double(max(1, sets)) >= 0.55 {
            return "\(part.title)是这段时间的主力。需要平衡时，可以给其他肌群留一点训练量。"
        }
        return "训练量分布在多个肌群，可以继续按自己的计划推进。"
    }
    var closingLine: String {
        guard let bestSession else { return "" }
        return bestSession.volumeKg > 0 ? "这场留下了本期最高的训练容量。每一组都是你练出来的。" : "这场完成组数最多。值得回看你是怎样把一组组做完的。"
    }

    static func initialPeriod(entries: [TrainingAnalytics.Entry], now: Date, calendar: Calendar = .current) -> Period {
        let entries = eligible(entries, now: now)
        guard !entries.isEmpty, let cutoff = boundary(period: .days30, now: now, calendar: calendar),
              !entries.contains(where: { $0.occurredAt >= cutoff }) else { return .days30 }
        return .all
    }

    init(entries: [TrainingAnalytics.Entry], period: Period, now: Date, calendar: Calendar = .current) {
        let start = Self.boundary(period: period, now: now, calendar: calendar)
        let entries = Self.eligible(entries, now: now).filter { entry in
            start.map { entry.occurredAt >= $0 } ?? true
        }
        sessions = entries.count
        let days = Set(entries.map { calendar.startOfDay(for: $0.occurredAt) })
        activeDays = days.count
        let today = calendar.startOfDay(for: now)
        (currentStreak, longestStreak) = ProfileActivity.streaks(days: days, today: today, calendar: calendar)
        attendance = (0..<30).reversed().map { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map(days.contains) ?? false
        }
        var totalDuration: TimeInterval?
        var ranked: [String: Favorite] = [:]
        var byMuscle: [String: Int] = [:]
        var daily = Array(repeating: 0, count: 8)
        var hours = Array(repeating: 0, count: 24)
        var results: [Session] = []
        for entry in entries {
            let date = entry.occurredAt
            func parseTimestamp(_ text: String) -> Date {
                text == entry.workout.occurredAt ? date : dateFromISO(text)
            }
            let start = entry.workout.startedAt.map(parseTimestamp)
            if let start, start != .distantPast, let end = entry.workout.endedAt.map(parseTimestamp), end >= start {
                totalDuration = (totalDuration ?? 0) + end.timeIntervalSince(start)
            }
            let startTime = start.flatMap { $0 == .distantPast || $0 > now ? nil : $0 } ?? date
            let components = calendar.dateComponents([.weekday, .hour], from: startTime)
            if let weekday = components.weekday { daily[weekday] += 1 }
            if let hour = components.hour { hours[hour] += 1 }
            var seen: Set<String> = []
            var count = 0
            var volume = 0.0
            for exercise in entry.workout.exercises {
                var setCount = 0, reps = 0
                var load = 0.0
                var bestEstimate: Double?
                for set in exercise.analyticsSets where TrainingAnalytics.counted(set) {
                    setCount += 1
                    reps += set.reps ?? 0
                    load += TrainingAnalytics.volume(set)
                    if !TrainingAnalytics.isWarmup(set), let estimate = TrainingAnalytics.estimated1RM(set) {
                        bestEstimate = max(bestEstimate ?? estimate, estimate)
                    }
                }
                guard setCount > 0 else { continue }
                let key = TrainingAnalytics.key(of: exercise)
                var favorite = ranked[key] ?? Favorite(key: key, name: exercise.name, catalogID: exercise.catalogID)
                favorite.name = exercise.name
                if let bestEstimate {
                    favorite.bestEstimated1RM = max(favorite.bestEstimated1RM ?? bestEstimate, bestEstimate)
                }
                if seen.insert(key).inserted { favorite.sessions += 1 }
                favorite.sets += setCount
                favorite.reps += reps
                favorite.volume += load
                ranked[key] = favorite
                byMuscle[TrainingAnalytics.muscle(of: exercise), default: 0] += setCount
                count += setCount
                volume += load
            }
            results.append(.init(recordID: entry.id, title: entry.workout.title, date: date, volumeKg: volume, completedSets: count))
        }
        recordedDuration = totalDuration
        sets = results.map(\.completedSets).reduce(0, +)
        volumeKg = results.map(\.volumeKg).reduce(0, +)
        comparison = ProfileActivity.comparison(for: volumeKg)
        favorites = ranked.values.sorted { a, b in
            if a.sets != b.sets { return a.sets > b.sets }
            if a.reps != b.reps { return a.reps > b.reps }
            if a.volume != b.volume { return a.volume > b.volume }
            return a.key < b.key
        }.prefix(3).map { item in
            var favorite = item
            favorite.name = TrainingAnalytics.catalogEntry(id: item.key)?.name ?? item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return favorite
        }
        muscles = byMuscle
        bestSession = results.max { ($0.volumeKg, $0.completedSets, $0.date, $0.recordID) < ($1.volumeKg, $1.completedSets, $1.date, $1.recordID) }

        let weekday = (1...7).max { (daily[$0], -$0) < (daily[$1], -$1) }
        commonWeekday = weekday.flatMap { daily[$0] > 0 ? calendar.weekdaySymbols[$0 - 1] : nil }
        if !entries.isEmpty {
            func traffic(_ start: Int) -> Int { (0..<3).reduce(0) { $0 + hours[(start + $1) % 24] } }
            let start = (0..<24).max {
                (traffic($0), hours[($0 + 1) % 24], -$0) < (traffic($1), hours[($1 + 1) % 24], -$1)
            } ?? 0
            goldenHours = Hours(start: start, end: (start + 3) % 24)
        } else { goldenHours = nil }

        let span = days.min().flatMap { calendar.dateComponents([.day], from: $0, to: today).day }.map { $0 + 1 } ?? 1
        weeklyFrequency = Double(sessions) * 7 / Double(max(1, period.days ?? span))
    }

    static func eligible(_ entries: [TrainingAnalytics.Entry], now: Date) -> [TrainingAnalytics.Entry] {
        TrainingAnalytics.active(entries, now: now).filter {
            $0.occurredAt != .distantPast &&
                $0.workout.exercises.contains { $0.sets.contains(where: TrainingAnalytics.counted) }
        }
    }

    fileprivate static func boundary(period: Period, now: Date, calendar: Calendar) -> Date? {
        period.days.flatMap { calendar.date(byAdding: .day, value: 1 - $0, to: calendar.startOfDay(for: now)) }
    }
}

// MARK: - Report presentation
import SwiftUI

struct TrainingReportView: View {
    @Environment(AppStore.self) private var store
    @State private var period: TrainingReport.Period?

    var body: some View {
        let entries = store.analyticsEntries
        let now = Date()
        let selected = period ?? TrainingReport.initialPeriod(entries: entries, now: now)
        let report = TrainingReport(entries: entries, period: selected, now: now)
        TrainingReportContent(report: report, selected: selected, period: $period)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    let start = TrainingReport.boundary(period: selected, now: now, calendar: .current)
                    let ids = TrainingReport.eligible(entries, now: now).filter { $0.occurredAt >= (start ?? .distantPast) }.prefix(200).map(\.id)
                    CollaborationEntry(source: "report", context: .init(recordIDs: ids, from: start.map { isoDate($0) }, to: isoDate(now)),
                                       title: "分析报告", suggestion: "请分析这段时间内的训练变化。")
                }
            }
            .onAppear { if period == nil { period = selected } }
    }
}

private struct TrainingReportContent: View {
    let report: TrainingReport
    let selected: TrainingReport.Period
    @Binding var period: TrainingReport.Period?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var longform = false
    @State private var page: Int? = 0
    private var currentPage: Int { page ?? 0 }

    var body: some View {
        VStack(spacing: 12) {
            periodPicker(selected).padding(.horizontal, 17)
            if report.sessions == 0 {
                ScrollView {
                    EmptyCard(icon: "calendar", title: "这段时间还没有训练记录", detail: "完成至少一组训练后，年鉴就会收录这场训练。")
                    if selected != .all {
                        Button("查看全部") { choose(.all) }.buttonStyle(BojiSecondaryButtonStyle()).accessibilityIdentifier("trainingReportShowAll")
                    }
                }.padding(.horizontal, 17)
            } else if longform {
                ScrollView {
                    LazyVStack(spacing: 13) {
                        ForEach(0..<4) { card($0, report: report, isActive: true) }
                    }.padding(.horizontal, 17).padding(.bottom, 22)
                }
            } else {
                progressStrip.padding(.horizontal, 17)
                if reduceMotion {
                    storyCard(currentPage, report: report, isActive: true).id(currentPage)
                } else {
                    storyPager(report)
                }
                storyControls.padding(.horizontal, 17).padding(.bottom, 6)
            }
        }.padding(.top, 7).pageCanvas().navigationTitle("训练报告").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(longform ? "切换翻卡" : "切换长卷") {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) { longform.toggle() }
                    }.foregroundStyle(BojiStyle.ink).accessibilityIdentifier("trainingReportMode")
                }
            }
            .onChange(of: page) { old, new in
                guard let old, let new, old != new, !longform else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
    }

    private func periodPicker(_ selected: TrainingReport.Period) -> some View {
        HStack(spacing: 3) {
            ForEach(TrainingReport.Period.allCases) { item in
                Button { choose(item) } label: {
                    Text(item.rawValue).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 39)
                        .foregroundStyle(selected == item ? BojiStyle.iron : BojiStyle.chalk)
                        .background(selected == item ? BojiStyle.signal : BojiStyle.ink)
                }.buttonStyle(BojiPressStyle()).accessibilityAddTraits(selected == item ? .isSelected : [])
                    .accessibilityIdentifier("trainingReportPeriod_" + String(describing: item))
            }
        }.padding(3).background(BojiStyle.ink)
    }

    private func choose(_ item: TrainingReport.Period) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) { period = item }
    }

    private var progressStrip: some View {
        HStack(spacing: 4) {
            ForEach(0..<4) { index in
                Rectangle().fill(index == currentPage ? BojiStyle.ink : index < currentPage ? BojiStyle.graphite : BojiStyle.line).frame(height: 4)
            }
        }.animation(reduceMotion ? nil : .snappy(duration: 0.3), value: page)
            .accessibilityElement(children: .ignore).accessibilityLabel("第 \(currentPage + 1) 张，共 4 张").accessibilityIdentifier("trainingReportPageProgress")
    }

    private var storyControls: some View {
        HStack(spacing: 8) {
            Button("上一页") { turn(-1) }.buttonStyle(BojiSecondaryButtonStyle()).disabled(currentPage == 0)
                .accessibilityIdentifier("trainingReportPrevious")
            Button("下一张海报") { turn(1) }.buttonStyle(BojiPrimaryButtonStyle()).disabled(currentPage == 3)
                .accessibilityIdentifier("trainingReportNext")
        }.foregroundStyle(BojiStyle.ink)
    }

    private func turn(_ offset: Int) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.34)) { page = min(3, max(0, currentPage + offset)) }
    }

    private func storyPager(_ report: TrainingReport) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(0..<4) { index in
                    storyCard(index, report: report, isActive: currentPage == index)
                        .containerRelativeFrame(.horizontal)
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content.scaleEffect(phase.isIdentity ? 1 : 0.94)
                                .opacity(phase.isIdentity ? 1 : 0.72)
                        }.id(index)
                }
            }.scrollTargetLayout()
        }.scrollIndicators(.hidden).scrollTargetBehavior(.paging).scrollPosition(id: $page)
            .accessibilityIdentifier("trainingReportStoryPager")
    }

    private func storyCard(_ index: Int, report: TrainingReport, isActive: Bool) -> some View {
        GeometryReader { geometry in
            ScrollView {
                card(index, report: report, isActive: isActive, minimumHeight: geometry.size.height)
                    .padding(.horizontal, 17)
            }.scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private func card(_ index: Int, report: TrainingReport, isActive: Bool, minimumHeight: CGFloat = 0) -> some View {
        switch index {
        case 0: poster(1, "力量体量", fill: BojiStyle.ink, text: BojiStyle.chalk, minimumHeight: minimumHeight) { volume(report, isActive: isActive) }
        case 1: poster(2, "灵魂动作", fill: BojiStyle.signal, text: BojiStyle.iron, minimumHeight: minimumHeight) { favorites(report, isActive: isActive) }
        case 2: poster(3, "节拍与肌群", fill: BojiStyle.paper, text: BojiStyle.ink, minimumHeight: minimumHeight) { rhythm(report, isActive: isActive) }
            .overlay { Rectangle().strokeBorder(BojiStyle.ink, lineWidth: 1).allowsHitTesting(false) }
        default: poster(4, "高光一战", fill: BojiStyle.ink, text: BojiStyle.chalk, minimumHeight: minimumHeight) { highlight(report, isActive: isActive) }
        }
    }

    private func poster<Content: View>(_ number: Int, _ title: String, fill: Color, text: Color, minimumHeight: CGFloat,
                                       @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(String(format: "%02d", number)).font(.numeral(30))
                Rectangle().fill(text.opacity(0.32)).frame(height: 1)
                Text(title).font(.bojiLabel).tracking(1.5).fixedSize()
            }.accessibilityAddTraits(.isHeader).accessibilityIdentifier("trainingReportPoster_\(number)")
            content()
        }.padding(18).frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading)
            .foregroundStyle(text).background(fill)
    }

    private func numeric(_ value: String, size: CGFloat) -> some View {
        Text(value).font(.numeral(size)).minimumScaleFactor(0.42).lineLimit(1)
            .contentTransition(reduceMotion ? .identity : .numericText())
    }

    private func volume(_ r: TrainingReport, isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                numeric(BojiMass.current == .kg && r.volumeKg >= 1000 ? (r.volumeKg / 1000).short : r.volumeKg > 0 ? r.volumeKg.massNumber : r.sets.formatted(), size: 80)
                Text(BojiMass.current == .kg && r.volumeKg >= 1000 ? "TONS" : r.volumeKg > 0 ? BojiMass.current.rawValue.uppercased() : "完成组").font(.bojiLabel)
            }.modifier(PosterEntrance(isActive: isActive, offset: 19, scale: 0.92))
            if BojiMass.current == .kg && r.volumeKg >= 1000 { Text("\(r.volumeKg.formatted(.number.precision(.fractionLength(0...2)))) kg").font(.caption).foregroundStyle(BojiStyle.ash) }
            if let comparison = r.comparison { Text(comparison).font(.headline).foregroundStyle(BojiStyle.signal)
                .modifier(PosterEntrance(isActive: isActive, delay: 0.08)) }
            Text("\(r.sessions) 场训练 · \(r.activeDays) 天 · \(r.sets) 组").font(.headline)
                .contentTransition(reduceMotion ? .identity : .numericText())
            Text("当前连续 \(r.currentStreak) 天 · 最长 \(r.longestStreak) 天").font(.subheadline).foregroundStyle(BojiStyle.ash)
            if let duration = r.recordedDuration { Text("累计记录用时 " + sessionClock(duration)).font(.subheadline).foregroundStyle(BojiStyle.ash) }
            Rectangle().fill(BojiStyle.ironLine).frame(height: 1)
            Text("30 天出勤 · \(r.attendance.filter { $0 }.count) 天有记录").font(.bojiLabel).foregroundStyle(BojiStyle.ash)
            EditorialBars(bars: r.attendance.map { ($0 ? 1.0 : 0.23, $0 ? BojiStyle.signal : BojiStyle.ironLine) },
                          isActive: isActive, delay: 0.10)
                .id(r.attendance).frame(height: 53).accessibilityHidden(true)
        }
    }

    private func favorites(_ r: TrainingReport, isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            if let favorite = r.favoriteExercise {
                NavigationLink { ExerciseHistoryView(key: favorite.key) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("NO.1").font(.numeral(25)).padding(7).foregroundStyle(BojiStyle.signal).background(BojiStyle.ink)
                                .modifier(PosterEntrance(isActive: isActive, offset: -5, scale: 1.3, rotation: -9))
                            Spacer()
                            ExerciseVisual(catalogID: favorite.catalogID, name: favorite.name).frame(width: 102, height: 79)
                                .modifier(PosterEntrance(isActive: isActive, delay: 0.06, offset: 13))
                        }
                        Text(favorite.name).font(.system(size: 39, weight: .black)).fixedSize(horizontal: false, vertical: true)
                            .modifier(PosterEntrance(isActive: isActive, delay: 0.10, offset: 14))
                        Text("\(favorite.sessions) 场 · \(favorite.sets) 组").font(.subheadline.weight(.semibold))
                        if let estimate = favorite.bestEstimated1RM {
                            Text("最佳估算 1RM · \(estimate.massText)").font(.bojiLabel).padding(8)
                                .background(BojiStyle.ink, in: Capsule()).foregroundStyle(BojiStyle.signal)
                                .modifier(PosterEntrance(isActive: isActive, delay: 0.16))
                        }
                    }.foregroundStyle(BojiStyle.iron).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("trainingReportFavorite")
                ForEach(Array(r.favorites.dropFirst().enumerated()), id: \.element.id) { index, item in
                    NavigationLink { ExerciseHistoryView(key: item.key) } label: {
                        HStack {
                            Text("0\(index + 2)").font(.numeral(21))
                            Text(item.name).font(.subheadline.bold())
                            Spacer()
                            Text("\(item.sets) 组").font(.bojiLabel)
                        }.foregroundStyle(BojiStyle.iron).padding(.top, 8)
                            .overlay(alignment: .top) { Rectangle().fill(BojiStyle.iron.opacity(0.24)).frame(height: 1) }
                    }.buttonStyle(.plain).modifier(PosterEntrance(isActive: isActive, delay: 0.19 + 0.06 * Double(index)))
                }
            }
        }
    }

    private func rhythm(_ r: TrainingReport, isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 15) {
                if let hours = r.goldenHours {
                    ReportClock(hours: hours, isActive: isActive).frame(width: 105, height: 105)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("平均每周").font(.bojiLabel)
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        numeric(r.weeklyFrequency.short, size: 47)
                        Text("次").font(.bojiLabel)
                    }
                    if let weekday = r.commonWeekday { Text("常在 \(weekday) 训练").font(.caption) }
                    if let hours = r.goldenHours { Text(hours.caption).font(.bojiLabel).foregroundStyle(BojiStyle.graphite) }
                }
            }
            Rectangle().fill(BojiStyle.line).frame(height: 1)
            EditorialMuscleRibbon(counts: r.muscles, isActive: isActive, delay: 0.12)
            Text(r.muscleAdvice).font(.caption).foregroundStyle(BojiStyle.ink).padding(.leading, 9)
                .overlay(alignment: .leading) { Rectangle().fill(BojiStyle.warn).frame(width: 3) }
        }
    }

    private func highlight(_ r: TrainingReport, isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let best = r.bestSession {
                Text(best.date.formatted(.dateTime.year().month().day())).font(.bojiLabel).foregroundStyle(BojiStyle.ash)
                Text(best.title).font(.system(size: 39, weight: .black))
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    numeric(best.volumeKg > 0 ? best.volumeKg.massNumber : best.completedSets.formatted(), size: 64)
                    Text(best.volumeKg > 0 ? BojiMass.current.rawValue.uppercased() : "组").font(.bojiLabel)
                }.foregroundStyle(BojiStyle.signal).modifier(PosterEntrance(isActive: isActive, offset: 15, scale: 0.87))
                Text(r.closingLine).font(.subheadline).foregroundStyle(BojiStyle.ash)
                    .modifier(PosterEntrance(isActive: isActive, delay: 0.09, offset: 12))
                NavigationLink { WorkoutReviewView(recordID: best.recordID) } label: {
                    Label("回看这场高光训练", systemImage: "arrow.up.right")
                }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).accessibilityIdentifier("trainingReportBestSession")
                    .modifier(PosterEntrance(isActive: isActive, delay: 0.17, offset: -10))
            }
            NavigationLink { PersonalRecordsView() } label: {
                Label("查看所有动作纪录", systemImage: "trophy").font(.subheadline.bold()).foregroundStyle(BojiStyle.chalk)
            }.buttonStyle(.plain).accessibilityIdentifier("trainingReportPersonalRecords")
        }
    }
}

private struct PosterEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let isActive: Bool
    var delay: Double = 0
    var offset: CGFloat = 8
    var scale: CGFloat = 1
    var rotation: Double = 0

    func body(content: Content) -> some View {
        let showed = appeared || reduceMotion
        content.opacity(showed ? 1 : 0.05)
            .offset(y: showed ? 0 : offset)
            .scaleEffect(showed ? 1 : scale)
            .rotationEffect(.degrees(showed ? 0 : rotation))
            .animation(isActive && !reduceMotion ? .spring(duration: 0.36, bounce: 0.29).delay(delay) : nil, value: appeared)
            .onChange(of: isActive, initial: true) { _, active in appeared = active }
    }
}

private struct ReportClock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let hours: TrainingReport.Hours
    let isActive: Bool

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = min(center.x, center.y) - 8
            let start = Double(hours.start) * 15 - 90
            let arc = Path { path in
                path.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + 45), clockwise: false)
            }
            Circle().strokeBorder(BojiStyle.line, lineWidth: 4).padding(6)
            ForEach(0..<24) { hour in
                let angle = Double(hour) * .pi / 12 - .pi / 2
                Circle().fill(BojiStyle.graphite).frame(width: hour.isMultiple(of: 6) ? 3 : 1.5, height: hour.isMultiple(of: 6) ? 3 : 1.5)
                    .position(x: center.x + (radius - 8) * cos(angle), y: center.y + (radius - 8) * sin(angle))
            }
            arc.trim(from: 0, to: appeared || reduceMotion ? 1 : 0)
                .stroke(BojiStyle.warn, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .animation(isActive && !reduceMotion ? .easeOut(duration: 0.65) : nil, value: appeared)
            Text("24H").font(.numeral(25)).position(center)
        }.accessibilityHidden(true).onChange(of: isActive, initial: true) { _, active in appeared = active }
    }
}
