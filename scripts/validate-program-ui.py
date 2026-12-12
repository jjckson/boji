"""Run manual-plan UI acceptance on a task-owned simulator, then remove only that device."""
from pathlib import Path
from datetime import datetime, timezone
import json
import os
import sqlite3
import subprocess
import uuid

root = Path(__file__).resolve().parents[1]
output = root/'validation'/('program-ui-'+datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
output.mkdir(parents=True)
def run(args, **kwargs):
    return subprocess.run(args, cwd=root, check=True, text=True, **kwargs)
def capture(args):
    return subprocess.check_output(args, cwd=root, text=True).strip()
simulator = None
receipt = {'status':'running', 'syntheticFixtures':True, 'physicalPhoneVerified':False, 'browserInstancesCreated':0}
try:
    runtimes = [r for r in json.loads(capture(['xcrun','simctl','list','runtimes','--json']))['runtimes'] if r['isAvailable'] and r.get('platform') == 'iOS']
    requested = os.environ.get('BOJI_PROGRAM_SIM_RUNTIME')
    preferred = 'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro'
    conventional = [r for r in runtimes if any(d['identifier'] == preferred for d in r['supportedDeviceTypes'])]
    runtime = next(r for r in runtimes if r['identifier'] == requested) if requested else max(conventional, key=lambda r: tuple(map(int, r['version'].split('.'))))
    compatible = [d['identifier'] for d in runtime['supportedDeviceTypes'] if d['productFamily'] == 'iPhone']
    device_type = os.environ.get('BOJI_PROGRAM_SIM_DEVICE_TYPE', preferred if preferred in compatible else compatible[0])
    assert device_type in compatible, 'The selected device must support the selected runtime.'
    receipt.update(runtime=runtime['identifier'], deviceType=device_type)
    simulator = capture(['xcrun','simctl','create','Boji Plan UI Validation Draft '+str(uuid.uuid4())[:8], device_type, runtime['identifier']])
    receipt['simulatorID'] = simulator
    run(['xcrun','simctl','boot',simulator], stdout=subprocess.DEVNULL)
    run(['xcrun','simctl','bootstatus',simulator,'-b'], stdout=subprocess.DEVNULL)
    with (output/'uitest.log').open('w') as log:
        run(['xcodebuild','-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+simulator,
             '-derivedDataPath','/private/tmp/boji-plan-batch1-build','-resultBundlePath',str(output/'ProgramReview.xcresult'),
             '-parallel-testing-enabled','NO','-collect-test-diagnostics','never','-only-testing:BojiUITests/BojiUITests/testPlanDraftRecoveryAndTargets','CODE_SIGN_IDENTITY=-','test'], stdout=log, stderr=subprocess.STDOUT, timeout=900)
    container = Path(capture(['xcrun','simctl','get_app_container',simulator,'com.jakksey.boji.fitness','data']))
    database = sqlite3.connect('file:'+str(container/'Library/Application Support/default.store')+'?mode=ro', uri=True)
    plans = [json.loads(row[0]) for row in database.execute("SELECT ZPAYLOAD FROM ZLOCALRECORD WHERE ZKIND='page'")]
    drafts = database.execute('SELECT count(*) FROM ZTRAININGPROGRAMDRAFT').fetchone()[0]
    pending = database.execute('SELECT count(*) FROM ZPENDINGMUTATION').fetchone()[0]
    database.close()
    assert len(plans) == 1 and drafts == 0 and pending == 1, (len(plans), drafts, pending)
    (output/'plans.json').write_text(json.dumps(plans, ensure_ascii=False, indent=2))
    # Check the actual iPhone-encoded payload against the service's production schema.
    run(['node','--import','tsx','--input-type=module','-e', '''
import {readFileSync} from 'node:fs'; import assert from 'node:assert/strict'; import {pageSchema} from './service/schema.ts';
const [plan] = JSON.parse(readFileSync(process.argv[1], 'utf8')); pageSchema.parse(plan);
assert.equal(plan.title,'草稿恢复验收计划'); const days = plan.trainingProgram.days;
assert.equal(days.length,2); assert.notEqual(days[0].id,days[1].id);
assert.equal(days[0].template.exercises[0].catalogID,'plank');
assert.equal(days[0].template.exercises[0].targetDurationSeconds,30);
assert.equal(days[0].template.exercises[0].targetWeightKg,undefined);
assert.equal(days[0].template.exercises[0].targetReps,undefined);
assert.equal(days[1].template.exercises[2].catalogID,'barbell-squat');
assert.equal(days[1].template.exercises[2].targetWeightKg,40.5);
''', str(output/'plans.json')])
    run(['xcrun','xcresulttool','export','attachments','--path',str(output/'ProgramReview.xcresult'),'--output-path',str(output/'screenshots')], stdout=subprocess.DEVNULL)
    receipt.update(status='passed', planCount=1, draftCount=0, pendingMutations=1, serviceSchemaAccepted=True)
except Exception as error:
    receipt.update(status='failed', error=str(error))
    raise
finally:
    if simulator:
        subprocess.run(['xcrun','simctl','shutdown',simulator], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(['xcrun','simctl','delete',simulator], check=True)
        inventory = json.loads(capture(['xcrun','simctl','list','devices','--json']))
        receipt['ownedSimulatorRemoved'] = not any(d['udid'] == simulator for ds in inventory['devices'].values() for d in ds)
    receipt['verifiedAt'] = datetime.now(timezone.utc).isoformat()
    (output/'receipt.json').write_text(json.dumps(receipt, indent=2))
    print(output)
