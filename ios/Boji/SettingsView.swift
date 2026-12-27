import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @State var error: String?
    @AppStorage(RestReminder.enabledKey) private var restAlerts = true
    @State private var restAlertsDenied = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "账户与资料") {
                    VStack(spacing: 0) {
                        settingsRow(
                            "账户设置与邮箱登录",
                            icon: "person.crop.circle",
                            detail: store.isAccountLoggedIn || store.restoringAccount ? (store.accountIdentity?.email ?? "已登录") : "未登录"
                        ) { AccountView() }
                            .accessibilityIdentifier("openAccountSettings")
                        Divider()
                        settingsRow("目标与偏好", icon: "slider.horizontal.3") { ProfileEditor() }
                        Divider()
                        settingsRow("修改历史与撤销", icon: "clock.arrow.circlepath") { HistoryView() }
                    }
                }

                BojiSectionCard(title: "训练", footer: "训练进行中，灵动岛和锁屏会显示当前动作与休息倒计时，可直接完成这一组、暂停或结束。休息结束时在波吉内弹窗提醒，锁屏时发出本地通知。") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("休息结束时提醒", isOn: Binding(get: { restAlerts }, set: setRestAlerts))
                            .tint(BojiStyle.ink)
                            .accessibilityIdentifier("restAlertsToggle")
                        if restAlertsDenied {
                            Text("通知权限已关闭，请在系统设置的「通知」中允许波吉。").font(.caption).foregroundStyle(BojiStyle.warn)
                        }
                    }
                }

                BojiSectionCard(title: "Personal Agent") {
                    VStack(alignment: .leading, spacing: 10) {
                        settingsRow("连接与管理", icon: "sparkles") { ConnectOnboardingView() }
                            .accessibilityIdentifier("openConnectOnboarding")
                        Text(store.syncLabel).font(.caption).foregroundStyle(BojiStyle.graphite).accessibilityIdentifier("syncStatus")
                        if store.isAccountLoggedIn {
                            Button("同步最新记录") { store.retryFailedUploads(); Task { await store.sync() } }
                                .buttonStyle(BojiSecondaryButtonStyle())
                                .disabled(store.syncBusy)
                        }
                    }
                }

                BojiSectionCard(title: "资料") {
                    settingsRow("导入与导出", icon: "square.and.arrow.up.on.square") { DataPortabilityView() }
                        .accessibilityIdentifier("openDataPortability")
                }

                BojiSectionCard(
                    title: "Apple 健康",
                    footer: HealthBridge.shared.isAvailable
                        ? "训练结束后以力量训练或有氧写入「健身」，并与「我的」里的体重双向同步：最近 90 天的体重导入波吉，登录后同步到资料服务，向获准访问身体数据的助手开放。手动记录的体重写回「健康」。只写真实完成的组，每次训练只写一次。"
                        : "这台设备不支持 Apple 健康。"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("把完成的训练写入 Apple 健康", isOn: Binding(get: { healthEnabled }, set: setHealth))
                            .tint(BojiStyle.ink)
                            .accessibilityIdentifier("healthKitToggle")
                            .disabled(!HealthBridge.shared.isAvailable)
                        if let message = HealthBridge.shared.lastError {
                            Text(message).font(.caption).foregroundStyle(BojiStyle.warn)
                        }
                    }
                }

                if !store.conflicts.isEmpty {
                    BojiSectionCard(title: "需要处理的修改") {
                        VStack(spacing: 0) {
                            ForEach(store.conflicts) { record in
                                settingsRow(record.title, icon: "exclamationmark.triangle") { ConflictView(record: record) }
                            }
                        }
                    }
                }

                let failed = store.pending.filter { $0.failure != nil }
                if !failed.isEmpty {
                    BojiSectionCard(title: "需要修正的记录") {
                        VStack(spacing: 10) {
                            ForEach(failed, id: \.requestID) { operation in
                                NavigationLink {
                                    RecordDestination(id: operation.recordID)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(store.record(operation.recordID)?.title ?? "记录").font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                                        Text(operation.failure ?? "").font(.caption).foregroundStyle(BojiStyle.warn)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }

                ErrorNotice(message: error)
                BojiSectionCard(title: "隐私与支持") {
                    VStack(alignment: .leading, spacing: 14) {
                        Link("隐私政策", destination: URL(string: "https://getboji.com/zh/privacy/")!)
                            .accessibilityIdentifier("privacyPolicy")
                        Link("联系支持 · hello@getboji.com", destination: URL(string: "mailto:hello@getboji.com")!)
                            .accessibilityIdentifier("contactSupport")
                        Text("波吉用于健身记录。AI 建议可能出错，请根据身体状况决定是否采纳。")
                            .font(.footnote).foregroundStyle(BojiStyle.graphite)
                    }
                }
                Text("波吉 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · 今天比昨天更了解自己")
                    .font(.caption).foregroundStyle(BojiStyle.graphite)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(18)
        }
        .pageCanvas().navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }

    private func settingsRow<Destination: View>(_ title: String, icon: String, detail: String? = nil, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(BojiStyle.ink).frame(width: 22)
                Text(title).font(.body).foregroundStyle(BojiStyle.ink)
                Spacer()
                if let detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var healthEnabled: Bool { HealthBridge.shared.enabled }
    private func setHealth(_ on: Bool) {
        guard on else { HealthBridge.shared.enabled = false; return }
        Task {
            let granted = await HealthBridge.shared.requestAuthorization()
            HealthBridge.shared.enabled = granted
            if granted { await HealthBridge.shared.refreshBodyMass() }
        }
    }
    private func setRestAlerts(_ on: Bool) {
        restAlertsDenied = false
        guard on else { restAlerts = false; return }
        Task {
            let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            restAlerts = granted; restAlertsDenied = !granted
        }
    }
}
