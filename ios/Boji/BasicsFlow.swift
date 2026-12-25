import SwiftUI

struct BasicsFlow: View {
    let firstRun: Bool
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var step = 0
    @State private var draft = BasicsDraft()
    @State private var initial = BasicsDraft()
    @State private var ready = false
    @State private var error: String?
    @State private var custom = ""
    @State private var adding = false
    @State private var pickingDate = false
    @State private var date = Date()
    @State private var saving = false
    @FocusState private var focused: String?
    private var title: String {
        step == 0 ? "你想通过训练\n获得什么？" : "关于你"
    }
    private var privacy: String {
        store.isAccountLoggedIn ? "目标和新增体重会同步，已授权的助手可以读取。" : "登录前记录只保存在本机。登录后同步目标和体重。"
    }

    var body: some View {
        VStack(spacing: 0) {
            if firstRun { progress }
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if firstRun {
                        Text(title).font(.largeTitle.bold()).fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("welcomeTitle")
                    }
                    if !firstRun || step == 0 { goals }
                    if !firstRun || step == 1 { measurements }
                    if !firstRun || step == 2 { personal }
                    if !firstRun || step < 2 {
                        Label(privacy, systemImage: "lock").font(.footnote).foregroundStyle(BojiStyle.graphite)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 18).id(step)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
        .foregroundStyle(BojiStyle.ink).tint(BojiStyle.ink).pageCanvas()
        .navigationTitle(firstRun ? "" : "个人资料与单位")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !ready else { return }
            attempt { try draft.populate(from: store, firstRun: firstRun); initial = draft; ready = true }
        }
        .sheet(isPresented: $pickingDate) {
            NavigationStack {
                DatePicker("出生日期", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.wheel).labelsHidden().environment(\.calendar, LocalBasics.calendar)
                    .navigationTitle("出生日期").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { pickingDate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("确定") {
                                draft.local.birthday = LocalBasics.calendar.dateComponents([.year, .month, .day], from: date)
                                pickingDate = false
                            }
                        }
                    }
            }.presentationDetents([.medium]).paperSheet()
        }
    }
    private var progress: some View {
        HStack(spacing: 14) {
            if step > 0 {
                Button { navigate(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("上一步").accessibilityIdentifier("welcomeBack")
            }
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule().fill(index <= step ? BojiStyle.ink : BojiStyle.line).frame(height: 4)
                }
            }.frame(maxWidth: 116).accessibilityHidden(true)
            Text("\(step + 1) / 3").font(.caption.bold().monospacedDigit()).foregroundStyle(BojiStyle.graphite)
            Spacer()
            Button("跳过当前步骤", action: skipStep).disabled(!ready || saving)
                .font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityIdentifier("welcomeSkip")
        }.padding(.horizontal, 20).padding(.top, 8)
    }
    private var goals: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(firstRun ? "可以多选，也可以稍后再填。" : "训练目标 · 可多选")
                .font(.subheadline.weight(.medium)).foregroundStyle(BojiStyle.graphite)
            let choices = BasicsDraft.goals + draft.tags.filter { !BasicsDraft.goals.contains($0) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 1 : 2), spacing: 10) {
                ForEach(choices, id: \.self) { item in
                    let selected = draft.tags.contains(item)
                    let icons = ["dumbbell", "flame", "bolt", "heart", "figure.stand"]
                    let icon = BasicsDraft.goals.firstIndex(of: item).map { icons[$0] } ?? "flag"
                    goalTile(item, icon, selected) {
                        if selected { draft.tags.removeAll { $0 == item } } else { draft.tags.append(item) }
                    }.accessibilityIdentifier("basicGoal_" + item)
                }
                goalTile("其他目标", "plus", false) { adding.toggle(); focused = adding ? "custom" : nil }
            }
            if adding {
                HStack {
                    TextField("输入目标", text: $custom).focused($focused, equals: "custom").onSubmit(addCustom)
                    Button("添加", action: addCustom).bold().frame(minHeight: 44)
                }.bojiInputField()
            }
            TextField("补充你的目标（选填）", text: $draft.note, axis: .vertical)
                .focused($focused, equals: "note").lineLimit(2...4).bojiInputField().accessibilityIdentifier("basicGoalNote")
        }
    }
    private func goalTile(_ name: String, _ icon: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Image(systemName: icon).font(.title3.weight(.medium))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").font(.title3) }
                }
                Text(name).font(.headline).multilineTextAlignment(.leading)
            }.padding(15).frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                .background(selected ? BojiStyle.signal : BojiStyle.card, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(BojiStyle.line) }
                .contentShape(Rectangle())
        }.buttonStyle(BojiPressStyle()).accessibilityLabel(name).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func addCustom() {
        for tag in PreferenceText.tags(custom) {
            let value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && !draft.tags.contains(value) { draft.tags.append(value) }
        }
        custom = ""; adding = false; focused = nil
    }
    private var measurements: some View {
        VStack(alignment: .leading, spacing: 16) {
            selector("体重与训练重量", options: ["公斤 kg", "磅 lb"], selected: draft.unit == .kg ? 0 : 1) { index in
                attempt { try draft.setUnit(index == 0 ? .kg : .lb) }
            }
            selector("身高单位", options: ["厘米 cm", "英尺 ft / in"], selected: draft.local.feet ? 1 : 0) { index in
                attempt { try draft.setFeet(index == 1) }
            }
            if draft.local.feet {
                VStack(spacing: 10) {
                    number("身高", "ft", "basicFeet", $draft.feet, step: 1)
                    number("英寸", "in", "basicInches", $draft.inches, step: 1)
                }
            } else { number("身高", "cm", "basicHeight", $draft.cm, step: 1) }
            number(firstRun ? "体重" : "新增体重记录", draft.unit.rawValue, "basicWeight", $draft.weight, step: 0.1)
            Text("身高仅保存在此设备。").font(.footnote).foregroundStyle(BojiStyle.graphite)
        }
    }
    private func selector(_ label: String, options: [String], selected: Int, action: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.subheadline.weight(.semibold))
            HStack(spacing: 4) {
                ForEach(options.indices, id: \.self) { index in
                    Button { focused = nil; action(index) } label: {
                        Text(options[index]).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 46)
                            .foregroundStyle(index == selected ? BojiStyle.chalk : BojiStyle.ink)
                            .background(index == selected ? BojiStyle.ink : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                            .contentShape(Rectangle())
                    }.buttonStyle(BojiPressStyle()).accessibilityAddTraits(index == selected ? .isSelected : [])
                }
            }.padding(4).background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 14))
        }
    }
    private func number(_ name: String, _ suffix: String, _ key: String, _ field: Binding<String>, step: Double) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.subheadline.weight(.semibold))
                Label("上下滑动微调", systemImage: "arrow.up.arrow.down").font(.caption2).foregroundStyle(BojiStyle.graphite)
            }
            Spacer(minLength: 0)
            TextField("–", text: field).keyboardType(.decimalPad).focused($focused, equals: key)
                .font(.numeral(34)).minimumScaleFactor(0.55).multilineTextAlignment(.trailing)
                .frame(minWidth: 45, minHeight: 56).accessibilityLabel(name).accessibilityIdentifier(key)
                .gesture(NumberVerticalScrubGesture(onActiveChanged: { if $0 { focused = nil } }, onStepDirection: { ticks in
                    let original = Double(field.wrappedValue.replacingOccurrences(of: ",", with: ".")) ?? 0
                    let next = max(0, original + Double(ticks) * step)
                    field.wrappedValue = next.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
                }))
            Text(suffix).font(.subheadline.bold()).foregroundStyle(BojiStyle.graphite)
        }.padding(14).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(BojiStyle.line) }
    }
    private var personal: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("出生日期").font(.headline)
            HStack {
                Button {
                    focused = nil
                    date = draft.local.birthday.flatMap(LocalBasics.calendar.date(from:)) ?? Date()
                    pickingDate = true
                } label: {
                    HStack {
                        Image(systemName: "calendar")
                        Text(draft.local.birthday.flatMap(LocalBasics.calendar.date(from:))?.formatted(date: .long, time: .omitted) ?? "选择出生日期")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }.accessibilityIdentifier("basicBirthday")
                if draft.local.birthday != nil { Button("清除") { draft.local.birthday = nil }.frame(minHeight: 44) }
            }.padding(12).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14))
            Text("性别").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 1 : 2), spacing: 10) {
                ForEach(["男", "女", "其他", "暂不透露"], id: \.self) { choice in
                    let selected = draft.local.gender == choice
                    Button { draft.local.gender = selected ? nil : choice } label: {
                        Text(choice).font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 54)
                            .background(selected ? BojiStyle.signal : BojiStyle.card, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(BojiPressStyle()).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Label("生日、性别和身高仅保存在此设备。", systemImage: "lock")
                .font(.footnote).foregroundStyle(BojiStyle.graphite)
        }
    }
    private var footer: some View {
        VStack(spacing: 8) {
            if let error { Text(error).font(.footnote).foregroundStyle(BojiStyle.warn).accessibilityIdentifier("basicError") }
            if focused != nil {
                Button("完成输入") { focused = nil }.frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Button(firstRun ? (step == 2 ? "进入波吉" : "下一步") : "保存", action: advance)
                    .buttonStyle(BojiPrimaryButtonStyle()).disabled(!ready || saving).accessibilityIdentifier("basicContinue")
            }
        }.padding(.horizontal, 20).padding(.vertical, 10)
            .background(BojiStyle.paper).overlay(alignment: .top) { Divider() }
    }
    private func attempt(_ action: () throws -> Void) {
        do { error = nil; try action() } catch { self.error = error.localizedDescription }
    }
    private func navigate(_ delta: Int) {
        focused = nil; error = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { step += delta }
    }
    private func skipStep() {
        focused = nil
        switch step {
        case 0:
            draft.tags = initial.tags
            draft.note = initial.note
            adding = false
            custom = ""
            navigate(1)
        case 1:
            // Restore the original measurements, including the unrounded conversion cache.
            var reset = initial
            reset.tags = draft.tags
            reset.note = draft.note
            reset.local.birthday = draft.local.birthday
            reset.local.gender = draft.local.gender
            draft = reset
            navigate(1)
        default:
            draft.local.birthday = initial.local.birthday
            draft.local.gender = initial.local.gender
            advance()
        }
    }
    private func advance() {
        guard ready, !saving else { return }
        attempt {
            if adding { addCustom() }
            if step == 1 { try draft.validate() }
            if firstRun && step < 2 { navigate(1); return }
            saving = true
            defer { saving = false }
            try draft.commit(to: store)
            if firstRun { store.finishWelcome() } else { dismiss() }
        }
    }
}
