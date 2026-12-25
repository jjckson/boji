import Foundation
import SwiftData

/// Never a RecordPayload. Kept out of sync, exports, logs and device backups.
struct LocalBasics: Codable, Equatable {
    var birthday: DateComponents?
    var gender: String?
    var heightCM: Double?
    var feet = false
    static let completedKey = "bojiWelcomeCompleted"
    private static let scopeKey = "bojiPrivateProfileScope"
    private static var url: URL {
        let scope = UserDefaults.standard.string(forKey: scopeKey) ?? "initial"
        return URL.applicationSupportDirectory.appendingPathComponent("BojiPrivate", isDirectory: true)
            .appendingPathComponent(scope + ".json")
    }
    static func load() throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func write() throws {
        var folder = Self.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try JSONEncoder().encode(self).write(to: Self.url, options: [.atomic, .completeFileProtection])
    }
    @MainActor static func clear() {
        let previous = url
        // A failed removal (e.g. during lock) must never expose the former owner's file.
        UserDefaults.standard.set(UUID().uuidString, forKey: scopeKey)
        if FileManager.default.fileExists(atPath: previous.path) { try? FileManager.default.removeItem(at: previous) }
        BojiMass.select(.kg)
    }
    static var calendar: Calendar { Calendar(identifier: .gregorian) }
}

struct BasicsDraft {
    static let goals = ["增肌", "减脂", "提高力量", "维持体能", "改善体态"]
    var local = LocalBasics()
    var unit = BojiMass.current
    var tags: [String] = []
    var note = ""
    var originalProfile: Data?
    var initialTags: [String] = []
    var initialNote = ""
    var weight = ""
    var cm = ""
    var feet = ""
    var inches = ""
    // Keep unrounded values across repeated unit toggles, until a field is edited.
    private var lastHeight: [String] = []
    private var lastWeight = ""
    private var weightKG: Double?
    private var heightFields: [String] { [cm, feet, inches] }
    var goalChanged: Bool { tags != initialTags || note != initialNote }

    @MainActor mutating func populate(from store: AppStore, firstRun: Bool) throws {
        originalProfile = store.record("profile")?.payload
        let goal = PreferenceText(store.profile.goal, labels: ["目标标签"])
        tags = PreferenceText.tags(goal.fields["目标标签"] ?? "")
        note = goal.remainder
        initialTags = tags
        initialNote = note
        local = try LocalBasics.load()
        if firstRun && Locale.current.measurementSystem == .us {
            unit = .lb
            local.feet = true
        }
        showHeight()
    }

    private func numeric(_ text: String) throws -> Double {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite, value >= 0 else {
            throw APIError(message: "请填写有效的数字，或留空。")
        }
        return value
    }
    mutating func setUnit(_ newUnit: BojiMass) throws {
        if weight != lastWeight { weightKG = weight.isEmpty ? nil : unit.kilograms(try numeric(weight)) }
        if let kg = weightKG, !(kg > 0 && kg <= 500) {
            throw APIError(message: "体重需大于零且不超过 " + unit.label(500))
        }
        unit = newUnit
        weight = weightKG.map(unit.number) ?? ""
        lastWeight = weight
    }
    mutating func setFeet(_ enabled: Bool) throws {
        if heightFields != lastHeight {
            let value: Double?
            if local.feet {
                let ft = feet.isEmpty ? 0 : try numeric(feet)
                let inch = inches.isEmpty ? 0 : try numeric(inches)
                guard ft.rounded() == ft, inch < 12 else { throw APIError(message: "英尺请填整数，英寸需小于 12。") }
                value = feet.isEmpty && inches.isEmpty ? nil : (ft * 12 + inch) * 2.54
            } else {
                value = cm.isEmpty ? nil : try numeric(cm)
            }
            if let value, value <= 0 || value > 300 { throw APIError(message: "请检查身高或留空。") }
            local.heightCM = value
        }
        local.feet = enabled
        showHeight()
    }
    private mutating func showHeight() {
        cm = ""; feet = ""; inches = ""
        if let height = local.heightCM {
            let total = (height / 2.54 * 10).rounded() / 10
            if local.feet {
                feet = String(Int(total / 12))
                inches = BojiMass.kg.number(total.truncatingRemainder(dividingBy: 12))
            } else { cm = BojiMass.kg.number(height) }
        }
        lastHeight = heightFields
    }
    mutating func validate() throws {
        try setUnit(unit)
        try setFeet(local.feet)
    }

    @MainActor mutating func commit(to store: AppStore) throws {
        try validate()
        let previous = try LocalBasics.load()
        if goalChanged && originalProfile != store.record("profile")?.payload {
            throw APIError(message: "目标刚有更新，请返回重新打开，避免覆盖新内容。")
        }
        do {
            if goalChanged {
                var updated = store.profile
                var goal = PreferenceText("", labels: ["目标标签"])
                goal.fields["目标标签"] = tags.joined(separator: "、")
                goal.remainder = note.trimmingCharacters(in: .whitespacesAndNewlines)
                updated.goal = goal.encoded(labels: ["目标标签"])
                guard updated.goal.count <= 40000 else { throw APIError(message: "请缩短目标说明。") }
                try store.stageRecord(updated)
            }
            if let kg = weightKG {
                try store.stageRecord(BodyMeasurement(weightKg: kg, source: "user"))
            }
            try local.write()
            do { try store.context.save() } catch {
                try previous.write()
                throw error
            }
        } catch {
            store.context.rollback()
            store.reload()
            throw error
        }
        BojiMass.select(unit)
        if weightKG != nil || goalChanged {
            store.reload()
            if store.isAccountLoggedIn { Task { await store.sync() } }
        }
    }
}

@MainActor extension AppStore {
    func prepareWelcome() {
        let defaults = UserDefaults.standard
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if !args.contains("-bojiWelcomeTest") &&
            (args.contains(where: { $0.hasPrefix("-boji") }) ||
             ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil) { return }
        #endif
        guard !defaults.bool(forKey: LocalBasics.completedKey), notice == nil else { return }
        guard credentials == nil, accountIdentity == nil, records.isEmpty, programDrafts.isEmpty,
              pending.isEmpty, attachments.isEmpty, defaults.string(forKey: "bojiRetainedAccountID") == nil else {
            defaults.set(true, forKey: LocalBasics.completedKey)
            return
        }
        showWelcome = !WatchWorkoutBridge.shared.mayHaveActiveWorkout
    }

    func finishWelcome() {
        UserDefaults.standard.set(true, forKey: LocalBasics.completedKey)
        showWelcome = false
    }
}
