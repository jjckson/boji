import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

await acquireIOS();

// 计划页换动作验收：隔离资料库预置一个两动作的循环计划（腿举、高位下拉）。App 在计划页右滑第一个动作，
// 直接打开换动作（不先进入训练页），候选不问原因、按同肌群排序，确认后进入训练并定位到新动作。
// 只用合成资料；不连接个人工作区，不启动模型执行端。
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(simulatorID, '请设置 BOJI_PLAN_SIMULATOR_ID 为专用测试模拟器。');
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'), '只能使用专用测试模拟器。');
const root = resolve('validation/plan-swap-ui-' + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
const store = new Store(resolve(root, 'data')), app = createApp(store);
const owner = store.createClient('合成换动作验收', 'owner');
const template = (exercises: any[]) => ({weekdays: [], exercises});
store.saveRecord({id: 'plan-swap', kind: 'page', expectedVersion: 0, requestID: randomUUID(), data: {title: '合成换动作计划', category: 'training_plan', body: '', linkedRecordIDs: [], active: true,
  trainingProgram: {schedule: 'cycle', days: [{id: 'day-1', title: '合成下肢与背', rest: false, notes: '', template: template([
    {name: '腿举', kind: 'strength', catalogID: 'leg-press', setCount: 3, targetReps: 12},
    {name: '高位下拉', kind: 'strength', catalogID: 'lat-pulldown', setCount: 3, targetReps: 10},
  ])}]}}}, {actor: owner});
store.saveRecord({id: 'profile', kind: 'profile', expectedVersion: 0, requestID: randomUUID(),
  data: {goal: '合成软件测试，不代表个人情况。', trainingPreferences: '', dietPreferences: '', notes: '', activeTrainingProgramID: 'plan-swap'}}, {actor: owner});

const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let runner: ReturnType<typeof spawn> | undefined;
try {
  const pair = store.createPairing('合成换动作验收模拟器', 'owner');
  writeFileSync(connectionFile, JSON.stringify({baseURL: 'http://localhost:8801', code: pair.code}), {mode: 0o600});
  await app.listen({host: '127.0.0.1', port: 8801});
  readySimulator(simulatorID, device.state === 'Shutdown');
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'}); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
  execFileSync('/usr/bin/xcrun', ['simctl', 'keychain', simulatorID, 'reset']);
  const extra = process.env.BOJI_SKIP_TEST_DIAGNOSTICS === '1' ? ['-collect-test-diagnostics', 'never'] : [];
  runner = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID,
    '-derivedDataPath', '/private/tmp/boji-training-ui-build', '-resultBundlePath', resolve(root, 'PlanSwapReview.xcresult'), ...extra,
    '-only-testing:BojiUITests/BojiUITests/testPlanSwipeReplacement', 'CODE_SIGN_IDENTITY=-', 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  assert.equal(await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);}), 0, '计划页换动作验收失败：' + root);
  const workout = store.listRecords('workout')[0] as any;
  assert.ok(workout && workout.data.exercises.some((e: any) => e.replacesExerciseID && e.sourceExerciseIndex === 0), '服务端应收到带替换来源的训练。');
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'PlanSwapReview.xcresult'), '--output-path', resolve(root, 'screenshots')], {stdio: 'pipe'});
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', isolated: true, syntheticFixtures: true, simulatorID, replacementSynced: true, verifiedAt: new Date().toISOString(), modelWorkerStartedByTest: false}, null, 2));
  writeFileSync('validation/latest-plan-swap-ui.txt', root); console.log('计划页换动作验收通过：' + root);
} catch (error) {
  writeFileSync(resolve(root, 'failure.json'), JSON.stringify({error: String(error)}, null, 2)); throw error;
} finally {
  runner?.kill('SIGTERM'); await app.close();
  if (previousConnection) writeFileSync(connectionFile, previousConnection, {mode: 0o600}); else if (existsSync(connectionFile)) unlinkSync(connectionFile);
}
