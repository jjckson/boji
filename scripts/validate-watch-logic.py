"""Run production Swift wire/throttle and legacy activity decoding checks on macOS."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "ios/Shared/WorkoutActivity.swift").read_text()
start = source.index("/// One rest policy")
end = source.index("\nextension Notification.Name", start)
# ActivityAttributes is an iOS marker protocol. The Codable state below is copied
# unchanged; a host-only marker lets the actual production decoder run on macOS.
with tempfile.TemporaryDirectory(prefix="boji-watch-logic-") as directory:
    target = Path(directory)
    state = target / "State.swift"
    state.write_text("import Foundation\nprotocol ActivityAttributes: Codable {}\n" + source[start:end])
    env = dict(os.environ, DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")
    subprocess.run(["xcrun", "swiftc", "-module-cache-path", str(target / "modules"), str(root / "ios/Shared/WatchWorkoutMessage.swift"), str(state),
                    str(root / "scripts/validate-watch-logic.swift"), "-o", str(target / "check")], env=env, check=True)
    subprocess.run([str(target / "check")], check=True)
