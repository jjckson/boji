import SwiftUI

struct TaskCard: View {
    var task: AgentTask
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Image(systemName: "sparkles"); Text("Agent").font(.subheadline.bold()); Spacer(); LabelPill(text: task.statusName, color: task.status == "failed" || task.status == "interrupted" ? .orange : BojiStyle.green) }
            Text(task.prompt).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(BojiStyle.ink)
            Text(task.modelLabel).font(.caption).foregroundStyle(BojiStyle.green)
            if let output = task.output { Text(output.summary).font(.caption).foregroundStyle(BojiStyle.muted).lineLimit(2) }
            Text(dateFromISO(task.createdAt).formatted(.dateTime.month().day().hour().minute())).font(.caption2).foregroundStyle(BojiStyle.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
    }
}
struct AgentComposer: View {
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @State var draft: TaskDraft
    @State var showPicker = false
    @State var sending = false
    @State var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "想和 Agent 一起做什么") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $draft.prompt)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 160)
                            .padding(10)
                            .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(BojiStyle.line, lineWidth: 1) }
                            .accessibilityIdentifier("taskPrompt")
                        if !draft.prompt.isEmpty {
                            Button("清空，重新输入") { draft.prompt = ""; draft.intent = nil }
                                .font(.caption).foregroundStyle(BojiStyle.graphite)
                                .accessibilityIdentifier("clearTaskPrompt")
                        }
                        if draft.prompt.isEmpty {
                            Text("可以安排训练、比较食物、调整计划，或复盘最近的记录。")
                                .font(.caption).foregroundStyle(BojiStyle.graphite)
                        }
                    }
                }
                BojiSectionCard(title: "这次使用的模型", footer: draft.modelChoice.detail) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("模型", selection: $draft.modelChoice) {
                            ForEach(AgentModelChoice.allCases) { choice in Text(choice.title).tag(choice).accessibilityIdentifier("modelChoice_" + choice.rawValue) }
                        }.accessibilityIdentifier("modelPicker")
                        if draft.modelChoice == .automatic {
                            Text("自动选择 · " + AgentModelChoice.suggested(prompt: draft.prompt, intent: draft.intent))
                                .font(.subheadline).foregroundStyle(BojiStyle.green)
                                .accessibilityIdentifier("modelSuggestion")
                        }
                    }
                }
                BojiSectionCard(title: "这次关联的资料", footer: "Agent 也会读取你的目标、正在执行的计划和最近记录。关联的饮食照片会一起交给它。") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(draft.contextIDs, id: \.self) { id in
                            if let record = store.record(id) {
                                HStack {
                                    Label(record.title, systemImage: record.kind == "meal" ? "fork.knife" : "doc.text")
                                        .font(.subheadline).foregroundStyle(BojiStyle.ink)
                                    Spacer()
                                    Button(role: .destructive) {
                                        draft.contextIDs.removeAll { $0 == id }
                                    } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(BojiStyle.graphite) }
                                }
                            }
                        }
                        Button { showPicker = true } label: {
                            Label("添加关联资料", systemImage: "plus")
                        }.buttonStyle(BojiSecondaryButtonStyle())
                    }
                }
                BojiSectionCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(store.serviceStatus?.workerOnline == true ? "Mac 执行端在线" : "Mac 离线时，任务会在资料服务中等待", systemImage: "desktopcomputer")
                            .font(.subheadline).foregroundStyle(BojiStyle.ink)
                        if store.serviceStatus?.agentPaused == true {
                            Text("Agent 已暂停。恢复后才会执行新任务。").font(.caption).foregroundStyle(BojiStyle.warn)
                        }
                        Text("Agent 可以直接修改资料。每次修改都有历史，可查看和撤销。").font(.caption).foregroundStyle(BojiStyle.graphite)
                        if store.credentials == nil {
                            NavigationLink("连接资料服务") { SettingsView() }.font(.subheadline.weight(.semibold))
                        }
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas().navigationTitle("问 Agent").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        sending = true
                        Task {
                            do { _ = try await store.startTask(draft: draft); dismiss() }
                            catch { self.error = error.localizedDescription }
                            sending = false
                        }
                    } label: { if sending { ProgressView() } else { Text("发起任务").bold() } }
                    .disabled(sending || draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.credentials == nil)
                    .accessibilityIdentifier("submitTask")
                }
            }.sheet(isPresented: $showPicker) { NavigationStack { RecordPicker(selected: $draft.contextIDs) } }
    }
}
struct TaskInbox: View {
    @Environment(AppStore.self) var store
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageHeading(eyebrow: "人机协同", title: "Agent 任务", subtitle: "发起、追问、查看修改，随时由你掌控。")
                AgentButton(label: "发起新任务")
                if store.tasks.isEmpty { EmptyCard(icon: "sparkles", title: "从一句话开始", detail: "比如：帮我调整本周训练，或看看这一餐怎么搭配。") }
                ForEach(store.tasks.filter { task in
                    !store.tasks.contains { $0.conversationID == task.conversationID && $0.createdAt > task.createdAt }
                }) { task in
                    Button { store.selectedTask = task } label: { TaskCard(task: task) }.buttonStyle(.plain)
                }
            }.padding(20)
        }.pageCanvas().navigationTitle("Agent 任务").navigationBarTitleDisplayMode(.inline).refreshable { await store.sync() }
    }
}
struct TaskConversation: View {
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    var task: AgentTask
    @State var reply = ""
    @State var replyRequestID = newID()
    @State var sending = false
    @State var error: String?
    @State var changes: [Change] = []
    @State var events: [TaskEvent] = []
    @State var confirmUndo = false
    @State var modelChoice: AgentModelChoice = .automatic
    var chain: [AgentTask] { store.tasks.filter { $0.conversationID == task.conversationID }.sorted { $0.createdAt < $1.createdAt } }
    var latest: AgentTask { chain.last ?? task }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label("与你的 Agent 一起", systemImage: "sparkles").font(.subheadline.bold())
                    Spacer(); LabelPill(text: latest.statusName)
                }.foregroundStyle(BojiStyle.green)
                Text(latest.modelLabel).font(.caption.bold()).foregroundStyle(BojiStyle.green).accessibilityIdentifier("taskModel")
                ForEach(chain.isEmpty ? [task] : chain) { turn in
                    VStack(alignment: .leading, spacing: 12) {
                        Text("你").font(.caption.bold()).foregroundStyle(BojiStyle.muted)
                        Text(turn.prompt).font(.body).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).background(BojiStyle.lime.opacity(0.32), in: RoundedRectangle(cornerRadius: 20))
                    if let output = turn.output {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("Agent", systemImage: "sparkles").font(.caption.bold()).foregroundStyle(BojiStyle.green)
                            Text(.init(output.summary)).font(.body).textSelection(.enabled).accessibilityIdentifier("agentResult")
                            if let feedback = output.setFeedback {
                                Label(feedback.completed ? "这组已完成" : "这组尚未完成", systemImage: feedback.completed ? "checkmark.circle" : "circle").font(.subheadline.bold())
                                Text(feedback.nextStep).font(.subheadline).accessibilityIdentifier("setNextStep")
                                if let record = store.record(feedback.workoutID), record.serverVersion > feedback.recordVersion {
                                    Text("记录已更新；这次反馈依据较早的第 \(feedback.recordVersion) 版。").font(.caption).foregroundStyle(.orange)
                                }
                            }
                            if let execution = turn.execution {
                                Text("\(turn.modelLabel) · \(max(1, execution.durationMs / 1000)) 秒").font(.caption).foregroundStyle(.secondary)
                            }
                            if !output.questions.isEmpty {
                                Text("需要你补充").font(.headline)
                                ForEach(Array(output.questions.enumerated()), id: \.offset) { index, question in Text("\(index + 1). \(question)") }
                            }
                            ForEach(output.referencedRecordIDs, id: \.self) { id in
                                if let record = store.record(id), !record.archived { NavigationLink(record.title) { RecordDestination(id: id) } }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
                    }
                    if let error = turn.error { Text(error).font(.subheadline).foregroundStyle(.orange).textSelection(.enabled).bojiCard() }
                }
                if latest.running {
                    HStack { ProgressView(); Text(latest.status == "queued" ? "等待 Mac 接手任务" : progressLabel).font(.subheadline).foregroundStyle(BojiStyle.muted) }.padding(.vertical, 8)
                    Button("停止这个任务", role: .destructive) {
                        Task { do { try await store.cancel(latest) } catch { self.error = error.localizedDescription } }
                    }
                    Text("已保存的修改会保留，可在历史中查看或撤销。").font(.caption).foregroundStyle(BojiStyle.muted)
                }
                if !changes.isEmpty {
                    SectionTitle(title: "本次修改", detail: "\(changes.count) 项")
                    ForEach(changes) { change in
                        NavigationLink { ChangeDetail(change: change) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(store.record(change.recordID)?.title ?? "已归档资料").font(.subheadline.bold())
                                    Text(change.before == nil ? "新建资料" : change.after.archived ? "归档资料" : "更新内容").font(.caption).foregroundStyle(.secondary)
                                }; Spacer(); Image(systemName: "chevron.right").font(.caption)
                            }.bojiCard()
                        }
                    }
                    if !latest.running {
                        Button("撤销本次修改", role: .destructive) { confirmUndo = true }
                    }
                }
                ErrorNotice(message: error)
            }.padding(20)
        }.pageCanvas().navigationTitle("Agent 对话").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !latest.running {
                    let canSend = !sending && !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    BojiGlassContainer(spacing: 10) {
                        HStack(alignment: .bottom, spacing: 8) {
                            Menu {
                                Picker("下次回复的模型", selection: $modelChoice) { ForEach(AgentModelChoice.allCases) { choice in Text(choice.title).tag(choice) } }
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .frame(width: 44, height: 44)
                                    .bojiLiquidGlass(.frost(interactive: true), in: Circle())
                            }
                            .accessibilityIdentifier("followupModelPicker")

                            TextField("继续追问或补充信息…", text: $reply, axis: .vertical)
                                .font(BojiType.body)
                                .lineLimit(1...4)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .frame(minHeight: 44)
                                .bojiLiquidGlass(.frost(tint: BojiStyle.card.opacity(0.72), interactive: false), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .accessibilityIdentifier("followupPrompt")

                            Button {
                                BojiHaptics.pop()
                                sending = true
                                Task {
                                    do { _ = try await store.followup(latest, prompt: reply, requestID: replyRequestID, modelChoice: modelChoice); reply = ""; replyRequestID = newID() }
                                    catch { self.error = error.localizedDescription }
                                    sending = false
                                }
                            } label: {
                                Group {
                                    if sending { ProgressView().tint(BojiStyle.iron) }
                                    else { Image(systemName: "arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(canSend ? BojiStyle.iron : BojiStyle.graphite.opacity(0.5)) }
                                }
                                .frame(width: 44, height: 44)
                                .bojiLiquidGlass(canSend ? .signalTint(interactive: true) : .frost(interactive: false), in: Circle())
                            }
                            .buttonStyle(BojiPressStyle(haptic: false))
                            .disabled(!canSend)
                            .accessibilityIdentifier("sendFollowup")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                }
            }
            .confirmationDialog("撤销这次任务保存的修改？如果资料已有后续修改，系统会保留后续内容并提示你。", isPresented: $confirmUndo) {
                Button("撤销本次修改", role: .destructive) {
                    Task {
                        do { try await store.undo(changes.map(\.id)); changes = [] }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .task(id: latest.id + latest.status) {
                while !Task.isCancelled {
                    do {
                        changes = try await store.loadChanges(taskID: latest.id)
                        events = try await store.events(latest)
                    } catch { /* Offline: keep the last visible result. */ }
                    if !latest.running { break }
                    try? await Task.sleep(for: .seconds(3))
                    await store.sync()
                }
            }
    }
    var progressLabel: String {
        guard let event = events.last(where: { $0.type == "tool" }), case .object(let payload) = event.payload,
              case .string(let tool) = payload["tool"] else { return "正在阅读资料并处理" }
        if tool.hasPrefix("save") || tool == "archive_record" { return "正在保存资料修改" }
        if tool == "read_attachment" { return "正在查看照片" }
        return "正在查看相关记录"
    }
}
