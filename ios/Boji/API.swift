import Foundation
import Security
import CryptoKit

struct Credentials: Codable {
    var baseURL: String, token: String, id: String
}
enum AppKeychain {
    static let service = "com.jakksey.boji.fitness"
    static func read() -> Credentials? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                               kSecAttrAccount as String: "owner", kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }
    static func save(_ value: Credentials) throws {
        let data = try JSONEncoder().encode(value)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                               kSecAttrAccount as String: "owner"]
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let update = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            let status = SecItemAdd(q.merging(attributes) { _, new in new } as CFDictionary, nil)
            guard status == errSecSuccess else { throw APIError(message: "无法保存连接凭据。") }
        } else if update != errSecSuccess { throw APIError(message: "无法更新连接凭据。") }
    }
    static func remove() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: "owner"] as CFDictionary)
    }
}
struct APIError: Error, LocalizedError {
    var message: String
    var code: String? = nil
    var status: Int? = nil
    var latest: RecordEnvelope? = nil
    var errorDescription: String? { message }
}
struct ErrorBody: Decodable {
    var message: String, code: String?
    var details: JSONValue?
    enum CodingKeys: String, CodingKey { case message, code = "error", details }
}
struct SaveBody: Encodable {
    var id: String, kind: String, data: JSONValue, expectedVersion: Int, requestID: String
}
struct MutationBody: Encodable { var expectedVersion: Int, requestID: String }
struct PairBody: Encodable { var code: String; var nonce: String; var deviceKind = "phone" }
struct PairResponse: Decodable { var token: String, id: String }
struct SyncResponse: Decodable { var records: [RecordEnvelope], cursor: Int, hasMore: Bool }
struct WorkspaceUpdate: Decodable, Equatable {
    var recordsCursor: Int, tasksCursor: Int, agentPaused: Bool
    var approvalsPending: Int?
    var proposalsPending: Int?
    var collaborationCursor: Int?
}
struct WorkoutProposal: Codable, Identifiable, Equatable {
    var id: String
    var recordID: String
    var baseVersion: Int
    var data: JSONValue
    var summary: String
    var actorID: String
    var actorName: String
    var taskID: String?
    var status: String
    var createdAt: String
    var resolvedAt: String?
    var decodedWorkout: Workout? {
        guard let bytes = try? JSONEncoder().encode(data) else { return nil }
        return try? JSONDecoder().decode(Workout.self, from: bytes)
    }
}
struct WorkoutProposalsResponse: Decodable { var proposals: [WorkoutProposal] }
struct ResolveWorkoutProposalBody: Encodable {
    var decision: String
    var expectedVersion: Int?
    var requestID: String?
    var mergedData: JSONValue?
}
struct ResolveWorkoutProposalResponse: Decodable {
    var proposal: WorkoutProposal
    var record: RecordEnvelope?
}
struct TasksResponse: Decodable { var tasks: [AgentTask] }
struct ChangesResponse: Decodable { var changes: [Change] }
struct EventsResponse: Decodable { var events: [TaskEvent] }
struct NewTaskBody: Encodable {
    var prompt: String, contextIDs: [String], requestID = newID(), timeZone = TimeZone.current.identifier
    var purpose: String = "general", attachmentIDs: [String] = []
    var intent: String?, modelTier: String?, focus: TrainingSetFocus?
    var conversationID: String?
}
struct FollowupBody: Encodable { var prompt: String, requestID = newID(), modelTier: String? }
struct PauseBody: Encodable { var agentPaused: Bool }
struct UndoBody: Encodable { var changeIDs: [String], requestID = newID() }
struct EmptyBody: Encodable {}
struct EmptyResponse: Decodable {}
struct PhoneRegistration: Decodable { var deviceID: String; var newlyRegistered: Bool; var receiptProtocol: Int }
struct PhoneReceiptItem: Encodable { var recordID: String; var version: Int }
struct PhoneReceiptBody: Encodable { var receipts: [PhoneReceiptItem] }
struct PhoneReceiptResponse: Decodable { var accepted: Int }

enum PairingRetry {
    // Persist only a hash of the invitation and a random nonce; not its code or bearer token.
    static func key(baseURL: String, code: String) -> String {
        "bojiPairAttempt." + SHA256.hash(data: Data((baseURL + "\n" + code).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func nonce(for key: String) -> String {
        if let nonce = UserDefaults.standard.string(forKey: key) { return nonce }
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        UserDefaults.standard.set(nonce, forKey: key)
        return nonce
    }
}

struct API {
    var credentials: Credentials
    private func url(_ path: String) throws -> URL {
        guard let url = URL(string: credentials.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw APIError(message: "服务器地址无效。")
        }
        return url
    }
    static func validateBaseURL(_ text: String) throws -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let components = URLComponents(string: clean), let host = components.host, components.user == nil,
              components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty, let scheme = components.scheme else {
            throw APIError(message: "请输入服务器地址，例如 https://boji.example.com。")
        }
        if scheme != "https" {
            #if DEBUG
            guard scheme == "http", host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local") else {
                throw APIError(message: "本地验证使用 .local 地址，在线服务器需要 HTTPS。")
            }
            #else
            throw APIError(message: "在线服务器需要 HTTPS。")
            #endif
        }
        return clean
    }
    func raw(_ path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json") async throws -> Data {
        var request = URLRequest(url: try url(path))
        request.httpMethod = method; request.httpBody = body; request.timeoutInterval = 20
        request.setValue("Bearer " + credentials.token, forHTTPHeaderField: "Authorization")
        // 没有请求体时不带 Content-Type：服务端会拒绝声明为 JSON 却为空的请求（例如 DELETE）。
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch {
            #if DEBUG
            let diagnostic = error as NSError
            print("波吉网络错误：\(diagnostic.domain) \(diagnostic.code)，\(diagnostic.localizedDescription)")
            #endif
            throw error
        }
        guard let response = response as? HTTPURLResponse else { throw APIError(message: "服务器没有返回有效结果。") }
        guard (200..<300).contains(response.statusCode) else {
            let error = try? JSONDecoder().decode(ErrorBody.self, from: data)
            var latest: RecordEnvelope?
            if case .object(let details) = error?.details {
                latest = details["latest"]?.decoded(RecordEnvelope.self)
            }
            throw APIError(message: error?.message ?? "连接失败，请稍后重试。", code: error?.code, status: response.statusCode, latest: latest)
        }
        return data
    }
    func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T { try JSONDecoder().decode(T.self, from: await raw(path)) }
    func updates() async throws -> URLSession.AsyncBytes {
        var request = URLRequest(url: try url("/v1/updates"))
        request.timeoutInterval = 40
        request.setValue("Bearer " + credentials.token, forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw APIError(message: "实时连接暂不可用。")
        }
        return bytes
    }
    func send<B: Encodable, T: Decodable>(_ path: String, method: String = "POST", body: B, as: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: await raw(path, method: method, body: JSONEncoder().encode(body)))
    }
    static func pair(baseURL: String, code: String) async throws -> Credentials {
        let base = try validateBaseURL(baseURL)
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = PairingRetry.key(baseURL: base, code: cleanCode)
        let response = try await API(credentials: Credentials(baseURL: base, token: "", id: ""))
            .send("/v1/pair", body: PairBody(code: cleanCode, nonce: PairingRetry.nonce(for: key)), as: PairResponse.self)
        let credentials = Credentials(baseURL: base, token: response.token, id: response.id)
        try AppKeychain.save(credentials)
        UserDefaults.standard.removeObject(forKey: key)
        return credentials
    }
}
