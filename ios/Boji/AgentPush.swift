import SwiftUI

/// 「有新记录时通知 Agent」：常驻的 personal agent（Grok Bot 等）给出 webhook 地址与密钥，
/// 你练完、吃完或记体重后，资料服务通知它用波吉 MCP 读取。手机只管理地址，推送由资料服务发出。
struct AgentWebhook: Decodable, Identifiable, Equatable {
    var id: String, name: String, host: String, url: String
    var kinds: [String]
    var instruction: String?
    var secretSet: Bool
    var createdAt: String
    var lastAttemptAt: String?, lastDeliveredAt: String?, lastStatus: String?, lastError: String?
}
struct AgentWebhooksResponse: Decodable { var webhooks: [AgentWebhook] }
struct AgentWebhookResponse: Decodable { var webhook: AgentWebhook }
struct AgentWebhookTestResult: Decodable { var ok: Bool; var status: Int?; var error: String? }
struct AgentWebhookBody: Encodable {
    var name: String, url: String, kinds: [String]
    var secret: String?, instruction: String?
}
struct OKResponse: Decodable { var ok: Bool }

extension AppStore {
    /// 旧资料服务没有推送接口时返回 nil，界面提示需要更新。
    func loadWebhooks() async throws -> [AgentWebhook]? {
        guard let api else { return [] }
        do { return try await api.get("/v1/agent/webhooks", as: AgentWebhooksResponse.self).webhooks }
        catch let error as APIError where error.status == 404 { return nil }
    }
    func addWebhook(_ body: AgentWebhookBody) async throws -> AgentWebhook {
        guard let api else { throw APIError(message: "请先连接 Personal Agent。") }
        return try await api.send("/v1/agent/webhooks", body: body, as: AgentWebhookResponse.self).webhook
    }
    func deleteWebhook(_ id: String) async throws {
        guard let api else { throw APIError(message: "请先连接 Personal Agent。") }
        _ = try JSONDecoder().decode(OKResponse.self, from: await api.raw("/v1/agent/webhooks/" + id, method: "DELETE"))
    }
    func testWebhook(_ id: String) async throws -> AgentWebhookTestResult {
        guard let api else { throw APIError(message: "请先连接 Personal Agent。") }
        return try await api.send("/v1/agent/webhooks/" + id + "/test", body: EmptyBody(), as: AgentWebhookTestResult.self)
    }
}

enum PushKind: String, CaseIterable, Identifiable {
    case workout, meal, body, followup, collaboration
    var id: String { rawValue }
    var title: String { ["collaboration": "仅协作通知（需在接收方式绑定）", "followup": "训练后自动简报", "workout": "练完一次训练", "meal": "吃完一餐", "body": "记录体重"][rawValue]! }
    var short: String { ["collaboration": "仅协作", "followup": "训练跟进", "workout": "训练", "meal": "饮食", "body": "体重"][rawValue]! }
}

struct AgentPushSection: View {
    @Environment(AppStore.self) private var store
    var onChange: () async -> Void = {}
    @State private var hooks: [AgentWebhook] = []
    @State private var unsupported = false
    @State private var loaded = false
    @State private var adding = false
    @State private var showPushInfo = false
    @State private var notice: String?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "bell.badge.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                Text("常驻推送与练后简报").font(AgentType.sectionTitle)
                Spacer()
                if !hooks.isEmpty { Text("\(hooks.count) 个").font(AgentType.eyebrow).foregroundStyle(BojiStyle.graphite) }
                Button { withAnimation(.easeInOut(duration: 0.2)) { showPushInfo.toggle() } } label: {
                    Image(systemName: "questionmark.circle").font(.system(size: 15)).foregroundStyle(BojiStyle.graphite)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("推送说明")
            }
            VStack(spacing: 0) {
                if unsupported {
                    Text("Personal Agent 暂时不支持推送，请稍后重试。")
                        .font(AgentType.body).foregroundStyle(BojiStyle.graphite).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                } else {
                    NavigationLink {
                        AgentPushEditor(name: "Grok Bot", kinds: [.followup]) { hook in
                            hooks.append(hook)
                            Task { await onChange() }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "text.badge.checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(BojiStyle.ink)
                                .frame(width: 30, height: 30).background(BojiStyle.signal.opacity(0.28), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("训练后自动简报").font(AgentType.cardTitle)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("agentRoutineSetup")
                    Divider()
                    ForEach(hooks) { hook in row(hook) }
                    if hooks.isEmpty {
                        Text(loaded ? "还没有配置推送地址" : "正在读取…")
                            .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                    }
                    Button { adding = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(BojiStyle.ink)
                                .frame(width: 30, height: 30).background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text("添加推送地址").font(AgentType.cardTitle)
                            Spacer()
                        }.foregroundStyle(BojiStyle.ink).frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(hooks.count >= 5).accessibilityIdentifier("agentPushAdd")
                }
            }.padding(.horizontal, 15).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(BojiStyle.line, lineWidth: 1) }
            if showPushInfo {
                Text("通知里只包含记录标题和编号，助手会按授权范围读取详情；训练中逐组保存、旧记录导入及暂停时均不会触发。")
                    .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite).lineSpacing(4)
                    .padding(12).background(BojiStyle.sunk.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if let notice { Text(notice).font(.caption).foregroundStyle(BojiStyle.ink).accessibilityIdentifier("agentPushNotice") }
            ErrorNotice(message: error)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("agentPush")
            .task(id: store.credentials?.id) { await load() }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    AgentPushEditor { hook in
                        hooks.append(hook); notice = "已添加「\(hook.name)」。"
                        Task { await onChange() }
                    }
                }.paperSheet()
            }
    }
    private func row(_ hook: AgentWebhook) -> some View {
        NavigationLink {
            AgentPushDetail(hook: hook, onDeleted: {
                hooks.removeAll { $0.id == hook.id }; notice = nil
                Task { await onChange() }
            }, onChanged: { await load(); await onChange() })
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge").font(.subheadline).foregroundStyle(hook.lastStatus == "failed" ? BojiStyle.warn : BojiStyle.ink)
                    .frame(width: 36, height: 36).overlay { Circle().stroke(hook.lastStatus == "failed" ? BojiStyle.warn : BojiStyle.line, lineWidth: 1) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(hook.name).font(.body.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                    Text(hook.host + " · " + hook.kinds.compactMap { PushKind(rawValue: $0)?.short }.joined(separator: "、"))
                        .font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                    Text(Self.state(hook)).font(.caption).foregroundStyle(hook.lastStatus == "failed" ? BojiStyle.warn : BojiStyle.graphite)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }.padding(.vertical, 12).contentShape(Rectangle()).overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
        }.buttonStyle(.plain).accessibilityIdentifier("agentPushRow_" + hook.id)
    }
    static func state(_ hook: AgentWebhook) -> String {
        if hook.lastStatus == "failed" {
            return "上次推送失败" + (hook.lastAttemptAt.map { " · " + dateFromISO($0).formatted(.relative(presentation: .named)) } ?? "")
        }
        if let delivered = hook.lastDeliveredAt { return "上次送达 " + dateFromISO(delivered).formatted(.relative(presentation: .named)) }
        return "还没有推送过"
    }
    private func load() async {
        guard store.credentials != nil else { hooks = []; loaded = true; return }
        do {
            if let list = try await store.loadWebhooks() { hooks = list; unsupported = false } else { unsupported = true }
            error = nil
        } catch { self.error = error.localizedDescription }
        loaded = true
    }
}

struct AgentPushEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var onAdded: (AgentWebhook) -> Void
    @State private var name = ""
    @State private var url = ""
    @State private var secret = ""
    @State private var instruction = ""
    @State private var kinds: Set<PushKind> = [.workout, .meal, .body]
    @State private var saving = false
    @State private var error: String?
    init(name: String = "", kinds: Set<PushKind> = [.workout, .meal, .body], onAdded: @escaping (AgentWebhook) -> Void) {
        self.onAdded = onAdded
        _name = State(initialValue: name)
        _kinds = State(initialValue: kinds)
    }
    private var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && trimmedURL.lowercased().hasPrefix("https://") && !kinds.isEmpty
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("推送地址与密钥").font(.system(size: 16, weight: .bold))
                    TextField("名称，比如 Grok Bot", text: $name).agentInput().accessibilityIdentifier("pushName")
                    TextField("Webhook URL", text: $url).keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().agentInput().accessibilityIdentifier("pushURL")
                    // Keep the existing text-field semantics. This is a webhook key, not an account password.
                    TextField("Webhook key", text: $secret).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().agentInput().privacySensitive().accessibilityIdentifier("pushSecret")
                    Text("填写常驻 Agent 提供的地址和密钥。密钥保存后不再显示。")
                        .font(.system(size: 13)).foregroundStyle(BojiStyle.graphite).lineSpacing(4)
                }.agentCard()
                VStack(alignment: .leading, spacing: 9) {
                    Text("什么时候通知").font(.system(size: 16, weight: .bold))
                    ForEach(PushKind.allCases) { kind in
                        if kind != PushKind.allCases.first { Divider() }
                        Toggle(kind.title, isOn: Binding(get: { kinds.contains(kind) }, set: { on in
                            if on {
                                if kind == .collaboration { kinds = [.collaboration] }
                                else { kinds.remove(.collaboration); kinds.insert(kind) }
                            } else { kinds.remove(kind) }
                        })).font(.system(size: 14)).tint(BojiStyle.signal).accessibilityIdentifier("pushKind_" + kind.rawValue)
                    }
                }.agentCard()
                VStack(alignment: .leading, spacing: 9) {
                    if kinds.contains(.collaboration) {
                        Text("保存后，在「接收协作请求」中选择实际接收者并绑定此地址。仅推送事项编号、版本与时间。").font(.subheadline)
                    } else {
                    Text("附带的要求（可选）").font(.system(size: 16, weight: .bold))
                    TextField("例如：练完帮我复盘", text: $instruction, axis: .vertical).lineLimit(1...4)
                        .agentInput().accessibilityIdentifier("pushInstruction")
                    }
                }.agentCard()
                ErrorNotice(message: error)
            }.padding(16)
        }.agentCanvas().scrollDismissesKeyboard(.interactively)
            .navigationTitle(kinds.contains(.followup) ? "训练后自动简报" : "添加推送").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("保存") } }
                    .buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).disabled(saving || !valid)
                    .accessibilityIdentifier("pushSave").bojiStickyDock()
            }
            .interactiveDismissDisabled(saving)
    }

    private func save() async {
        guard !saving, valid else { return }
        saving = true
        defer { saving = false }
        do {
            let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            let hook = try await store.addWebhook(AgentWebhookBody(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines), url: trimmedURL,
                kinds: PushKind.allCases.filter { kinds.contains($0) }.map(\.rawValue),
                secret: trimmedSecret.isEmpty ? nil : trimmedSecret,
                instruction: kinds.contains(.collaboration) || trimmedInstruction.isEmpty ? nil : trimmedInstruction))
            onAdded(hook); dismiss()
        } catch { self.error = error.localizedDescription }
    }

}

/// 一个推送地址的详情：完整地址、通知内容、上次结果，可发送测试或删除。
struct AgentPushDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var hook: AgentWebhook
    var onDeleted: () -> Void
    var onChanged: () async -> Void
    @State private var notice: String?
    @State private var error: String?
    @State private var togglingFollowup = false
    @State private var testing = false
    @State private var confirmDelete = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(hook.name).font(.system(size: 20, weight: .bold))
                    Text(AgentPushSection.state(hook)).font(.system(size: 13)).foregroundStyle(BojiStyle.graphite)
                }.agentCard()
                VStack(alignment: .leading, spacing: 0) {
                    item("地址", hook.url)
                    item("通知内容", hook.kinds.compactMap { PushKind(rawValue: $0)?.title }.joined(separator: "、"))
                    item("密钥", hook.secretSet ? "已设置，不再显示" : "未设置")
                    if let instruction = hook.instruction { item("附带的要求", instruction) }
                    if hook.lastStatus == "failed", let reason = hook.lastError { item("上次失败原因", reason) }
                }.padding(.horizontal, 16).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(BojiStyle.line, lineWidth: 1) }
                if !hook.kinds.contains("collaboration") {
                Button(hook.kinds.contains("followup") ? "关闭训练跟进" : "开启训练跟进") {
                    Task { await toggleFollowup() }
                }.buttonStyle(BojiSecondaryButtonStyle()).disabled(togglingFollowup)
                Text("简报会出现在训练评价中。需要补充训练情况时，卡片会提供补充入口。").font(.footnote)
                }
                Button { Task { await test() } } label: {
                    if testing { ProgressView() } else { Label("发送测试通知", systemImage: "paperplane") }
                }.buttonStyle(BojiSecondaryButtonStyle()).foregroundStyle(BojiStyle.ink).disabled(testing).accessibilityIdentifier("agentPushTest")
                if let notice { Text(notice).font(.subheadline).foregroundStyle(BojiStyle.ink).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("agentPushNotice") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("删除这个推送", systemImage: "trash") }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.warn).frame(minHeight: 44).accessibilityIdentifier("agentPushDelete")
                ErrorNotice(message: error)
            }.padding(20)
        }.agentCanvas().navigationTitle("推送").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $confirmDelete) {
                AgentRemovalConfirmation(title: "删除这个推送？", detail: "删除后，将不再向这个地址发送通知。") {
                    try await store.deleteWebhook(hook.id)
                    confirmDelete = false; onDeleted(); dismiss()
                }
            }
    }

    private func item(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(BojiStyle.graphite)
            Text(value).font(.subheadline).foregroundStyle(BojiStyle.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
    }
    private func toggleFollowup() async {
        guard let api = store.api, !togglingFollowup else { return }
        togglingFollowup = true; defer { togglingFollowup = false }
        do {
            hook = try await api.send("/v1/agent/webhooks/" + hook.id + "/followup", body: ["enabled": !hook.kinds.contains("followup")], as: AgentWebhookResponse.self).webhook
            error = nil; await onChanged()
        } catch { self.error = error.localizedDescription }
    }
    private func test() async {
        testing = true; defer { testing = false }
        do {
            let result = try await store.testWebhook(hook.id)
            notice = result.ok ? "「\(hook.name)」收到了测试通知。" : "「\(hook.name)」没有收到：" + (result.status.map { "对方返回 \($0)" } ?? result.error ?? "连接失败")
            error = nil
            if let fresh = try await store.loadWebhooks()?.first(where: { $0.id == hook.id }) { hook = fresh }
            await onChanged()
        } catch { notice = nil; self.error = error.localizedDescription }
    }
}
