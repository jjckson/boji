import SwiftUI
import UIKit

/// 「在我的 Agent 里问」：对话留在用户自己的 ChatGPT / Claude 里，波吉只负责准备带上下文的提示。
/// 预填网址（chatgpt.com/?q=、claude.ai/new?q=）不是官方文档参数，可能不生效，所以每次都先复制提示到剪贴板。
enum AskProvider: String, CaseIterable, Identifiable {
    case chatgpt, claude
    var id: String { rawValue }
    var title: String { self == .chatgpt ? "ChatGPT" : "Claude" }
    func url(prompt: String) -> URL? {
        var components = URLComponents(string: self == .chatgpt ? "https://chatgpt.com/" : "https://claude.ai/new")
        components?.queryItems = [URLQueryItem(name: "q", value: prompt)]
        return components?.url
    }
}

struct AskPrompt: Identifiable, Equatable {
    var id: String, title: String, icon: String, text: String
    var preview: String { text.count > 64 ? String(text.prefix(64)) + "…" : text }

    /// 只放记录编号、标题和日期，不含任何凭据或服务地址。
    static func all(latestWorkout: (id: String, title: String, date: Date)?, hasMealsToday: Bool) -> [AskPrompt] {
        let readOnly = "只读取，不要修改任何资料。"
        var prompts = [
            AskPrompt(id: "weekReview", title: "复盘本周训练", icon: "chart.bar.xaxis",
                      text: "请以我的私人力量教练身份，用波吉 MCP 复盘我本周的训练：先调用 get_context 和 get_training_volume（若无则用 list_records 读取本周训练），结合实际完成组数、关键动作重量与力竭指数（RPE）变化给我指导。先肯定本周做得好的亮点，再指出 1–2 个最值得优化的肌群容量或疲劳节奏点，最后给出下周可直接执行的 2–3 条具体配重或动作调整建议。不要逐组报流水账、版本号或只罗列问题。" + readOnly),
            AskPrompt(id: "nextWorkout", title: "安排下一次训练", icon: "calendar.badge.plus",
                      text: "请用波吉 MCP 读取我的目标、当前计划和最近的训练，帮我安排下一次训练。先把方案发给我看；我确认后再用 save_workout 保存为待开始的训练（status=planned），目标写在 targets，每组 completed=false，不要编造实际重量和感受。"),
        ]
        if let workout = latestWorkout {
            let date = workout.date.formatted(.dateTime.month().day())
            prompts.insert(AskPrompt(id: "lastWorkout", title: "看看最近一次训练", icon: "dumbbell",
                                     text: "请以我的私人力量教练身份，用波吉 MCP 点评训练「\(workout.title)」（\(date)，记录编号 \(workout.id)）：先调用 get_context、get_workout_progress 和核心动作的 get_exercise_history。先肯定本次训练最突出的 1–2 个亮点，再结合历史对比与力竭指数（RPE）分析发力质量与疲劳节奏，最后给出下次同日训练具体可执行的配重/次数/节奏指导，末尾附一行「【练前备忘】...」（≤50 字）。不要写成逐组流水账、技术字段或只挑毛病的问题清单。" + readOnly), at: 1)
        }
        prompts.append(AskPrompt(id: "todayMeals", title: hasMealsToday ? "估算今天的饮食" : "帮我规划今天吃什么", icon: "fork.knife",
                                 text: hasMealsToday
                                    ? "请用波吉 MCP 读取我今天的饮食记录，估算热量和蛋白质、碳水、脂肪。估算值标记为 agent_estimate 并在 basis 写明依据；先把结果发给我看，我确认后再写入。已经有的标签数值或我自己填的数值不要覆盖。"
                                    : "请用波吉 MCP 读取我的目标、饮食偏好和最近的训练，建议今天的三餐。先发给我看；我确认后再用 save_meal 保存为计划吃（status=planned），营养估算标记为 agent_estimate。"))
        prompts.append(AskPrompt(id: "free", title: "自己提问", icon: "text.bubble",
                                 text: "请使用波吉 MCP（先调用 get_context）回答我的问题："))
        return prompts
    }
}

struct AgentAskSection: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("bojiAskProvider") private var providerRaw = AskProvider.chatgpt.rawValue
    @State private var copiedID: String?
    private var provider: AskProvider { AskProvider(rawValue: providerRaw) ?? .chatgpt }
    private var latest: (id: String, title: String, date: Date)? {
        store.visible("workout").compactMap { record -> (String, String, Date)? in
            guard let workout = record.decoded(Workout.self), workout.status != "planned", workout.completedSets > 0 else { return nil }
            return (record.id, workout.title, dateFromISO(workout.occurredAt))
        }.max { $0.2 < $1.2 }
    }
    private var prompts: [AskPrompt] { AskPrompt.all(latestWorkout: latest, hasMealsToday: !store.today("meal").isEmpty) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(AskProvider.allCases) { item in
                    Button { providerRaw = item.rawValue } label: {
                        Text(item.title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 34)
                            .foregroundStyle(provider == item ? BojiStyle.chalk : BojiStyle.ink)
                            .background(provider == item ? BojiStyle.ink : BojiStyle.sunk, in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(provider == item ? .isSelected : [])
                }
            }.accessibilityElement(children: .contain).accessibilityIdentifier("agentAskProvider")
            ForEach(prompts) { prompt in
                Button { ask(prompt) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: prompt.id == "free" ? "doc.on.doc" : prompt.icon)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(prompt.id == "free" ? "复制通用上下文" : prompt.title).fontWeight(.semibold)
                            Text(copiedID == prompt.id ? "已复制" : detail(prompt))
                                .font(.system(size: 12)).foregroundStyle(BojiStyle.graphite)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.system(size: 12))
                    }.font(.system(size: 14)).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("agentAsk_" + prompt.id)
                    .accessibilityHint("复制提示并打开 " + provider.title)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("agentAsk")
    }

    private func detail(_ prompt: AskPrompt) -> String {
        switch prompt.id {
        case "weekReview": return "各肌群组数，和上周比"
        case "lastWorkout": return latest.map { $0.title + " · " + $0.date.formatted(.dateTime.month().day()) } ?? "最近完成的一次"
        case "nextWorkout": return "先给方案，你确认后再存"
        case "todayMeals": return store.today("meal").isEmpty ? "按目标和偏好建议三餐" : "估算值会标记来源"
        default: return prompt.preview
        }
    }
    private func ask(_ prompt: AskPrompt) {
        guard store.isAccountLoggedIn else { store.selectedTab = 3; return }
        UIPasteboard.general.string = prompt.text
        copiedID = prompt.id
        if !reduceMotion { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        UIAccessibility.post(notification: .announcement, argument: "提示已复制")
        if let url = provider.url(prompt: prompt.text) { openURL(url) }
        Task { try? await Task.sleep(for: .seconds(4)); if copiedID == prompt.id { copiedID = nil } }
    }
}

struct WorkoutQuestion: Decodable, Identifiable {
    var id: String, workoutID: String, question: String, status: String
    var workoutTitle: String?, answer: String?, summary: String?
    var needsDetails: Bool { answer == nil && status == "needs_input" }
    var showsInFeed: Bool { needsDetails || AgentEditorialResult(summary) != nil }
    struct Inbox: Decodable { var questions: [WorkoutQuestion] }
}

struct WorkoutFollowupsView: View {
    @Environment(AppStore.self) private var store
    let item: WorkoutQuestion
    let group: AgentActivityGroup
    let profile: AgentConnection?
    let onSaved: () async -> Void
    @State private var showingDetails = false
    @State private var draft = ""
    @State private var saving = false
    @State private var failure: String?
    private struct Details: Encodable { let answer: String }

    var body: some View {
        AgentEvaluationCard(id: group.id, actor: profile?.name ?? group.actorName, date: group.finishedAt,
                            result: AgentEditorialResult(item.summary ?? item.workoutTitle ?? "训练简报待补充"), records: [item.workoutID]) {
            if item.needsDetails {
                Divider()
                Button {
                    draft = ""; failure = nil; showingDetails = true
                } label: {
                    HStack {
                        Text("补充说明")
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12))
                    }.font(.system(size: 14, weight: .semibold)).frame(minHeight: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("agentFollowupDetails_" + item.id)
            }
        }.sheet(isPresented: $showingDetails) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.workoutTitle ?? "本次训练").font(.system(size: 16, weight: .bold))
                            Text(item.question).font(.system(size: 14)).lineSpacing(4)
                        }.agentCard()
                        TextField("训练感受或执行情况", text: $draft, axis: .vertical).lineLimit(3...8).agentInput()
                        ErrorNotice(message: failure)
                    }.padding(16)
                }.agentCanvas().scrollDismissesKeyboard(.interactively)
                    .navigationTitle("补充说明").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { showingDetails = false }.disabled(saving) }
                    }
                    .safeAreaInset(edge: .bottom) {
                        Button("保存说明") { Task { await submit() } }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                            .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 3000).agentDock()
                    }
            }.paperSheet().interactiveDismissDisabled(saving)
        }
    }

    private func submit() async {
        guard let api = store.api, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            _ = try await api.send("/v1/agent/followups/" + item.id + "/answer", body: Details(answer: draft), as: OKResponse.self)
            showingDetails = false
            await onSaved()
        } catch { failure = error.localizedDescription }
    }
}
