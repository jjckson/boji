"""Compile production command journal, workout rules and local commit method with synthetic SwiftData only."""
from pathlib import Path
import argparse
import os
import subprocess
import tempfile
parser = argparse.ArgumentParser()
parser.add_argument("--check-cloud-schema", action="store_true", help="Validate production Swift settlement JSON with the deployed server schema")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
activity = (root/'ios/Shared/WorkoutActivity.swift').read_text()
shared = 'import Foundation\nprotocol ActivityAttributes: Codable {}\n'+activity[activity.index('/// One rest policy'):activity.index('\nextension Notification.Name')]
domain = (root/'ios/Boji/Domain.swift').read_text().split('struct AgentTask:')[0]
def fragment(name, start, end):
    source = (root/'ios/Boji'/name).read_text()
    offset = source.index(start)
    return source[offset:source.index(end, offset)] + '\n'
replies = ('import Foundation\n'
           + fragment('API.swift', 'struct WorkoutProposal:', 'struct WorkoutProposalsResponse:')
           + fragment('Collaboration.swift', 'struct CollaborationContext:', 'struct CollaborationRecipient:')
           + fragment('Collaboration.swift', 'struct CollaborationItem:', '@MainActor func copyPickupInstruction') + '}\n'
           + fragment('WorkoutEditor.swift', 'struct ActiveSetRun:', '\n}') + '}\n'
           + 'extension TrainingSet {\n' + fragment('WorkoutEditor.swift', 'var hasActualValues:', 'func prefillSource') + '}\n'
           + fragment('AgentReplies.swift', 'extension CollaborationItem', 'extension CollaborationInbox')
           + fragment('AgentReplies.swift', 'struct ReplyWeight', 'private struct ReplyLogo'))
store = (root/'ios/Boji/AppStore.swift').read_text()
methods = store[store.index('    private(set) var recordIndex ='):store.index('    func archive(_ record:')]
completion = (root/'ios/Boji/WorkoutCompletion.swift').read_text()
pure, _ = completion.split('@MainActor extension AppStore', 1)
pure += (root/'ios/Boji/WorkoutSession.swift').read_text().split('@MainActor extension AppStore', 1)[0]
health = (root/'ios/Boji/HealthKitBridge.swift').read_text()
pure += '\nenum HealthIntervals {\n'+health[health.index('    static func interval(of workout:'):health.index('    static func volumeKg(')]+'\n}\n'
apply = completion[completion.index('    func applyWorkoutCommand'):completion.index('    func processWorkoutCommands')]
session = (root/'ios/Boji/WorkoutSession.swift').read_text()
close_idle = session[session.index('    func finishInactiveWorkouts'):session.index('    func didFinishWorkout')]
harness = '''import Foundation
import SwiftData
@MainActor final class AppStore {
    let context: ModelContext
    var pending: [PendingMutation] = [], attachments: [LocalAttachment] = []
    var programDrafts: [TrainingProgramDraft] = []
    var notice: String?
    var workoutInactivityHandler: (id: String, handle: (Date) -> Void)?
    var finishedIDs: [String] = []
    func didFinishWorkout(_ workout: Workout, recordID: String) { finishedIDs.append(recordID) }
    init(_ context: ModelContext) { self.context = context; reload() }
    func sync() async {}
'''+methods+apply+close_idle+'\n}\n'
with tempfile.TemporaryDirectory(prefix='boji-workout-logic-') as directory:
    target = Path(directory)
    sources = {'Shared.swift':shared,'Domain.swift':domain,'Store.swift':harness,'Completion.swift':pure,
               'Replies.swift':replies,
               'Program.swift':(root/'ios/Boji/TrainingProgram.swift').read_text().split('extension Workout {')[0],
               'Support.swift':'import Foundation\nstruct APIError: LocalizedError { var message: String; var errorDescription: String? { message } }\nextension Double { var short: String { String(self) } }\n'}
    for name, text in sources.items(): (target/name).write_text(text)
    files = [target/name for name in sources]+[root/'ios/Boji/FieldPreservation.swift',root/'scripts/validate-workout-logic.swift']
    # Program only needs CatalogExercise metadata in TemplateExercise conversion; compile the real catalog too.
    files.extend([root/'ios/Boji/ExerciseCatalog.swift', root/'ios/Boji/TrainingAnalytics.swift'])
    env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
    subprocess.run(['xcrun','swiftc','-module-cache-path',str(target/'modules'),*[str(p) for p in files],'-o',str(target/'check')],check=True,env=env)
    subprocess.run([str(target/'check'),str(target)],check=True,env=env)
    if args.check_cloud_schema:
        verify_schema = """
import { readFileSync } from 'node:fs';
import { workoutSchema } from './service/schema.ts';
const payload = JSON.parse(readFileSync(process.argv[1], 'utf8'));
workoutSchema.parse(payload);
console.log('workoutSchema.strict() accepted the production Swift pause-settlement payload');
"""
        subprocess.run(['node', '--import', 'tsx', '--input-type=module', '-e', verify_schema,
                        str(target/'pause-settlement.json')], cwd=root, check=True, env=env)
