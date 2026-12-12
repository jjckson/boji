import SwiftUI

/// Text-backed preferences keep the existing record contract readable by every Agent.
struct PreferenceText {
    var fields: [String: String] = [:]
    var remainder = ""
    init(_ text: String, labels: [String]) {
        var other: [String] = []
        for line in text.components(separatedBy: "\n") {
            if let label = labels.first(where: { line.hasPrefix($0 + "：") }), fields[label] == nil {
                fields[label] = String(line.dropFirst(label.count + 1))
            } else { other.append(line) }
        }
        remainder = other.joined(separator: "\n")
    }
    func encoded(labels: [String]) -> String {
        let lines = labels.compactMap { key -> String? in
            guard let value = fields[key], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return key + "：" + value
        }
        return (lines + (remainder.isEmpty ? [] : [remainder])).joined(separator: "\n")
    }
    static func tags(_ value: String) -> [String] { value.split(separator: "、").map(String.init) }
}

struct PreferenceTagEditor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var title: String
    var suggestions: [String]
    @Binding var value: String
    @State private var adding = false
    @State private var custom = ""
    private var selected: [String] { PreferenceText.tags(value) }
    private var choices: [String] { suggestions + selected.filter { !suggestions.contains($0) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TagFlowLayout {
                ForEach(choices, id: \.self) { tag in
                    Button {
                        BojiHaptics.tick()
                        var next = selected
                        if next.contains(tag) { next.removeAll { $0 == tag } } else { next.append(tag) }
                        value = next.joined(separator: "、")
                    } label: {
                        HStack(spacing: 5) {
                            if selected.contains(tag) { Image(systemName: "checkmark").font(.caption2.bold()) }
                            Text(tag).font(.caption.weight(.semibold))
                        }.padding(.horizontal, 12).padding(.vertical, 8)
                            .foregroundStyle(selected.contains(tag) ? BojiStyle.iron : BojiStyle.ink)
                            .background(selected.contains(tag) ? BojiStyle.signal.opacity(0.65) : BojiStyle.sunk.opacity(0.55), in: Capsule())
                    }.buttonStyle(BojiPressStyle(haptic: false)).accessibilityIdentifier("tag_" + title + "_" + tag)
                        .accessibilityAddTraits(selected.contains(tag) ? .isSelected : [])
                }
                Button {
                    BojiHaptics.tap()
                    adding.toggle()
                } label: {
                    Label("自定义", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BojiStyle.graphite)
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .background(BojiStyle.paper, in: Capsule())
                        .overlay { Capsule().strokeBorder(BojiStyle.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                }
                    .buttonStyle(BojiPressStyle(haptic: false)).accessibilityIdentifier("addTag_" + title)
            }
            if adding {
                HStack {
                    TextField("输入标签", text: $custom).textFieldStyle(.roundedBorder).submitLabel(.done).onSubmit(add)
                        .accessibilityIdentifier("customTag_" + title)
                    Button("添加", action: add).disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.transition(.opacity.combined(with: .move(edge: .top)))
            }
        }.accessibilityElement(children: .contain)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: adding)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: value)
    }
    private func add() {
        let tags = PreferenceText.tags(custom.trimmingCharacters(in: .whitespacesAndNewlines))
        value = (selected + tags.filter { !selected.contains($0) }).joined(separator: "、")
        custom = ""; adding = false
    }
}

struct TagFlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? 340).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(subviews, width: bounds.width)
        for (i, point) in result.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
    private func arrange(_ views: Subviews, width: CGFloat) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        var points: [CGPoint] = []
        for view in views {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y)); x += size.width + spacing; row = max(row, size.height)
        }
        return (CGSize(width: width, height: y + row), points)
    }
}

struct ProfileEditor: View {
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var profile = Profile()
    @State private var original: Data?
    @State private var initialized = false
    @State private var goal = PreferenceText("", labels: [])
    @State private var diet = PreferenceText("", labels: [])
    @State private var training = PreferenceText("", labels: [])
    @State private var error: String?
    private let goalLabels = ["目标标签"]
    private let dietLabels = ["喜欢吃", "不喜欢", "过敏与忌口"]
    private let trainingLabels = ["偏好部位", "可用设备", "每周训练", "单次时长", "组间休息", "训练容量", "通常作息"]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    PreferenceTagEditor(title: "我的目标", suggestions: ["增肌", "减脂", "提高力量", "维持体能", "改善体态"], value: binding($goal, "目标标签"))
                    DisclosureGroup("补充目标") {
                        TextField("补充你的目标", text: $goal.remainder, axis: .vertical).lineLimit(2...8).accessibilityIdentifier("profileGoal")
                    }.font(.subheadline)
                    if !goal.remainder.isEmpty { Text(goal.remainder).font(.subheadline).foregroundStyle(BojiStyle.graphite) }
                }.bojiCard()
                VStack(alignment: .leading, spacing: 18) {
                    Text("饮食偏好").font(.headline)
                    PreferenceTagEditor(title: "喜欢吃", suggestions: ["米饭", "面食", "鸡肉", "鸡蛋", "蔬菜"], value: binding($diet, "喜欢吃"))
                    Divider()
                    PreferenceTagEditor(title: "不喜欢", suggestions: ["油炸", "过甜", "辛辣"], value: binding($diet, "不喜欢"))
                    DisclosureGroup("过敏与忌口") { preferenceField("过敏与忌口", value: binding($diet, "过敏与忌口"), hint: "未设置；按实际情况填写") }
                    DisclosureGroup("其他饮食偏好") { TextField("口味、预算或其他限制", text: $diet.remainder, axis: .vertical).lineLimit(2...8) }
                    if !diet.remainder.isEmpty { Text(diet.remainder).font(.subheadline).foregroundStyle(BojiStyle.graphite) }
                }.bojiCard()
                VStack(alignment: .leading, spacing: 18) {
                    Text("训练偏好").font(.headline)
                    PreferenceTagEditor(title: "偏好部位", suggestions: ["胸部", "背部", "肩部", "腿部", "核心", "全身"], value: binding($training, "偏好部位"))
                    Divider()
                    PreferenceTagEditor(title: "可用设备", suggestions: ["健身房", "自由重量", "固定器械", "徒手", "居家"], value: binding($training, "可用设备"))
                    DisclosureGroup("经验与其他条件") { TextField("保留的训练经验与条件", text: $training.remainder, axis: .vertical).lineLimit(3...12) }
                    if !training.remainder.isEmpty { Text(training.remainder).font(.subheadline).foregroundStyle(BojiStyle.graphite) }
                }.bojiCard()
                VStack(alignment: .leading, spacing: 14) {
                    Text("时间与训练量").font(.headline)
                    ForEach(["每周训练", "单次时长", "组间休息", "训练容量"], id: \.self) { label in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                let presets = quickPresets(for: label)
                                if !presets.isEmpty {
                                    TagFlowLayout(spacing: 6) {
                                        ForEach(presets, id: \.self) { preset in
                                            let active = training.fields[label] == preset
                                            Button {
                                                BojiHaptics.tick()
                                                training.fields[label] = preset
                                            } label: {
                                                Text(preset)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(active ? BojiStyle.iron : BojiStyle.ink)
                                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                                    .background(active ? BojiStyle.signal.opacity(0.75) : BojiStyle.sunk.opacity(0.6), in: Capsule())
                                            }
                                            .buttonStyle(BojiPressStyle(haptic: false))
                                        }
                                    }
                                    .padding(.top, 4)
                                }
                                preferenceField(label, value: binding($training, label), hint: hint(label))
                            }
                        } label: {
                            HStack {
                                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(BojiStyle.ink)
                                Spacer()
                                let val = training.fields[label, default: ""]
                                Text(val.isEmpty ? "未设置" : val)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(val.isEmpty ? BojiStyle.graphite : BojiStyle.ink)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(val.isEmpty ? Color.clear : BojiStyle.sunk.opacity(0.65), in: Capsule())
                                    .lineLimit(1)
                            }
                        }
                        if label != "训练容量" { Divider() }
                    }
                }.bojiCard()
                VStack(alignment: .leading, spacing: 14) {
                    Text("作息与恢复").font(.headline)
                    DisclosureGroup("通常作息") { preferenceField("通常作息", value: binding($training, "通常作息"), hint: "例如 23:30–07:30；也可以写轮班安排") }
                    DisclosureGroup("补充说明") { TextField("填写你愿意分享的信息", text: $profile.notes, axis: .vertical).lineLimit(2...8) }
                }.bojiCard()
                Text("营养目标由 App 或 Agent 结合目标与偏好制定，在饮食计划中查看。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                ErrorNotice(message: error)
            }.font(.body).padding(20)
        }.scrollDismissesKeyboard(.interactively).pageCanvas().navigationTitle("目标与偏好").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: goal.fields)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("保存", action: save).bold().accessibilityIdentifier("saveProfile") } }
            .onAppear {
                guard !initialized else { return }; initialized = true
                profile = store.profile; original = store.record("profile")?.payload
                goal = PreferenceText(profile.goal, labels: goalLabels)
                diet = PreferenceText(profile.dietPreferences, labels: dietLabels)
                training = PreferenceText(profile.trainingPreferences, labels: trainingLabels)
            }
    }
    private func binding(_ source: Binding<PreferenceText>, _ key: String) -> Binding<String> {
        Binding(get: { source.wrappedValue.fields[key, default: ""] }, set: { source.wrappedValue.fields[key] = $0 })
    }
    private func preferenceField(_ label: String, value: Binding<String>, hint: String) -> some View {
        TextField(hint, text: value, axis: .vertical).lineLimit(1...5).font(.body).padding(.vertical, 8).accessibilityIdentifier("preference_" + label)
    }
    private func hint(_ label: String) -> String {
        ["每周训练": "例如每周 3 天", "单次时长": "例如 45–60 分钟", "组间休息": "例如 90–120 秒", "训练容量": "例如每次工作组数；不确定可以留空"][label] ?? "未设置"
    }
    private func quickPresets(for label: String) -> [String] {
        switch label {
        case "每周训练": ["每周 3 天", "每周 4 天", "每周 5 天", "每周 6 天"]
        case "单次时长": ["45 分钟", "60 分钟", "75 分钟", "90 分钟"]
        case "组间休息": ["60–90 秒", "90–120 秒", "2–3 分钟"]
        default: []
        }
    }
    func save() {
        do {
            profile.goal = goal.encoded(labels: goalLabels)
            profile.dietPreferences = diet.encoded(labels: dietLabels)
            profile.trainingPreferences = training.encoded(labels: trainingLabels)
            try store.ensureUnchanged(id: original == nil ? nil : "profile", original: original)
            _ = try store.save(profile, id: "profile"); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
struct PageEditor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @State var page: Page
    @State var recordID: String?
    @State var original: Data?
    @State var preview = false
    @State var showLinks = false
    @State private var showDetails = false
    @State private var error: String?
    @State private var generatedWorkoutID: String?
    init(record: LocalRecord? = nil) {
        _page = State(initialValue: record?.decoded(Page.self) ?? Page())
        _recordID = State(initialValue: record?.id); _original = State(initialValue: record?.payload)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "标题") {
                    TextField("笔记标题", text: $page.title)
                        .font(.title3.bold())
                        .bojiInputField()
                        .accessibilityIdentifier("pageTitle")
                }
                BojiSectionCard(title: "内容") {
                    if preview {
                        Text((try? AttributedString(markdown: page.body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(page.body))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    } else {
                        TextEditor(text: $page.body)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 220)
                            .padding(10)
                            .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(BojiStyle.line, lineWidth: 1) }
                            .accessibilityIdentifier("pageBody")
                    }
                }
                BojiSectionCard {
                    Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showDetails.toggle() } } label: {
                        HStack {
                            Text("更多选项").font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                            Spacer()
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(BojiStyle.graphite)
                        }.frame(minHeight: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("pageDetailsToggle")
                }
                if showDetails {
                    BojiSectionCard(title: "显示与类型") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("预览正文", isOn: $preview).tint(BojiStyle.ink)
                            Picker("类型", selection: $page.category) {
                                Text("笔记").tag("note"); Text("训练计划").tag("training_plan")
                                Text("饮食计划").tag("nutrition_plan"); Text("复盘").tag("review")
                            }
                            if page.category.hasSuffix("_plan") { Toggle("正在执行", isOn: $page.active).tint(BojiStyle.ink) }
                        }
                    }
                    if page.category == "training_plan" {
                        BojiSectionCard(title: "训练模板") {
                            if page.trainingTemplate == nil {
                                Button("添加训练模板") { page.trainingTemplate = TrainingTemplate() }
                                    .buttonStyle(BojiSecondaryButtonStyle())
                            } else {
                                TemplateEditor(template: Binding(get: { page.trainingTemplate ?? TrainingTemplate() }, set: { page.trainingTemplate = $0 }))
                            }
                        }
                        if let id = recordID, page.trainingTemplate != nil {
                            Button {
                                do {
                                    _ = try persist()
                                    if let record = store.record(id) { generatedWorkoutID = try store.createWorkout(from: record) }
                                } catch { self.error = error.localizedDescription }
                            } label: { Label("按计划开始训练", systemImage: "play.circle.fill") }
                                .buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                                .accessibilityIdentifier("workoutFromPlan")
                        }
                    }
                    BojiSectionCard(title: "关联资料") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(page.linkedRecordIDs, id: \.self) { id in
                                if let record = store.record(id) {
                                    HStack {
                                        NavigationLink(record.title) { RecordDestination(id: id) }.font(.subheadline).foregroundStyle(BojiStyle.ink)
                                        Spacer()
                                        Button(role: .destructive) { page.linkedRecordIDs.removeAll { $0 == id } } label: {
                                            Image(systemName: "xmark.circle.fill").foregroundStyle(BojiStyle.graphite)
                                        }
                                    }
                                }
                            }
                            Button("选择关联资料") { showLinks = true }.buttonStyle(BojiSecondaryButtonStyle())
                        }
                    }
                    if recordID != nil {
                        BojiSectionCard(title: "记录选项") {
                            VStack(alignment: .leading, spacing: 12) {
                                NavigationLink("查看修改历史") { HistoryView(recordID: recordID) }.font(.subheadline).foregroundStyle(BojiStyle.ink)
                                Divider()
                                Button("归档笔记", role: .destructive) {
                                    do { if let id = recordID, let record = store.record(id) { try store.archive(record); dismiss() } }
                                    catch { self.error = error.localizedDescription }
                                }.font(.subheadline)
                            }
                        }
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas().navigationTitle("笔记").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("保存") { do { try persist(); dismiss() } catch { self.error = error.localizedDescription } }.bold().accessibilityIdentifier("savePage") } }
            .sheet(isPresented: $showLinks) { NavigationStack { RecordPicker(selected: $page.linkedRecordIDs, excluding: recordID) } }
            .navigationDestination(item: $generatedWorkoutID) { id in RecordDestination(id: id) }
    }
    @discardableResult func persist() throws -> String {
        guard !page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError(message: "请填写页面标题。") }
        if let template = page.trainingTemplate {
            guard template.exercises.allSatisfy({ !$0.name.isEmpty }) else { throw APIError(message: "请填写模板的动作名称。") }
        }
        try store.ensureUnchanged(id: recordID, original: original)
        let id = try store.save(page, id: recordID)
        recordID = id; original = store.record(id)?.payload; error = nil
        return id
    }
}
struct RecordPicker: View {
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @Binding var selected: [String]
    var excluding: String?
    var body: some View {
        List(store.records.filter { !$0.archived && $0.id != excluding && $0.kind != "profile" }) { record in
            Button {
                if selected.contains(record.id) { selected.removeAll { $0 == record.id } }
                else { selected.append(record.id) }
            } label: {
                HStack { Text(record.title); Spacer(); if selected.contains(record.id) { Image(systemName: "checkmark.circle.fill") } }
            }
        }.navigationTitle("关联资料").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
}
