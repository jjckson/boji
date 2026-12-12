import Foundation

/// A presentation of existing plan text. It never changes the template or records.
struct TrainingPlanContent {
    struct Section: Identifiable {
        var id: Int
        var title: String
        var body: String
        var isReminder: Bool {
            ["恢复", "注意", "限制", "训练前", "安全"].contains { title.contains($0) }
        }
    }
    struct Prescription {
        var original: String
        var value: String?
        var unit: String?
    }
    var sections: [Section] = []
    var prescriptions: [Int: Prescription] = [:]

    init(page: Page) {
        let exercises = page.trainingTemplate?.exercises ?? []
        var sectionTitle = "计划说明"
        var lines: [String] = []
        func flush() {
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { sections.append(Section(id: sections.count, title: sectionTitle, body: body)) }
            lines = []
        }
        for raw in page.body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); sectionTitle = "计划说明"; continue }
            if line == page.title { continue }
            let plain = line.replacingOccurrences(of: "^[-*•]\\s+", with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
            if let colon = plain.firstIndex(where: { $0 == "：" || $0 == ":" }) {
                let name = String(plain[..<colon]).trimmingCharacters(in: .whitespaces)
                if let index = exercises.firstIndex(where: { exercise in
                    let catalog = ExerciseCatalog.find(id: exercise.catalogID, name: exercise.name)
                    return ([exercise.name] + (catalog.map { [$0.name] + $0.aliases } ?? []))
                        .contains { ExerciseCatalog.normalize($0) == ExerciseCatalog.normalize(name) }
                }) {
                    let original = String(plain[plain.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    let pattern = #"([0-9]+(?:\.[0-9]+)?\s*(?:[–—\-~～至]\s*[0-9]+(?:\.[0-9]+)?)?)\s*(次|秒|分钟)"#
                    let regex = try? NSRegularExpression(pattern: pattern)
                    let range = NSRange(original.startIndex..., in: original)
                    let match = regex?.firstMatch(in: original, range: range)
                    let value = match.flatMap { Range($0.range(at: 1), in: original) }.map { String(original[$0]).replacingOccurrences(of: " ", with: "") }
                    let unit = match.flatMap { Range($0.range(at: 2), in: original) }.map { String(original[$0]) }
                    // Multiple prescriptions cannot be safely represented by one card value.
                    if prescriptions[index] == nil {
                        prescriptions[index] = Prescription(original: original, value: value, unit: unit)
                    } else {
                        prescriptions[index]?.value = nil; prescriptions[index]?.unit = nil
                        prescriptions[index]?.original += "\n" + original
                    }
                    continue
                }
                if !plain.hasPrefix("http"), name.count <= 18, !name.isEmpty {
                    flush(); sectionTitle = name
                    lines.append(String(plain[plain.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
                    continue
                }
            }
            if line.range(of: "^#{1,6}\\s+", options: .regularExpression) != nil {
                flush()
                sectionTitle = line.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
            } else { lines.append(line) }
        }
        flush()
    }
    var schedule: Section? { sections.first { ["安排", "日程", "循环"].contains(where: $0.title.contains) } }
    var reminders: [Section] { sections.filter(\.isReminder) }
    var notes: [Section] { sections.filter { !$0.isReminder } }
}

extension TemplateExercise {
    var planCatalogEntry: CatalogExercise? { ExerciseCatalog.find(id: catalogID, name: name) }
    var planEquipment: String { equipment?.isEmpty == false ? equipment! : planCatalogEntry?.equipment ?? "器械待补充" }
    var planBodyPart: BodyPart? { BodyPart(rawValue: bodyPart ?? planCatalogEntry?.bodyParts.first ?? "") }
    var planTarget: (value: String, unit: String) {
        if let seconds = targetDurationSeconds { return (seconds.short, "秒 / 组") }
        if let reps = targetReps { return (String(reps), "次 / 组") }
        if let distance = targetDistanceKm { return (distance.short, "km") }
        return ("未填", kind == "cardio" ? "目标时间" : "目标次数")
    }
}

extension Page {
    var planExercises: [TemplateExercise] { trainingProgram?.days.flatMap { $0.template.exercises } ?? trainingTemplate?.exercises ?? [] }
    var planExerciseCount: Int { planExercises.count }
    var planSetCount: Int { planExercises.reduce(0) { $0 + $1.setCount } }
    var planBodyParts: [BodyPart] {
        var result: [BodyPart] = []
        for part in planExercises.compactMap(\.planBodyPart) where !result.contains(part) { result.append(part) }
        return result
    }
    var planShortTitle: String {
        let prefix = title.components(separatedBy: "｜").first ?? title
        return prefix.count <= 12 ? prefix : title
    }
    var planScheduleLabel: String {
        if let program = trainingProgram { return program.schedule == "cycle" ? "\(program.days.count) 天循环" : "按星期安排" }
        let weekdays = Set(trainingTemplate?.weekdays ?? [])
        if !weekdays.isEmpty { return "每周 \(weekdays.count) 天" }
        return TrainingPlanContent(page: self).schedule?.body.contains("循环") == true ? "循环训练" : "自主安排"
    }
}
