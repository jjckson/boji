import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import Fastify from 'fastify';
import { AccountHub, createHostedApp } from '../service/hub.js';
import { claimInvite } from '../service/agent-access.js';

await acquireIOS();

// Agent 栏验收：隔离资料库里由一个外部 Agent 登记任务、写一条笔记并交回结果；
// App 在 Agent 栏看到连接与动态，撤销这次修改并暂停写入。只用合成资料，不连接个人工作区。
const legacy = process.argv.includes('--legacy');
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(simulatorID, '请设置 BOJI_PLAN_SIMULATOR_ID 为专用测试模拟器。');
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'), '只能使用专用测试模拟器。');
const root = resolve('validation/agent-ui-' + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
// Agent 链接指向一个不存在的公网地址：只验证生成、显示一次和撤销，不真的对外开放。
const hub = new AccountHub(resolve(root, 'hub'), {agentLinkBase: 'https://boji-validation.invalid/boji'});
const account = hub.createInvitedAccount('合成 Agent 验收');
hub.db.prepare('UPDATE accounts SET email=? WHERE id=?').run('agent-inbox@example.test', account.accountID);
const tenant = hub.tenant(account.accountID), store = tenant.store, app = createHostedApp(hub, {});
const control = Fastify(), triggerToken = randomUUID();
let inviteURL = '';
tenant.app.addHook('onSend', async (req, reply, payload) => {
  if (req.method === 'POST' && req.url === '/v1/agent/invites' && reply.statusCode < 300) {
    inviteURL = JSON.parse(String(payload)).url;
  }
  return payload;
});
control.get('/claim', async (req, reply) => {
  if (req.headers['x-validation-token'] !== triggerToken) return reply.code(403).send({});
  assert.match(inviteURL, /^https:\/\/boji-validation\.invalid\/boji\/i\/[^/]+\/mcp$/);
  const token = inviteURL.split('/i/')[1]!.split('/')[0]!.split('.').at(-1)!;
  const claim = claimInvite(store, token, {clientName: 'ChatGPT', origin: 'https://chatgpt.com'});
  return {url: inviteURL, id: claim.approvalID, code: claim.code};
});
if (legacy) tenant.app.addHook('onRequest', async (request, reply) => {
  if (request.url.startsWith('/v1/agent/activity') || /^\/v1\/tasks\/[^/]+\/undo$/.test(request.url)) {
    return reply.code(404).send({error: 'legacy_route_missing', message: '隔离验证：模拟旧版资料服务。'});
  }
});
const owner = store.createClient('合成 Agent 验收', 'owner'), agent = store.createClient('Claude 桌面', 'agent');
store.saveRecord({id: 'profile', kind: 'profile', expectedVersion: 0, requestID: randomUUID(), data: {goal: '合成软件测试，不代表个人情况。', trainingPreferences: '', dietPreferences: '', notes: ''}}, {actor: owner});
const task = store.beginExternal({provider: 'claude', prompt: '读一下我最近的训练，写一条复盘笔记。', contextIDs: [], requestID: randomUUID()}, agent) as any;
// 让同一任务的一项修改落到最近 500 条以外，验证旧后端兼容路径仍会撤销整个任务。
store.saveRecord({id: 'agent-older-note', kind: 'page', expectedVersion: 0, requestID: randomUUID(),
  data: {title: '合成复盘 · 较早修改', category: 'note', active: false, body: '同一任务的较早修改，不能在整批撤销时遗漏。', linkedRecordIDs: []}}, {actor: agent, taskID: task.id});
for (let index = 0; index < 501; index++) {
  store.saveRecord({id: 'profile', kind: 'profile', expectedVersion: index + 1, requestID: randomUUID(),
    data: {goal: '合成软件测试，不代表个人情况。', trainingPreferences: '', dietPreferences: '', notes: '隔离历史填充 ' + index}}, {actor: owner});
}
const note = store.saveRecord({id: 'agent-note', kind: 'page', expectedVersion: 0, requestID: randomUUID(),
  data: {title: '合成复盘 · Agent 写入', category: 'note', active: false, body: '这是 Agent 栏验收写入的合成笔记。', linkedRecordIDs: []}}, {actor: agent, taskID: task.id}) as any;
const plan = {title: '合成训练说明', category: 'note', active: false, body: '第一版训练说明', linkedRecordIDs: []};
store.saveRecord({id: 'agent-edited-note', kind: 'page', expectedVersion: 0, requestID: randomUUID(), data: plan}, {actor: owner});
// A real update exercises the before/after preview in the same batch as the created notes.
store.saveRecord({id: 'agent-edited-note', kind: 'page', expectedVersion: 1, requestID: randomUUID(),
  data: {...plan, body: '第二版训练说明'}}, {actor: agent, taskID: task.id});
store.finishExternal({taskID: task.id, requestID: randomUUID(), result: {schemaVersion: '1.0', summary: '写好了一条本周复盘笔记。', questions: [], referencedRecordIDs: ['agent-note'],
  evidence: [{recordID: 'agent-note', version: note.version ?? note.record?.version ?? 1}]}}, agent);
const when = new Date().toISOString();
store.saveRecord({id: 'agent-reviewed-workout', kind: 'workout', expectedVersion: 0, requestID: randomUUID(),
  data: {title: '合成背部训练', occurredAt: when, endedAt: when, status: 'completed', notes: '',
    exercises: [{id: 'agent-review-exercise', name: '高位下拉', kind: 'strength', sets: [{id: 'agent-review-set', reps: 10, weightKg: 40, completed: true}]}]}}, {actor: owner});
const review = store.beginExternal({provider: 'claude', prompt: '复盘本次训练，只读', contextIDs: ['agent-reviewed-workout'],
  requestID: randomUUID()}, agent);
store.finishExternal({taskID: review.id, requestID: randomUUID(), result: {schemaVersion: '1.0',
  summary: '高位下拉最后一组也保持了节奏。下次保持这个重量，留意最后两次动作的控制。',
  questions: [], referencedRecordIDs: ['agent-reviewed-workout'], evidence: [{recordID: 'agent-reviewed-workout', version: 1}]}}, agent);
const eventID = randomUUID();
store.db.prepare('INSERT INTO routine_followups(event_id,hook_id,record_id) VALUES(?,?,?)').run(eventID, randomUUID(), 'agent-reviewed-workout');
const followup = store.beginExternal({provider: 'other', prompt: '训练后简报', contextIDs: [], routineEventID: eventID,
  requestID: randomUUID()}, agent);
store.finishExternal({taskID: followup.id, requestID: randomUUID(), result: {schemaVersion: '1.0',
  summary: '训练已记录，补充感受后可判断后半程疲劳。',
  questions: ['最后两组最先觉得哪里累？'], referencedRecordIDs: ['agent-reviewed-workout'],
  evidence: [{recordID: 'agent-reviewed-workout', version: 1}]}}, agent);
const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let runner: ReturnType<typeof spawn> | undefined;
try {
  const pair = store.createPairing('合成 Agent 验收模拟器', 'owner');
  await app.listen({host: '127.0.0.1', port: 0});
  await control.listen({host: '127.0.0.1', port: 0});
  const baseURL = 'http://localhost:' + (app.server.address() as {port: number}).port;
  const validationURL = 'http://localhost:' + (control.server.address() as {port: number}).port + '/claim';
  writeFileSync(connectionFile, JSON.stringify({baseURL, code: account.accountID + '.' + pair.code, validationURL, triggerToken, followupID: followup.id, beforeAfter: true}), {mode: 0o600});
  // 让外部 Agent 的凭据有一次真实请求，服务端支持时会记下最近使用时间。
  await fetch(baseURL + '/v1/agent/contract', {headers: {authorization: 'Bearer ' + account.accountID + '.' + agent.token}});
  const activityResponse = await fetch(baseURL + '/v1/agent/activity', {headers: {authorization: 'Bearer ' + account.accountID + '.' + owner.token}});
  assert.equal(activityResponse.status, legacy ? 404 : 200);
  if (!legacy) {
    const activity = await activityResponse.json() as any;
    assert.equal(activity.groups?.[0]?.taskID, task.id, '服务端 Agent 动态没有返回外部任务。');
  }
  assert.ok(store.listClients().find((client: any) => client.id === agent.id)?.lastSeenAt, '外部 Agent 的最近使用时间没有记录。');
  readySimulator(simulatorID, device.state === 'Shutdown');
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'}); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
  runner = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID,
    '-derivedDataPath', '/private/tmp/boji-training-ui-build', '-resultBundlePath', resolve(root, 'AgentReview.xcresult'),
    '-only-testing:BojiUITests/BojiUITests/testAgentTab', ...(process.env.BOJI_SKIP_TEST_DIAGNOSTICS === '1' ? ['-collect-test-diagnostics', 'never'] : []), 'CODE_SIGN_IDENTITY=-', 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  assert.equal(await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);}), 0, 'Agent 栏验收失败：' + root);
  assert.equal(store.getRecord('agent-note').archived, true, '撤销 Agent 新建的笔记后应归档。');
  assert.equal(store.getRecord('agent-older-note').archived, true, '整批撤销不能遗漏最近历史窗口以外的同任务修改。');
  assert.equal((store.getRecord('agent-edited-note').data as typeof plan).body, '第一版训练说明');
  const savedFollowup = store.routineQuestions().find(question => question.id === followup.id);
  assert.equal(savedFollowup?.answer, 'Grip tired in the final two sets.');
  assert.equal(store.status().agentPaused, true, '界面关闭写入后服务端应处于暂停状态。');
  const connected = store.listClients().filter((client: any) => client.via);
  assert.deepEqual(connected.map((client: any) => [client.name, client.via, client.revoked]).sort(), [['dots', 'invite', true]],
    '邀请批准后应生成独立身份并在撤销后失效；链接应等待首次确认。');
  const kinds = (store.db.prepare("SELECT kinds FROM clients WHERE via='invite'").get() as any).kinds;
  assert.deepEqual(JSON.parse(kinds), ['workout', 'meal', 'page', 'profile'], '邀请应只开放界面勾选的资料。');
  assert.equal(store.db.prepare("SELECT COUNT(*) AS count FROM clients WHERE via='link'").get()!.count, 0);
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'AgentReview.xcresult'), '--output-path', resolve(root, 'screenshots')], {stdio: 'pipe'});
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', isolated: true, syntheticFixtures: true, simulatorID, verifiedAt: new Date().toISOString(),
    legacyCompatibility: legacy, externalTaskID: task.id, noteArchivedByUndo: true, olderTaskChangeAlsoUndone: true, agentPaused: true, agentInviteApprovedOnPhone: true, agentInviteRevoked: true, inviteOnlyEntry: true, readOnlyReviewLinked: true}, null, 2));
  writeFileSync('validation/latest-agent-ui.txt', root); console.log('Agent 栏验证通过：' + root);
} catch (error) {
  writeFileSync(resolve(root, 'failure.json'), JSON.stringify({error: String(error)}, null, 2)); throw error;
} finally {
  runner?.kill('SIGTERM'); await control.close(); await app.close();
  if (previousConnection) writeFileSync(connectionFile, previousConnection, {mode: 0o600}); else if (existsSync(connectionFile)) unlinkSync(connectionFile);
}
