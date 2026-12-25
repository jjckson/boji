"""Isolated training + actual Live Activity regression; creates/removes only its own simulator."""
from pathlib import Path
from ios_queue import acquire, ready, BUILD_FLAGS
from datetime import datetime, timezone
import os,json,sqlite3,subprocess,uuid,sys
root=Path(__file__).resolve().parents[1]
out=root/'validation'/('rest-ui-'+datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ'));out.mkdir(parents=True)
def run(args,**kw): return subprocess.run(args,cwd=root,check=True,text=True,**kw)
def capture(args): return subprocess.check_output(args,cwd=root,text=True).strip()
sim=None
existing=os.environ.get('BOJI_OWNED_REST_SIMULATOR_ID')
restore_shutdown=False
receipt={'status':'running','syntheticFixtures':True,'modelWorkerStarted':False,'browserInstancesCreated':0,'physicalPhoneVerified':False}
ios_lock = acquire()
try:
    sim=existing or capture(['xcrun','simctl','create','Boji Plan UI Validation Rest '+str(uuid.uuid4())[:8],'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro','com.apple.CoreSimulator.SimRuntime.iOS-27-0'])
    inventory=json.loads(capture(['xcrun','simctl','list','devices','--json']))
    device=next(d for ds in inventory['devices'].values() for d in ds if d['udid']==sim)
    assert device['name'].startswith('Boji Plan UI Validation Rest ')
    receipt['simulatorID']=sim
    restore_shutdown=bool(existing and device['state']=='Shutdown')
    ready(sim)
    env=dict(os.environ,BOJI_IOS_QUEUE_PARENT=str(os.getpid()),BOJI_PLAN_SIMULATOR_ID=sim,BOJI_SKIP_TEST_DIAGNOSTICS='1')
    retry_only='--retry-only' in sys.argv
    if not retry_only:
        with (out/'training.log').open('w') as log:
            run(['node','--import','tsx','scripts/validate-training-ui.ts','--simple-ui','--fresh-simulator'],env=env,stdout=log,stderr=subprocess.STDOUT,timeout=900)
    previous=(root/'validation/latest-simple-training-ui.txt').read_text().strip()
    previous_receipt=json.loads((Path(previous)/'receipt.json').read_text())
    assert previous_receipt['status']=='passed' and previous_receipt['isolated'] is True
    receipt['trainingFlow']='passed_previous_run' if retry_only else 'passed';receipt['trainingRun']=previous
    tests=['testLiveCompletionFailureRecovery'] if retry_only else ['testLiveActivityRestTimer','testLiveCompletionFailureRecovery','testSetEditAndReplacement']
    with (out/'live-activity.log').open('w') as log:
        run(['xcodebuild','-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+sim,
             '-derivedDataPath','/private/tmp/boji-plan-batch1-build','-resultBundlePath',str(out/'RestAndRegression.xcresult'),*BUILD_FLAGS,'-collect-test-diagnostics','never',
             *['-only-testing:BojiUITests/BojiUITests/'+test for test in tests],'CODE_SIGN_IDENTITY=-','test'],stdout=log,stderr=subprocess.STDOUT,timeout=900)
    container=Path(capture(['xcrun','simctl','get_app_container',sim,'com.jakksey.boji.fitness','data']))
    database=sqlite3.connect('file:'+str(container/'Library/Application Support/default.store')+'?mode=ro',uri=True)
    matches=[(id,json.loads(data)) for id,data in database.execute("SELECT ZID,ZPAYLOAD FROM ZLOCALRECORD WHERE ZKIND='workout'") if json.loads(data).get('title')=='第二批失败重试验收']
    assert len(matches)==1
    record_id,workout=matches[0]
    completed=[s for e in workout['exercises'] for s in e['sets'] if s['completed']]
    assert len(completed)==3, 'Retry must complete only the third set.'
    assert all(not s['completed'] for s in workout['exercises'][1]['sets'])
    mutations=database.execute('SELECT count(*) FROM ZPENDINGMUTATION WHERE ZRECORDID=?',(record_id,)).fetchone()[0]
    assert mutations==3,(mutations,'Expected exactly three successful local set commits')
    database.close()
    journal=json.loads((container/'Library/Application Support/boji-workout-commands.json').read_text())
    commands=[c for c in journal['commands'] if c['target']['recordID']==record_id]
    assert len(commands)==1 and commands[0]['status']=='applied'
    assert commands[0]['rest']['total']==210 and commands[0]['rest']['betweenExercises'] is True
    assert commands[0]['rest']['endsAt']-commands[0]['rest']['startedAt']==210
    requested=datetime.fromtimestamp(commands[0]['requestedAt']+978307200,timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    assert completed[-1]['firstCompletedAt']==requested
    (out/'retry-workout.json').write_text(json.dumps(workout,ensure_ascii=False,indent=2))
    (out/'command-receipt.json').write_text(json.dumps(commands[0],ensure_ascii=False,indent=2))
    run(['node','--import','tsx','--input-type=module','-e',"import {readFileSync} from 'node:fs';import {workoutSchema} from './service/schema.ts';workoutSchema.parse(JSON.parse(readFileSync(process.argv[1],'utf8')))",str(out/'retry-workout.json')])
    run(['xcrun','xcresulttool','export','attachments','--path',str(out/'RestAndRegression.xcresult'),'--output-path',str(out/'screenshots')],stdout=subprocess.DEVNULL)
    receipt.update(status='passed',liveActivityCases=len(tests),retryCommands=1,completedSetsAfterRetry=3,successfulLocalMutations=3,switchingRestSeconds=210,serviceSchemaAccepted=True)
except Exception as error:
    receipt.update(status='failed',error=str(error));raise
finally:
    if restore_shutdown:
        run(['xcrun','simctl','shutdown',sim],timeout=90)
    if sim and not existing:
        subprocess.run(['xcrun','simctl','shutdown',sim],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        run(['xcrun','simctl','delete',sim],stdout=subprocess.DEVNULL)
        inventory=json.loads(capture(['xcrun','simctl','list','devices','--json']))
        receipt['ownedSimulatorRemoved']=not any(d['udid']==sim for ds in inventory['devices'].values() for d in ds)
    receipt['verifiedAt']=datetime.now(timezone.utc).isoformat()
    (out/'receipt.json').write_text(json.dumps(receipt,indent=2));print(out)
