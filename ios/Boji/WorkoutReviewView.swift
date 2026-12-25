import SwiftUI

private struct WorkoutReviewData {
    let workout: Workout
    let records: [TrainingAnalytics.RecordBreak]
    let sets: [TrainingSet]
    let volume: Double
    let muscles: [String: Int]

    init(_ entry: TrainingAnalytics.Entry, history: [TrainingAnalytics.Entry]) {
        workout = entry.workout
        records = TrainingAnalytics.recordBreaks(current: entry, history: history, now: Date())
        sets = entry.workout.exercises.flatMap(\.analyticsSets).filter(TrainingAnalytics.counted)
        volume = sets.map(TrainingAnalytics.volume).reduce(0, +)
        var counts: [String: Int] = [:]
        for exercise in entry.workout.exercises {
            counts[TrainingAnalytics.muscle(of: exercise), default: 0] += exercise.analyticsSets.filter(TrainingAnalytics.counted).count
        }
        muscles = counts.filter { $0.value > 0 }
    }

    var recordSetIDs: Set<String> { Set(records.flatMap(\.setIDs)) }
    var output: (String, String) { Self.output(sets) }
    var dateLine: String {
        let day = dateFromISO(workout.occurredAt).formatted(.dateTime.year().month().day().weekday(.abbreviated))
        guard TrainingAnalytics.recordedDuration(workout) != nil, let start = workout.startedAt, let end = workout.endedAt else { return day }
        let from = dateFromISO(start).formatted(date: .omitted, time: .shortened)
        let to = dateFromISO(end).formatted(date: .omitted, time: .shortened)
        return day + " · " + from + "–" + to
    }

    static func output(_ sets: [TrainingSet]) -> (String, String) {
        let volume = sets.map(TrainingAnalytics.volume).reduce(0, +)
        let reps = sets.compactMap(\.reps).reduce(0, +)
        let distance = sets.compactMap(\.distanceKm).reduce(0, +)
        let duration = sets.compactMap(\.durationSeconds).reduce(0, +)
        if volume > 0 { return (volume.massNumber, BojiMass.current.rawValue.uppercased()) }
        if reps > 0 { return (reps.formatted(), "次") }
        if distance > 0 { return (distance.short, "KM") }
        if duration > 0 { return (sessionClock(duration), "动作时长") }
        return (sets.isEmpty ? "—" : sets.count.formatted(), sets.isEmpty ? "无完成组" : "组")
    }

    static func score(_ set: TrainingSet) -> Double {
        let volume = TrainingAnalytics.volume(set)
        return volume > 0 ? volume : Double(set.reps ?? 0)
    }

    static func setLabel(_ set: TrainingSet) -> String {
        var parts: [String] = []
        if let kg = set.weightKg, let reps = set.reps { parts.append("\(kg.massText) × \(reps)") }
        else if let kg = set.weightKg { parts.append("\(kg.massText)") }
        else if let reps = set.reps { parts.append("\(reps) 次") }
        if let duration = set.durationSeconds { parts.append(sessionClock(duration)) }
        if let distance = set.distanceKm { parts.append("\(distance.short) km") }
        return parts.isEmpty ? "已记录" : parts.joined(separator: " · ")
    }
}

struct StampedSessionReceiptCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let recordID: String
    let workout: Workout
    var isToday = true
    let openReview: () -> Void
    @State private var appeared = false
    @State private var heart: HealthBridge.HeartSummary?

    var body: some View {
        let entries = store.analyticsEntries
        let entry = entries.first { $0.id == recordID } ?? .init(id: recordID, version: 0, archived: false, workout: workout)
        let data = WorkoutReviewData(entry, history: entries)
        let ids = data.recordSetIDs
        let peak = max(1, data.sets.map(WorkoutReviewData.score).max() ?? 0)
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(isToday ? "今日已完成" : "训练实绩").font(.bojiLabel).tracking(2).foregroundStyle(BojiStyle.signal)
                        .accessibilityIdentifier(isToday ? "trainingCompletedToday" : "trainingCalendarReceipt")
                    HStack(alignment: .top) {
                        Text(workout.title).font(.system(size: 39, weight: .black)).foregroundStyle(BojiStyle.chalk)
                            .accessibilityIdentifier("trainingPlanTitle")
                        Spacer(minLength: 6)
                        Label(workout.sessionIsClosed ? "已打卡" : "已记录", systemImage: "checkmark").font(.subheadline.weight(.heavy))
                            .foregroundStyle(BojiStyle.signal).padding(8)
                            .overlay { RoundedRectangle(cornerRadius: 4).stroke(BojiStyle.signal, lineWidth: 1.5) }
                            .rotationEffect(.degrees(-7)).scaleEffect(appeared || reduceMotion ? 1 : 1.35)
                            .opacity(appeared || reduceMotion ? 1 : 0)
                            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.57), value: appeared)
                    }
                    Text(data.dateLine + (TrainingAnalytics.recordedDuration(workout).map { " · " + sessionClock($0) } ?? ""))
                        .font(.caption).foregroundStyle(BojiStyle.ash)
                    HStack(alignment: .bottom) {
                        editorialReading(data.output, size: 54, color: BojiStyle.chalk)
                        Spacer(minLength: 8)
                        Text("\(data.sets.count)/\(workout.totalSets)").font(.numeral(34)).foregroundStyle(BojiStyle.signal)
                            .minimumScaleFactor(0.6).lineLimit(1).accessibilityLabel("\(data.sets.count) / \(workout.totalSets) 组")
                    }
                }.padding(19)
                Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 5])).foregroundStyle(BojiStyle.ash)
                    .frame(height: 1).padding(.horizontal, 14)
                    .overlay(alignment: .leading) { Circle().fill(BojiStyle.paper).frame(width: 21, height: 21).offset(x: -10.5) }
                    .overlay(alignment: .trailing) { Circle().fill(BojiStyle.paper).frame(width: 21, height: 21).offset(x: 10.5) }
                VStack(alignment: .leading, spacing: 10) {
                    if !data.sets.isEmpty {
                        Text("逐组输出").font(BojiType.caption.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                            .accessibilityLabel("逐组输出，\(data.sets.count) 组").accessibilityIdentifier("receiptSetWaveform")
                        EditorialBars(bars: data.sets.enumerated().map { index, set in
                            (max(0.12, WorkoutReviewData.score(set) / peak), ids.contains(set.id) ? BojiStyle.signal : index.isMultiple(of: 2) ? BojiStyle.chalk : BojiStyle.ash)
                        }).frame(height: 53).accessibilityHidden(true)
                    }
                    if let heart { Text("平均心率 \(heart.average) 次/分").font(.caption).foregroundStyle(BojiStyle.ash) }
                    Button(action: openReview) {
                        HStack { Text("打开完整期刊回顾"); Spacer(); Image(systemName: "arrow.up.right") }
                            .font(.subheadline.weight(.bold)).foregroundStyle(BojiStyle.chalk)
                            .frame(minHeight: 35).contentShape(Rectangle())
                    }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("openReceiptReview")
                }.padding(19)
            }.background(BojiStyle.ink, in: RoundedRectangle(cornerRadius: 26)).clipShape(RoundedRectangle(cornerRadius: 26))
                .accessibilityElement(children: .contain).accessibilityIdentifier("stampedSessionReceipt")
            if !data.sets.isEmpty { sessionLog(data) }
        }.onAppear { appeared = true }
            .task(id: recordID) { heart = await HealthBridge.shared.heartSummary(recordID: recordID) }
    }

    private func sessionLog(_ data: WorkoutReviewData) -> some View {
        let exercises = workout.exercises.filter { $0.sets.contains(where: TrainingAnalytics.counted) }
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(BojiStyle.ink).frame(height: 2)
            Text("\(exercises.count) 项动作实绩").font(BojiType.caption.weight(.semibold)).padding(.vertical, 9)
            ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                let sets = exercise.analyticsSets.filter(TrainingAnalytics.counted)
                let volume = sets.map(TrainingAnalytics.volume).reduce(0, +)
                Button(action: openReview) {
                    HStack(alignment: .top, spacing: 13) {
                        Text(String(format: "%02d", index + 1)).font(.numeral(32)).foregroundStyle(BojiStyle.graphite)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(exercise.name).font(.headline)
                                if data.records.contains(where: { $0.key == TrainingAnalytics.key(of: exercise) }) { editorialPRBadge }
                                Spacer(minLength: 4)
                                let output = WorkoutReviewData.output(sets)
                                Text(output.0 + " " + output.1).font(.numeral(17)).lineLimit(1)
                            }
                            EditorialLoadBar(progress: data.volume > 0 ? volume / data.volume : Double(sets.count) / Double(data.sets.count),
                                             fill: BojiStyle.ink, track: BojiStyle.line).frame(height: 4)
                            if let best = sets.max(by: { WorkoutReviewData.score($0) < WorkoutReviewData.score($1) }) {
                                Text("最佳 " + WorkoutReviewData.setLabel(best)).font(.caption).foregroundStyle(BojiStyle.graphite)
                            }
                        }
                    }.foregroundStyle(BojiStyle.ink).padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(BojiPressStyle()).overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
            }
        }
    }
}

struct WorkoutReviewView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let recordID: String
    @State private var heart: HealthBridge.HeartSummary?
    @State private var heartPoints: [HealthBridge.HeartPoint] = []
    @State private var archive = false
    @State private var error: String?

    var body: some View {
        Group {
            let entries = store.analyticsEntries
            if let entry = entries.first(where: { $0.id == recordID && !$0.archived }) {
                let data = WorkoutReviewData(entry, history: entries)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(data)
                        bento(data)
                        EditorialMuscleRibbon(counts: data.muscles)
                        ForEach(Array(data.workout.exercises.enumerated()), id: \.element.id) { index, exercise in
                            exerciseRows(exercise, index: index, recordIDs: data.recordSetIDs)
                        }
                        if !data.workout.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("训练备注").font(.headline)
                                Text(data.workout.notes).font(.body).textSelection(.enabled)
                            }.padding(.leading, 11).overlay(alignment: .leading) { Rectangle().fill(BojiStyle.warn).frame(width: 3) }
                        }
                        ErrorNotice(message: error)
                    }.padding(18).foregroundStyle(BojiStyle.ink)
                }
            } else {
                ContentUnavailableView("找不到这场训练", systemImage: "archivebox")
            }
        }.pageCanvas().navigationTitle("训练回顾").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                if let record = store.record(recordID), !record.archived {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            NavigationLink { WorkoutEditor(record: record) } label: { Label("编辑本次记录", systemImage: "pencil") }
                                .accessibilityIdentifier("editWorkoutRecord")
                            NavigationLink("修改历史") { HistoryView(recordID: recordID) }
                            Button("归档训练", systemImage: "archivebox", role: .destructive) { archive = true }
                        } label: { Label("编辑", systemImage: "ellipsis.circle") }
                            .accessibilityIdentifier("workoutReviewOptions")
                    }
                }
            }.confirmationDialog("归档这次训练？", isPresented: $archive) {
                Button("归档训练", role: .destructive) {
                    guard let record = store.record(recordID) else { return }
                    do { try store.archive(record); dismiss() } catch { self.error = error.localizedDescription }
                }
            }.task(id: recordID) { await loadHeart() }
            .onReceive(NotificationCenter.default.publisher(for: .bojiWatchWorkoutSaved)) { _ in Task { await loadHeart() } }
    }

    private func loadHeart() async {
        async let summary = HealthBridge.shared.heartSummary(recordID: recordID)
        async let samples = HealthBridge.shared.workoutHeartPoints(recordID: recordID)
        (heart, heartPoints) = await (summary, samples)
    }

    private func header(_ data: WorkoutReviewData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(data.dateLine).font(.bojiLabel).tracking(1.5).foregroundStyle(BojiStyle.graphite)
            HStack(alignment: .top) {
                Text(data.workout.title).font(.system(size: 48, weight: .black)).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("workoutReviewTitle")
                Spacer(minLength: 6)
                if !data.records.isEmpty { editorialPRBadge.rotationEffect(.degrees(-7)) }
            }
            Rectangle().fill(BojiStyle.ink).frame(height: 2)
        }
    }

    private func bento(_ data: WorkoutReviewData) -> some View {
        let values = heartPoints.map(\.bpm)
        let output = data.sets.contains { TrainingAnalytics.volume($0) > 0 }
            ? data.sets.map(TrainingAnalytics.volume) : data.sets.map { Double($0.reps ?? 0) }
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let points: [CGPoint]
        if let first = heartPoints.first?.time, let last = heartPoints.last?.time, !values.isEmpty {
            points = heartPoints.enumerated().map { index, point in
                let elapsed = last.timeIntervalSince(first)
                let x = elapsed > 0 ? point.time.timeIntervalSince(first) / elapsed : Double(index) / Double(max(1, values.count - 1))
                return CGPoint(x: x, y: high > low ? (point.bpm - low) / (high - low) : 0.5)
            }
        } else {
            let peak = max(1, output.max() ?? 0)
            points = output.enumerated().map { CGPoint(x: Double($0.offset) / Double(max(1, output.count - 1)), y: $0.element / peak) }
        }
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                Text(data.volume > 0 ? "本次总容量" : "本次训练实绩").font(BojiType.caption.weight(.semibold))
                editorialReading(data.output, size: 43, color: BojiStyle.chalk)
                if let heart { Text("均值 \(heart.average) · 峰值 \(heart.maximum) bpm").font(.caption).foregroundStyle(BojiStyle.signal) }
                let waveform = (!values.isEmpty || output.contains { $0 > 0 }) ? points : []
                if !waveform.isEmpty {
                    EditorialCurve(points: waveform).id(values.isEmpty).frame(height: 53).accessibilityHidden(true)
                } else {
                    Text("本次未记录可绘制的逐组数值").font(.caption).padding(.vertical, 9)
                }
                if values.isEmpty, !waveform.isEmpty { Text(data.volume > 0 ? "逐组容量走势" : "逐组次数走势").font(.caption2) }
            }.padding(13).frame(maxWidth: .infinity, minHeight: 182, alignment: .leading)
                .background(BojiStyle.ink).foregroundStyle(BojiStyle.ash)
            VStack(spacing: 8) {
                bentoMetric("完成组数", "\(data.sets.count)/\(data.workout.totalSets)", fill: BojiStyle.signal, id: "workoutReviewGroupCount")
                bentoMetric("记录用时", TrainingAnalytics.recordedDuration(data.workout).map(sessionClock) ?? "—", fill: BojiStyle.sunk, id: "workoutDuration")
            }.frame(width: 126)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("workoutReviewBento")
    }

    private func bentoMetric(_ label: String, _ value: String, fill: Color, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.bojiLabel)
            Text(value).font(.numeral(31)).lineLimit(1).minimumScaleFactor(0.6).accessibilityIdentifier(id)
        }.frame(maxWidth: .infinity, minHeight: 85, alignment: .leading).padding(.horizontal, 11).background(fill)
    }

    private func exerciseRows(_ exercise: Exercise, index: Int, recordIDs: Set<String>) -> some View {
        let completed = exercise.analyticsSets.filter(TrainingAnalytics.counted)
        let maximum = max(1, completed.map(WorkoutReviewData.score).max() ?? 0)
        return VStack(alignment: .leading, spacing: 7) {
            Rectangle().fill(BojiStyle.line).frame(height: 1)
            NavigationLink { ExerciseHistoryView(key: TrainingAnalytics.key(of: exercise)) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%02d", index + 1)).font(.numeral(30)).foregroundStyle(BojiStyle.graphite)
                    Text(exercise.name).font(.headline)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(exercise.equipmentLabel).font(.caption)
                        let output = WorkoutReviewData.output(completed)
                        Text(output.0 + " " + output.1).font(.numeral(16))
                    }
                    Image(systemName: "chevron.right").font(.caption2)
                }.foregroundStyle(BojiStyle.ink)
            }.buttonStyle(.plain)
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                let counted = TrainingAnalytics.counted(set)
                let pr = recordIDs.contains(set.id)
                let progress = counted ? max(0.17, WorkoutReviewData.score(exercise.analyticsSets[index]) / maximum) : 0
                HStack(spacing: 7) {
                    Text(String(format: "%02d", index + 1)).font(.numeral(12)).foregroundStyle(BojiStyle.graphite)
                    ZStack {
                        EditorialLoadBar(progress: progress, fill: pr ? BojiStyle.signal : BojiStyle.ink, track: BojiStyle.sunk)
                        setLine(set).foregroundStyle(BojiStyle.ink)
                        if counted && !pr {
                            setLine(set).foregroundStyle(BojiStyle.chalk).mask(alignment: .leading) {
                                EditorialLoadBar(progress: progress, fill: BojiStyle.ink, track: .clear)
                            }.accessibilityHidden(true)
                        }
                    }.frame(minHeight: 31)
                }
                if let notes = set.notes, !notes.isEmpty {
                    Text(notes).font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1).padding(.leading, 23)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("workoutReviewExercise_" + exercise.id)
    }

    private func setLine(_ set: TrainingSet) -> some View {
        HStack {
            Text(set.skipped == true ? "已替换" : set.completed ? WorkoutReviewData.setLabel(set) : "未完成")
            Spacer(minLength: 5)
            if TrainingAnalytics.counted(set), let exertion = set.exertion { Text("RPE \(exertion.short)") }
        }.font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 6)
    }
}

func editorialReading(_ reading: (String, String), size: CGFloat, color: Color) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(reading.0).font(.numeral(size)).minimumScaleFactor(0.4).lineLimit(1)
        Text(reading.1).font(.bojiLabel).lineLimit(1).minimumScaleFactor(0.7)
    }.foregroundStyle(color).accessibilityElement(children: .combine)
}

private var editorialPRBadge: some View {
    Text("NEW PR").font(.bojiLabel).tracking(0.8).padding(.horizontal, 6).padding(.vertical, 4)
        .background(BojiStyle.ink).foregroundStyle(BojiStyle.signal).fixedSize()
}

struct EditorialBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let bars: [(height: Double, color: Color)]
    var isActive = true
    var delay = 0.0

    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .bottom, spacing: bars.count > 24 ? 1.5 : 3) {
                ForEach(bars.indices, id: \.self) { index in
                    Rectangle().fill(bars[index].color)
                        .frame(height: geometry.size.height * bars[index].height)
                        .frame(maxWidth: .infinity)
                        .scaleEffect(y: appeared || reduceMotion ? 1 : 0, anchor: .bottom)
                        .animation(reduceMotion || !isActive ? nil : .easeOut(duration: 0.27).delay(delay + 0.23 * Double(index) / Double(max(1, bars.count - 1))), value: appeared)
                }
            }.frame(maxHeight: .infinity, alignment: .bottom)
        }.onChange(of: isActive, initial: true) { _, active in appeared = active }
    }
}

struct EditorialLoadBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let progress: Double
    let fill: Color
    let track: Color

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(track)
            Rectangle().fill(fill).frame(width: geometry.size.width * min(1, max(0, progress)))
                .scaleEffect(x: appeared || reduceMotion ? 1 : 0, anchor: .leading)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.42), value: appeared)
        }.onAppear { appeared = true }.accessibilityHidden(true)
    }
}

struct EditorialMuscleRibbon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let counts: [String: Int]
    var isActive = true
    var delay = 0.0

    var body: some View {
        let total = counts.values.reduce(0, +)
        let rows = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        let colors = [BojiStyle.ink, BojiStyle.warn, BojiStyle.graphite, BojiStyle.ash]
        if total > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("肌群分布").font(BojiType.caption.weight(.semibold))
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.key) { i, row in
                            Rectangle().fill(colors[i % colors.count]).frame(width: geometry.size.width * Double(row.value) / Double(total))
                                .scaleEffect(x: appeared || reduceMotion ? 1 : 0, anchor: .leading)
                                .animation(isActive && !reduceMotion ? .easeOut(duration: 0.37)
                                    .delay(delay + 0.13 * Double(i) / Double(max(1, rows.count - 1))) : nil, value: appeared)
                        }
                    }.clipShape(Capsule())
                }.frame(height: 9).accessibilityHidden(true)
                Text(rows.map { row in
                    "\(BodyPart(rawValue: row.key)?.title ?? "未分类") \(Int((Double(row.value) * 100 / Double(total)).rounded()))%"
                }.joined(separator: " · ")).font(.caption).foregroundStyle(BojiStyle.graphite)
            }.onChange(of: isActive, initial: true) { _, active in appeared = active }
        }
    }
}

private struct EditorialCurve: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    let points: [CGPoint]
    var body: some View {
        GeometryReader { geometry in
            let coords = points.map { CGPoint(x: 4 + $0.x * max(0, geometry.size.width - 8),
                                              y: 4 + (1 - $0.y) * max(0, geometry.size.height - 8)) }
            Path { path in
                guard let first = coords.first else { return }
                path.move(to: first)
                for point in coords.dropFirst() { path.addLine(to: point) }
            }.trim(from: 0, to: appeared || reduceMotion ? 1 : 0)
                .stroke(BojiStyle.chalk, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.65), value: appeared)
            if let best = coords.min(by: { $0.y < $1.y }) {
                Circle().fill(BojiStyle.signal).frame(width: 7, height: 7).scaleEffect(appeared || reduceMotion ? 1 : 0)
                    .position(best).animation(reduceMotion ? nil : .spring(response: 0.27, dampingFraction: 0.56).delay(0.62), value: appeared)
            }
        }.onAppear { appeared = true }
    }
}
