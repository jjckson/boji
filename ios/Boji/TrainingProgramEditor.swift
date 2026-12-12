import SwiftUI

struct TrainingProgramEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    var recordID: String? = nil
    @State private var content = TrainingProgramDraftContent()
    @State private var initialized = false
    @State private var finished = false
    @State private var workspace = ""
    @State private var initialData: Data?
    @State private var savedData: Data?
    @State private var error: String?
    @State private var draftMessage = "输入后自动保存草稿"
    @State private var showImports = false
    @State private var confirmExit = false
    private var currentWorkspace: String { store.credentials?.baseURL ?? "local" }
    private var draftID: String { recordID ?? "new-training-program" }
    private var changed: Bool { content.encoded != initialData }

    var body: some View {
        NavigationStack(path: $content.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BojiSectionCard(
                        title: "计划信息",
                        footer: content.program.schedule == "cycle" ? "按训练日顺序循环，不必对齐一周。" : "每个训练日选择对应星期，其他日期留空。"
                    ) {
                        VStack(spacing: 12) {
                            TextField("计划名称", text: $content.page.title)
                                .font(.title3.bold())
                                .bojiInputField()
                                .accessibilityIdentifier("programTitle")
                            TextField("目标与说明（选填）", text: $content.page.body, axis: .vertical)
                                .lineLimit(2...6)
                                .bojiInputField()
                            Picker("安排方式", selection: $content.program.schedule) {
                                Text("按顺序循环").tag("cycle"); Text("按星期安排").tag("weekdays")
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("programSchedule")
                        }
                    }

                    BojiSectionCard(title: "训练日") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(content.program.days.enumerated()), id: \.element.id) { index, day in
                                HStack {
                                    NavigationLink(value: day.id) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(day.title).font(.headline).foregroundStyle(BojiStyle.ink)
                                            Text(day.rest ? "休息日" : "\(day.template.exercises.count) 个动作 · \(day.setCount) 组")
                                                .font(.caption).foregroundStyle(BojiStyle.graphite)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("editProgramDay\(index + 1)")
                                    Menu {
                                        Button("复制训练日", systemImage: "doc.on.doc") { copyDay(day) }.disabled(content.program.days.count >= 60)
                                        Button("上移", systemImage: "arrow.up") { content.program.days.swapAt(index, index - 1) }.disabled(index == 0)
                                        Button("下移", systemImage: "arrow.down") { content.program.days.swapAt(index, index + 1) }.disabled(index == content.program.days.count - 1)
                                        Button("删除", role: .destructive) { content.program.days.remove(at: index) }
                                    } label: { Image(systemName: "ellipsis").foregroundStyle(BojiStyle.graphite).frame(width: 40, height: 40) }
                                        .accessibilityLabel("\(day.title)的选项").accessibilityIdentifier("programDayOptions\(index + 1)")
                                }
                                if index < content.program.days.count - 1 { Divider() }
                            }
                            Divider()
                            HStack(spacing: 8) {
                                Button { addDay(rest: false) } label: { Label("添加训练日", systemImage: "plus") }
                                    .buttonStyle(BojiSecondaryButtonStyle())
                                    .accessibilityIdentifier("addProgramDay")
                                Button { addDay(rest: true) } label: { Label("添加休息日", systemImage: "leaf") }
                                    .buttonStyle(BojiSecondaryButtonStyle())
                                    .accessibilityIdentifier("addProgramRestDay")
                            }
                            Button { showImports = true } label: { Label("从已有计划导入训练日", systemImage: "square.and.arrow.down") }
                                .buttonStyle(BojiSecondaryButtonStyle())
                                .accessibilityIdentifier("importProgramDays")
                        }
                    }

                    BojiSectionCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(draftMessage, systemImage: "internaldrive").font(.caption).foregroundStyle(BojiStyle.graphite).accessibilityIdentifier("programDraftStatus")
                            Text("草稿保存在这台 iPhone，保存计划后才会加入计划库并同步。").font(.caption).foregroundStyle(BojiStyle.graphite)
                        }
                    }
                    ErrorNotice(message: error)
                }
                .padding(18)
            }
            .pageCanvas().scrollDismissesKeyboard(.interactively)
            .navigationTitle(recordID == nil ? "建立训练计划" : "编辑训练计划").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PlanKeyboardToolbar()
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { close() }.accessibilityIdentifier("closeProgramEditor") }
            }
            .navigationDestination(for: String.self) { id in
                if content.program.days.contains(where: { $0.id == id }) {
                    TrainingDayEditor(day: Binding(get: { content.program.days.first { $0.id == id } ?? TrainingDay(id: id) }, set: { value in
                        if let current = content.program.days.firstIndex(where: { $0.id == id }) { content.program.days[current] = value }
                    }), weekly: content.program.schedule == "weekdays", error: error)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 7) {
                Button(action: save) { Label("保存计划", systemImage: "checkmark").frame(maxWidth: .infinity) }
                    .buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("saveTrainingProgram").disabled(!initialized || finished)
                Text(draftMessage).font(.caption2).foregroundStyle(BojiStyle.graphite).accessibilityIdentifier("programSaveStatus")
            }.padding(.horizontal, 18).padding(.vertical, 10).background(BojiStyle.paper)
        }
        .interactiveDismissDisabled(changed)
        .onAppear(perform: load)
        .task(id: content.encoded) {
            guard initialized, !finished, (changed || savedData != nil), content.encoded != savedData else { return }
            draftMessage = "正在保存草稿…"
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            persistDraft()
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { persistDraft() } }
        .onDisappear { persistDraft() }
        .onChange(of: currentWorkspace) { _, _ in
            guard initialized else { return }; finished = true; dismiss()
        }
        .confirmationDialog("未完成的计划如何处理？", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("保留草稿并退出") { if persistDraft() { finished = true; dismiss() } }.accessibilityIdentifier("keepProgramDraft")
            Button("丢弃草稿", role: .destructive) {
                do { try store.discardProgramDraft(id: draftID); finished = true; dismiss() } catch { self.error = error.localizedDescription }
            }.accessibilityIdentifier("discardProgramDraft")
            Button("继续编辑", role: .cancel) { }
        }
        .sheet(isPresented: $showImports) {
            NavigationStack {
                List(store.visible("page").filter { $0.decoded(Page.self)?.category == "training_plan" && $0.id != recordID }) { record in
                    Button(record.title) {
                        guard let value = record.decoded(Page.self) else { return }
                        guard content.program.days.count + value.trainingDays.count <= 60 else { error = "最多添加 60 个训练日。"; showImports = false; return }
                        content.program.days.append(contentsOf: value.trainingDays.map { copied($0, source: record.id) }); showImports = false
                    }
                }.navigationTitle("复制训练日").toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showImports = false } } }
            }
        }
        .alert("请检查计划", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("知道了", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }
    private func load() {
        guard !initialized else { return }
        workspace = currentWorkspace
        if let draft = store.programDrafts.first(where: { $0.id == draftID }) {
            do {
                content = try JSONDecoder().decode(TrainingProgramDraftContent.self, from: draft.payload)
                content.path = content.path.filter { id in content.program.days.contains { $0.id == id } }
                savedData = content.encoded; draftMessage = "已恢复上次草稿 · 已保存本机"
            } catch { self.error = "草稿读取失败，原草稿已保留。请关闭后重试。"; finished = true; return }
        } else if let recordID {
            guard let record = store.record(recordID), !record.archived, let page = record.decoded(Page.self) else { error = "原计划已不存在，请关闭后重新选择。"; finished = true; return }
            content.page = page; content.program = page.trainingProgram ?? TrainingProgram(days: page.trainingDays); content.original = record.payload
        }
        initialData = content.encoded; initialized = true
    }
    @discardableResult private func persistDraft() -> Bool {
        guard initialized, !finished else { return true }
        guard workspace == currentWorkspace else { return false }
        guard changed || savedData != nil, let bytes = content.encoded else { return true }
        if bytes == savedData { return true }
        do { try store.saveProgramDraft(id: draftID, payload: bytes); savedData = bytes; draftMessage = "草稿已保存到本机"; return true }
        catch { draftMessage = "草稿未能保存"; self.error = "草稿未能保存，请保留此页面并重试：" + error.localizedDescription; return false }
    }
    private func close() {
        if changed || savedData != nil { confirmExit = true } else { finished = true; dismiss() }
    }
    private func addDay(rest: Bool) {
        guard content.program.days.count < 60 else { error = "最多添加 60 个训练日。"; return }
        let day = TrainingDay(title: rest ? "休息" : "训练日 \(content.program.days.filter { !$0.rest }.count + 1)", rest: rest)
        content.program.days.append(day); content.path = [day.id]
    }
    private func copied(_ day: TrainingDay, source: String? = nil) -> TrainingDay {
        var copy = day; copy.id = newID(); copy.sourcePageID = source ?? day.sourcePageID; return copy
    }
    private func copyDay(_ day: TrainingDay) {
        guard content.program.days.count < 60 else { return }
        var copy = copied(day); copy.title += " · 副本"; content.program.days.append(copy)
    }
    private func save() {
        guard initialized, !finished, workspace == currentWorkspace else { return }
        if let issue = content.program.validationIssue(title: content.page.title) {
            if let dayID = issue.dayID { content.path = [dayID] }
            error = issue.message; persistDraft(); return
        }
        do {
            try store.ensureUnchanged(id: recordID, original: content.original)
            var page = content.page; page.trainingProgram = content.program; page.trainingTemplate = nil
            try store.save(page, id: recordID, removingProgramDraft: draftID)
            finished = true; dismiss()
        } catch { self.error = error.localizedDescription; persistDraft() }
    }
}

private struct TrainingDayEditor: View {
    @Binding var day: TrainingDay
    var weekly: Bool
    var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "训练日") {
                    VStack(spacing: 12) {
                        TextField("训练日名称", text: $day.title)
                            .bojiInputField()
                            .accessibilityIdentifier("trainingDayName")
                        TextField("这一天的说明（选填）", text: $day.notes, axis: .vertical)
                            .bojiInputField()
                    }
                }
                if day.rest {
                    if weekly {
                        BojiSectionCard(title: "每周安排") {
                            TemplateEditor(template: $day.template, showsExercises: false)
                        }
                    }
                    BojiSectionCard {
                        Label("这一天用于休息，不需要添加动作。", systemImage: "leaf").foregroundStyle(BojiStyle.graphite)
                    }
                } else {
                    BojiSectionCard(title: "动作与每组目标") {
                        TemplateEditor(template: $day.template, showsWeekdays: weekly)
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .pageCanvas().scrollDismissesKeyboard(.interactively)
            .navigationTitle(day.rest ? "休息日" : day.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { PlanKeyboardToolbar() }
    }
}

private struct PlanKeyboardToolbar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("完成输入") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
    }
}
