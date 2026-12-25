import SwiftUI

/// External questions start on the destination. No prefill, record identifiers or pasteboard.
enum AskProvider: String, CaseIterable, Identifiable {
    case grok, chatgpt, muse, claude, gemini, deepseek
    var id: String { rawValue }
    var title: String {
        switch self {
        case .grok: "Grokbot"
        case .chatgpt: "ChatGPT"
        case .muse: "Muse"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .deepseek: "DeepSeek"
        }
    }
    var url: URL {
        switch self {
        case .grok: URL(string: "grokbot://app")!
        case .muse: URL(string: "https://muse.ai/")!
        case .chatgpt: URL(string: "https://chatgpt.com/")!
        case .claude: URL(string: "https://claude.ai/new")!
        case .gemini: URL(string: "https://gemini.google.com/app")!
        case .deepseek: URL(string: "https://chat.deepseek.com/")!
        }
    }
    static func match(_ name: String) -> Self? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allCases.first { lower == $0.rawValue || lower == $0.title.lowercased()
            || lower.hasPrefix($0.rawValue + " ") || lower.hasPrefix($0.rawValue + "·") }
    }
}

struct OpenAgentButton: View {
    let provider: AskProvider
    var dark = false
    @Environment(\.openURL) private var openURL
    @State private var failed = false

    var body: some View {
        Button {
            BojiHaptics.tick()
            openURL(provider.url) { opened in
                if !opened { failed = true }
            }
        } label: {
            HStack(spacing: 14) {
                if provider == .muse {
                    Text("M").font(.title3.bold()).foregroundStyle(Color(hex: 0x714BEC))
                        .frame(width: 40, height: 40)
                        .background(Color(hex: 0xEFEBFF), in: RoundedRectangle(cornerRadius: 13))
                } else { AgentBrandGlyph(name: provider.title, size: 40, circular: false) }
                Text(provider.title).font(.headline)
                Spacer()
                Image(systemName: "arrow.up.right").font(.body.weight(.semibold))
            }.frame(minHeight: 54).contentShape(Rectangle())
                .foregroundStyle(dark ? BojiStyle.chalk : BojiStyle.ink)
        }.buttonStyle(.plain)
            .accessibilityLabel("打开 " + provider.title)
            .accessibilityIdentifier("agentOpen_" + provider.rawValue)
            .alert("无法打开 " + provider.title, isPresented: $failed) {
                if provider == .grok {
                    Button("前往官网") { openURL(URL(string: "https://x.ai/bot")!) }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("请检查应用是否已安装，或稍后再试。") }
    }
}

struct AgentAskSection: View {
    var dark = false
    @State private var more = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("打开 Agent").font(.title2.bold())
            Text("到你常用的对话里提问。").font(.subheadline).foregroundStyle(.secondary)
            VStack(spacing: 5) {
                ForEach(Array(AskProvider.allCases.prefix(more ? AskProvider.allCases.count : 3))) { provider in
                    if provider != .grok { Divider() }
                    OpenAgentButton(provider: provider, dark: dark)
                }
                if !more {
                    Button("其他平台") { more = true }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
            }.padding(.horizontal, 16).padding(.vertical, 8)
                .background(dark ? BojiStyle.iron : BojiStyle.card, in: RoundedRectangle(cornerRadius: 22))
        }.foregroundStyle(dark ? BojiStyle.chalk : BojiStyle.ink)
        .accessibilityElement(children: .contain).accessibilityIdentifier("externalAgents")
    }
}

extension CollaborationInbox {
    func externalDestination(_ item: CollaborationRecipient) -> AskProvider? {
        guard needsManualPickup(item), configuredSchedule(item.id).map({ $0 == "手动检查" }) ?? true else { return nil }
        return AskProvider.match(item.name)
    }
}

struct WorkoutQuestion: Decodable, Identifiable, Equatable {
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
                            .disabled(saving || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 3000).bojiStickyDock()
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
