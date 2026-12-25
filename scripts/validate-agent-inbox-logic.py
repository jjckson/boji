"""Run the Agent feed's Foundation-only parsing and date checks on the host."""
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
hub = (root / "ios/Boji/AgentHub.swift").read_text()
logic = hub[hub.index("struct AgentEditorialResult"):hub.index("extension View {")]
checks = r'''
func require(_ value: @autoclosure () -> Bool, _ message: String) {
    precondition(value(), message)
}
let result = AgentEditorialResult(#"{"summary":"容量提升 4.6 kg。下次放慢节奏。","referencedRecordIDs":["workout"],"workoutID":"second"}"#)!
require(result.paragraphs.lead == "容量提升 4.6 kg。", "Decimal cannot split the opening sentence")
require(result.paragraphs.remainder == "下次放慢节奏。", "Retain the remainder")
require(result.recordIDs == ["workout", "second"], "Read the structured associations")
require(AgentEditorialResult("  Plain review. More detail!  ")?.paragraphs.lead == "Plain review.", "Legacy text")
require(AgentEditorialResult("  \n") == nil, "Ignore empty text")
require(AgentEditorialResult(#"{"summary":" "}"#) == nil, "Ignore empty structured summaries")

var local = Calendar(identifier: .gregorian)
local.timeZone = TimeZone(identifier: "Asia/Taipei")!
let iso = ISO8601DateFormatter()
let now = iso.date(from: "2026-12-03T17:00:00Z")!
require(AgentFeedDay(iso.date(from: "2026-12-03T16:01:00Z")!, now: now, calendar: local) == .today, "Local midnight")
require(AgentFeedDay(iso.date(from: "2026-11-30T09:00:00Z")!, now: now, calendar: local) == .week, "Monday belongs to this week")
require(AgentFeedDay(iso.date(from: "2026-11-29T10:00:00Z")!, now: now, calendar: local) == .earlier, "Previous Sunday belongs to earlier")
struct Item: Identifiable { let id: String; let date: Date }
let equalTime = iso.date(from: "2026-12-03T16:01:00Z")!
let items = [Item(id: "a", date: equalTime), Item(id: "b", date: equalTime),
             Item(id: "c", date: now.addingTimeInterval(-10 * 86400))]
var reads = 0
let sections = AgentFeedDay.sections(items, now: now) { item in reads += 1; return item.date }
require(reads == items.count, "Read each timestamp once")
let ordered = AgentFeedDay.allCases.flatMap { sections[$0] ?? [] }.map(\.id)
require(ordered == ["b", "a", "c"], "Preserve descending id for timestamp ties")
let page = AgentFeedDay.sections(items.reversed().map { $0 }, now: now, limit: 1) { $0.date }
require(page.count == 1 && page[.today]?.first?.id == "b", "Apply the page limit after sorting, before grouping")
print("Agent inbox logic passed: plain and structured summaries, linked records, decimal sentence boundaries and local day/week grouping")
'''
with TemporaryDirectory(prefix="boji-agent-inbox-logic-") as folder:
    directory = Path(folder)
    source = directory / "main.swift"
    output = directory / "check"
    source.write_text("import Foundation\n" + logic + checks)
    run(["xcrun", "swiftc", "-module-cache-path", str(directory / "modules"), str(source), "-o", str(output)], check=True)
    run([str(output)], check=True)
