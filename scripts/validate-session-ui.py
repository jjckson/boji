"""Verify idle settlement, bidirectional rest and remaining workout proposals on an owned simulator."""
from pathlib import Path
from datetime import datetime, timezone
import argparse, json, re, sqlite3, subprocess, uuid

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--case', action='append', dest='cases')
args = parser.parse_args()
cases = args.cases or ['testWorkoutInactivityAndTiming', 'testWorkoutSwipeDeletion', 'testRestAdjustmentExhaustion', 'testLiveActivityRestTimer',
    'testLiveCompletionFailureRecovery', 'testSetEditAndReplacement', 'testWorkoutWithoutWatch', 'testWatchHeartRatePresentation']
out = root/'validation'/('session-ui-'+datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
out.mkdir(parents=True)
receipt = {'status': 'running', 'cases': cases, 'syntheticFixtures': True, 'physicalPhoneVerified': False,
    'physicalWatchVerified': False, 'browserInstancesCreated': 0, 'modelWorkerStarted': False}
sim = None
def capture(command): return subprocess.check_output(command, cwd=root, text=True).strip()
def run(command, **kwargs): return subprocess.run(command, cwd=root, check=True, text=True, **kwargs)
def seconds(text): return datetime.fromisoformat(text.replace('Z', '+00:00')).timestamp()
try:
    sim = capture(['xcrun', 'simctl', 'create', 'Boji Session UI Validation '+str(uuid.uuid4())[:8],
        'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro', 'com.apple.CoreSimulator.SimRuntime.iOS-27-0'])
    receipt['simulatorID'] = sim
    run(['xcrun', 'simctl', 'boot', sim], stdout=subprocess.DEVNULL)
    run(['xcrun', 'simctl', 'bootstatus', sim, '-b'], stdout=subprocess.DEVNULL)
    with (out/'uitest.log').open('w') as log:
        run(['xcodebuild', '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id='+sim,
            '-derivedDataPath', '/private/tmp/boji-plan-batch1-build', '-resultBundlePath', str(out/'SessionReview.xcresult'),
            '-parallel-testing-enabled', 'NO', '-collect-test-diagnostics', 'never',
            *['-only-testing:BojiUITests/BojiUITests/'+case for case in cases], 'CODE_SIGN_IDENTITY=-', 'test'],
            stdout=log, stderr=subprocess.STDOUT, timeout=1800)
    passed = re.findall(r"Test Case '-\[BojiUITests.BojiUITests (\w+)\]' passed", (out/'uitest.log').read_text())
    assert set(cases).issubset(passed), passed
    receipt['passedCases'] = passed
    container = Path(capture(['xcrun', 'simctl', 'get_app_container', sim, 'com.jakksey.boji.fitness', 'data']))
    database = sqlite3.connect('file:'+str(container/'Library/Application Support/default.store')+'?mode=ro', uri=True)
    workouts = {id:json.loads(data) for id,data in database.execute("SELECT ZID,ZPAYLOAD FROM ZLOCALRECORD WHERE ZKIND='workout'")}
    if 'testWorkoutInactivityAndTiming' in cases:
        idle, active = workouts['validation-idle'], workouts['validation-active']
        assert seconds(idle['endedAt'])-seconds(idle['startedAt']) == 3600
        assert seconds(active['endedAt'])-seconds(active['startedAt']) == 7170
        for id in ['validation-idle', 'validation-active']:
            workout = workouts[id]
            assert workout['status'] == 'completed' and workout['endedAt'] == workout['lastInteractionAt']
            expected_sets = [True, False, False] if id == 'validation-idle' else [True, False]
            expected_mutations = 3 if id == 'validation-idle' else 2
            assert [s['completed'] for s in workout['exercises'][0]['sets']] == expected_sets
            assert database.execute('SELECT count(*) FROM ZPENDINGMUTATION WHERE ZRECORDID=?', (id,)).fetchone()[0] == expected_mutations
        assert workouts['validation-planned']['status'] == 'planned' and 'endedAt' not in workouts['validation-planned']
        assert 'startedAt' not in workouts['validation-historical'] and 'endedAt' not in workouts['validation-historical']
        receipt.update(idleDurationSeconds=3600, manualDurationSeconds=7170, unfinishedSetsPreserved=True, noRepeatedSettlement=True)
    if 'testWorkoutSwipeDeletion' in cases:
        deletion = next(w for w in workouts.values() if w['title'] == '剩余提案删除验收')
        assert len(deletion['exercises']) == 1 and deletion['exercises'][0]['catalogID'] == 'plank'
        assert len(deletion['exercises'][0]['sets']) == 3 and not any(s['completed'] for s in deletion['exercises'][0]['sets'])
        receipt['deletionPreservesOtherExercise'] = True
    database.close()
    (out/'workouts.json').write_text(json.dumps(workouts, ensure_ascii=False, indent=2))
    run(['node', '--import', 'tsx', '--input-type=module', '-e', "import {readFileSync} from 'node:fs';import {workoutSchema} from './service/schema.ts';for(const w of Object.values(JSON.parse(readFileSync(process.argv[1],'utf8'))))workoutSchema.parse(w)", str(out/'workouts.json')])
    run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', str(out/'SessionReview.xcresult'), '--output-path', str(out/'screenshots')], stdout=subprocess.DEVNULL)
    receipt.update(status='passed', serviceSchemaAccepted=True)
except Exception as error:
    receipt.update(status='failed', error=str(error)); raise
finally:
    if sim:
        subprocess.run(['xcrun', 'simctl', 'shutdown', sim], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        run(['xcrun', 'simctl', 'delete', sim], stdout=subprocess.DEVNULL)
        inventory = json.loads(capture(['xcrun', 'simctl', 'list', 'devices', '--json']))
        receipt['ownedSimulatorRemoved'] = not any(d['udid']==sim for ds in inventory['devices'].values() for d in ds)
    receipt['verifiedAt'] = datetime.now(timezone.utc).isoformat()
    (out/'receipt.json').write_text(json.dumps(receipt, indent=2)); print(out)
