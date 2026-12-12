import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createDemoServer } from '../service/demo-server.js';

async function rpc(app: ReturnType<typeof createDemoServer>['app'], method: string, params: Record<string, unknown> = {}, id = 1, remoteAddress = '127.0.0.1') {
  const response = await app.inject({
    method: 'POST',
    url: '/mcp',
    remoteAddress,
    headers: {
      'content-type': 'application/json',
      accept: 'application/json, text/event-stream',
    },
    payload: { jsonrpc: '2.0', id, method, params },
  });
  return { status: response.statusCode, headers: response.headers, body: response.json() as any };
}

test('公开只读 Demo MCP 沙盒：暴露完整只读分析工具、零写入工具、且所有请求零落盘修改', async () => {
  const demo = createDemoServer({
    publicURL: 'https://getboji.com/demo/mcp',
    rateLimitPerMinute: 60,
    now: new Date('2026-12-05T10:00:00.000Z'),
  });
  try {
    const initialCursor = demo.store.changeCursor;
    assert.ok(demo.summary.workouts >= 15, 'Should seed 4 weeks of workouts + tomorrow deload');
    assert.ok(demo.summary.meals >= 5, 'Should seed realistic meals');
    assert.ok(demo.summary.bodyLogs >= 10, 'Should seed 4 weeks of body weight');

    // Discovery & health endpoints
    const health = await demo.app.inject({ method: 'GET', url: '/health' });
    assert.equal(health.statusCode, 200);
    assert.equal(health.json().mode, 'read_only');

    const root = await demo.app.inject({ method: 'GET', url: '/' });
    assert.equal(root.statusCode, 200);
    assert.equal(root.json().mcpEndpoint, 'https://getboji.com/demo/mcp');

    // CORS preflight
    const preflight = await demo.app.inject({ method: 'OPTIONS', url: '/mcp' });
    assert.equal(preflight.statusCode, 204);
    assert.equal(preflight.headers['access-control-allow-origin'], '*');

    // 1. tools/list: must expose read tools and ZERO write/task-mutation tools
    const listed = await rpc(demo.app, 'tools/list');
    assert.equal(listed.status, 200);
    assert.equal(listed.headers['x-robots-tag'], 'noindex, nofollow');
    assert.equal(listed.headers['access-control-allow-origin'], '*');
    const toolNames = (listed.body.result.tools as Array<{ name: string }>).map((t) => t.name);
    for (const expected of [
      'get_context',
      'get_agent_contract',
      'get_exercise_catalog',
      'get_workout_progress',
      'get_exercise_alternatives',
      'get_exercise_history',
      'get_personal_records',
      'get_training_volume',
      'list_records',
      'get_record',
      'list_changes',
      'get_changes_since',
      'list_tasks',
    ]) {
      assert.ok(toolNames.includes(expected), `Missing expected read tool: ${expected}`);
    }
    for (const forbidden of [
      'save_workout',
      'save_meal',
      'save_page',
      'save_profile',
      'save_body',
      'archive_record',
      'update_training_set',
      'replace_workout_exercise',
      'begin_external_task',
      'report_external_progress',
      'finish_external_task',
    ]) {
      assert.ok(!toolNames.includes(forbidden), `Forbidden mutating tool exposed in demo sandbox: ${forbidden}`);
    }

    // 2. Call core read-only tools and verify realistic progression & governed change history
    const ctx = await rpc(demo.app, 'tools/call', { name: 'get_context', arguments: { recentLimit: 10 } }, 2);
    assert.equal(ctx.status, 200);
    assert.equal(ctx.body.result.isError, undefined);
    const ctxData = ctx.body.result.structuredContent;
    assert.match(ctxData.profile.data.notes, /PUBLIC READ-ONLY DEMO SANDBOX/);
    assert.ok(ctxData.activePlans.length >= 1);

    const history = await rpc(demo.app, 'tools/call', { name: 'get_exercise_history', arguments: { catalogID: 'barbell-squat', timeZone: 'Asia/Shanghai' } }, 3);
    assert.equal(history.body.result.structuredContent.sessions.length, 4);
    assert.equal(history.body.result.structuredContent.sessions[0].bestSet.weightKg, 105);

    const prs = await rpc(demo.app, 'tools/call', { name: 'get_personal_records', arguments: { catalogID: 'barbell-squat' } }, 4);
    assert.equal(prs.body.result.structuredContent.records[0].heaviest.weightKg, 105);

    const volume = await rpc(demo.app, 'tools/call', { name: 'get_training_volume', arguments: { weeks: 4, timeZone: 'Asia/Shanghai' } }, 5);
    assert.equal(volume.body.result.structuredContent.weeks.length, 4);
    assert.ok(volume.body.result.structuredContent.weeks.some((w: any) => w.completedSets > 20));

    const alts = await rpc(demo.app, 'tools/call', { name: 'get_exercise_alternatives', arguments: { catalogID: 'barbell-bench-press' } }, 6);
    assert.ok(alts.body.result.structuredContent.alternatives.length > 0);

    const progress = await rpc(demo.app, 'tools/call', { name: 'get_workout_progress', arguments: { workoutID: 'workout-tomorrow-upper-deload' } }, 7);
    assert.equal(progress.body.result.structuredContent.completedSets, 0);
    assert.equal(progress.body.result.structuredContent.version, 2);

    const tasks = await rpc(demo.app, 'tools/call', { name: 'list_tasks', arguments: {} }, 8);
    assert.equal(tasks.body.result.structuredContent.tasks.length, 1);

    const delta = await rpc(demo.app, 'tools/call', { name: 'get_changes_since', arguments: { cursor: 0, limit: 5 } }, 9);
    assert.ok(delta.body.result.structuredContent.records.length > 0);

    // 3. Attempting to call a write tool must fail cleanly and never change store cursor
    const writeAttempt = await rpc(demo.app, 'tools/call', { name: 'save_workout', arguments: {} }, 10);
    assert.equal(writeAttempt.status, 200);
    assert.ok(writeAttempt.body.error || writeAttempt.body.result?.isError);
    assert.equal(demo.store.changeCursor, initialCursor, 'Demo sandbox store must remain 100% immutable');
  } finally {
    await demo.close();
  }
});

test('公开只读 Demo MCP 沙盒：超出单 IP 频率限制返回 429', async () => {
  const demo = createDemoServer({ rateLimitPerMinute: 2, now: new Date('2026-12-05T10:00:00.000Z') });
  try {
    assert.equal((await rpc(demo.app, 'tools/list', {}, 1, '203.0.113.10')).status, 200);
    assert.equal((await rpc(demo.app, 'tools/list', {}, 2, '203.0.113.10')).status, 200);
    const blocked = await rpc(demo.app, 'tools/list', {}, 3, '203.0.113.10');
    assert.equal(blocked.status, 429);
    assert.equal(blocked.body.error, 'rate_limited');
    // Different IP stays unaffected
    assert.equal((await rpc(demo.app, 'tools/list', {}, 4, '203.0.113.11')).status, 200);
  } finally {
    await demo.close();
  }
});
