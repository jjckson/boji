import SwiftUI

struct TemplateEditor: View {
    @Binding var template: TrainingTemplate
    var showsWeekdays = true
    var showsExercises = true
    @State private var showPicker = false
    @State private var selectedIndex: Int?
    @State private var expandedIndex: Int?
    @State private var addingWeight: Set<Int> = []
    @State private var addedCount = 0
    @State private var lastAdded = ""
    private let weekdays = [(1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (7, "日")]

    var body: some View {
        if showsWeekdays {
            HStack(spacing: 4) {
                ForEach(weekdays, id: \.0) { day in
                    Button {
                        if template.weekdays.contains(day.0) { template.weekdays.removeAll { $0 == day.0 } }
                        else { template.weekdays.append(day.0); template.weekdays.sort() }
                    } label: {
                        Text(day.1).font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(template.weekdays.contains(day.0) ? BojiStyle.chalk : BojiStyle.ink)
                            .background(template.weekdays.contains(day.0) ? BojiStyle.ink : BojiStyle.card, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.borderless).accessibilityLabel("每周" + day.1)
                        .accessibilityAddTraits(template.weekdays.contains(day.0) ? .isSelected : [])
                }
            }
        }
        if showsExercises {
            ForEach(template.exercises.indices, id: \.self) { index in
                exerciseRow(index)
            }
            Button {
                selectedIndex = nil; addedCount = 0; lastAdded = ""; showPicker = true
            } label: { Label("添加动作", systemImage: "plus.circle").frame(minHeight: 44) }
                .accessibilityIdentifier("addTemplateExercise").disabled(template.exercises.count >= 100)
                .sheet(isPresented: $showPicker) {
                    NavigationStack {
                        ExercisePicker(dismissOnSelect: selectedIndex != nil, searchAtTop: true) { exercise in
                            if let index = selectedIndex, template.exercises.indices.contains(index) {
                                template.exercises[index].replaceForPlan(with: exercise)
                                addingWeight.remove(index); expandedIndex = index; showPicker = false
                            } else if template.exercises.count < 100 {
                                template.exercises.append(TemplateExercise(exercise: exercise))
                                addedCount += 1; lastAdded = exercise.name
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        if selectedIndex == nil {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("已添加 \(addedCount) 个动作").font(.headline).accessibilityIdentifier("templateAddedCount")
                                    Text(template.exercises.count >= 100 ? "已达到 100 个动作上限" : lastAdded.isEmpty ? "可以连续选择，完成后返回。" : "已添加：" + lastAdded).font(.caption).foregroundStyle(BojiStyle.graphite)
                                }
                                Spacer()
                                Button("完成选择") { showPicker = false }.buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("finishTemplateSelection")
                            }.padding(16).background(BojiStyle.paper)
                        }
                    }
                }
        }
    }
    /// Guard an outgoing row's binding after deletion; array positions are not persistent identities.
    private func binding(_ index: Int) -> Binding<TemplateExercise> {
        Binding(get: { template.exercises.indices.contains(index) ? template.exercises[index] : TemplateExercise() }, set: { value in
            if template.exercises.indices.contains(index) { template.exercises[index] = value }
        })
    }
    private func exerciseRow(_ index: Int) -> some View {
        let exercise = binding(index)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { expandedIndex = expandedIndex == index ? nil : index } label: {
                    HStack(spacing: 12) {
                        Text(String(format: "%02d", index + 1)).font(.numeral(25)).foregroundStyle(BojiStyle.graphite)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(exercise.wrappedValue.name).font(.headline).foregroundStyle(BojiStyle.ink)
                            Text(exercise.wrappedValue.planTargetSummary).font(.caption).foregroundStyle(BojiStyle.graphite)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: expandedIndex == index ? "chevron.up" : "chevron.down").font(.caption)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("templateExercise\(index + 1)")
                    .accessibilityValue(expandedIndex == index ? "展开" : "收起")
                Menu {
                    Button("更换动作", systemImage: "arrow.left.arrow.right") { selectedIndex = index; showPicker = true }
                    Button("上移", systemImage: "arrow.up") { move(index, to: index - 1) }.disabled(index == 0)
                    Button("下移", systemImage: "arrow.down") { move(index, to: index + 1) }.disabled(index == template.exercises.count - 1)
                    Button("移除动作", role: .destructive) {
                        expandedIndex = nil; addingWeight = []; template.exercises.remove(at: index)
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                    .accessibilityLabel(exercise.wrappedValue.name + "的选项").accessibilityIdentifier("templateExerciseOptions\(index + 1)")
            }
            if expandedIndex == index {
                Text(exercise.wrappedValue.equipment ?? "器械待补充").font(.caption).foregroundStyle(BojiStyle.graphite)
                Stepper("目标 \(exercise.wrappedValue.setCount) 组", value: exercise.setCount, in: 1...50).accessibilityIdentifier("templateSetCount\(index + 1)")
                if exercise.wrappedValue.recordsTime {
                    PlanTargetNumberField(title: "目标时间", suffix: exercise.wrappedValue.kind == "cardio" ? "分钟" : "秒", value: Binding(get: {
                        exercise.wrappedValue.targetDurationSeconds.map { exercise.wrappedValue.kind == "cardio" ? $0 / 60 : $0 }
                    }, set: { exercise.wrappedValue.targetDurationSeconds = $0.map { exercise.wrappedValue.kind == "cardio" ? $0 * 60 : $0 } }))
                } else { PlanTargetNumberField(title: "目标次数", value: Binding(get: { exercise.wrappedValue.targetReps.map(Double.init) }, set: { exercise.wrappedValue.targetReps = $0.flatMap { Int(exactly: $0) } }), integer: true) }
                if exercise.wrappedValue.kind == "cardio" {
                    PlanTargetNumberField(title: "目标距离", suffix: "km", value: exercise.targetDistanceKm)
                } else if !exercise.wrappedValue.optionalWeight || addingWeight.contains(index) || exercise.wrappedValue.targetWeightKg != nil {
                    PlanTargetNumberField(title: exercise.wrappedValue.loadMode == "assisted" ? "辅助重量" : exercise.wrappedValue.optionalWeight ? "附加重量" : "目标重量", suffix: BojiMass.current.rawValue, value: Binding(
                        get: { exercise.wrappedValue.targetWeightKg?.displayMass },
                        set: { exercise.wrappedValue.targetWeightKg = $0.map(BojiMass.current.kilograms) }))
                    if exercise.wrappedValue.optionalWeight {
                        Button("不加负重") { exercise.wrappedValue.targetWeightKg = nil; addingWeight.remove(index) }.font(.caption).accessibilityIdentifier("removeTemplateLoad")
                    }
                } else {
                    Button { addingWeight.insert(index) } label: { Label("需要时加负重", systemImage: "plus") }
                        .font(.caption).accessibilityIdentifier("addTemplateLoad")
                }
                Button("更换动作") { selectedIndex = index; showPicker = true }.accessibilityIdentifier("replaceTemplateExercise")
            }
        }.padding(.vertical, 8).buttonStyle(.borderless)
    }
    private func move(_ index: Int, to other: Int) {
        guard template.exercises.indices.contains(other) else { return }
        template.exercises.swapAt(index, other); expandedIndex = other; addingWeight = []
    }
}

/// Keep the decimal separator and cursor while typing; formatting waits until focus leaves the field.
private struct PlanTargetNumberField: View {
    var title: String
    var suffix = ""
    @Binding var value: Double?
    var integer = false
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("未填", text: $text).focused($focused)
                .keyboardType(integer ? .numberPad : .decimalPad).multilineTextAlignment(.trailing).frame(width: 95)
                .accessibilityIdentifier(title)
                .onAppear { text = formatted }
                .onChange(of: text) { _, next in
                    guard focused else { return }
                    let normalized = next.replacingOccurrences(of: ",", with: ".")
                    if next.isEmpty { value = nil }
                    else if let number = Double(normalized), number.isFinite, !integer || number.rounded() == number { value = number }
                }
                .onChange(of: value) { _, _ in if !focused { text = formatted } }
                .onChange(of: focused) { _, active in if !active { text = formatted } }
            if !suffix.isEmpty { Text(suffix).font(.caption).foregroundStyle(BojiStyle.graphite) }
        }
    }
    private var formatted: String { value.map { integer ? (Int(exactly: $0).map(String.init) ?? "") : $0.formatted(.number.grouping(.never).precision(.fractionLength(0...(suffix == "lb" ? 2 : 8))).locale(Locale(identifier: "en_US_POSIX"))) } ?? "" }
}
