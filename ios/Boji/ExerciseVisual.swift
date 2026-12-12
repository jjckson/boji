import SwiftUI

struct ExerciseVisual: View {
    var catalogID: String?
    var name: String
    var playing = false
    var demonstration = false
    var fixedProgress: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var startedAt = Date()
    @State private var elapsed = 0.0
    private var drawing: ExerciseVectorDrawing? { ExerciseVectorDrawing.find(ExerciseCatalog.find(id: catalogID, name: name)?.id) }
    private func progress(_ time: Date, drawing: ExerciseVectorDrawing, running: Bool) -> Double {
        if let fixedProgress { return fixedProgress }
        if reduceMotion { return 0 }
        let seconds = running ? max(0, time.timeIntervalSince(startedAt)) : elapsed
        return Self.tempo(seconds / drawing.period, contractedAtEnd: drawing.contractedAtEnd, even: drawing.evenTempo)
    }
    /// 一次完整动作的节奏。发力快（36%）、回放慢（42%），收缩位停顿 12%，伸展位稍停 10%。
    /// 收缩位在起点的动作（深蹲、俯卧撑）先慢慢下放，再发力回到起点；有氧器械均匀往复。
    static func tempo(_ cycles: Double, contractedAtEnd: Bool = true, even: Bool = false) -> Double {
        let phase = cycles - cycles.rounded(.down)
        func ease(_ t: Double) -> Double { (1 - cos(min(max(t, 0), 1) * .pi)) / 2 }
        if even { return (1 - cos(phase * 2 * .pi)) / 2 }
        if contractedAtEnd {
            switch phase {
            case ..<0.36: return ease(phase / 0.36)
            case ..<0.48: return 1
            case ..<0.9: return 1 - ease((phase - 0.48) / 0.42)
            default: return 0
            }
        }
        switch phase {
        case ..<0.42: return ease(phase / 0.42)
        case ..<0.52: return 1
        case ..<0.88: return 1 - ease((phase - 0.52) / 0.36)
        default: return 0
        }
    }
    var body: some View {
        let drawing = self.drawing
        let running = playing && fixedProgress == nil && !reduceMotion && scenePhase == .active && drawing?.animated == true
        let pose = drawing.map { progress(startedAt.addingTimeInterval(elapsed), drawing: $0, running: running) } ?? fixedProgress ?? 0
        ZStack {
            BojiStyle.iron
            if let drawing {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running)) { timeline in
                    ExerciseVectorCanvas(drawing: drawing, progress: progress(timeline.date, drawing: drawing, running: running), showsRange: demonstration || playing || fixedProgress != nil)
                }.padding(demonstration || playing || fixedProgress != nil ? 6 : 2)
            } else {
                VStack(spacing: 5) {
                    Image(systemName: "figure.strengthtraining.traditional").font(.title2)
                    Text("自定义动作").font(.caption2)
                }.foregroundStyle(BojiStyle.ash)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).stroke(BojiStyle.ironLine, lineWidth: 1) }
            .accessibilityElement(children: .ignore).accessibilityLabel(name + "，本地矢量动作示意")
            .accessibilityIdentifier((demonstration || playing ? "exerciseDemo_" : "exerciseVisual_") + (catalogID ?? name))
            .accessibilityValue(pose < 0.5 ? "姿势 1" : "姿势 2")
            .onAppear {
                if running {
                    startedAt = Date().addingTimeInterval(-elapsed)
                }
            }
            .onChange(of: running) { _, isRunning in
                if isRunning {
                    startedAt = Date().addingTimeInterval(-elapsed)
                } else {
                    elapsed = max(0, Date().timeIntervalSince(startedAt))
                }
            }
    }
}

struct ExerciseDemonstration: View {
    var exercise: Exercise
    @State private var playing = true
    @State private var selectedPose = 0.0
    @State private var scrubbing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var drawing: ExerciseVectorDrawing? { ExerciseVectorDrawing.find(exercise.catalogEntry?.id) }
    private var animated: Bool { drawing?.animated == true }

    private var phaseLabel: String {
        guard animated else { return "静力保持" }
        if playing && !reduceMotion && !scrubbing { return "60fps 连续演示" }
        let contracted = (drawing?.contractedAtEnd ?? true) ? selectedPose : 1 - selectedPose
        if contracted >= 0.85 { return "顶峰收缩" }
        if contracted <= 0.15 { return "底端伸展" }
        return "发力过程 · \(Int((selectedPose * 100).rounded()))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                ExerciseVisual(
                    catalogID: exercise.catalogID,
                    name: exercise.name,
                    playing: playing && !reduceMotion && !scrubbing,
                    demonstration: true,
                    fixedProgress: (reduceMotion || !playing || scrubbing) ? selectedPose : nil
                )
                .frame(height: 210)
                if animated {
                    BojiMorphText(text: phaseLabel, font: .caption2.weight(.semibold), color: BojiStyle.chalk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .bojiLiquidGlass(.obsidian(interactive: false), in: Capsule())
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }

            if animated && !reduceMotion {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            scrubbing = false
                            playing.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: playing ? "pause.fill" : "play.fill")
                                    .contentTransition(.symbolEffect(.replace))
                                Text(playing ? "暂停" : "播放")
                            }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BojiStyle.chalk)
                                .padding(.horizontal, 13)
                                .frame(minHeight: 36)
                                .bojiLiquidGlass(.inkTint(interactive: true), in: Capsule())
                        }
                        .buttonStyle(BojiPressStyle())
                        .accessibilityIdentifier("toggleExerciseDemo")

                        Slider(
                            value: Binding(
                                get: { selectedPose },
                                set: { value in
                                    playing = false
                                    selectedPose = value
                                }
                            ),
                            in: 0...1,
                            onEditingChanged: { editing in
                                scrubbing = editing
                                if editing { playing = false }
                            }
                        )
                        .tint(BojiStyle.muscle)
                        .accessibilityLabel("拖动查看动作轨迹")

                        BojiGlassContainer(spacing: 8) {
                            HStack(spacing: 4) {
                                poseJumpButton("起始", target: 0.0)
                                poseJumpButton("收缩", target: (drawing?.contractedAtEnd ?? true) ? 1.0 : 0.0)
                            }
                        }
                    }
                }
            } else if animated && reduceMotion {
                Picker("动作姿势", selection: $selectedPose) { Text("起始姿势").tag(0.0); Text("结束姿势").tag(1.0) }
                    .pickerStyle(.segmented).accessibilityIdentifier("exercisePoseSelector")
            }

            if let drawing, !drawing.primaryMuscles.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    muscleRow("主要", drawing.primaryMuscles, opacity: 1)
                    if !drawing.secondaryMuscles.isEmpty { muscleRow("辅助", drawing.secondaryMuscles, opacity: 0.45) }
                }.accessibilityElement(children: .combine).accessibilityIdentifier("exerciseMuscles")
            }

            Text(exercise.catalogEntry?.setupTip ?? "自定义动作暂时没有示范，可在备注中记录动作要点。")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("橙色辉光标出目标肌群发力募集，亮绿为负重轨迹。可拖动进度条定格任意角度。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func poseJumpButton(_ title: String, target: Double) -> some View {
        let active = !playing && abs(selectedPose - target) < 0.08
        return Button {
            playing = false
            scrubbing = false
            selectedPose = target
        } label: {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? BojiStyle.chalk : BojiStyle.graphite)
                .padding(.horizontal, 9)
                .frame(minHeight: 32)
                .bojiLiquidGlass(active ? .inkTint(interactive: true) : .frost(interactive: true), in: Capsule())
        }
        .buttonStyle(BojiPressStyle())
    }
}

private func muscleRow(_ title: String, _ names: String, opacity: Double) -> some View {
    HStack(spacing: 8) {
        Capsule().fill(BojiStyle.muscle.opacity(opacity)).frame(width: 14, height: 8)
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.secondary)
        Text(names).font(.caption).foregroundStyle(Color.primary)
    }
}
