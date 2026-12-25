"""Check the actual offline data model, conversion and session checks, without a network or device."""
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1] / "ios/Boji"
def source(name):
    return (root / f"{name}.swift").read_text()
def between(name, start, end):
    text = source(name)
    return text[text.index(start):text.index(end, text.index(start))]
code = source("Domain").split("enum JSONValue:")[0]
code += between("API", "struct Credentials:", "enum AppKeychain")
code += between("AccountView", "struct AccountIdentity:", "struct AccountCapabilities")
code += between("Editors", "struct PreferenceText {", "struct PreferenceTagEditor:")
code += source("LocalBasics").split("@MainActor extension AppStore")[0]
code += r'''
struct APIError: Error { let message: String; var status: Int? = nil }
struct Profile { var goal = "" }
struct BodyMeasurement { let weightKg: Double; let source: String }
struct Record { var payload: Data? }
struct FakeContext {
    var fail = false
    func save() throws { if fail { throw APIError(message: "synthetic save failure") } }
    func rollback() {}
}
@MainActor struct API {
    static var identity = AccountIdentity(accountID: "A", displayName: "sample", email: "sample@example.invalid")
    static var lookups = 0
    let credentials: Credentials
    func get(_ path: String, as type: AccountIdentity.Type) async throws -> AccountIdentity {
        precondition(path == "/v1/accounts/self")
        Self.lookups += 1
        return Self.identity
    }
}
@MainActor final class AppStore {
    var profile = Profile(), weights = [Double](), context = FakeContext()
    var credentials: Credentials? { didSet { verifiedOwner = nil } }
    var accountIdentity: AccountIdentity?
    var verifiedOwner: String?
    var sent = 0
    func stageRecord(_ p: Profile) throws { profile = p }
    func stageRecord(_ b: BodyMeasurement) throws { weights.append(b.weightKg) }
    func reload() {}
    func record(_ id: String) -> Record? { nil }
    func sync() async throws {
        let pairingBusy = false
'''
code += between("AppStore", "        guard let current = credentials, current.loginAccountID", "        if syncBusy { syncAgain")
code += between("AppStore", "            if !isAccountLoggedIn { try await loadAccountIdentity()", "            if receiptClientID !=")
code += '''
        _ = api
        sent += 1
    }
'''
code += between("AppStore", "    var isAccountLoggedIn:", "    var conflicts:")
code += between("AccountView", "    func loadAccountIdentity()", "    func adoptEmailSession")
code += r'''
}
@main struct Check {
    @MainActor static func main() async throws {
        let store = AppStore()
        store.accountIdentity = API.identity
        let pairing = Credentials(baseURL:"local", token:"synthetic", id:"1", loginAccountID:"")
        try await store.sync()
        store.credentials = pairing
        try await store.sync()
        precondition(API.lookups == 0 && store.sent == 0 && store.api == nil)
        let legacy = Credentials(baseURL:"local", token:"synthetic", id:"1")
        precondition(!legacy.permitsLogin("A", retained:nil))
        precondition(legacy.permitsLogin("A", retained:"A"))
        precondition(!legacy.permitsLogin("B", retained:"A"))
        var draft = BasicsDraft()
        draft.unit = .kg
        draft.tags = ["增肌", "提高力量"]
        draft.note = "test"
        draft.weight = "80"
        draft.cm = "180"
        draft.local.gender = "其他"
        draft.local.birthday = DateComponents(year: 1994, month: 7, day: 5)
        for _ in 0..<12 {
            try draft.setFeet(true)
            try draft.setUnit(.lb)
            precondition(draft.feet == "5" && draft.inches == "10.9" && draft.weight == "176.37")
            try draft.setFeet(false)
            try draft.setUnit(.kg)
        }
        try draft.commit(to: store)
        precondition(store.weights == [80] && store.profile.goal == "目标标签：增肌、提高力量\ntest")
        let saved = try LocalBasics.load()
        precondition(saved == draft.local && saved.heightCM == 180 && saved.birthday?.day == 5)
        precondition(store.sent == 0 && store.api == nil)
        try draft.setFeet(true)
        draft.inches = "12"
        do { try draft.validate(); fatalError("invalid inches") } catch {}
        store.credentials = Credentials(baseURL:"local", token:"synthetic", id:"2", loginAccountID:"B")
        do { try await store.sync(); fatalError("wrong account") } catch {}
        precondition(store.api == nil && store.sent == 0)
        store.credentials = Credentials(baseURL:"local", token:"synthetic", id:"3", loginAccountID:"A")
        API.identity.email = nil
        try await store.sync()
        precondition(store.sent == 0)
        API.identity.email = "sample@example.invalid"
        try await store.sync()
        precondition(store.sent == 1 && store.isAccountLoggedIn)
        store.credentials = nil
        try await store.sync()
        precondition(store.sent == 1 && store.api == nil)
        LocalBasics.clear()
        let empty = try LocalBasics.load()
        precondition(empty == LocalBasics())
        print("PASS: local-only fields, goals, kg/lb and height round trips, guest / pairing / legacy / wrong owner / login / logout gate")
    }
}
'''
with TemporaryDirectory(prefix="boji-welcome-") as tmp:
    folder = Path(tmp)
    code = code.replace("URL.applicationSupportDirectory", 'URL(fileURLWithPath: "' + tmp + '")')
    code = code.replace("UserDefaults.standard", "defaults")
    code = code.replace("import SwiftData", 'nonisolated(unsafe) let defaults = UserDefaults(suiteName: "test." + UUID().uuidString)!', 1)
    code = code.replace("Task { await store.sync() }", "Task { try? await store.sync() }")
    (folder / "check.swift").write_text(code)
    run(["xcrun","swiftc","-parse-as-library","-module-cache-path",str(folder/"modules"),
         str(folder/"check.swift"),"-o",str(folder/"check")], check=True)
    run([str(folder/"check")], check=True)
