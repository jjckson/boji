import SwiftUI

/// One user-facing connection flow; deployment enrollment stays out of the UI.
struct ConnectOnboardingView: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        ScrollView {
            PersonalAgentConnectionContent().padding(20)
        }.agentCanvas().navigationTitle("Personal Agent").navigationBarTitleDisplayMode(.inline)
    }
}

struct PersonalAgentConnectionContent: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.isAccountLoggedIn {
                AgentLinkSection()
                Text(store.syncLabel).font(.system(size: 13)).foregroundStyle(BojiStyle.graphite)
                if !store.connectionMessage.isEmpty {
                    Text("连接暂时不可用，记录仍保存在本机。恢复连接后会继续同步。")
                        .font(.system(size: 14)).foregroundStyle(BojiStyle.graphite).lineSpacing(4)
                }
            } else {
                VStack(spacing: 16) {
                    AgentMascotIllustration(assetName: "AgentEmptyWelcome", maxWidth: 320, maxHeight: 196)
                    VStack(spacing: 6) {
                        Text("连接你的第一位健身伙伴").font(AgentType.editorialQuote(20)).multilineTextAlignment(.center)
                        Text("登录同步后，由你挑选助手并决定开放哪些资料，每次调整皆可撤销。")
                            .font(AgentType.subbody).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.center).lineSpacing(4)
                    }
                    NavigationLink { AccountView() } label: { Text("登录后连接助手") }
                        .buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).accessibilityIdentifier("personalAgentPrepare")
                }.agentCard(24, inset: 18)
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("personalAgentConnection")
    }
}

extension AppStore {
    /// Provisioned privately through the device installation channel, never in the app bundle.
    /// Only enroll an unconnected installation; never switch or erase an existing workspace.
    func preparePersonalAgent() async throws {
        guard credentials == nil else { return }
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PersonalAgentEnrollment.json")
        guard let data = try? Data(contentsOf: file) else {
            throw APIError(message: "此安装尚未完成安全接入准备。现有记录不受影响，请完成接入准备后重试。")
        }
        let invitation = try JSONDecoder().decode(PairingInvitation.self, from: data)
        do { try invitation.validate() }
        catch { throw APIError(message: "安全接入准备已过期，需要重新准备。现有记录不受影响。") }
        try await pair(baseURL: invitation.baseURL, code: invitation.code)
        try? FileManager.default.removeItem(at: file)
    }
}

struct ConnectPromptCard: View {
    @Environment(AppStore.self) private var store
    @AppStorage("bojiConnectPromptDismissed") private var dismissed = false
    var body: some View {
        if store.credentials == nil && !dismissed {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Personal Agent").font(.subheadline.weight(.semibold))
                    Text("邀请你信任的 Agent，读取你的训练与饮食。").font(.caption).foregroundStyle(BojiStyle.graphite)
                    NavigationLink("连接 Personal Agent") { ConnectOnboardingView() }
                        .font(.subheadline.weight(.semibold)).accessibilityIdentifier("connectPromptOpen")
                }
                Spacer()
                Button { dismissed = true } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel("不再提示").accessibilityIdentifier("connectPromptDismiss")
            }.padding(14).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

extension Credentials {
    /// 托管服务的凭据带 32 位账号前缀（a + 31 位十六进制），本机 Mac 服务的凭据没有。
    var isHosted: Bool {
        guard let dot = token.firstIndex(of: ".") else { return false }
        let prefix = token[..<dot]
        return prefix.count == 32 && prefix.first == "a" && prefix.dropFirst().allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
