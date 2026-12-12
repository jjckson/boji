"""Exercise the production scheduling queue against a deliberately slow local stub."""
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
activity = (root / "ios/Shared/WorkoutActivity.swift").read_text()
queue = activity[activity.index("    private static let queue =", activity.index("enum RestReminder")):
                 activity.index("struct ExtendRestIntent")]
fixture = r"""
import Foundation

enum Level { case active }
enum Sound { case standard
    static let `default` = Sound.standard
}
final class UNMutableNotificationContent {
    var title = "", body = ""
    var sound: Sound?
    var interruptionLevel: Level?
}
struct UNTimeIntervalNotificationTrigger { let timeInterval: TimeInterval; let repeats: Bool }
struct UNNotificationRequest {
    let identifier: String
    let content: UNMutableNotificationContent
    let trigger: UNTimeIntervalNotificationTrigger
}
final class UNUserNotificationCenter {
    static let mock = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { mock }
    let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    var events = [String]()
    func removePendingNotificationRequests(withIdentifiers ids: [String]) {
        precondition(!Thread.isMainThread && ids == ["test"])
        if events.isEmpty {
            entered.signal()
            precondition(release.wait(timeout: .now() + 5) == .success)
        }
        events.append("remove")
    }
    func add(_ notification: UNNotificationRequest) {
        precondition(!Thread.isMainThread && notification.identifier == "test")
        precondition(notification.trigger.timeInterval > 1 && !notification.trigger.repeats)
        events.append(notification.content.body)
    }
}
enum RestReminder {
    static let enabled = true, id = "test"
""" + queue + r"""
@main struct Probe {
    static func main() async {
        let center = UNUserNotificationCenter.current()
        RestReminder.schedule(at: Date().addingTimeInterval(90), exercise: "A", nextSet: 2)
        precondition(center.entered.wait(timeout: .now() + 5) == .success)
        // Cancellation and a new reminder must return even while the previous operation is blocked.
        RestReminder.schedule(at: nil, exercise: "", nextSet: nil)
        RestReminder.schedule(at: Date().addingTimeInterval(100), exercise: "B", nextSet: 3)
        center.release.signal()
        await RestReminder.waitForScheduledChanges()
        precondition(center.events.count == 5)
        precondition(center.events[0] == "remove" && center.events[1].hasSuffix("A"))
        precondition(center.events[2...3].allSatisfy { $0 == "remove" })
        precondition(center.events[4].hasSuffix("B"))
        print("Rest reminders passed: nonblocking submission, ordered replacement, cancellation and drain")
    }
}
"""
with TemporaryDirectory() as temp:
    sample = Path(temp) / "Probe.swift"
    binary = Path(temp) / "probe"
    sample.write_text(fixture)
    run(["xcrun", "swiftc", "-parse-as-library", str(sample), "-o", str(binary)], check=True)
    run([str(binary)], check=True, timeout=15)

