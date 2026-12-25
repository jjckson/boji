import Foundation

enum BodyPart: String, CaseIterable, Identifiable {
    case chest, back, shoulders, arms, core, glutes, legs, cardio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chest: "胸部"
        case .back: "背部"
        case .shoulders: "肩部"
        case .arms: "手臂"
        case .core: "核心"
        case .glutes: "臀部"
        case .legs: "腿部"
        case .cardio: "有氧"
        }
    }
}
struct CatalogExercise: Codable, Identifiable {
    var id: String, name: String, bodyParts: [String], kind: String, equipment: String, aliases: [String], setupTip: String
    var movement: String?
    var movementLabel: String?
    /// 负重方式：nil 为器械或自由重量（重量 + 次数）；bodyweight 只记次数，可选附加重量；
    /// assisted 记录辅助重量；timed 记录秒数。
    var load: String?
    var media: ExerciseMediaInfo?
    var vectorFilename: String { id + ".svg" }
    var exercise: Exercise {
        Exercise(name: name, kind: kind, sets: (0..<(kind == "cardio" ? 1 : 3)).map { _ in TrainingSet() },
                 catalogID: id, equipment: equipment, bodyPart: bodyParts.first)
    }
}
struct ExerciseMediaInfo: Codable {
    var frames: [String]
    var source: String
    var sourceID: String
    var caption: String
}
enum ExerciseCatalog {
    static let entries: [CatalogExercise] = {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json"),
              let data = try? Data(contentsOf: url), let entries = try? JSONDecoder().decode([CatalogExercise].self, from: data) else { return [] }
        return entries
    }()
    static let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    // Preserve the first catalog match for duplicate aliases and legacy names.
    private static let byName: [String: CatalogExercise] = {
        var index: [String: CatalogExercise] = [:]
        for item in entries {
            for alias in [item.name] + item.aliases {
                let key = normalize(alias)
                if index[key] == nil { index[key] = item }
            }
        }
        return index
    }()
    static func load(id: String?) -> String? { id.flatMap { byID[$0]?.load } }
    static func normalize(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
    static func find(id: String?, name: String) -> CatalogExercise? {
        if let id, let entry = byID[id] { return entry }
        return byName[normalize(name)]
    }
    static func search(_ query: String, part: BodyPart? = nil) -> [CatalogExercise] {
        let key = normalize(query)
        return entries.filter { item in
            (part == nil || item.bodyParts.contains(part!.rawValue)) &&
            (key.isEmpty || ([item.name, item.equipment] + item.aliases).contains { normalize($0).contains(key) })
        }
    }
    static func matchVisibleText(_ text: String) -> [CatalogExercise] {
        let key = normalize(text)
        guard !key.isEmpty else { return [] }
        return entries.filter { entry in
            ([entry.name] + entry.aliases).contains {
                let alias = normalize($0)
                return alias.count >= 2 && key.contains(alias)
            }
        }
    }
    static func alternatives(to exercise: Exercise, excluding: Set<String> = []) -> [CatalogExercise] {
        guard let source = exercise.catalogEntry, let movement = source.movement else { return [] }
        return entries.filter { $0.id != source.id && !excluding.contains($0.id) && $0.kind == source.kind && $0.movement == movement }
            .sorted { ($0.equipment == source.equipment ? 1 : 0, $0.name) < ($1.equipment == source.equipment ? 1 : 0, $1.name) }
    }
}
extension Exercise {
    var catalogEntry: CatalogExercise? { ExerciseCatalog.find(id: catalogID, name: name) }
    var loadMode: String? { catalogEntry?.load }
    /// Preserve the original sets for display and editing. Assistance is not external load.
    var analyticsSets: [TrainingSet] {
        guard loadMode == "assisted" else { return sets }
        return sets.map { var set = $0; set.weightKg = nil; return set }
    }
    var equipmentLabel: String { equipment?.isEmpty == false ? equipment! : catalogEntry?.equipment ?? "器械待补充" }
    var bodyPartLabel: String { BodyPart(rawValue: bodyPart ?? catalogEntry?.bodyParts.first ?? "")?.title ?? "自定义动作" }
}
