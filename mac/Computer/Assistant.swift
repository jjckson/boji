import Cocoa
import SwiftUI
import CoreImage.CIFilterBuiltins

private let lime = Color(red: 0.82, green: 0.96, blue: 0.23)
private let paper = Color(red: 0.973, green: 0.969, blue: 0.944)
private let labels = ["codex": "Codex", "antigravity": "Antigravity", "claude": "Claude Code", "cursor": "Cursor", "copilot": "GitHub Copilot", "opencode": "OpenCode", "kimi": "Kimi", "qwen": "Qwen Code", "dsh": "DeepSeek Harness", "gemini": "Gemini CLI", "grok_build": "Grok Build", "amp": "Amp", "droid": "Factory Droid", "pi": "Pi", "ccr": "Claude Code Router"]
private let states = ["ready":"在线","busy":"处理中","missing":"未安装","signed_out":"请登录","paused":"已暂停","unavailable":"不可用","offline":"正在重连","revoked":"已撤销"]
private func asset(_ name: String) -> Image {
    Image(nsImage: NSImage(contentsOf: Bundle.main.resourceURL!.appendingPathComponent(name + ".png")) ?? NSImage())
}
func qrCode(_ raw: String) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(raw.utf8)
    filter.correctionLevel = "H"
    guard let img = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
          let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
    return NSImage(cgImage: cg, size: img.extent.size)
}

private struct Event: Decodable {
    var type: String
    var name, check, url, expiresAt, provider, state: String?
    var providers: [String]?
}

@MainActor final class Assistant: ObservableObject {
    @Published var phase = "starting"
    @Published var providers: [String] = []
    @Published var status: [String:String] = [:]
    var name = "", check = ""
    var qr: NSImage?
    var expires = Date.distantPast
    private var process: Process?
    private var control: Pipe?
    private var reader: Task<Void,Never>?
    private var generation = UUID()

    func stop() {
        generation = UUID()
        reader?.cancel()
        try? control?.fileHandleForWriting.close()
        control = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
    }
    func start(background: Bool = false) {
        stop()
        phase = "starting"; qr = nil; providers = []; status = [:]
        let child = Process(), pipe = Pipe(), input = Pipe()
        let root = Bundle.main.resourceURL!
        var env = ProcessInfo.processInfo.environment
        let bin = Bundle.main.executableURL!.deletingLastPathComponent().path
        let path = [bin, NSHomeDirectory()+"/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        env["PATH"] = path.joined(separator: ":")
        env["NODE_OPTIONS"] = nil
        env["NODE_PATH"] = nil
        guard let node = path.map({ $0 + "/node" }).first(where: FileManager.default.isExecutableFile) else {
            phase = "node"; return
        }
        child.executableURL = URL(fileURLWithPath: node)
        child.currentDirectoryURL = root
        child.arguments = [root.appendingPathComponent("worker.cjs").path, "desktop"] + (background ? ["--background"] : [])
        child.environment = env
        child.standardOutput = pipe; child.standardInput = input; child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { phase = "retry"; return }
        process = child; control = input
        let current = generation
        reader = Task { [weak self] in
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    guard let self, self.generation == current else { return }
                    guard let event = try? JSONDecoder().decode(Event.self, from: Data(line.utf8)) else { continue }
                    self.receive(event)
                }
            } catch {}
            guard let self, self.generation == current else { return }
            if !["login","retry","revoked","unpaired"].contains(self.phase) { self.phase = "retry" }
        }
    }
    private func receive(_ event: Event) {
        switch event.type {
        case "unpaired": phase = "unpaired"
        case "invite":
            guard let raw = event.url, let digits = event.check, let date = event.expiresAt else { return }
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            expires = f.date(from: date) ?? .distantPast
            name = event.name ?? "Mac"
            check = digits.prefix(3) + " " + digits.suffix(3)
            qr = qrCode(raw)
            providers = event.providers ?? []
            phase = qr == nil ? "retry" : "invite"
        case "scanned": phase = "scanned"
        case "paired":
            qr = nil; check = ""; providers = event.providers ?? []; phase = "pairing"
        case "state":
            if let id = event.provider { status[id] = event.state }
            if providers.allSatisfy({ status[$0] == "revoked" }) { phase = "revoked" }
            else if status.values.contains(where: { !["revoked","offline"].contains($0) }) { phase = "online" }
            else { phase = "pairing" }
        case "error": phase = event.state ?? "retry"
        default: break
        }
    }
}

private struct Panel: View {
    @ObservedObject var model: Assistant
    @Environment(\.accessibilityReduceMotion) var reduced
    var linked: Bool { ["online","pairing"].contains(model.phase) }
    var scanned: Bool { model.phase == "scanned" }
    var heading: String {
        switch model.phase {
        case "online": return "手机已连接"
        case "pairing": return "正在连接"
        case "scanned": return "在手机上确认"
        case "login": return "请先登录 Agent"
        case "node": return "未找到 Node.js"
        case "retry": return "连接未完成"
        case "revoked": return "连接已撤销"
        case "starting": return "正在检查 Agent"
        default: return "用波吉扫一扫"
        }
    }
    var hint: String {
        switch model.phase {
        case "login": return "请在 Mac 上安装并登录支持的 Agent 命令行工具。"
        case "retry": return "请检查网络、配对有效期和钥匙串。"
        case "revoked": return "请在菜单中移除本机连接后重新扫码。"
        case "node": return "请安装 Node.js 22 或更高版本。"
        case "starting": return "正在检查这台 Mac 的登录状态。"
        default: return linked ? "训练时，直接在波吉里提问。" : scanned ? "数字一致，就可以确认连接。" : "在 Personal Agent 右上角点扫一扫。"
        }
    }
    func logo(_ id: String, size: CGFloat) -> some View {
        asset(id).resizable().scaledToFit().padding(size * 0.15).frame(width: size,height: size)
            .background(id == "codex" ? Color.indigo : id == "cursor" ? Color.black : Color.white).clipShape(RoundedRectangle(cornerRadius: size * 0.3))
            .overlay(RoundedRectangle(cornerRadius: size * 0.3).stroke(.black.opacity(0.06)))
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack { asset("logo").resizable().frame(width: 22,height: 22).clipShape(RoundedRectangle(cornerRadius: 5)); Text("波吉助手").bold() }
                .frame(height: 48)
            HStack(spacing: 12) {
                VStack(alignment:.leading,spacing: 9) {
                    Label(linked ? "我的 iPhone" : model.name.isEmpty ? "这台 Mac" : model.name,systemImage: linked ? "iphone" : "laptopcomputer")
                        .foregroundStyle(.secondary).lineLimit(1)
                    Text(heading).font(.system(size: 29,weight: .bold))
                    Text(hint).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false,vertical: true)
                    Spacer()
                }.padding(.leading, 30).padding(.top, 10).frame(maxWidth: .infinity,alignment:.leading)
                .background(alignment:.bottomLeading) {
                    asset(linked ? "AgentConnectedSuccess" : scanned ? "AgentApprovalHandshake" : "AgentInvitation")
                        .resizable().scaledToFill().frame(width: 332,height: 165).clipped()
                        .mask(LinearGradient(colors:[.clear,.black,.black,.black,.black,.clear],startPoint:.top,endPoint:.bottom))
                        .blendMode(.multiply).id(model.phase).transition(.opacity)
                }
                panel.frame(width: 252,height: 278).background(.white,in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(.black.opacity(0.07))).padding(.trailing, 26)
            }.frame(height: 278)
            HStack(spacing: linked ? 12 : 4) {
                if linked {
                    Label("助手运行中",systemImage:"circle.fill").font(.caption.bold())
                    Spacer(); Text("可在手机上管理连接").foregroundStyle(.secondary)
                } else {
                    ForEach(model.providers,id:\.self) { id in
                        logo(id,size: 21).help(labels[id] ?? id).accessibilityLabel(labels[id] ?? id)
                    }
                    Spacer()
                    if model.phase == "invite" || scanned {
                        TimelineView(.periodic(from:.now,by:1)) { context in
                            let t = max(0,Int(ceil(model.expires.timeIntervalSince(context.date))))
                            if t > 0 { Label(String(format:"%02d:%02d 后失效",t/60,t%60),systemImage:"clock") }
                            else { Button("刷新二维码") { model.start() } }
                        }
                    }
                }
            }.padding(.horizontal,28).frame(height: 62)
        }.frame(width:630,height:388).background(paper).preferredColorScheme(.light)
            .animation(reduced ? nil : .easeInOut(duration:0.25),value:model.phase)
    }
    @ViewBuilder var panel: some View {
        if linked {
            VStack(alignment:.leading,spacing: 16) {
                Text("可接手的 Agent").bold()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 12) {
                    ForEach(model.providers,id:\.self) { id in
                        let state = model.status[id] ?? ""
                        let description = (labels[id] ?? id) + " · " + (states[state] ?? "检查中")
                        logo(id,size:30)
                            .overlay(alignment:.bottomTrailing) {
                                Circle().fill(state == "ready" ? Color.green : .orange).frame(width:8,height:8)
                                    .overlay(Circle().stroke(.white,lineWidth:2)).offset(x:1,y:1)
                            }.help(description).accessibilityLabel(description)
                    }
                }
                Divider()
                Label("Mac 需保持联网，休眠时无法接手。",systemImage:"moon").font(.callout).foregroundStyle(.secondary)
            }.padding(18)
        } else if scanned {
            VStack(spacing: 15) {
                Image(systemName:"iphone").font(.system(size:44))
                Text("核对码")
                Text(model.check).font(.system(size: 40,weight: .heavy)).monospacedDigit().background(lime)
                Text("无需输入").foregroundStyle(.secondary)
                Button("重新显示二维码") { model.phase = "invite" }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        } else if model.phase == "invite", let image = model.qr {
            VStack(spacing: 14) {
                Image(nsImage:image).interpolation(.none).resizable().frame(width:200,height:200)
                    .overlay { asset("logo").resizable().frame(width:32,height:32).clipShape(RoundedRectangle(cornerRadius:7)).padding(3).background(.white) }
                HStack { Text("核对码"); Text(model.check).font(.system(size:21,weight:.heavy)).monospacedDigit() }
            }
        } else if model.phase == "starting" { ProgressView() }
        else { Button("重新检查") { model.start() }.controlSize(.large) }
    }
}

@MainActor final class Delegate: NSObject,NSApplicationDelegate,NSWindowDelegate {
    let assistant = Assistant()
    var window: NSWindow!
    var item: NSStatusItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(contentsOf: Bundle.main.resourceURL!.appendingPathComponent("logo.png"))
        icon?.size = NSSize(width:19,height:19)
        item.button?.image = icon; item.button?.toolTip = "波吉助手"
        let menu = NSMenu()
        menu.addItem(withTitle:"打开波吉助手",action:#selector(show),keyEquivalent:"").target = self
        menu.addItem(withTitle:"移除本机连接…",action:#selector(forget),keyEquivalent:"").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"退出波吉助手",action:#selector(NSApp.terminate(_:)),keyEquivalent:"q")
        item.menu = menu
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:630,height:388),styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title = "波吉助手"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true; window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Panel(model: assistant).ignoresSafeArea())
        window.center()
        let background = CommandLine.arguments.contains("--background")
        assistant.start(background:background)
        if !background { show() }
    }
    @objc func show() {
        if assistant.expires <= Date() && ["scanned","invite","retry","unpaired"].contains(assistant.phase) { assistant.start() }
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc func forget() {
        let alert = NSAlert()
        alert.messageText = "移除这台 Mac 的连接？"
        alert.informativeText = "将停止接手并删除本机钥匙串中的配对凭据。请在手机的管理页撤销旧连接。"
        alert.addButton(withTitle:"移除"); alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        assistant.stop()
        let task = Process()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/security")
        task.arguments = ["delete-generic-password","-s","com.boji.computer.v1","-a","boji"]
        do { try task.run(); task.waitUntilExit() } catch { NSAlert(error:error).runModal() }
        assistant.start(); show()
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool { show();return true }
    func applicationWillTerminate(_ notification:Notification) { assistant.stop() }
}

@main struct Main {
    @MainActor static func main(){
        let app = NSApplication.shared
        let delegate = Delegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
