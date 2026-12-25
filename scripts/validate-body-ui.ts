import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import Fastify from 'fastify';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

await acquireIOS();

// 体重（F-4）验收：隔离资料库预置手动、Agent、Apple 健康三种来源的合成体重；App 在「我的」显示最新体重与
// 30 天变化，列出来源，手动记录一次后服务端收到 source=user 的记录。Apple 健康开关保持关闭（模拟器不写入健康）。
// 只用合成资料；不连接个人工作区，不启动模型执行端。
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(simulatorID, '请设置 BOJI_PLAN_SIMULATOR_ID 为专用测试模拟器。');
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'), '只能使用专用测试模拟器。');
const root = resolve('validation/body-ui-' + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
const store = new Store(resolve(root, 'data')), app = createApp(store);
const owner = store.createClient('合成体重验收', 'owner');
const daysAgo = (days: number) => new Date(Date.now() - days * 86400000).toISOString();
const seed = (id: string, data: Record<string, unknown>) => store.saveRecord({id, kind: 'body', data: {notes: '', ...data}, expectedVersion: 0, requestID: randomUUID()}, {actor: owner});
seed('body-user', {occurredAt: daysAgo(32), weightKg: 71.6, source: 'user'});
seed('body-agent', {occurredAt: daysAgo(10), weightKg: 71.0, bodyFatPercent: 18.5, source: 'agent', notes: '合成：Agent 按用户口述记录'});
seed('body-health', {occurredAt: daysAgo(1), weightKg: 70.4, source: 'healthkit', healthKitUUID: randomUUID()});

let phoneEntry = false;
const triggerToken = randomUUID(), control = Fastify({logger: false});
control.addHook('onRequest', async (request, reply) => {
  if (request.headers['x-validation-token'] !== triggerToken) return reply.code(403).send({error: 'invalid_validation_token'});
});
control.post('/__body-validation/verify', async () => {
  let created: any;
  for (let attempt = 0; attempt < 30 && !created; attempt++) {
    created = store.listRecords('body').find(record => !['body-user', 'body-agent', 'body-health'].includes(record.id));
    if (!created) await new Promise(done => setTimeout(done, 500));
  }
  assert.ok(created, '手机手动记录的体重没有同步到服务端。');
  assert.equal((created.data as any).weightKg, 69.8); assert.equal((created.data as any).source, 'user');
  assert.equal((created.data as any).healthKitUUID, undefined, '手动记录不应带 Apple 健康样本编号。');
  assert.equal(store.listRecords('body').length, 4, '不应产生重复或额外的体重记录。');
  phoneEntry = true; return {ok: true};
});

const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let runner: ReturnType<typeof spawn> | undefined;
try {
  const pair = store.createPairing('合成体重验收模拟器', 'owner');
  writeFileSync(connectionFile, JSON.stringify({baseURL: 'http://localhost:8799', code: pair.code, validationURL: 'http://localhost:8800/__body-validation', triggerToken}), {mode: 0o600});
  await app.listen({host: '127.0.0.1', port: 8799});
  await control.listen({host: '127.0.0.1', port: 8800});
  readySimulator(simulatorID, device.state === 'Shutdown');
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'}); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
  execFileSync('/usr/bin/xcrun', ['simctl', 'keychain', simulatorID, 'reset']);
  const extra = process.env.BOJI_SKIP_TEST_DIAGNOSTICS === '1' ? ['-collect-test-diagnostics', 'never'] : [];
  runner = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID,
    '-derivedDataPath', '/private/tmp/boji-training-ui-build', '-resultBundlePath', resolve(root, 'BodyReview.xcresult'), ...extra,
    '-only-testing:BojiUITests/BojiUITests/testBodyWeight', 'CODE_SIGN_IDENTITY=-', 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  assert.equal(await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);}), 0, '体重验收失败：' + root);
  assert.ok(phoneEntry, '服务端检查没有执行。');
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'BodyReview.xcresult'), '--output-path', resolve(root, 'screenshots')], {stdio: 'pipe'});
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', isolated: true, syntheticFixtures: true, simulatorID, phoneEntry,
    healthKitWritten: false, verifiedAt: new Date().toISOString(), modelWorkerStartedByTest: false}, null, 2));
  writeFileSync('validation/latest-body-ui.txt', root); console.log('体重验收通过：' + root);
} catch (error) {
  writeFileSync(resolve(root, 'failure.json'), JSON.stringify({error: String(error)}, null, 2)); throw error;
} finally {
  runner?.kill('SIGTERM'); await control.close(); await app.close();
  if (previousConnection) writeFileSync(connectionFile, previousConnection, {mode: 0o600}); else if (existsSync(connectionFile)) unlinkSync(connectionFile);
}
