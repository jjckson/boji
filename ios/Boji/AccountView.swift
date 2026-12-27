import SwiftUI
import PhotosUI
import CryptoKit
import UIKit

struct AccountIdentity: Codable, Equatable {
    var accountID: String, displayName: String
    var email: String?, avatar: String?
}
struct AccountCapabilities: Decodable {
    var emailEnabled: Bool
    var humanVerificationRequired: Bool?
}
struct HumanChallenge: Decodable, Sendable {
    var challengeID: String, salt: String, difficulty: Int, expiresAt: String, signature: String
}
struct HumanCheckProof: Encodable, Sendable {
    var challengeID: String, nonce: Int, signature: String
}
struct EmailStart: Encodable {
    var email: String
    var humanCheck: HumanCheckProof?
}
struct EmailChallenge: Decodable { var challengeID: String, expiresAt: String, retryAfter: Int }
struct EmailVerify: Encodable { var challengeID: String, code: String, deviceName: String }
struct EmailSession: Decodable { var accountID: String, email: String, id: String, token: String }
struct AccountProfileBody: Encodable { var displayName: String; var avatar: String? }
struct DeleteAccountResponse: Decodable { var deleted: Bool; var accountID: String }

enum HumanCheckSolver {
    static func solve(salt: String, difficulty: Int) async throws -> Int {
        try await Task.detached(priority: .userInitiated) {
            let prefix = Array((salt + ":").utf8)
            let fullBytes = difficulty >> 3
            let rem = difficulty & 7
            let mask: UInt8 = rem > 0 ? UInt8((0xFF << (8 - rem)) & 0xFF) : 0
            var buffer = prefix
            buffer.reserveCapacity(prefix.count + 10)
            for nonce in 0...10_000_000 {
                if Task.isCancelled { throw CancellationError() }
                buffer.removeSubrange(prefix.count...)
                buffer.append(contentsOf: String(nonce).utf8)
                let digest = SHA256.hash(data: buffer)
                var ok = true
                var idx = 0
                for byte in digest {
                    if idx < fullBytes {
                        if byte != 0 { ok = false; break }
                    } else if rem > 0 && idx == fullBytes {
                        if (byte & mask) != 0 { ok = false }
                        break
                    } else {
                        break
                    }
                    idx += 1
                }
                if ok { return nonce }
            }
            throw APIError(message: "人机验证超时，请重试。")
        }.value
    }
}

struct AccountView: View {
    @Environment(AppStore.self) private var store
    @State private var name = ""
    @State private var avatar: String?
    @State private var photo: PhotosPickerItem?
    @State private var email = ""
    @State private var code = ""
    @State private var challenge: EmailChallenge?
    @State private var pendingSession: EmailSession?
    @State private var retryAt = Date.distantPast
    @State private var emailEnabled = false
    @State private var humanVerificationRequired = false
    @State private var humanState: HumanCheckState = .idle
    @State private var humanProof: HumanCheckProof?
    @State private var humanProofExpiresAt: Date?
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?
    @State private var saved = false
    @State private var confirmLogout = false
    @State private var confirmDeleteAccount = false
    @State private var confirmSwitchAccount = false
    @State private var retainedAccountConflict = false
    @State private var checkingCapabilities = false
    @State private var lastSubmittedCode: String?
    @FocusState private var editing: LoginField?
    private enum LoginField: Hashable { case email, code, name }
    private enum HumanCheckState: Equatable { case idle, verifying, verified, failed(String) }
    private var api: API { store.api ?? API(credentials: Credentials(baseURL: "https://getboji.com/phone", token: "", id: "")) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if store.isAccountLoggedIn {
                    PageHeading(eyebrow: "我的账户", title: "让每次进步，都属于你", subtitle: "训练资料与 Personal Agent，随账户同步。")
                    VStack(spacing: 18) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            VStack(spacing: 8) {
                                AccountAvatar(name: name, avatar: avatar, size: 84)
                                Text("更换头像").font(.caption).foregroundStyle(BojiStyle.graphite)
                            }
                        }.buttonStyle(.plain).accessibilityIdentifier("accountAvatar")
                        TextField("你的名字", text: $name).textContentType(.nickname)
                            .focused($editing, equals: .name)
                            .font(.title3.weight(.semibold)).multilineTextAlignment(.center).accessibilityIdentifier("accountName")
                        Button(saved ? "已保存" : "保存资料") { Task { await saveProfile() } }
                            .buttonStyle(BojiSecondaryButtonStyle()).disabled(busy || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("accountSave")
                    }.bojiCard()
                    VStack(alignment: .leading, spacing: 14) {
                        Label("已登录", systemImage: "checkmark.circle.fill").font(.headline)
                        Text(store.accountIdentity?.email ?? "").textSelection(.enabled)
                        Divider()
                        Text(store.syncLabel).font(.subheadline).foregroundStyle(BojiStyle.graphite)
                        NavigationLink("查看 Personal Agent") { ConnectOnboardingView() }.font(.subheadline.weight(.semibold))
                    }.bojiCard()
                    Button("退出登录") { confirmLogout = true }.buttonStyle(BojiSecondaryButtonStyle()).disabled(busy)
                        .accessibilityIdentifier("accountLogout")
                    VStack(alignment: .leading, spacing: 8) {
                        Button(role: .destructive) { confirmDeleteAccount = true } label: {
                            HStack(spacing: 6) {
                                if busy { ProgressView().scaleEffect(0.85) }
                                Text("删除账号")
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(BojiSecondaryButtonStyle()).disabled(busy)
                            .accessibilityIdentifier("accountDelete")
                        Text("删除账号会永久清除云端与本机的全部训练、饮食、体重记录、照片和 Agent 连接，无法恢复。")
                            .font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                } else if store.restoringAccount {
                    AccountRestoration()
                } else if challenge == nil {
                    emailPage
                } else {
                    codePage
                }
                ErrorNotice(message: error)
            }.padding(24).padding(.top, store.isAccountLoggedIn ? 0 : 32)
        }.scrollDismissesKeyboard(.interactively).pageCanvas()
            .navigationTitle(store.isAccountLoggedIn || store.restoringAccount ? "账户设置" : challenge == nil ? "邮箱登录" : "输入验证码")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(challenge != nil && !store.isAccountLoggedIn)
            .toolbar {
                if challenge != nil && !store.isAccountLoggedIn {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { changeEmail() } label: { Label("返回", systemImage: "chevron.left") }
                            .disabled(busy).accessibilityIdentifier("accountBackToEmail")
                    }
                }
            }
            .task { await load(); if !store.isAccountLoggedIn && !store.restoringAccount { editing = challenge == nil ? .email : .code } }
            .onChange(of: photo) { _, item in Task { await loadPhoto(item) } }
            .onChange(of: name) { _, _ in saved = false }
            .onChange(of: code) { _, value in
                let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                if digits != value { code = digits; return }
                if digits.count < 6 { lastSubmittedCode = nil; return }
                guard digits.count == 6, !busy, lastSubmittedCode != digits else { return }
                lastSubmittedCode = digits
                Task { await verify() }
            }
            .confirmationDialog("退出此账户？本机训练资料和 Agent 连接会保留。", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("确认退出", role: .destructive) { Task { await logout() } }
            }
            .alert("永久删除账号？", isPresented: $confirmDeleteAccount) {
                Button("取消", role: .cancel) {}
                Button("永久删除账号", role: .destructive) { Task { await deleteAccount() } }
                    .accessibilityIdentifier("confirmAccountDelete")
            } message: {
                Text("将删除波吉云端和本机账户记录、照片和授权，且无法恢复。Apple 健康、其他设备和外部助手已保存的副本需分别管理。")
            }
            .alert("切换邮箱账户？", isPresented: $confirmSwitchAccount) {
                Button("取消", role: .cancel) {}
                Button("清空旧缓存并登录", role: .destructive) { Task { await verify(replaceRetainedLocalData: true) } }
                    .accessibilityIdentifier("confirmSwitchAccount")
            } message: {
                Text("原账户资料已同步至云端。清空本机旧缓存后，将登录新邮箱并同步该账户的资料，原账户云端记录不受影响。")
            }
    }
    private var emailPage: some View {
        VStack(alignment: .leading, spacing: 28) {
            PageHeading(eyebrow: "第 1 步", title: "先认识一下你", subtitle: "用邮箱登录波吉。首次验证会自动注册，无需设置密码。")
            VStack(alignment: .leading, spacing: 10) {
                Text("邮箱地址").font(.bojiLabel).foregroundStyle(BojiStyle.graphite)
                TextField("你的邮箱", text: $email).focused($editing, equals: .email)
                    .keyboardType(.emailAddress).textContentType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.continue)
                    .padding(18).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
                    .disabled(busy).accessibilityIdentifier("accountEmail")
                    .onSubmit {
                        if canSend { Task { await sendCode() } }
                        else { editing = nil }
                    }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("验证登录后，训练、身体记录、饮食和相关照片会同步到波吉的托管服务。你可以在账户设置中删除账号。")
                    .font(.footnote).foregroundStyle(BojiStyle.graphite)
                Link("查看隐私政策", destination: URL(string: "https://getboji.com/zh/privacy/")!)
                    .font(.footnote.bold()).accessibilityIdentifier("loginPrivacyPolicy")
            }
            if humanVerificationRequired && emailEnabled {
                humanVerificationCard
            }
            Button { Task { await sendCode() } } label: {
                if busy || checkingCapabilities { ProgressView() } else { Text("获取验证码") }
            }.buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).disabled(!canSend)
                .accessibilityIdentifier("accountSendCode")
            if loaded && !emailEnabled {
                HStack(spacing: 10) {
                    Text("邮箱登录暂时不可用，请检查网络后重试。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                    Spacer()
                    Button("重新检查") { Task { await load() } }
                        .font(.footnote.weight(.semibold))
                        .disabled(checkingCapabilities || busy)
                        .accessibilityIdentifier("accountRetryCapabilities")
                }
            }
            Text(store.credentials == nil ? "本机训练记录会保留。登录后才能使用 Personal Agent。" : "验证邮箱后，现有记录和 Agent 连接仍会保留。")
                .font(.footnote).foregroundStyle(BojiStyle.graphite)
        }.accessibilityElement(children: .contain).accessibilityIdentifier("accountEmailPage")
    }
    private var codePage: some View {
        VStack(alignment: .leading, spacing: 28) {
            PageHeading(eyebrow: "第 2 步", title: "查看你的邮箱", subtitle: "验证码已发送至\n" + email.trimmingCharacters(in: .whitespacesAndNewlines))
            VStack(alignment: .leading, spacing: 12) {
                Text("六位验证码").font(.bojiLabel).foregroundStyle(BojiStyle.graphite)
                TextField("6 位验证码", text: $code).focused($editing, equals: .code)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode).font(.numeral(38))
                    .tracking(8).padding(18).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
                    .disabled(busy).accessibilityIdentifier("accountCode")
                Text(busy ? "正在验证…" : "输入完整六位后会自动验证。验证码十分钟内有效；如未收到，请检查垃圾邮件（发件人：login@getboji.com）。")
                    .font(.footnote).foregroundStyle(BojiStyle.graphite)
            }
            if busy { ProgressView().frame(maxWidth: .infinity).accessibilityIdentifier("accountVerifying") }
            if error != nil {
                Button { Task { await verify() } } label: { Text(pendingSession == nil ? "重新验证" : "继续登录") }
                    .buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).disabled(busy || code.count != 6)
                    .accessibilityIdentifier("accountVerify")
            }
            if retainedAccountConflict && pendingSession != nil && store.credentials == nil && store.pending.isEmpty && store.conflicts.isEmpty {
                Button("清空旧缓存并登录此邮箱") { confirmSwitchAccount = true }
                    .buttonStyle(BojiSecondaryButtonStyle()).disabled(busy)
                    .accessibilityIdentifier("accountSwitchWithClear")
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, Int(ceil(retryAt.timeIntervalSince(context.date))))
                Button(remaining > 0 ? "\(remaining) 秒后可重新发送" : "重新发送验证码") { Task { await sendCode() } }
                    .disabled(busy || remaining > 0).accessibilityIdentifier("accountResendCode")
            }.font(.subheadline)
            Button("更换邮箱") { changeEmail() }.font(.subheadline).disabled(busy)
                .accessibilityIdentifier("accountChangeEmail")
        }.accessibilityElement(children: .contain).accessibilityIdentifier("accountCodePage")
    }
    private var humanVerificationCard: some View {
        let verified = isHumanVerified
        let failedMessage: String? = {
            if case .failed(let msg) = humanState { return msg }
            return nil
        }()
        let borderColor: Color = verified ? BojiStyle.ink : (failedMessage != nil ? BojiStyle.danger : BojiStyle.line)
        return Button {
            guard !busy, humanState != .verifying, !verified else { return }
            Task { await runHumanVerification() }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    if verified {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(BojiStyle.ink)
                            .frame(width: 26, height: 26)
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(BojiStyle.signal)
                            .transition(.scale.combined(with: .opacity))
                    } else if humanState == .verifying {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(BojiStyle.line, lineWidth: 1.5)
                            .frame(width: 26, height: 26)
                        ProgressView().scaleEffect(0.75)
                    } else if failedMessage != nil {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(BojiStyle.danger, lineWidth: 1.5)
                            .frame(width: 26, height: 26)
                        Image(systemName: "exclamationmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(BojiStyle.danger)
                    } else {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(BojiStyle.ink.opacity(0.65), lineWidth: 1.75)
                            .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .frame(width: 26, height: 26)
                    }
                }
                .animation(BojiMotion.press, value: verified)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verified ? "已通过人机验证" : humanState == .verifying ? "正在进行安全验证…" : failedMessage != nil ? "验证失败，点击重试" : "点击进行人机验证")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BojiStyle.ink)
                    Text(verified ? "本次验证 5 分钟内有效" : humanState == .verifying ? "通常只需不到 1 秒" : failedMessage ?? "轻点一下即可通过，防止验证码被恶意刷取")
                        .font(.caption)
                        .foregroundStyle(failedMessage != nil ? BojiStyle.danger : BojiStyle.graphite)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                VStack(spacing: 2) {
                    Image(systemName: verified ? "checkmark.shield.fill" : "shield")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(verified ? BojiStyle.ink : BojiStyle.graphite)
                    Text("安全校验")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BojiStyle.graphite)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: 60)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: verified ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy || humanState == .verifying)
        .accessibilityIdentifier("accountHumanCheck")
        .accessibilityValue(verified ? "verified" : humanState == .verifying ? "verifying" : "idle")
    }

    private var isHumanVerified: Bool {
        guard humanState == .verified, humanProof != nil else { return false }
        if let exp = humanProofExpiresAt, exp <= Date() { return false }
        return true
    }

    private var isValidEmail: Bool {
        let value = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.contains(where: \.isWhitespace) else { return false }
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    private var canSend: Bool {
        !busy && !checkingCapabilities && emailEnabled && isValidEmail && (!humanVerificationRequired || isHumanVerified)
    }
    private func resetHumanVerification() {
        humanState = .idle; humanProof = nil; humanProofExpiresAt = nil
    }
    private func runHumanVerification() async {
        editing = nil
        error = nil
        humanState = .verifying
        humanProof = nil
        humanProofExpiresAt = nil
        let started = Date()
        do {
            let challenge = try await api.send("/v1/accounts/human-challenge", body: EmptyBody(), as: HumanChallenge.self)
            let nonce = try await HumanCheckSolver.solve(salt: challenge.salt, difficulty: challenge.difficulty)
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < 0.24 {
                try? await Task.sleep(for: .milliseconds(Int((0.24 - elapsed) * 1000)))
            }
            humanProof = HumanCheckProof(challengeID: challenge.challengeID, nonce: nonce, signature: challenge.signature)
            humanProofExpiresAt = Date().addingTimeInterval(280)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(BojiMotion.press) { humanState = .verified }
        } catch is CancellationError {
            humanState = .idle
        } catch {
            humanState = .failed(error.localizedDescription)
        }
    }
    private func changeEmail() {
        guard !busy else { return }
        challenge = nil; pendingSession = nil; retainedAccountConflict = false; code = ""; lastSubmittedCode = nil; error = nil; resetHumanVerification(); editing = .email
    }
    private func load() async {
        checkingCapabilities = true
        defer { checkingCapabilities = false; loaded = true }
        do {
            error = nil
            if store.credentials != nil {
                do {
                    try await store.loadAccountIdentity()
                } catch let apiError as APIError where apiError.status == 401 {
                    self.error = "当前登录状态已失效，请重新用邮箱验证码登录。"
                }
            }
            if !store.isAccountLoggedIn {
                let caps = try await api.get("/v1/accounts/capabilities", as: AccountCapabilities.self)
                emailEnabled = caps.emailEnabled
                humanVerificationRequired = caps.humanVerificationRequired ?? false
            }
            name = store.accountIdentity?.displayName ?? ""
            avatar = store.accountIdentity?.avatar
            if let boundEmail = store.accountIdentity?.email, email.isEmpty { email = boundEmail }
        } catch { self.error = "账户服务暂时不可用，请稍后重试。" }
    }
    private func saveProfile() async {
        editing = nil
        busy = true; defer { busy = false }
        do {
            _ = try await api.send("/v1/accounts/self", method: "PATCH", body: AccountProfileBody(displayName: name.trimmingCharacters(in: .whitespacesAndNewlines), avatar: avatar), as: OKResponse.self)
            try await store.loadAccountIdentity(); saved = true; error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func sendCode() async {
        guard !busy else { return }
        editing = nil
        busy = true; defer { busy = false }
        do {
            pendingSession = nil; retainedAccountConflict = false
            var proof: HumanCheckProof? = nil
            if humanVerificationRequired {
                if let current = humanProof, isHumanVerified {
                    proof = current
                } else if challenge != nil {
                    // 在验证码页主动点击「重新发送」时，自动完成一次新的人机挑战。
                    let fresh = try await api.send("/v1/accounts/human-challenge", body: EmptyBody(), as: HumanChallenge.self)
                    let nonce = try await HumanCheckSolver.solve(salt: fresh.salt, difficulty: fresh.difficulty)
                    proof = HumanCheckProof(challengeID: fresh.challengeID, nonce: nonce, signature: fresh.signature)
                } else {
                    resetHumanVerification()
                    self.error = "人机验证已过期，请重新点击验证。"
                    return
                }
            }
            challenge = try await api.send(
                "/v1/accounts/email/start",
                body: EmailStart(email: email.trimmingCharacters(in: .whitespacesAndNewlines), humanCheck: proof),
                as: EmailChallenge.self
            )
            resetHumanVerification()
            retryAt = Date().addingTimeInterval(TimeInterval(challenge!.retryAfter)); code = ""; lastSubmittedCode = nil; error = nil; editing = .code
        } catch let apiError as APIError {
            if apiError.code == "human_check_required" || apiError.code == "human_check_failed" {
                resetHumanVerification()
            }
            self.error = apiError.localizedDescription
        } catch { self.error = error.localizedDescription }
    }
    private func verify(replaceRetainedLocalData: Bool = false) async {
        guard !busy, let challenge, code.count == 6 else { return }
        editing = nil
        busy = true; defer { busy = false }
        do {
            if pendingSession == nil {
                pendingSession = try await api.send("/v1/accounts/email/verify", body: EmailVerify(challengeID: challenge.challengeID, code: code, deviceName: "我的 iPhone"), as: EmailSession.self)
            }
            guard let result = pendingSession else { return }
            try await store.adoptEmailSession(result, baseURL: api.credentials.baseURL, replaceRetainedLocalData: replaceRetainedLocalData)
            self.challenge = nil; pendingSession = nil; retainedAccountConflict = false; code = ""; error = nil
            await load()
        } catch let apiError as APIError {
            retainedAccountConflict = apiError.code == "retained_account_conflict"
            self.error = apiError.localizedDescription
        } catch { self.error = error.localizedDescription }
    }
    private func logout() async {
        busy = true; defer { busy = false }
        do { try await store.logoutAccount(); challenge = nil; email = ""; error = nil; await load() }
        catch { self.error = error.localizedDescription }
    }
    private func deleteAccount() async {
        busy = true; defer { busy = false }
        do {
            try await store.deleteAccount()
            name = ""; avatar = nil; email = ""; code = ""; challenge = nil; pendingSession = nil; saved = false; error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            avatar = try await avatarDataURL(from: item)
            saved = false
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

func avatarDataURL(from item: PhotosPickerItem) async throws -> String {
    guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
        throw APIError(message: "这张图片无法读取。")
    }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let side: CGFloat = 256
    let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
        let scale = max(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
    }
    guard let jpeg = thumbnail.jpegData(compressionQuality: 0.65), jpeg.count < 74_000 else {
        throw APIError(message: "头像过大，请选择另一张图片。")
    }
    return "data:image/jpeg;base64," + jpeg.base64EncodedString()
}

enum BojiAvatarImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let store = NSCache<NSString, UIImage>()
        store.countLimit = 64
        store.totalCostLimit = 8 * 1024 * 1024
        return store
    }()

    static func image(for avatar: String?) -> UIImage? {
        guard let avatar, avatar.hasPrefix("data:image/jpeg;base64,") else { return nil }
        let key = avatar as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = Data(base64Encoded: String(avatar.dropFirst(23))),
              let decoded = UIImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key, cost: data.count)
        return decoded
    }
}

struct AccountAvatar: View {
    var name: String, avatar: String?, size: CGFloat
    private var image: UIImage? { BojiAvatarImageCache.image(for: avatar) }
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Text(name.isEmpty ? "波" : String(name.prefix(1))).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(BojiStyle.chalk).frame(maxWidth: .infinity, maxHeight: .infinity).background(BojiStyle.ink) }
        }.frame(width: size, height: size).clipShape(Circle()).accessibilityLabel("账户头像")
    }
}

struct AccountRestoration: View {
    @Environment(AppStore.self) private var store
    var body: some View {
        VStack(spacing: 12) {
            if let email = store.accountIdentity?.email { Text(email).font(.headline) }
            if store.identityUnavailable {
                Text("暂时无法验证账户，训练记录保留在本机。").font(.subheadline)
                Button("重新连接") { Task { try? await store.loadAccountIdentity() } }
            } else {
                ProgressView("正在恢复登录")
            }
        }.frame(maxWidth: .infinity).padding()
    }
}

extension AppStore {
    func loadAccountIdentity() async throws {
        guard let current = credentials, current.loginAccountID != "" else { return }
        if let request = identityRequest { return try await request.value }
        identityUnavailable = false
        // Share the request across launch, sync and navigation. Leaving a tab must not cancel restoration.
        let request = Task { @MainActor in
            defer { if credentials?.token == current.token { identityRequest = nil } }
            do {
                let api = API(credentials: current)
                let identity: AccountIdentity
                do {
                    identity = try await api.get("/v1/accounts/self", as: AccountIdentity.self)
                } catch let error as URLError where [.networkConnectionLost, .timedOut, .cannotConnectToHost].contains(error.code) {
                    try await Task.sleep(for: .milliseconds(450))
                    identity = try await api.get("/v1/accounts/self", as: AccountIdentity.self)
                }
                try Task.checkCancellation()
                try acceptIdentity(identity, for: current)
            } catch {
                guard credentials?.token == current.token else { throw CancellationError() }
                if (error as? APIError)?.status == 401 {
                    disconnect()
                } else {
                    identityUnavailable = true
                }
                throw error
            }
        }
        identityRequest = request
        try await request.value
    }

    private func acceptIdentity(_ identity: AccountIdentity, for current: Credentials) throws {
        guard credentials?.id == current.id, credentials?.token == current.token,
              credentials?.baseURL == current.baseURL else { return }
        guard !(identity.email?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) else {
            verifiedOwner = nil
            if current.loginAccountID != nil { disconnect() }
            return
        }
        let retained = UserDefaults.standard.string(forKey: "bojiRetainedAccountID")
        guard current.permitsLogin(identity.accountID, retained: retained) else {
            disconnect()
            throw APIError(message: "当前账号与本机资料不一致，未上传任何记录。请登录原账号。")
        }
        verifiedOwner = identity.accountID
        guard accountIdentity != identity || UserDefaults.standard.string(forKey: "bojiRetainedAccountID") == nil else { return }
        accountIdentity = identity
        UserDefaults.standard.set(try JSONEncoder().encode(identity), forKey: "bojiAccountIdentity")
        UserDefaults.standard.set(identity.accountID, forKey: "bojiRetainedAccountID")
    }
    func adoptEmailSession(_ session: EmailSession, baseURL: String, replaceRetainedLocalData: Bool = false) async throws {
        let retained = UserDefaults.standard.string(forKey: "bojiRetainedAccountID")
        if let retained, retained != session.accountID {
            if replaceRetainedLocalData {
                guard credentials == nil, pending.isEmpty, conflicts.isEmpty else {
                    throw APIError(message: "本机仍有未同步的修改，请先登录原账户同步后再切换。")
                }
                clearLocalData()
                accountIdentity = nil
                UserDefaults.standard.removeObject(forKey: "bojiAccountIdentity")
                UserDefaults.standard.removeObject(forKey: "bojiRetainedAccountID")
                UserDefaults.standard.removeObject(forKey: "bojiLastOpenedWorkout")
            } else {
                throw APIError(message: "本机仍保留另一账户的资料，请登录原账户。未切换账户，也未上传资料。", code: "retained_account_conflict")
            }
        }
        let next = Credentials(baseURL: baseURL, token: session.token, id: session.id, loginAccountID: session.accountID)
        for _ in 0..<200 {
            if !syncBusy { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await adopt(next)
        try await loadAccountIdentity()
    }
    func logoutAccount() async throws {
        guard let api, accountIdentity?.email != nil else { return }
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        for _ in 0..<300 {
            if !syncBusy { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard credentials?.token == api.credentials.token else { return }
        guard !syncBusy else { throw APIError(message: "正在同步，请稍后退出。") }
        if !pending.isEmpty || attachments.contains(where: { !$0.uploaded }) {
            retryFailedUploads()
            await syncRecords()
        }
        guard credentials?.token == api.credentials.token else { return }
        guard pending.isEmpty, conflicts.isEmpty, !attachments.contains(where: { !$0.uploaded }) else {
            throw APIError(message: "请先同步本机修改并处理冲突，再退出登录。")
        }
        _ = try await api.send("/v1/accounts/logout", body: EmptyBody(), as: OKResponse.self)
        guard credentials?.token == api.credentials.token else { return }
        disconnect() // Keep local records and retained account ownership. Agent grants remain untouched.
    }
    func deleteAccount() async throws {
        guard let api, accountIdentity?.email != nil else { return }
        guard !syncBusy else { throw APIError(message: "正在同步，请稍后再试。") }
        let data = try await api.raw("/v1/accounts/self", method: "DELETE")
        let result = try JSONDecoder().decode(DeleteAccountResponse.self, from: data)
        guard result.deleted else { throw APIError(message: "未能完成账号删除，请稍后重试。") }
        // Remove the per-client inbox file before disconnect unbinds its URL.
        clearLocalData()
        disconnect()
        accountIdentity = nil
        UserDefaults.standard.removeObject(forKey: "bojiAccountIdentity")
        UserDefaults.standard.removeObject(forKey: "bojiRetainedAccountID")
        UserDefaults.standard.removeObject(forKey: "bojiLastOpenedWorkout")
    }
}
