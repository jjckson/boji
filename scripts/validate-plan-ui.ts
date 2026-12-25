import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync, unlinkSync } from 'node:fs';
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { spawn, execFileSync } from 'node:child_process';
import { setTimeout as wait } from 'node:timers/promises';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { pageSchema } from '../service/schema.js';
import { dataRoot } from '../service/paths.js';

await acquireIOS();

const root = resolve('validation/plan-ui-' + Date.now());
mkdirSync(root, { recursive: true, mode: 0o700 });
const inventory = JSON.parse(execFileSync('/usr/bin/xcrun', ['simctl', 'list', 'devices', '--json'], { encoding: 'utf8' }));
const devices = Object.values(inventory.devices).flat() as Array<{ udid: string; name: string; state: string; isAvailable: boolean }>;
const simulatorID = process.env.BOJI_PLAN_SIMULATOR_ID ?? devices.find(device => device.isAvailable && device.name === 'Boji Plan UI Validation')?.udid;
assert.ok(simulatorID, '请创建名为 Boji Plan UI Validation 的专用 iPhone 模拟器，或通过 BOJI_PLAN_SIMULATOR_ID 指定测试模拟器。');
const device = devices.find(device => device.udid === simulatorID);
assert.ok(device, '找不到指定的测试模拟器。');
const fresh = process.argv.includes('--fresh-simulator');
if (fresh) assert.ok(device.name.startsWith('Boji Plan UI Validation'), '只允许重置专门创建的计划测试模拟器。');
readySimulator(simulatorID, device.state === 'Shutdown');
if (fresh) {
  try { execFileSync('/usr/bin/xcrun', ['simctl', 'uninstall', simulatorID, 'com.jakksey.boji.fitness'], { stdio: 'pipe' }); }
  catch (error: any) { if (!String(error.stderr).includes('not installed')) throw error; }
}
const useCurrentPlans = process.argv.includes('--current-plans');
let plans: Array<{ id: string; data: ReturnType<typeof pageSchema.parse> }>;
if (useCurrentPlans) {
  // Read only the plan pages; never copy credentials, profiles, photos, or training logs.
  const db = new DatabaseSync(resolve(dataRoot, 'workspace.sqlite'), { readOnly: true });
  try {
    const rows = db.prepare("SELECT data FROM records WHERE kind='page' AND archived=0").all() as { data: string }[];
    const pages = rows.map(row => JSON.parse(row.data)).filter(page => page.category === 'training_plan');
    plans = ['推', '腿', '拉'].map((name, index) => {
      const data = pageSchema.parse(pages.find(page => page.title.startsWith(name + '日')));
      return { id: ['plan-ui-push', 'plan-ui-legs', 'plan-ui-pull'][index], data: { ...data, linkedRecordIDs: [] } };
    });
  } finally { db.close(); }
} else {
  const catalog = JSON.parse(readFileSync('shared/exercises.json', 'utf8')) as Array<{ id: string; name: string; kind: 'strength' | 'cardio'; bodyParts: string[]; equipment: string }>;
  const lists = [
    ['推', 'plan-ui-push', ['dumbbell-bench-press', 'incline-dumbbell-press', 'pec-deck', 'machine-shoulder-press', 'lateral-raise', 'triceps-pushdown']],
    ['腿', 'plan-ui-legs', ['leg-press', 'romanian-deadlift', 'leg-extension', 'seated-leg-curl', 'calf-raise', 'plank']],
    ['拉', 'plan-ui-pull', ['lat-pulldown', 'seated-cable-row', 'machine-row', 'reverse-pec-deck', 'dumbbell-curl', 'preacher-curl']],
  ] as const;
  plans = lists.map(([name, id, ids]) => {
    const exercises = ids.map((key, index) => {
      const item = catalog.find(item => item.id === key)!; assert.ok(item);
      return { name: item.name, kind: item.kind, catalogID: key, equipment: item.equipment, bodyPart: item.bodyParts[0], setCount: index === 1 ? 2 : 3, ...(key === 'plank' ? { targetDurationSeconds: 40 } : { targetReps: 12 }) };
    });
    const title = name + '日｜六动作界面验证';
    return { id, data: pageSchema.parse({ title, category: 'training_plan', active: true, linkedRecordIDs: [], trainingTemplate: { weekdays: [], exercises },
      body: title + '\n' + exercises.map(item => item.name + '：' + item.setCount + '组×' + (item.catalogID === 'plank' ? '30–45秒' : '8–12次')).join('\n') + '\n\n安排：推 → 拉 → 腿 → 休息，按循环选用，不固定星期。\n恢复说明：这是界面测试文本。保留计划中的恢复要求，训练时按实际情况调整。'.repeat(2) + '\n\n## 执行说明\n- 目标重量保持未知。\n- 测试内容不代表真实训练建议。' }) };
  });
}
const store = new Store(resolve(root, 'data')), app = createApp(store), owner = store.createClient('计划界面验证', 'owner');
const pair = store.createPairing('计划模拟器', 'owner'), baseURL = 'http://localhost:8789', triggerToken = randomUUID();
const extras = [
  { id: 'plan-ui-empty', data: { title: '待准备动作 · 界面验证', category: 'training_plan', body: '# 想法\n这份计划还没有动作清单。', active: false, linkedRecordIDs: [] } },
  { id: 'plan-ui-weekly', data: { title: '每周三天 · 界面验证', category: 'training_plan', body: '## 每周安排\n星期一、三、五执行同一套动作。\n\n## 提醒\n这是界面验证资料。', active: false, linkedRecordIDs: [], trainingTemplate: { weekdays: [1, 3, 5], exercises: [plans[0].data.trainingTemplate!.exercises[0], plans[1].data.trainingTemplate!.exercises.find(item => item.catalogID === 'plank')!] } } },
];
// Seed the featured plan last so initial selection is deterministic.
for (const item of [...extras, ...plans.toReversed()]) {
  store.saveRecord({ id: item.id, kind: 'page', data: item.data, expectedVersion: 0, requestID: randomUUID() }, { actor: owner });
  await wait(10);
}
const originals = store.listRecords('page').map(record => ({ id: record.id, data: record.data }));
function snapshot() {
  const workouts = store.listRecords('workout');
  const sets = workouts.flatMap(record => (record.data as any).exercises.flatMap((exercise: any) => exercise.sets));
  const planTextAndTargetsPreserved = originals.every(original => {
    const current = store.getRecord(original.id).data as any, previous = original.data as any;
    return current.body === previous.body && JSON.stringify(current.trainingTemplate) === JSON.stringify(previous.trainingTemplate);
  });
  return { workoutCount: workouts.length, unknownActualsPreserved: sets.every((set: any) => !set.completed && ['reps', 'weightKg', 'durationSeconds', 'distanceKm', 'exertion', 'notes'].every(key => set[key] === undefined)), planTextAndTargetsPreserved };
}
app.get('/validation/plan-snapshot', async (request, reply) => {
  if (request.headers.authorization !== 'Bearer ' + triggerToken) return reply.code(403).send({ error: 'forbidden' });
  return snapshot();
});
const connectionFile = resolve('ios/BojiUITests/ValidationConnection.json');
const previousConnection = existsSync(connectionFile) ? readFileSync(connectionFile) : undefined;
let child: ReturnType<typeof spawn> | undefined;
try {
  await app.listen({ port: 8789, host: '127.0.0.1' });
  writeFileSync(connectionFile, JSON.stringify({ baseURL, code: pair.code, triggerToken, planUITitle: plans[0].data.title, firstExercise: plans[0].data.trainingTemplate!.exercises[0].name }), { mode: 0o600 });
  console.log('验证独立计划界面、循环与星期安排、次数范围、按秒目标、开始与继续训练；全部写入隔离测试资料。');
  const buildDir = process.env.BOJI_PLAN_BUILD_DIR ?? resolve('ios/plan-ui-build');
  child = spawn('/usr/bin/xcodebuild', [...simulatorFlags, '-project', 'ios/Boji.xcodeproj', '-scheme', 'Boji', '-destination', 'platform=iOS Simulator,id=' + simulatorID, '-derivedDataPath', buildDir, '-resultBundlePath', resolve(root, 'PlanUITests.xcresult'), '-only-testing:BojiUITests/BojiUITests/testTrainingPlanPresentation', 'CODE_SIGN_IDENTITY=-', 'test'], { cwd: resolve('.'), stdio: ['ignore', 'pipe', 'pipe'] });
  let log = '';
  for (const stream of [child.stdout, child.stderr]) stream?.on('data', chunk => { log += chunk.toString(); writeFileSync(resolve(root, 'uitest.log'), log, { mode: 0o600 }); });
  const exit = await new Promise<number | null>((done, reject) => { child!.once('exit', done); child!.once('error', reject); });
  assert.equal(exit, 0, '计划界面检查未通过：' + root);
  const result = snapshot();
  assert.deepEqual(result, { workoutCount: 2, unknownActualsPreserved: true, planTextAndTargetsPreserved: true });
  assert.ok((store.getRecord('plan-ui-push').data as any).title.endsWith(' · 已编辑'));
  writeFileSync(resolve(root, 'receipt.json'), JSON.stringify({ status: 'passed', verifiedAt: new Date().toISOString(), sourcePlanReadOnly: useCurrentPlans, simulator: true, planPage: true, cyclicSchedule: true, fixedWeekdays: true, bodyRepRanges: true, timedStrengthTargets: true, startAndResume: true, editAndRelaunch: true, emptyPlanAgentTier: 'terra', ...result, physicalPhoneVerified: false }, null, 2), { mode: 0o600 });
  writeFileSync('validation/latest-plan-ui.txt', root);
  console.log('计划界面与真实格式资料验证通过：' + root);
} finally {
  child?.kill('SIGTERM');
  if (previousConnection) writeFileSync(connectionFile, previousConnection, { mode: 0o600 });
  else if (existsSync(connectionFile)) unlinkSync(connectionFile);
  await app.close();
}
