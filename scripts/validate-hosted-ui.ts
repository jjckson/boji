import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import Fastify from 'fastify';
import { AccountHub, createHostedApp } from '../service/hub.js';
import { PublicAuth } from '../service/public-auth.js';
import { invitationURL } from '../service/connection-schema.js';
import type { IdentityVerifier } from '../service/apple-identity.js';

await acquireIOS();

// 托管首次引导（F-5）与营养目标（F-3）验收：本机起一个隔离的托管 hub，按 scripts/hosted-invite.ts 的方式
// 建立邀请账号，预置合成的营养目标与一餐；App 从未连接状态进入引导、确认托管邀请、生成 Agent 连接码、
// 在饮食页看到达成情况并修改目标。只用合成资料；不连接个人工作区，不启动模型执行端，不开放公网。
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(simulatorID, '请设置 BOJI_PLAN_SIMULATOR_ID 为专用测试模拟器。');
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'), '只能使用专用测试模拟器。');
const root = resolve('validation/hosted-ui-' + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
const port = 8796, baseURL = 'http://localhost:' + port, issuer = 'http://localhost:' + (port + 1) + '/boji';
const noAppleLogin: IdentityVerifier = {async verify() {throw new Error('验收不使用 Apple 登录');}};
const auth = new PublicAuth(resolve(root, 'public-auth', 'oauth.sqlite'), issuer, issuer + '/mcp');
const hub = new AccountHub(resolve(root, 'hub'));
const app = createHostedApp(hub, {verifier: noAppleLogin, publicAuth: auth, mcpURL: issuer + '/mcp'});

const label = '模拟器验收', account = hub.createInvitedAccount(label);
const tenant = hub.tenant(account.accountID), seeder = tenant.store.createClient('合成资料写入', 'owner');
const seededTargets = {caloriesKcal: 2000, proteinG: 120, basis: '合成验收：Agent 按体重建议'};
tenant.store.saveRecord({id: 'profile', kind: 'profile', expectedVersion: 0, requestID: randomUUID(),
  data: {goal: '合成软件测试，不代表个人情况。', trainingPreferences: '', dietPreferences: '', notes: '', nutritionTargets: seededTargets}}, {actor: seeder});
tenant.store.saveRecord({id: 'meal-today', kind: 'meal', expectedVersion: 0, requestID: randomUUID(),
  data: {title: '合成午餐', occurredAt: new Date().toISOString(), status: 'eaten', notes: '', attachmentIDs: [],
    foods: [{id: 'food-1', name: '合成鸡胸饭', quantity: '一份', caloriesKcal: {value: 900, source: 'user'}, proteinG: {value: 60, source: 'user'}}]}}, {actor: seeder});
const pairing = tenant.store.createPairing('我的 iPhone', 'owner');
const invitation = invitationURL({version: 1, serviceName: '波吉托管 · ' + label, baseURL, code: account.accountID + '.' + pairing.code, expiresAt: pairing.expiresAt});

const checks: Record<string, boolean> = {phonePaired: false, agentCodeIssued: false, targetsEditedOnPhone: false};
const triggerToken = randomUUID(), control = Fastify({logger: false});
control.addHook('onRequest', async (request, reply) => {
  if (request.headers['x-validation-token'] !== triggerToken) return reply.code(403).send({error: 'invalid_validation_token'});
});
control.post('/__hosted-validation/agent-code', async () => {
  const clients = tenant.store.listClients();
  assert.ok(clients.some(c => c.role === 'owner' && c.deviceKind === 'phone' && !c.revoked), '手机应以 owner 身份登记为设备。'); checks.phonePaired = true;
  assert.ok(clients.some(c => c.role === 'agent' && !c.revoked), 'App 生成连接码后，账号内应有一个 Agent 身份。'); checks.agentCodeIssued = true;
  return {ok: true};
});
control.post('/__hosted-validation/targets', async () => {
  let profile: any;
  for (let attempt = 0; attempt < 30; attempt++) {
    profile = tenant.store.getRecord('profile');
    if (profile.data.nutritionTargets?.proteinG === 150) break;
    await new Promise(done => setTimeout(done, 500));
  }
  assert.deepEqual(profile.data.nutritionTargets, {caloriesKcal: 2000, proteinG: 150}, '蛋白质改为 150，热量保留，依据随数值改动清除。');
  assert.equal(profile.data.goal, '合成软件测试，不代表个人情况。');
  checks.targetsEditedOnPhone = true;
  return {ok: true};
});

const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let runner: ReturnType<typeof spawn> | undefined;
try {
  writeFileSync(connectionFile, JSON.stringify({invitationURL: invitation, validationURL: 'http://localhost:' + (port + 2) + '/__hosted-validation', triggerToken, accountLabel: label}), {mode: 0o600});
  await app.listen({host: '127.0.0.1', port});
  await control.listen({host: '127.0.0.1', port: port + 2});
  readySimulator(simulatorID, device.state === 'Shutdown');
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'}); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
  // Keychain items outlive an uninstall; without this the App keeps an earlier run's credentials and is never "unconnected".
  // Only the dedicated validation simulator (checked above) is reset.
  execFileSync('/usr/bin/xcrun', ['simctl', 'keychain', simulatorID, 'reset']);
  const extra = process.env.BOJI_SKIP_TEST_DIAGNOSTICS === '1' ? ['-collect-test-diagnostics', 'never'] : [];
  runner = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID,
    '-derivedDataPath', '/private/tmp/boji-training-ui-build', '-resultBundlePath', resolve(root, 'HostedReview.xcresult'), ...extra,
    '-only-testing:BojiUITests/BojiUITests/testHostedOnboardingAndNutritionTargets', 'CODE_SIGN_IDENTITY=-', 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  assert.equal(await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);}), 0, '托管引导验收失败：' + root);
  assert.ok(Object.values(checks).every(Boolean), '服务端检查未全部完成：' + JSON.stringify(checks));
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'HostedReview.xcresult'), '--output-path', resolve(root, 'screenshots')], {stdio: 'pipe'});
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', isolated: true, syntheticFixtures: true, simulatorID, accountID: account.accountID,
    ...checks, cameraScan: false, appleSignIn: false, publicGatewayStarted: false, verifiedAt: new Date().toISOString(), modelWorkerStartedByTest: false}, null, 2));
  writeFileSync('validation/latest-hosted-ui.txt', root); console.log('托管引导与营养目标验收通过：' + root);
} catch (error) {
  writeFileSync(resolve(root, 'failure.json'), JSON.stringify({error: String(error), checks}, null, 2)); throw error;
} finally {
  runner?.kill('SIGTERM'); await control.close(); await app.close(); auth.close();
  if (previousConnection) writeFileSync(connectionFile, previousConnection, {mode: 0o600}); else if (existsSync(connectionFile)) unlinkSync(connectionFile);
}
