import Foundation

struct PairingInvitation: Decodable, Identifiable {
    var version: Int
    var serviceName: String
    var baseURL: String
    var code: String
    var expiresAt: String
    var id: String { baseURL + ":" + code }
    var expiry: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: expiresAt) ?? ISO8601DateFormatter().date(from: expiresAt)
    }
    func validate() throws {
        guard version == 1, (1...100).contains(serviceName.count),
              code.range(of: "^[A-Za-z0-9_.-]{16,300}$", options: .regularExpression) != nil,  // 托管邀请码含「账号编号.配对码」
              let expiry, expiry > Date() else { throw APIError(message: "扫码邀请无效或已过期，请重新生成。") }
        _ = try API.validateBaseURL(baseURL)
    }
    static func parse(_ value: String) throws -> PairingInvitation {
        guard value.utf8.count <= 4096, let parts = URLComponents(string: value), parts.scheme == "boji",
              parts.host == "connect", parts.path.isEmpty, parts.user == nil, parts.password == nil,
              parts.port == nil, parts.fragment == nil, parts.queryItems?.count == 1,
              let encoded = parts.queryItems?.first, encoded.name == "invite", let text = encoded.value,
              text.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else {
            throw APIError(message: "这不是波吉的扫码邀请，请使用电脑生成的配对二维码。")
        }
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let bytes = Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)),
              let invitation = try? JSONDecoder().decode(PairingInvitation.self, from: bytes) else {
            throw APIError(message: "扫码邀请格式不完整，请重新生成。")
        }
        try invitation.validate()
        return invitation
    }
}
