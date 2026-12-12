import SwiftUI

/// 扫码或手动填写地址与一次性配对码。设置里「更换资料服务」和引导页「手动输入」共用。
struct PairingForm: View {
    @Environment(AppStore.self) private var store
    var onPaired: () -> Void = {}
    @State private var baseURL = ""
    @State private var code = ""
    @State private var connecting = false
    @State private var scanning = false
    @State private var scanned: PairingInvitation?
    @State private var error: String?
    var body: some View {
        Button("扫码接入资料服务", systemImage: "qrcode.viewfinder") { scanning = true }.accessibilityIdentifier("scanPairing")
        TextField("服务器地址", text: $baseURL).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .accessibilityIdentifier("serviceURL")
        SecureField("一次性配对码", text: $code).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("pairCode")
        Button {
            connecting = true; error = nil
            Task {
                do { try await store.pair(baseURL: baseURL, code: code); code = ""; onPaired() }
                catch { self.error = error.localizedDescription }
                connecting = false
            }
        } label: { if connecting { ProgressView() } else { Text("配对资料服务") } }
            .disabled(connecting || baseURL.isEmpty || code.isEmpty).accessibilityIdentifier("pairService")
        if let error { Text(error).font(.caption).foregroundStyle(BojiStyle.warn) }
        EmptyView()
            .onAppear { if baseURL.isEmpty { baseURL = store.credentials?.baseURL ?? "" } }
            .sheet(isPresented: $scanning, onDismiss: {
                // 先关闭扫描页再呈现确认页，避免两个 sheet 同时打开。
                if let invitation = scanned { scanned = nil; store.pairingInvitation = invitation }
            }) {
                NavigationStack {
                    PairingScanner { result in
                        do { scanned = try PairingInvitation.parse(result.get()) }
                        catch { self.error = error.localizedDescription }
                        scanning = false
                    }.navigationTitle("扫描波吉配对码").toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { scanning = false } }
                    }
                }
            }
    }
}

/// 引导页「手动输入地址与配对码」。
struct ManualPairingView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "服务地址与配对码", footer: "在 Mac 的波吉目录运行 pnpm pair owner 得到十分钟有效的配对码。地址填手机能访问的地址，例如 http://你的Mac名称.local:8787，不能填 localhost。") {
                    PairingForm(onPaired: { dismiss() })
                }
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas().navigationTitle("手动配对").navigationBarTitleDisplayMode(.inline)
    }
}
