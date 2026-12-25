"""Exercise production plan logic and SwiftData draft transactions on macOS, using synthetic data only."""
from pathlib import Path
import argparse
import gzip
import os
import shutil
import statistics
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("--benchmark-report", action="store_true",
                    help="Benchmark the full report and a saved historical edit against frozen JSON references")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
domain = (root / 'ios/Boji/Domain.swift').read_text()
store = (root / 'ios/Boji/AppStore.swift').read_text()
# Compile production models/methods unchanged; replace only networking and unrelated app state.
model = domain[:domain.index('struct AgentTask:')] + '\n' + domain[domain.index('struct ProfileActivity {'):]
methods = store[store.index('    private(set) var recordIndex ='):store.index('    func archive(_ record:')]
methods += store[store.index('    func commitAcknowledgement('):store.index('    func sync() async')]
harness = '''import Foundation
import SwiftData
@MainActor final class AppStore {
    let context: ModelContext
    var pending: [PendingMutation] = [], attachments: [LocalAttachment] = []
    var programDrafts: [TrainingProgramDraft] = []
    var notice: String?
    struct TestIdentity { let id: String }
    var credentials: TestIdentity?
    var receiptSupported = false
    init(_ context: ModelContext) { self.context = context; reload() }
    func sync() async {}
'''+methods+'\n'+store[store.index('    var openWorkoutSessions:'):store.rindex('\n}')]+ '\n    func didFinishWorkout(_ workout: Workout, recordID: String) {}\n}\n'
with tempfile.TemporaryDirectory(prefix='boji-plan-logic-') as directory:
    target = Path(directory)
    (target/'Domain.swift').write_text(model)
    activity = (root/'ios/Shared/WorkoutActivity.swift').read_text()
    journal = activity[activity.index('struct WorkoutSetTarget:'):activity.index('/// 训练中的实时活动')]
    (target/'Journal.swift').write_text('import Foundation\n' + journal)
    (target/'Session.swift').write_text((root/'ios/Boji/WorkoutSession.swift').read_text().split('@MainActor extension AppStore')[0])
    (target/'Store.swift').write_text(harness)
    (target/'Program.swift').write_text((root/'ios/Boji/TrainingProgram.swift').read_text().split('extension Workout {')[0])
    (target/'Support.swift').write_text('''import Foundation
struct APIError: Error { var message: String }
extension Double { var short: String { formatted(.number.precision(.fractionLength(0...1))) } }
''')
    (target/'Analytics.swift').write_text((root/'ios/Boji/TrainingAnalytics.swift').read_text())
    (target/'Report.swift').write_text((root/'ios/Boji/TrainingReportView.swift').read_text().split('// MARK: - Report presentation')[0])
    (target/'Calendar.swift').write_text((root/'ios/Boji/TrainingCalendarView.swift').read_text().split('// MARK: - Calendar presentation')[0])
    editor = (root/'ios/Boji/WorkoutEditor.swift').read_text()
    dial = editor.split('// MARK: - Exertion tachometer\n')[1].split('// MARK: - Exertion tachometer presentation')[0]
    (target/'ExertionDial.swift').write_text('import Foundation\n' + dial)
    shutil.copy(root/'shared/exercises.json', target/'exercises.json')
    sources = [target/'Calendar.swift', target/'ExertionDial.swift', target/'Analytics.swift', target/'Report.swift', root/'ios/Boji/WorkoutPreFlight.swift', target/'Session.swift', target/'Journal.swift', target/'Domain.swift', target/'Store.swift', target/'Support.swift', target/'Program.swift', root/'ios/Boji/TrainingProgramDraft.swift', root/'ios/Boji/ExerciseCatalog.swift', root/'ios/Boji/FieldPreservation.swift', root/'scripts/validate-plan-logic.swift']
    flags = []
    if args.benchmark_report:
        sources[-1] = root/'scripts/benchmark-training-report.swift'
        flags = ['-O', '-whole-module-optimization']
        with (target/'Report.swift').open('a') as report:
            for name in ['TrainingReport', 'TrainingReport.Favorite', 'TrainingReport.Hours', 'TrainingReport.Session']:
                report.write(f'\nextension {name}: Encodable {{}}\n')
    env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
    subprocess.run(['xcrun','swiftc',*flags,'-module-cache-path',str(target/'modules'),*[str(p) for p in sources],'-o',str(target/'check')],check=True,env=env)
    if args.benchmark_report:
        fixtures = root/'shared/fixtures/report-performance'
        (target/'inputs.json').write_bytes(gzip.decompress((fixtures/'inputs.json.gz').read_bytes()))
        for scenario in ['original', 'edited']:
            shutil.copy(fixtures/(scenario + '.json'), target)
        times = {'original': [], 'edited': []}
        for _ in range(15):
            output = subprocess.check_output([str(target/'check'), str(target)], text=True, env=env)
            print(output, end='')
            for line in output.splitlines():
                scenario, decode_ms, compute_ms, total_ms = line.split()
                times[scenario].append(float(total_ms))
        for scenario, runs in times.items():
            median = statistics.median(runs)
            print(f'{scenario}: median {median:.3f} ms, maximum {max(runs):.3f} ms, '
                  f'{sum(ms <= 10.35 for ms in runs)}/{len(runs)} within 10.35 ms')
            if len(runs) != 15 or median > 10.35:
                raise SystemExit('Report performance target missed')
    else:
        subprocess.run([str(target/'check'),str(target/'test.store'),str(root/'shared/fixtures/analytics-cases.json')],check=True,env=env)
