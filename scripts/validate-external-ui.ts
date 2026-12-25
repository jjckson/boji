import { acquireIOS, simulatorFlags, legacyDestination } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { spawn } from 'node:child_process';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

await acquireIOS();
const destination = legacyDestination();

const root = resolve('validation/external-ui-' + Date.now());
mkdirSync(root, { recursive: true, mode: 0o700 });
const store = new Store(resolve(root, 'data')), app = createApp(store);
const owner = store.createClient('模拟器接口测试', 'owner'), agent = store.createClient('外部接口测试', 'agent');
const fixtureToken = randomUUID(), pair = store.createPairing('测试 iPhone', 'owner');
const baseURL = 'http://localhost:8789', pageID = 'external-ui-page';
store.saveRecord({ id: pageID, kind: 'page', data: { title: '外部同步测试页', category: 'note', body: '这是接口测试，不代表真实用户资料。', linkedRecordIDs: [], active: false }, expectedVersion: 0, requestID: randomUUID() }, { actor: owner });
let externalTaskID: string | undefined;
app.get('/validation/ready', async (request, reply) => {
  if (request.headers.authorization !== 'Bearer ' + fixtureToken) return reply.code(403).send({ error: 'forbidden' });
  return { streamActive: store.updates.listenerCount('update') > 0 };
});
app.post('/validation/push', async (request, reply) => {
  if (request.headers.authorization !== 'Bearer ' + fixtureToken) return reply.code(403).send({ error: 'forbidden' });
  assert.equal(externalTaskID, undefined);
  const client = new Client({ name: 'external-ui-validation', version: '0.1.0' });
  try {
    await client.connect(new StreamableHTTPClientTransport(new URL(baseURL + '/mcp'), { requestInit: { headers: { Authorization: 'Bearer ' + agent.token } } }));
    async function call(name: string, args: Record<string, unknown>) {
      const result = await client.callTool({ name, arguments: args });
      assert.notEqual(result.isError, true, name);
      return result.structuredContent as any;
    }
    const { task } = await call('begin_external_task', { provider: 'codex', prompt: '外部接口测试：更新页面并交回结果', contextIDs: [pageID], requestID: randomUUID() });
    externalTaskID = task.id;
    const prior = await call('get_record', { id: pageID });
    const updated = await call('save_page', { taskID: task.id, id: pageID, data: { ...prior.data, title: '外部同步已完成' }, expectedVersion: prior.version, requestID: randomUUID() });
    await call('finish_external_task', { taskID: task.id, requestID: randomUUID(), result: { schemaVersion: '1.0', summary: '外部修改与结果已交回波吉。', questions: [], referencedRecordIDs: [pageID], evidence: [{ recordID: pageID, version: updated.version }] } });
    return { taskID: task.id, version: updated.version };
  } finally { await client.close(); }
});
let test: ReturnType<typeof spawn> | undefined;
const stop = () => test?.kill('SIGTERM');
process.once('SIGTERM', stop); process.once('SIGINT', stop);
try {
  await app.listen({ port: 8789, host: '127.0.0.1' });
  writeFileSync('ios/BojiUITests/ValidationConnection.json', JSON.stringify({ baseURL, code: pair.code, triggerToken: fixtureToken }), { mode: 0o600 });
  console.log('验证原生 App 在关闭轮询时接收外部修改和结果；测试资料库与真实资料隔离。');
  test = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', destination, '-derivedDataPath', 'ios/build', '-resultBundlePath', resolve(root, 'ExternalUITests.xcresult'), '-only-testing:BojiUITests/BojiUITests/testExternalAgentPush', 'CODE_SIGN_IDENTITY=-', 'test'], { cwd: resolve('.'), stdio: ['ignore', 'pipe', 'pipe'] });
  let log = '';
  for (const stream of [test.stdout, test.stderr]) stream?.on('data', chunk => { log += chunk.toString(); writeFileSync(resolve(root, 'uitest.log'), log, { mode: 0o600 }); });
  const exit = await new Promise<number | null>((done, reject) => { test!.once('exit', done); test!.once('error', reject); });
  assert.equal(exit, 0, '原生界面检查未通过：' + root);
  assert.ok(externalTaskID); assert.equal(store.getTask(externalTaskID).status, 'succeeded');
  assert.equal(store.getRecord(pageID).version, 2); assert.equal(store.changes(externalTaskID).length, 1);
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({ verifiedAt: new Date().toISOString(), status: 'passed', appUI: true, simulator: true, pollingDisabled: true, externalMCP: true, externalTaskID, recordVersion: 2, linkedChanges: 1, phoneUIVerified: false }, null, 2), { mode: 0o600 });
  console.log('原生界面实时更新与外部结果显示已通过：' + root);
} finally {
  stop();
  writeFileSync('ios/BojiUITests/ValidationConnection.json', JSON.stringify({ baseURL, code: '' }), { mode: 0o600 });
  await app.close();
}
