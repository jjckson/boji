import Foundation
import SwiftData

@main struct ReportBenchmark {
    @MainActor static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let raw = try JSONDecoder().decode([Data].self, from: Data(contentsOf: directory.appendingPathComponent("inputs.json")))
        precondition(raw.count == 180)
        let schema = Schema([LocalRecord.self, PendingMutation.self, LocalAttachment.self, TrainingProgramDraft.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        let context = container.mainContext
        for (i, data) in raw.enumerated() {
            let record = try LocalRecord(RecordEnvelope(id: String(i), kind: "workout", data: .null, version: 1, archived: false,
                                                       createdAt: "", updatedAt: ""))
            record.payload = data
            context.insert(record)
        }
        try context.save()
        let store = AppStore(context)
        let now = Date(timeIntervalSince1970: 1_796_200_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for scenario in ["original", "edited"] {
            if scenario == "edited" {
                let local = store.record("143")!
                var workout = try JSONDecoder().decode(Workout.self, from: local.payload)
                workout.exercises[0].sets[0].weightKg = 10_000
                try store.save(workout, id: local.id)
                precondition(store.record("143")?.serverVersion == 1)
            }
            let start = DispatchTime.now().uptimeNanoseconds
            let entries = store.analyticsEntries
            let decoded = DispatchTime.now().uptimeNanoseconds
            let report = TrainingReport(entries: entries, period: .all, now: now, calendar: calendar)
            let end = DispatchTime.now().uptimeNanoseconds
            let expected = try String(contentsOf: directory.appendingPathComponent(scenario + ".json"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let actual = try encoder.encode(report)
            precondition(actual == Data(expected.utf8), "Report differs from reference in " + scenario)
            print(scenario, Double(decoded - start) / 1e6, Double(end - decoded) / 1e6, Double(end - start) / 1e6)
        }
    }
}
