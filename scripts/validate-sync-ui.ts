import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import Fastify from 'fastify';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { runtimeRoot } from '../service/paths.js';

if (!process.argv.includes('--physical')) await acquireIOS();

const physical = process.argv.includes('--physical');
const legacyReceipts = process.argv.includes('--legacy-receipts');
assert.ok(!physical || !legacyReceipts, 'Legacy receipt emulation is isolated-simulator only.');
const deviceID = physical ? process.env.BOJI_PHYSICAL_DEVICE_ID : process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(deviceID, physical ? 'Set BOJI_PHYSICAL_DEVICE_ID.' : 'Set BOJI_PLAN_SIMULATOR_ID to a dedicated Boji Plan UI Validation simulator.');
let wasBooted = false;
if (!physical) {
  const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], {encoding: 'utf8'}));
  const device = (Object.values(inventory.devices).flat() as any[]).find(d => d.udid === deviceID);
  assert.ok(device?.name.startsWith('Boji Plan UI Validation'), 'Never reset an ordinary simulator.');
  wasBooted = device.state === 'Booted';
}
const root = resolve('validation/sync-' + (physical ? 'physical-' : 'isolated-') + Date.now()); mkdirSync(root, {recursive: true, mode: 0o700});
const resource = resolve('ios/BojiUITests/ValidationConnection.json');
const previous = existsSync(resource) ? readFileSync(resource) : undefined;
const triggerToken = randomUUID(), client = new Client({name: physical ? 'current-codex-physical-roundtrip' : 'isolated-sync-roundtrip', version: '1.0'});
const store = physical ? undefined : new Store(resolve(root, 'data'));
const fixture = store ? createApp(store) : undefined;
const control = Fastify({logger: false});
let online = false, runner: ReturnType<typeof spawn> | undefined, taskID: string | undefined, testRecordID: string | undefined;
const noteTitle = '同步验收（测试笔记）' + Date.now();
let phoneToMCP = false, mcpToPhone = false, cleanupVerified = false;
const call = async (name: string, args: Record<string, unknown>) => {
  const response = await client.callTool({name, arguments: args});
  assert.ok(!response.isError, name + ': ' + JSON.stringify(response));
  return response.structuredContent as any;
};
async function begin(contextIDs: string[]) {
  taskID = (await call('begin_external_task', {prompt: '验证手机与当前 Codex 的 MCP 双向同步。只改指定测试资料，完成后归档测试笔记。', provider: 'codex', contextIDs, requestID: randomUUID()})).task.id;
}
async function finish(id: string, version: number) {
  await call('finish_external_task', {taskID, requestID: randomUUID(), status: 'succeeded', result: {schemaVersion: '1.0', summary: '双向同步测试已完成；仅使用明确标识的测试资料。', questions: [], referencedRecordIDs: [id], evidence: [{recordID: id, version}]}}); taskID = undefined;
}
const agent = async () => {
  if (physical) {
    let record: any;
    for (let attempt = 0; attempt < 30; attempt++) {
      const found = await call('list_records', {kind: 'page', query: noteTitle});
      record = found.records.find((r: any) => r.data.title === noteTitle);
      if (record) break;
      await new Promise(done => setTimeout(done, 500));
    }
    assert.ok(record, 'Phone-created note never reached MCP');
    record = await call('get_record', {id: record.id});
    assert.equal(record.data.body, 'Phone to MCP sync test.'); phoneToMCP = true; testRecordID = record.id;
    await begin([record.id]);
    const saved = await call('save_page', {taskID, id: record.id, data: {...record.data, body: 'MCP to iPhone sync confirmed.'}, expectedVersion: record.version, requestID: randomUUID()});
    await finish(saved.id, saved.version);
    return {recordID: saved.id};
  }
  const record = await call('get_record', {id: 'profile'});
  assert.equal(record.data.goal, '手机写入验收 · 合成资料'); phoneToMCP = true;
  await begin(['profile']);
  // nutritionTargets is a field this iPhone build may not model; the phone must keep it when it saves later (F-0).
  const saved = await call('save_profile', {taskID, id: 'profile', data: {...record.data, goal: 'Agent 回写验收 · 合成资料', nutritionTargets: preservedTargets}, expectedVersion: record.version, requestID: randomUUID()});
  await finish(saved.id, saved.version);
  return {recordID: saved.id};
};
const preservedTargets = {proteinG: 140, basis: '合成验收：手机保存后必须保留'};
let fieldPreserved = false;
const preserved = async () => {
  assert.ok(!physical);
  let record: any;
  for (let attempt = 0; attempt < 30; attempt++) {
    record = await call('get_record', {id: 'profile'});
    if (String(record.data.goal).includes('手机二次修改')) break;
    await new Promise(done => setTimeout(done, 500));
  }
  assert.ok(String(record.data.goal).includes('手机二次修改'), 'Second phone edit never reached the service');
  assert.deepEqual(record.data.nutritionTargets, preservedTargets, 'Phone save dropped a field it does not model');
  fieldPreserved = true;
  return {ok: true};
};
control.addHook('onRequest', async (request, reply) => {
  if (request.headers['x-validation-token'] !== triggerToken) return reply.code(403).send({error: 'invalid_validation_token'});
});
control.post('/__sync-validation/online', async () => {online = true; return {ok: true};});
control.post('/__sync-validation/offline', async () => {assert.ok(!physical); online = false; return {ok: true};});
control.post('/__sync-validation/agent', agent);
control.post('/__sync-validation/verified', async () => {mcpToPhone = true; return {ok: true};});
control.post('/__sync-validation/preserved', preserved);
control.post('/__sync-validation/cleanup', async () => {
  assert.ok(physical && testRecordID); const record = await call('get_record', {id: testRecordID});
  await begin([record.id]);
  const archived = await call('archive_record', {taskID, id: record.id, expectedVersion: record.version, requestID: randomUUID()});
  await finish(archived.id, archived.version); cleanupVerified = (await call('get_record', {id: record.id})).archived;
  return {ok: true};
});
try {
  let baseURL = 'http://localhost:8793', code = '';
  if (fixture && store) {
    fixture.addHook('onRequest', async (request, reply) => {
      if (legacyReceipts && ['/v1/devices/self', '/v1/sync/receipts', '/v1/sync/delivery'].includes(request.url)) return reply.code(404).send({error: 'legacy_receipts_unavailable', message: '隔离验收：旧服务不提供手机回执'});
      if (!online && (request.url === '/v1/status' || request.url === '/v1/records')) return reply.code(503).send({error: 'synthetic_offline', message: '隔离验证：模拟资料服务中断'});
    });
    await fixture.listen({host: '127.0.0.1', port: 8793});
    const actor = store.createClient('合成 MCP 验收', 'agent'); code = store.createPairing('合成同步模拟器', 'owner').code;
    await client.connect(new StreamableHTTPClientTransport(new URL(baseURL + '/mcp'), {requestInit: {headers: {Authorization: 'Bearer ' + actor.token}}}));
  } else {
    const host = execFileSync('/usr/sbin/scutil', ['--get', 'LocalHostName'], {encoding: 'utf8'}).trim();
    baseURL = 'http://' + host + '.local:8787';
    await client.connect(new StdioClientTransport({command: process.execPath, args: [resolve(runtimeRoot, 'application/dist/scripts/mcp-bridge.js')], env: {...process.env, BOJI_CREDENTIAL_SERVICE: 'com.boji.desktop.codex'}, stderr: 'pipe'}));
  }
  await control.listen({host: physical ? '::' : '127.0.0.1', port: 8792});
  const validationURL = physical ? baseURL.replace(':8787', ':8792') : 'http://localhost:8792';
  writeFileSync(resource, JSON.stringify({baseURL, code, triggerToken, validationURL, noteTitle, legacyReceipts}), {mode: 0o600});
  if (!physical) {
    readySimulator(deviceID);
    try {execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', deviceID, 'com.jakksey.boji.fitness'], {stdio: 'pipe'});} catch (error: any) {if (!String(error.stderr).includes('not installed')) throw error;}
  }
  const test = physical ? 'testPhysicalSyncRoundTrip' : 'testSyncStatusAndRoundTrip';
  runner = spawn('/usr/bin/xcodebuild', [...(physical ? [] : simulatorFlags), '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=' + (physical ? 'iOS' : 'iOS Simulator') + ',id=' + deviceID,
    '-derivedDataPath', process.env.BOJI_SYNC_DERIVED_DATA ?? (physical ? '/private/tmp/boji-physical-sync-build' : '/private/tmp/boji-sync-ui-build'), '-resultBundlePath', resolve(root, 'Sync.xcresult'), '-only-testing:BojiUITests/BojiUITests/' + test,
    ...(physical ? ['-allowProvisioningUpdates'] : ['CODE_SIGN_IDENTITY=-']), 'test'], {stdio: ['ignore', 'pipe', 'pipe']});
  let log = ''; for (const stream of [runner.stdout, runner.stderr]) stream?.on('data', b => {log += b; writeFileSync(resolve(root, 'uitest.log'), log, {mode: 0o600});});
  const exitCode = await new Promise((done, reject) => {runner!.on('exit', done); runner!.on('error', reject);});
  assert.equal(exitCode, 0, 'Native sync test failed: ' + root);
  assert.ok(phoneToMCP && mcpToPhone, 'Both directions must be acknowledged');
  if (physical) assert.ok(cleanupVerified);
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({status: 'passed', physical, isolated: !physical, legacyReceipts, verifiedAt: new Date().toISOString(), deviceID, phoneToMCP, mcpToPhone, realMCPProtocol: true, manualSyncAfterMCPWrite: false, unknownFieldPreserved: physical ? null : fieldPreserved, testNoteArchived: physical ? cleanupVerified : null, modelWorkerStartedByTest: false}, null, 2));
  execFileSync('/usr/bin/xcrun', ['xcresulttool', 'export', 'attachments', '--path', resolve(root, 'Sync.xcresult'), '--output-path', resolve(root, 'screenshots'), '--filter', '*.png'], {stdio: 'pipe'});
  console.log('双向同步与状态验收通过：' + root);
} finally {
  runner?.kill('SIGTERM');
  if (taskID) {try {await call('finish_external_task', {taskID, requestID: randomUUID(), status: 'failed', error: '同步验收未完成，请检查验收日志。'}); taskID = undefined;} catch {}}
  if (physical && testRecordID && !cleanupVerified) {
    try { const record = await call('get_record', {id: testRecordID}); if (!record.archived) {await begin([record.id]); const archived = await call('archive_record', {taskID, id: record.id, expectedVersion: record.version, requestID: randomUUID()}); await finish(archived.id, archived.version);} } catch (error) {console.error('测试笔记清理未完成：', String(error));}
  }
  await client.close(); await control.close(); if (fixture) await fixture.close();
  if (previous) writeFileSync(resource, previous, {mode: 0o600}); else if (existsSync(resource)) unlinkSync(resource);
  if (!physical && !wasBooted) try {execFileSync('/usr/bin/xcrun', ['simctl', 'shutdown', deviceID]);} catch {}
}
