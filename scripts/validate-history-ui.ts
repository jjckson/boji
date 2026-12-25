import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

await acquireIOS();

// 动作历史、纪录与「在我的 Agent 里问」验收：隔离资料库写入 shared/fixtures/analytics-cases.json 的合成训练，
// App 在「我的」看到训练量与动作纪录，进入卧推历史核对纪录；Agent 栏点提示后打开外部浏览器。
// 只用合成资料；不连接个人工作区，不启动模型执行端。
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(simulatorID, '请设置 BOJI_PLAN_SIMULATOR_ID 为专用测试模拟器。');
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'), '只能使用专用测试模拟器。');
const root = resolve('validation/history-ui-' + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
const store = new Store(resolve(root, 'data')), app = createApp(store);
const owner = store.createClient('合成纪录验收', 'owner');
store.saveRecord({id: 'profile', kind: 'profile', expectedVersion: 0, requestID: randomUUID(),
  data: {goal: '合成软件测试，不代表个人情况。', trainingPreferences: '', dietPreferences: '', notes: ''}}, {actor: owner});

// 整周平移 fixture，使「上一周」的训练落在真实的上一周；排除会随运行日期变化的计划与未来训练。
const fixture = JSON.parse(readFileSync('shared/fixtures/analytics-cases.json', 'utf8'));
const mondayOf = (date: Date) => { const d = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate())); d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7)); return d; };
const shanghai = (iso: string | Date) => new Date(new Date(iso).getTime() + 8 * 3600000);
const shiftWeeks = Math.round((mondayOf(shanghai(new Date())).getTime() - mondayOf(shanghai(fixture.asOf)).getTime()) / (7 * 86400000));
const shift = (iso: string) => new Date(new Date(iso).getTime() + shiftWeeks * 7 * 86400000).toISOString();
const seeded: string[] = [];
for (const record of fixture.workouts) {
  if (['w-future', 'w-planned'].includes(record.id)) continue;
  const data = {...record.data, occurredAt: shift(record.data.occurredAt)};
  if (new Date(data.occurredAt) > new Date()) continue;   // 本周尚未到来的日子
  const saved = store.saveRecord({id: record.id, kind: 'workout', data, expectedVersion: 0, requestID: randomUUID()}, {actor: owner}) as any;
  if (record.archived) store.archiveRecord(record.id, saved.version, randomUUID(), {actor: owner});
  seeded.push(record.id);
}
assert.ok(seeded.includes('w-push-1013') && seeded.includes('w-archived'), '上一周的卧推与归档训练必须写入。');

const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let runner: ReturnType<typeof spawn> | undefined;
try {
  const pair = store.createPairing('合成纪录验收模拟器', 'owner');
  writeFileSync(connectionFile, JSON.stringify({baseURL: 'http://localhost:8795', code: pair.code, triggerToken: randomUUID()}), {mode: 0o600});
  await app.listen({host: '127.0.0.1', port: 8795});
  readySimulator(simulatorID, device.state === 'Shutdown');
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'}); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
  runner = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID,
    '-derivedDataPath', '/private/tmp/boji-training-ui-build', '-resultBundlePath', resolve(root, 'HistoryReview.xcresult'),
    '-only-testing:BojiUITests/BojiUITests/testExerciseHistoryAndAgentAsk', 'CODE_SIGN_IDENTITY=-', 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  assert.equal(await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);}), 0, '动作历史验收失败：' + root);
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'HistoryReview.xcresult'), '--output-path', resolve(root, 'screenshots')], {stdio: 'pipe'});
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', isolated: true, syntheticFixtures: true, simulatorID, shiftWeeks, seeded,
    verifiedAt: new Date().toISOString(), modelWorkerStartedByTest: false}, null, 2));
  writeFileSync('validation/latest-history-ui.txt', root); console.log('动作历史与 Agent 提问验收通过：' + root);
} catch (error) {
  writeFileSync(resolve(root, 'failure.json'), JSON.stringify({error: String(error)}, null, 2)); throw error;
} finally {
  runner?.kill('SIGTERM'); await app.close();
  if (previousConnection) writeFileSync(connectionFile, previousConnection, {mode: 0o600}); else if (existsSync(connectionFile)) unlinkSync(connectionFile);
}
