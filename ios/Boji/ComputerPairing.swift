import SwiftUI

private let computerLabels = ["codex": "Codex", "antigravity": "Antigravity", "claude": "Claude Code", "cursor": "Cursor", "copilot": "GitHub Copilot", "opencode": "OpenCode", "kimi": "Kimi", "qwen": "Qwen Code", "dsh": "DeepSeek Harness", "gemini": "Gemini CLI", "grok_build": "Grok Build", "amp": "Amp", "droid": "Factory Droid", "pi": "Pi", "ccr": "Claude Code Router"]
let computerAssets = ["codex": "Codex", "antigravity": "Antigravity", "claude": "Claude", "cursor": "Cursor", "copilot": "Copilot", "opencode": "OpenCode", "kimi": "Kimi", "qwen": "Qwen", "dsh": "DeepSeek", "gemini": "Gemini", "grok_build": "GrokBuild", "amp": "Amp", "droid": "Droid", "pi": "Pi", "ccr": "Ccr"]

private struct ComputerInvitation: Decodable {
    let name, check, scope: String
    let providers: [String]
}
private struct ComputerApproval: Encodable {
    let code, check, scope: String
    let providers: [String]
}
private struct ComputerReceipt: Decodable { let approved: Bool }
private struct ComputerStatus: Decodable {
    struct Device: Decodable { let provider: String; let online, ready: Bool }
    let devices: [Device]
}

private struct ComputerGrid: View {
    let providers: [String]
    var selected = Set<String>()
    var states: [String: Bool] = [:]
    var choose: (String) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 14) {
            ForEach(providers.filter { computerAssets[$0] != nil }, id: \.self) { id in
                let on = selected.contains(id)
                let shape = RoundedRectangle(cornerRadius: 14)
                Button { choose(id) } label: {
                    Image("AgentLogo" + (computerAssets[id] ?? ""))
                        .resizable().scaledToFit().padding(7)
                        .frame(maxWidth: 46, minHeight: 46, maxHeight: 46)
                        .background(AgentBrand(rawValue: id)?.surface ?? .white, in: shape)
                        .overlay(shape.strokeBorder(on && states.isEmpty ? BojiStyle.signal : BojiStyle.line, lineWidth: on ? 2 : 1))
                        .overlay(alignment: .bottomTrailing) {
                            if let ready = states[id] {
                                Circle().fill(ready ? Color.green : .orange).frame(width: 10, height: 10)
                                    .overlay(Circle().stroke(.white, lineWidth: 2))
                            } else if on {
                                Image(systemName: "checkmark").font(.caption.bold())
                                    .frame(width: 20, height: 20).background(BojiStyle.signal, in: Circle())
                                    .overlay(Circle().stroke(.white, lineWidth: 2)).offset(x: 2, y: 3)
                            }
                        }
                }
                .buttonStyle(.plain).accessibilityIdentifier("computer_" + id)
                .accessibilityLabel(computerLabels[id] ?? id)
                .accessibilityValue(states[id].map { $0 ? "在线" : "请检查 Mac" } ?? (on ? "已选" : "未选"))
            }
        }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct ComputerAddition: Identifiable {
    let code, provider: String
    var id: String { code }
}

struct ComputerOffers: View {
    private struct Offer: Decodable {
        let code, name: String
        let providers: [String]
    }
    let api: API
    let refresh: () async -> Void
    @Environment(\.scenePhase) private var phase
    @State private var offers: [Offer] = []
    @State private var addition: ComputerAddition?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(offers, id: \.code) { offer in
                Label(offer.name, systemImage: "laptopcomputer").font(.headline)
                ComputerGrid(providers: offer.providers) { provider in
                    addition = ComputerAddition(code: offer.code, provider: provider)
                }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            var attempt = 0
            while !Task.isCancelled {
                do {
                    let result = try await api.get("/v1/computers/offers", as: [Offer].self)
                    guard !Task.isCancelled else { return }
                    offers = result.filter { $0.providers.contains { computerAssets[$0] != nil } }
                    attempt += 1
                    try await Task.sleep(for: .seconds(attempt < 5 && offers.isEmpty ? 2 : 10))
                } catch {
                    if !Task.isCancelled { offers = [] }
                    return
                }
            }
        }
        .fullScreenCover(item: $addition, onDismiss: {
            offers = []
            Task { await refresh() }
        }) { selection in
            ComputerPairing(api: api, addition: selection)
        }
    }
}

struct ComputerPairing: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let api: API
    var addition: ComputerAddition? = nil
    @State private var code = ""
    @State private var invitation: ComputerInvitation?
    @State private var selected = Set<String>()
    @State private var connected: [ComputerStatus.Device] = []
    @State private var busy = false
    @State private var approved = false
    @State private var error: String?
    @State private var scan = false
    @State private var operation: Task<Void, Never>?
    private var done: Bool { !connected.isEmpty }
    private let endpoint = "/v1/computers/"

    var body: some View {
        NavigationStack {
            Group {
                if let invitation {
                    VStack(spacing: 12) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 22) {
                                header(invitation).id(done).transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(done ? "我的电脑" : "允许哪些 Agent 接手？").font(.headline)
                                    rows(invitation)
                                }
                                if done {
                                    Text("让 Mac 保持联网和唤醒。训练时，向右滑动动作卡就能提问。")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                } else {
                                    Label("仅分享当前训练进度", systemImage: "checkmark.shield").font(.subheadline.bold())
                                    Text("确认连接后，提问内容和当前训练进度会交给你指定的 Agent，可能由对应的第三方 AI 云服务处理，用于回复和提出调整。调整仍需你确认。")
                                        .font(.footnote).foregroundStyle(.secondary).padding(.leading, 25).padding(.top, -16)
                                }
                                if let error { Text(error).font(.footnote).foregroundStyle(BojiStyle.warn) }
                            }.padding(20)
                        }
                        Button {
                            if done { dismiss() } else { confirm(invitation) }
                        } label: {
                            HStack {
                                if busy { ProgressView().tint(.white) }
                                Text(done ? "完成" : busy ? "正在等待 Mac 上线" : approved ? "重新检查" : "确认连接")
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(BojiPrimaryButtonStyle()).disabled(busy || selected.isEmpty)
                            .accessibilityIdentifier("computerConfirm")
                        if !done {
                            Button(approved ? "稍后在管理中查看" : "暂不连接") { dismiss() }
                                .font(.subheadline.bold()).disabled(busy)
                        }
                    }.padding(.horizontal, 2).safeAreaPadding(.bottom, 10)
                    .padding(.horizontal, 16).agentCanvas()
                } else {
                    scanner
                }
            }
            .navigationTitle(done ? "Personal Agent" : invitation == nil && addition == nil ? "扫一扫" : "连接我的电脑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(invitation == nil ? .dark : .light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.disabled(approved && busy)
                }
            }
        }.tint(invitation == nil ? .white : BojiStyle.ink)
        .task {
            if let addition, invitation == nil {
                busy = true
                await preview(.success("boji://computer?code=" + addition.code))
            }
        }
        .onDisappear { operation?.cancel() }
    }

    private var scanner: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let error {
                VStack(spacing: 18) {
                    Text(error).multilineTextAlignment(.center)
                    Button(addition == nil ? "重新扫码" : "返回管理") { if addition == nil { self.error = nil } else { dismiss() } }.buttonStyle(.bordered)
                }.padding()
            } else if busy || addition != nil {
                ProgressView("正在核对电脑").tint(.white)
            } else {
                PairingScanner { result in
                    guard !busy else { return }
                    busy = true
                    operation = Task { await preview(result) }
                }.ignoresSafeArea()
                VStack(spacing: 32) {
                    Text("对准波吉助手上的二维码").font(.subheadline.bold()).padding(12).background(.black.opacity(0.6), in: Capsule())
                    GeometryReader { geo in
                        let size = geo.size.width
                        RoundedRectangle(cornerRadius: 20).stroke(BojiStyle.signal, lineWidth: 4)
                            .mask { Rectangle().stroke(style: StrokeStyle(lineWidth: 65, dash: [35, size - 70, 35])) }
                        if !reduceMotion {
                            Rectangle().fill(BojiStyle.signal).frame(height: 2).shadow(color: BojiStyle.signal, radius: 6)
                                .padding(.horizontal, 12).offset(y: scan ? size - 12 : 12)
                                .onAppear { withAnimation(.easeInOut(duration: 1.6).repeatForever()) { scan = true } }
                        }
                    }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 290)
                    Label("连接我的电脑", systemImage: "laptopcomputer").font(.footnote.bold())
                        .padding(12).background(.black.opacity(0.55), in: Capsule())
                }.padding(30)
            }
        }.foregroundStyle(.white)
    }

    private func header(_ info: ComputerInvitation) -> some View {
        ZStack(alignment: .leading) {
            Color(hex: 0xF0EDE5)
            Image(done ? "AgentConnectedSuccess" : "AgentApprovalHandshake").resizable().scaledToFill()
                .frame(width: done ? nil : 145, height: 180).clipped()
                .frame(maxWidth: .infinity, alignment: .trailing)
            if done {
                Label("已连接", systemImage: "checkmark.circle.fill").font(.subheadline.bold())
                    .padding(10).background(.white, in: Capsule()).padding(14).frame(maxHeight: .infinity, alignment: .bottom)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Label(info.name, systemImage: "laptopcomputer").lineLimit(2).font(.subheadline.bold())
                    if addition == nil {
                        Text("\(info.check.prefix(3)) \(info.check.suffix(3))").font(.system(size: 36, weight: .heavy))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.66)
                        Text("请核对 Mac 上的数字").font(.caption)
                    } else {
                        Label("已配对的 Mac", systemImage: "checkmark.circle.fill").font(.subheadline)
                    }
                }.padding(.leading, 14).padding(.trailing, 122)
            }
        }.frame(height: 180).clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private func rows(_ info: ComputerInvitation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if done { Label(info.name, systemImage: "laptopcomputer").font(.headline) }
            ComputerGrid(providers: info.providers.filter { !done || selected.contains($0) },
                         selected: selected, states: Dictionary(connected.map { ($0.provider, $0.ready) }, uniquingKeysWith: { _, last in last })) { name in
                if !selected.insert(name).inserted { selected.remove(name) }
            }.disabled(approved || busy)
        }
    }

    private func preview(_ result: Result<String, Error>) async {
        defer { busy = false }
        do {
            let raw = try result.get()
            guard raw.range(of: #"^boji://computer\?code=[A-Za-z0-9_-]{43}$"#, options: .regularExpression) != nil else {
                throw APIError(message: "请扫描波吉 Mac 助手显示的二维码。")
            }
            code = String(raw.suffix(43))
            let info = try await api.send(endpoint + "preview", body: ["code": code], as: ComputerInvitation.self)
            guard info.scope == "live_workout_only" else { throw APIError(message: "请更新波吉后再连接。") }
            if let addition {
                guard info.providers.contains(addition.provider) else { throw APIError(message: "可用的 Agent 已变化，请重新选择。") }
                selected = [addition.provider]
            } else {
                selected = Set(info.providers.filter { ["codex", "antigravity", "claude"].contains($0) })
            }
            invitation = info
        } catch { self.error = error.localizedDescription }
    }

    private func confirm(_ info: ComputerInvitation) {
        busy = true
        error = nil
        operation = Task {
            defer { busy = false }
            do {
                if !approved {
                    let body = ComputerApproval(code: code, check: info.check, scope: info.scope, providers: info.providers.filter(selected.contains))
                    let receipt = try await api.send(endpoint + "approve", body: body, as: ComputerReceipt.self)
                    guard receipt.approved else { throw APIError(message: "未完成授权，请重试。") }
                    approved = true
                }
                for _ in 0..<16 {
                    try await Task.sleep(for: .seconds(1))
                    let status = try await api.send(endpoint + "status", body: ["code": code], as: ComputerStatus.self)
                    if Set(status.devices.filter(\.online).map(\.provider)) == selected {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.42)) { connected = status.devices }
                        return
                    }
                }
                error = "还没收到 Mac 的回应，请确认助手正在运行。"
            } catch { self.error = error.localizedDescription }
        }
    }
}
