import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { connectMCP } from './mcp-client.js';

function setup() {
  const root = mkdtempSync(resolve(tmpdir(), 'boji-proposals-'));
  const store = new Store(root);
  const owner = store.createClient('我的 iPhone', 'owner');
  const agent = store.createClient('Grok Bot', 'agent');
  const workout = {
    title: '推 A',
    occurredAt: '2026-12-08T04:31:42Z',
    startedAt: '2026-12-08T04:31:42Z',
    status: 'in_progress' as const,
    notes: '',
    exercises: [
      {
        id: 'ex-chest',
        name: '蝴蝶机夹胸',
        kind: 'strength' as const,
        sets: [
          { id: 'c1', completed: true, weightKg: 60, reps: 15, exertion: 6 },
          { id: 'c2', completed: true, weightKg: 80, reps: 10, exertion: 9 },
        ],
      },
      {
        id: 'ex-bench',
        name: '杠铃卧推',
        kind: 'strength' as const,
        sets: [
          { id: 'b1', completed: true, weightKg: 35, reps: 12, exertion: 6 },
          { id: 'b2', completed: true, weightKg: 55, reps: 12, exertion: 8 },
        ],
      },
      {
        id: 'ex-triceps',
        name: '绳索下压',
        kind: 'strength' as const,
        sets: [
          { id: 't1', completed: true, weightKg: 36, reps: 12, exertion: 8 },
          { id: 't2', completed: false },
        ],
      },
    ],
  };
  store.saveRecord({ id: 'w-live', kind: 'workout', expectedVersion: 0, requestID: 'init-w', data: workout }, { actor: owner });
  return { store, owner, agent, workout, root, close: () => { store.close(); rmSync(root, { recursive: true, force: true }); } };
}

test('进行中训练的 Agent 变更提案：不推高主版本、幂等覆盖旧提案、同意时原子合并上传、拒绝不改原记录', async () => {
  const f = setup();
  const app = createApp(f.store, { hooks: false });
  try {
    const mcp = await connectMCP(app, { authorization: `Bearer ${f.agent.token}` });
    try {
      const taskRes = await mcp.callTool({ name: 'begin_external_task', arguments: { prompt: '修正推 A 顺序并补填卧推重量', contextIDs: ['w-live'], provider: 'other', requestID: 'begin-prop-test' } });
      assert.notEqual(taskRes.isError, true, JSON.stringify(taskRes.content));
      const task = taskRes.structuredContent as any;
      const proposed1 = {
        ...f.workout,
        exercises: [
          { ...f.workout.exercises[1], sets: f.workout.exercises[0].sets },
          { ...f.workout.exercises[0], sets: f.workout.exercises[1].sets },
          f.workout.exercises[2],
        ],
      };
      const firstRes = await mcp.callTool({
        name: 'propose_workout_change',
        arguments: { taskID: task.task.id, workoutID: 'w-live', baseVersion: 1, data: proposed1, summary: '对调夹胸与卧推数据', requestID: 'prop-1' },
      });
      const firstProposal = (firstRes.structuredContent as any).proposal;
      assert.equal(firstProposal.status, 'pending');
      assert.equal(f.store.getRecord('w-live').version, 1, '提交提案不应直接推高主记录版本');
      assert.equal(f.store.updateState().proposalsPending, 1);

      // 同一 requestID 重试必须幂等
      const retryRes = await mcp.callTool({
        name: 'propose_workout_change',
        arguments: { taskID: task.task.id, workoutID: 'w-live', baseVersion: 1, data: proposed1, summary: '对调夹胸与卧推数据', requestID: 'prop-1' },
      });
      assert.equal((retryRes.structuredContent as any).proposal.id, firstProposal.id);

      // 同一 Agent 再次提交更完整的提案应自动取代旧 pending 提案
      const proposed2 = structuredClone(proposed1);
      proposed2.exercises[0].sets[1].weightKg = 80;
      const secondRes = await mcp.callTool({
        name: 'propose_workout_change',
        arguments: { taskID: task.task.id, workoutID: 'w-live', baseVersion: 1, data: proposed2, summary: '对调夹胸与卧推并补填 80kg', requestID: 'prop-2' },
      });
      const secondProposal = (secondRes.structuredContent as any).proposal;
      assert.notEqual(secondProposal.id, firstProposal.id);
      assert.equal(f.store.updateState().proposalsPending, 1);
      const pendingList = f.store.listWorkoutProposals(f.owner, { recordID: 'w-live', status: 'pending' });
      assert.equal(pendingList.length, 1);
      assert.equal(pendingList[0].id, secondProposal.id);

      // 外部 Agent 不能越权审批自己的提案
      const forbidden = await app.inject({
        method: 'POST',
        url: `/v1/workout-proposals/${secondProposal.id}/resolve`,
        headers: { authorization: `Bearer ${f.agent.token}` },
        payload: { decision: 'accept' },
      });
      assert.equal(forbidden.statusCode, 403);

      // 手机端在用户点同意前已完成了绳索下压第 2 组：把 Agent 提案与手机新完成组合并后，单事务原子提交
      const mergedData = structuredClone(proposed2);
      mergedData.exercises[2].sets[1] = { id: 't2', completed: true, weightKg: 36, reps: 12, exertion: 7 };

      // 若 expectedVersion 不匹配应返回 409 且回滚，提案仍保持 pending
      const staleAccept = await app.inject({
        method: 'POST',
        url: `/v1/workout-proposals/${secondProposal.id}/resolve`,
        headers: { authorization: `Bearer ${f.owner.token}` },
        payload: { decision: 'accept', expectedVersion: 99, requestID: 'resolve-stale', mergedData },
      });
      assert.equal(staleAccept.statusCode, 409);
      assert.equal(f.store.updateState().proposalsPending, 1);

      const accepted = await app.inject({
        method: 'POST',
        url: `/v1/workout-proposals/${secondProposal.id}/resolve`,
        headers: { authorization: `Bearer ${f.owner.token}` },
        payload: { decision: 'accept', expectedVersion: 1, requestID: 'resolve-ok', mergedData },
      });
      assert.equal(accepted.statusCode, 200);
      const body = accepted.json();
      assert.equal(body.proposal.status, 'accepted');
      assert.equal(body.record.version, 2);
      assert.equal(body.record.data.exercises[2].sets[1].completed, true);
      assert.equal(f.store.updateState().proposalsPending, 0);

      // 测试拒绝提案：不修改主记录版本
      const thirdRes = await mcp.callTool({
        name: 'propose_workout_change',
        arguments: { taskID: task.task.id, workoutID: 'w-live', baseVersion: 2, data: f.workout, summary: '测试拒绝', requestID: 'prop-3' },
      });
      const thirdID = (thirdRes.structuredContent as any).proposal.id;
      const rejected = await app.inject({
        method: 'POST',
        url: `/v1/workout-proposals/${thirdID}/resolve`,
        headers: { authorization: `Bearer ${f.owner.token}` },
        payload: { decision: 'reject' },
      });
      assert.equal(rejected.statusCode, 200);
      assert.equal(rejected.json().proposal.status, 'rejected');
      assert.equal(f.store.getRecord('w-live').version, 2);
      assert.equal(f.store.updateState().proposalsPending, 0);
    } finally {
      await mcp.close();
    }
  } finally {
    await app.close();
    rmSync(f.root, { recursive: true, force: true });
  }
});

test('旧提案无法借用最新版本确认，确认失败时不丢组、不推进版本', () => {
  const f=setup();
  try {
    const task=f.store.beginExternal({provider:'other',prompt:'调整后续组',requestID:'start'},f.agent);
    const context={actor:f.agent,taskID:task.id};
    const input={recordID:'w-live',baseVersion:1,data:f.workout,summary:'只改后续',requestID:'prop'};
    const proposal=f.store.createWorkoutProposal(input,context);
    const removed=structuredClone(f.workout);
    removed.exercises[1].sets.pop();
    assert.throws(()=>f.store.resolveWorkoutProposal(proposal.id,{decision:'accept',expectedVersion:1,mergedData:removed},f.owner),
      {code:'proposal_recorded_set'});
    assert.equal(f.store.getRecord('w-live').version,1);
    const updated={...f.workout,notes:'手机刚更新'};
    f.store.saveRecord({id:'w-live',kind:'workout',expectedVersion:1,requestID:'edit',data:updated},{actor:f.owner});
    assert.throws(()=>f.store.createWorkoutProposal({...input,requestID:'stale'},context),{code:'version_conflict'});
    assert.throws(()=>f.store.resolveWorkoutProposal(proposal.id,{decision:'accept',expectedVersion:2},f.owner),
      {code:'version_conflict'});
    assert.equal(f.store.listWorkoutProposals(f.owner)[0].id,proposal.id);
    assert.deepEqual(f.store.getRecord('w-live').data,updated);
  } finally {f.close();}
});

test('单次安排提案不接受空训练、实际数据或改变归属，手机合并时复核相同限制',()=>{
  const f=setup();
  try {
    const task=f.store.beginExternal({provider:'other',prompt:'调整单次',requestID:'start'},f.agent);
    const context={actor:f.agent,taskID:task.id};
    const exercise={id:'e',name:'深蹲',kind:'strength',sets:[{id:'a',completed:false}]};
    const draft={title:'下次',status:'planned',occurredAt:f.workout.occurredAt,notes:'',exercises:[exercise]};
    f.store.saveRecord({id:'once',kind:'workout',expectedVersion:0,requestID:'once',data:draft},{actor:f.owner});
    const input={recordID:'once',baseVersion:1,data:draft,summary:'下次一组',requestID:'ok'};
    const p=f.store.createWorkoutProposal(input,context);
    const invalid=[
      {code:'proposal_empty',data:{...draft,exercises:[]}},
      {code:'proposal_actuals',data:{...draft,exercises:[{...exercise,sets:[{id:'a',completed:false,reps:10}]}]}},
      {code:'proposal_scope',data:{...draft,planID:'another'}},
    ];
    for (const {code,data} of invalid) {
      assert.throws(()=>f.store.createWorkoutProposal({...input,data,requestID:code},context),{code});
      assert.throws(()=>f.store.resolveWorkoutProposal(p.id,{decision:'accept',expectedVersion:1,mergedData:data},f.owner),{code});
    }
    assert.equal(f.store.getRecord('once').version,1);
    assert.equal(f.store.listWorkoutProposals(f.owner)[0].id,p.id);
  } finally {f.close();}
});

test('Agent 用整条保存无法覆盖已记录的组，明确的单组更正仍可重试', async()=>{
  const f=setup(), app=createApp(f.store,{hooks:false});
  const client=await connectMCP(app,{authorization:'Bearer '+f.agent.token});
  try {
    const task=f.store.beginExternal({provider:'other',prompt:'纠正第一组为 62 千克',requestID:'start'},f.agent);
    const edited=structuredClone(f.workout);
    edited.exercises[0].sets[0].weightKg=62;
    const res=await client.callTool({name:'save_workout',arguments:{
      taskID:task.id,id:'w-live',expectedVersion:1,requestID:'replace',data:edited}});
    assert.equal(res.isError,true);
    assert.match(JSON.stringify(res.content),/recorded_set_conflict/);
    const change={taskID:task.id,workoutID:'w-live',exerciseID:'ex-chest',setID:'c1',expectedVersion:1,
      requestID:'correct',values:{weightKg:62}};
    for (let i=0;i<2;i++) {
      const result=await client.callTool({name:'update_training_set',arguments:change});
      assert.equal((result.structuredContent as {version?:number}|undefined)?.version,2,JSON.stringify(result.content));
    }
    const saved=f.store.getRecord('w-live').data as typeof f.workout;
    assert.equal(saved.exercises[0].sets[0].weightKg,62);
    assert.deepEqual(saved.exercises[1],f.workout.exercises[1]);
  } finally { await client.close(); await app.close(); rmSync(f.root,{recursive:true,force:true}); }
});
