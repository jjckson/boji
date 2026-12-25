import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

await acquireIOS();

// Extends a passed, isolated simple-UI run. Never connects to a personal workspace.
const previous = readFileSync('validation/latest-simple-training-ui.txt', 'utf8').trim();
const receipt = JSON.parse(readFileSync(resolve(previous, 'receipt.json'), 'utf8'));
assert.equal(receipt.status, 'passed'); assert.equal(receipt.isolated, true);
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(simulatorID, 'Set BOJI_PLAN_SIMULATOR_ID to the same dedicated simulator used by --simple-ui.');
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'));
const root = resolve('validation/design-ui-' + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
cpSync(resolve(previous, 'data'), resolve(root, 'data'), {recursive: true});
const store = new Store(resolve(root, 'data')), app = createApp(store), actor = store.createClient('合成设计验收', 'owner');
const save = (id: string, kind: 'workout' | 'meal', data: unknown) => store.saveRecord({id, kind, data, expectedVersion: 0, requestID: randomUUID()}, {actor});
// 当天饮食页只显示本地今天：夜间运行也不能把 +2 小时的备选餐放到明天。
const at = (hours: number) => {
  const start = new Date(); start.setHours(0, 0, 0, 0);
  const end = new Date(start); end.setDate(end.getDate() + 1);
  return new Date(Math.max(start.getTime(), Math.min(end.getTime() - 1, Date.now() + hours * 3600000))).toISOString();
};
const nutrient = (value: number, source = 'label') => ({value, source, basis: '合成软件测试资料'});
save('design-heatmap', 'workout', {title: '合成热图验收 · 非个人训练', occurredAt: at(-1), status: 'completed', notes: '仅在隔离验证资料库使用。', exercises: [
  ['chest', 5], ['back', 6], ['shoulders', 10], ['legs', 14], ['glutes', 3], ['core', 9],
].map(([bodyPart, count]) => ({id: randomUUID(), name: '合成肌群 ' + bodyPart, bodyPart, kind: 'strength', sets: Array.from({length: Number(count)}, () => ({id: randomUUID(), completed: true, firstCompletedAt: at(-1)}))}))});
for (const [id, status, hours] of [['eaten', 'eaten', -3], ['planned', 'planned', 1], ['candidate', 'candidate', 2]] as const) {
  save('design-' + id, 'meal', {title: '合成验收餐 · ' + status, status, occurredAt: at(hours), notes: '仅用于界面验收。', attachmentIDs: [], foods: status === 'eaten' ? [
    {id: randomUUID(), name: '合成主食', quantity: '测试份量', caloriesKcal: nutrient(320), proteinG: nutrient(10), carbsG: nutrient(60), fatG: nutrient(3)},
    {id: randomUUID(), name: '合成饮品', quantity: '测试份量', caloriesKcal: nutrient(100, 'agent_estimate'), proteinG: nutrient(8, 'agent_estimate'), carbsG: nutrient(10), fatG: nutrient(4)},
  ] : [{id: randomUUID(), name: '尚未吃的合成食物', quantity: '测试份量', caloriesKcal: nutrient(500)}]});
}
const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let runner: ReturnType<typeof spawn> | undefined;
try {
  // Xcode bundles this resource for every selected UI test, even when the test uses cached pairing.
  const pair = store.createPairing('合成设计验收模拟器', 'owner');
  writeFileSync(connectionFile, JSON.stringify({baseURL: 'http://localhost:8791', code: pair.code, triggerToken: randomUUID()}), {mode: 0o600});
  await app.listen({host: '127.0.0.1', port: 8791});
  readySimulator(simulatorID, device.state === 'Shutdown');
  // Reset only the app on the named test device. Re-pair against the copied fixture store.
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'}); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
  runner = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID,
    '-derivedDataPath', '/private/tmp/boji-training-ui-build', '-resultBundlePath', resolve(root, 'DesignReview.xcresult'),
    '-only-testing:BojiUITests/BojiUITests/testGymModeReview', ...(process.env.BOJI_SKIP_TEST_DIAGNOSTICS === '1' ? ['-collect-test-diagnostics', 'never'] : []), 'CODE_SIGN_IDENTITY=-', 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  assert.equal(await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);}), 0, 'Design review failed: ' + root);
  assert.equal(store.taskRows().length, 0);
  assert.deepEqual(store.getRecord('five-day').data, receipt.result.program.data);
  assert.deepEqual(store.getRecord('historical').data, receipt.result.historical.data);
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', isolated: true, syntheticFixtures: true, simulatorID,
    verifiedAt: new Date().toISOString(), sourceRun: previous, modelWorkerStarted: false, expectedWeeklySets: 52, expectedWeeklySessions: 3, expectedKnownCalories: 420,
    physicalCameraVerified: false, physicalHapticsVerified: false, sourcePlansUnchanged: true, modelTasks: 0}, null, 2));
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'DesignReview.xcresult'), '--output-path', resolve(root, 'screenshots'), '--filter', '*.png'], {stdio: 'pipe'});
  writeFileSync('validation/latest-design-ui.txt', root); console.log('设计与休息计时验证通过：' + root);
} catch (error) {
  writeFileSync(resolve(root, 'failure.json'), JSON.stringify({error: String(error)}, null, 2)); throw error;
} finally {
  runner?.kill('SIGTERM');
  try { await app.close(); } // createApp owns Store.close().
  finally {
    if (previousConnection) writeFileSync(connectionFile, previousConnection, {mode: 0o600});
    else if (existsSync(connectionFile)) unlinkSync(connectionFile);
  }
}
