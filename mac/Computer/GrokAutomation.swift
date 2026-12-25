import Cocoa
import ApplicationServices

/// Only navigates the Grok desktop app. Approval, send and credential transfer
/// remain user actions. Reopen by the generated name after a slow OAuth callback.
@MainActor final class GrokAutomation {
    enum Failure: Error { case input, permission, window, ambiguous, unavailable, busy, notEmpty, rejected }
    let connector: String
    let root: AXUIElement
    private let app: NSRunningApplication
    private var elements = [AXUIElement]()
    private let buttons = ["AXButton","AXLink","AXMenuItem","AXPopUpButton"]

    init(suffix: String) throws {
        guard suffix.range(of:"^[0-9a-f]{8}$",options:.regularExpression) != nil else { throw Failure.input }
        guard AXIsProcessTrusted() else { throw Failure.permission }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:"com.anysphere.sand")
        guard apps.count == 1, let app = apps.first else { throw Failure.window }
        self.app = app
        connector = "波吉 " + suffix
        root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
    }
    private func attr(_ item: AXUIElement,_ key: String) -> AnyObject? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(item,key as CFString,&value)
        return value
    }
    private func text(_ item: AXUIElement,_ key: String) -> String { attr(item,key) as? String ?? "" }
    private func label(_ item: AXUIElement) -> String {
        let d = text(item,"AXDescription")
        return d.isEmpty ? text(item,"AXTitle") : d
    }
    private func capture() throws {
        guard !app.isTerminated, let windows = (attr(root,"AXWindows") as? [AXUIElement])?.filter({ !(attr($0,"AXChildren") as? [AXUIElement] ?? []).isEmpty }),
              windows.count == 1, let win = windows.first else { throw Failure.window }
        var stack = [win]
        elements = []
        while let item = stack.popLast() {
            guard elements.count < 4000 else { throw Failure.ambiguous }
            elements.append(item)
            stack += attr(item,"AXChildren") as? [AXUIElement] ?? []
        }
    }
    private func matches(_ name: String) -> [AXUIElement] {
        elements.filter {
            guard buttons.contains(text($0,"AXRole")) else { return false }
            let title = label($0)
            return title == name || (name == "Grok Bot, 主 Bot" && title == name + ", 未读动态")
        }
    }
    private func waitFor(_ name: String, _ seconds: Int = 12) async throws -> AXUIElement {
        let end = ContinuousClock.now.advanced(by:.seconds(seconds))
        repeat {
            try await Task.sleep(for:.milliseconds(seconds > 30 ? 800 : 250))
            do { try capture() } catch Failure.window { continue }
            let candidates = matches(name)
            guard candidates.count <= 1 else { throw Failure.ambiguous }
            if let item = candidates.first, attr(item,"AXEnabled") as? Bool != false { return item }
        } while ContinuousClock.now < end
        throw Failure.unavailable
    }
    private func press(_ item: AXUIElement) throws {
        guard AXUIElementPerformAction(item,"AXPress" as CFString) == .success else { throw Failure.rejected }
    }
    private func fill(_ item: AXUIElement, _ value: String) async throws {
        let original = text(item,"AXValue").trimmingCharacters(in:.whitespacesAndNewlines)
        guard original.isEmpty || original==value else { throw Failure.notEmpty }
        AXUIElementSetAttributeValue(item,"AXFocused" as CFString,kCFBooleanTrue)
        guard AXUIElementSetAttributeValue(item,"AXValue" as CFString,value as CFString) == .success else { throw Failure.rejected }
        try await Task.sleep(for:.milliseconds(220))
        guard text(item,"AXValue").trimmingCharacters(in:.whitespacesAndNewlines)==value else { throw Failure.rejected }
    }
    func install(invitation: String, step: (String)->Void) async throws {
        guard invitation.range(of:#"^https://getboji\.com/boji/i/[a-zA-Z0-9._-]+/mcp$"#,options:.regularExpression) != nil,
              !invitation.contains(where: { $0.isWhitespace }) else { throw Failure.input }
        app.activate(options:[])
        let open = try await waitFor("连接应用")
        guard matches("Grok Bot, 主 Bot").count == 1 else { throw Failure.busy }
        try press(open)
        step("apps")
        try press(await waitFor("添加自定义连接器"))
        step("form")
        try await Task.sleep(for:.milliseconds(550))
        try capture()
        for (name,value) in [("名称",connector),("服务器 URL",invitation)] {
            let fields = elements.filter { text($0,"AXRole")=="AXTextField" && label($0)==name }
            guard fields.count==1 else { throw Failure.ambiguous }
            try await fill(fields[0],value)
        }
        try press(await waitFor("添加插件"))
        step("submitted")
        try press(await waitFor("打开 "+connector,30))
        step("detail")
        let button = try await waitFor("连接")
        guard matches("返回").count==1, elements.contains(where:{
            text($0,"AXRole")=="AXStaticText" && text($0,"AXValue")==connector
        }) else { throw Failure.ambiguous }
        try press(button)
        step("oauth")
    }
    func draft(routine: String) throws -> String {
        guard routine.range(of:"^波吉 [0-9a-f]{8}$",options:.regularExpression) != nil else { throw Failure.input }
        return "请在当前主 Bot 新建并启用一个 Webhook 例行任务，精确命名为「"+routine+"」。仅使用新连接器「"+connector+"」的 boji_pickup 和 boji_reply，禁止使用其他连接。仅处理 boji.request.queued 事件，将正文里的 requestID 和 revision 传给 boji_pickup。若 running，用返回的 taskID 和 baseVersion 调用 boji_reply，summary 按 question 回答。验证时若要求 deliveryID，回复 PONG 空格加 Webhook 正文中的 deliveryID 原文。若给出指定校验文本，原样回复它。空或失效停止。不演练，不改其他任务，不输出网址或凭据。"
    }
    func prepare(routine: String) async throws {
        let message = try draft(routine:routine)
        app.activate(options:[])
        try await Task.sleep(for:.milliseconds(600))
        try capture()
        for _ in 0..<3 {
            if matches("关闭对话框").isEmpty { break }
            if matches("Grok Bot, 主 Bot").count==1 && matches("关闭对话框").isEmpty { break }
            guard matches("关闭对话框").count==1,
                  matches("打开 "+connector).count==1 || elements.contains(where:{text($0,"AXRole")=="AXStaticText" && text($0,"AXValue")==connector}) else { throw Failure.busy }
            let back = matches("返回")
            try press(back.count==1 ? back[0] : matches("关闭对话框")[0])
            try await Task.sleep(for:.milliseconds(700))
            try capture()
        }
        // Closing the OAuth panel can leave only the Electron utility window.
        // Re-activate the app so the main chat's accessibility tree is restored.
        app.activate(options:[])
        AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        do { _ = try await waitFor("Grok Bot, 主 Bot",4) }
        catch Failure.unavailable {
            // Reopening is safe here: no draft has been inserted or sent.
            guard matches("关闭对话框").isEmpty, let url = app.bundleURL else { throw Failure.busy }
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = false
            _ = try await NSWorkspace.shared.openApplication(at:url,configuration:config)
            _ = try await waitFor("Grok Bot, 主 Bot",12)
        }
        guard matches("Grok Bot, 主 Bot").count==1, matches("关闭对话框").isEmpty,
              matches("打开例行任务 "+routine).isEmpty else { throw Failure.busy }
        let inputs = elements.filter { text($0,"AXRole")=="AXTextArea" }
        guard inputs.count==1 else { throw Failure.ambiguous }
        try await fill(inputs[0],message)
    }
    func reveal(routine: String) async throws -> GrokTarget {
        _ = try draft(routine:routine)
        _ = try await waitFor("打开例行任务 "+routine,110)
        // While the Bot is finishing its message the sidebar accessibility label changes.
        _ = try await waitFor("Grok Bot, 主 Bot",25)
        let task = try await waitFor("打开例行任务 "+routine)
        guard matches("Grok Bot, 主 Bot").count==1 else { throw Failure.busy }
        try press(task)
        _ = try await waitFor("复制 Authorization 标头")
        return try await GrokTarget.visible(routine)
    }
}

// UI-independent coordinator. The phone must return the exact grant issued
// for this invitation and device. A stale grant must not start a routine.
extension GrokHandoff {
    @MainActor func setUpGrok(invitation: String,
                              awaitPhoneApproval: () async throws -> String,
                              awaitUserPaste: () async throws -> String,
                              progress: (String)->Void) async throws {
        let suffix = String(UUID().uuidString.lowercased().prefix(8))
        let desktop = try GrokAutomation(suffix:suffix)
        try await desktop.install(invitation:invitation,step:progress)
        let authorizedID = try await awaitPhoneApproval()
        let grant = try await pending()
        guard grant.id == authorizedID, grant.state == "ready",
              let routine = grant.routine else { throw GrokSetupError.mismatch }
        try await desktop.prepare(routine:routine)
        progress("awaitingSend")
        let target = try await desktop.reveal(routine:routine)
        progress("awaitingPaste")
        let pasted = try await awaitUserPaste()
        try Task.checkCancellation()
        try await connect(grant,pasted:pasted,expectedURL:target.url,progress:progress)
    }
}
