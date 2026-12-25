import Cocoa
import ApplicationServices

/// Invoked only by an explicit setup action. No clipboard polling or Accessibility permission prompt.
enum GrokSetupError: Error { case accessibility, routine, header, service, mismatch, expired }
struct GrokTarget {
    let routine: String
    let url: String

    init(routine: String, url: String) throws {
        guard !routine.isEmpty, url.count <= 2000,
              url.range(of: #"^https://api2\.cursor\.sh/[A-Za-z0-9/_-]+$"#,options:.regularExpression) != nil,
              !url.contains(where: { $0.isWhitespace }) else { throw GrokSetupError.routine }
        self.routine = routine
        self.url = url
    }
    func submission(id: String, pasted: String) throws -> Data {
        let value = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count <= 2000,
              value.range(of: #"(?i)^(?:Authorization:[ \t]*)?Bearer[ \t]+[!-9;-~]{8,}$"#,options:.regularExpression) != nil
        else { throw GrokSetupError.header }
        return try JSONEncoder().encode(["id":id, "url":url, "authorization":value])
    }

    @MainActor static func visible(_ routine: String) async throws -> Self {
        guard AXIsProcessTrusted() else { throw GrokSetupError.accessibility }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:"com.anysphere.sand")
        guard apps.count == 1, let app = apps.first, !app.isHidden else { throw GrokSetupError.routine }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Electron exposes the web subtree on demand for assistive clients.
        AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        try await Task.sleep(for:.milliseconds(450))
        func attr(_ e: AXUIElement, _ k: String) -> AnyObject? {
            var v: CFTypeRef?
            AXUIElementCopyAttributeValue(e,k as CFString,&v)
            return v
        }
        guard let windows = (attr(root,kAXWindowsAttribute) as? [AXUIElement])?.filter({ !(attr($0,kAXChildrenAttribute) as? [AXUIElement] ?? []).isEmpty }), windows.count == 1,
              let window = windows.first, attr(window,kAXMinimizedAttribute) as? Bool != true else { throw GrokSetupError.routine }
        var nodes = [window], matches = 0, fields = [String](), copyButtons = 0
        while let item = nodes.popLast() {
            matches += 1
            guard matches < 3000 else { throw GrokSetupError.routine }
            let role = attr(item,kAXRoleAttribute) as? String
            if role == kAXButtonRole || role == kAXTextFieldRole {
                let description = attr(item,kAXDescriptionAttribute) as? String ?? ""
                let label = description.isEmpty ? attr(item,kAXTitleAttribute) as? String : description
                if role == kAXButtonRole && label == "复制 Authorization 标头" { copyButtons += 1 }
                if role == kAXTextFieldRole && label == "Webhook URL",
                   let url = attr(item,kAXValueAttribute) as? String {
                    // Match the title inside the same modal. A sidebar entry for
                    // another routine must not count as evidence.
                    var node = item
                    for _ in 0..<12 {
                        guard let parent = attr(node,kAXParentAttribute),CFGetTypeID(parent)==AXUIElementGetTypeID() else { break }
                        node = parent as! AXUIElement
                        if attr(node,kAXRoleAttribute) as? String == kAXWindowRole { break }
                        var local = [node], visited = 0, found = false
                        while let child = local.popLast(), visited < 300 {
                            visited += 1
                            if attr(child,kAXRoleAttribute) as? String == kAXStaticTextRole,
                               attr(child,kAXValueAttribute) as? String == routine { found = true; break }
                            local += attr(child,kAXChildrenAttribute) as? [AXUIElement] ?? []
                        }
                        if found { fields.append(url); break }
                    }
                }
            }
            nodes += attr(item,kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard fields.count == 1, copyButtons == 1 else { throw GrokSetupError.routine }
        return try Self(routine:routine,url:fields[0])
    }
}

private final class NoGrokRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,task: URLSessionTask,willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// This transport accepts a computer token only. It never needs the phone login.
struct GrokHandoff {
    struct Receipt: Decodable { let id: String; let state: String; let routine: String? }
    private let token: String
    private let endpoint = URL(string:"https://getboji.com/phone/v1/computers/grok-handoff")!
    init(deviceToken: String) { token = deviceToken }

    private func request(_ body: Data? = nil) async throws -> Receipt {
        var req = URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.httpBody = body
        req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        if body != nil { req.setValue("application/json",forHTTPHeaderField:"Content-Type") }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration:config,delegate:NoGrokRedirect(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (data,response) = try await session.data(for:req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw GrokSetupError.service }
        return try JSONDecoder().decode(Receipt.self,from:data)
    }
    func pending() async throws -> Receipt { try await request() }

    func connect(_ grant: Receipt, pasted: String, expectedURL: String? = nil, progress: (String)->Void) async throws {
        guard grant.state == "ready", let routine = grant.routine else { throw GrokSetupError.mismatch }
        let target = try await GrokTarget.visible(routine)
        if let expectedURL, expectedURL != target.url { throw GrokSetupError.mismatch }
        let body = try target.submission(id:grant.id,pasted:pasted)
        let first: Receipt
        do { first = try await request(body) }
        catch is URLError {
            // A lost response may follow a successful registration. Replaying
            // the same grant must never create another hook or a second probe.
            try await Task.sleep(for:.seconds(2))
            first = try await request(body)
        }
        try await verify(first, expected:grant.id, progress:progress)
    }
    func verify(_ first: Receipt, expected: String, progress: (String)->Void) async throws {
        var current = first
        let deadline = ContinuousClock.now.advanced(by:.seconds(185))
        while ContinuousClock.now < deadline {
            guard current.id == expected else { throw GrokSetupError.mismatch }
            progress(current.state)
            switch current.state {
            case "verified": return
            case "dispatched","queued","claimed":
                try await Task.sleep(for:.seconds(2))
                do { current = try await request() }
                catch is URLError { try Task.checkCancellation() }
            default: throw GrokSetupError.mismatch
            }
        }
        throw GrokSetupError.expired
    }
}
