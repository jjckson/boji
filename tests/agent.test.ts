import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { routeTask } from '../service/model-policy.js';
import { connectMCP } from './mcp-client.js';

function fixture() {
  const root=mkdtempSync(resolve(tmpdir(),'boji-agent-test-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('测试手机','owner'),worker=store.createClient('测试 Mac','worker');
  const workout={title:'这是接口测试',occurredAt:new Date().toISOString(),status:'in_progress',notes:'不代表真实训练',exercises:[{id:'ex',name:'腿举机',kind:'strength',catalogID:'leg-press',targets:{weightKg:40,reps:8},sets:[{id:'s1',completed:true,weightKg:45,reps:10,exertion:0,notes:'测试备注'},{id:'s2',completed:false}]}]};
  store.saveRecord({id:'workout',kind:'workout',data:workout,expectedVersion:0,requestID:'seed'},{actor:owner});
  return {root,store,app,owner,worker,workout,headers:{authorization:'Bearer '+owner.token},clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
test('任务按用途分三档，显式选择优先，不接受未配置模型',async()=>{
  assert.equal(routeTask({prompt:'看看第 1 组完成情况'}).model,'gpt-5.6-luna');
  assert.equal(routeTask({prompt:'制定完整训练计划'}).model,'gpt-5.6-terra');
  assert.equal(routeTask({prompt:'复盘最近七天'}).model,'gpt-6.1-sol');
  assert.equal(routeTask({prompt:'制定完整计划',modelTier:'sol'}).model,'gpt-6.1-sol');
  const f=fixture();try {
    const body={prompt:'日常问题',contextIDs:[],requestID:'route'};
    const response=await f.app.inject({method:'POST',url:'/v1/tasks',headers:f.headers,payload:body});
    assert.equal(response.statusCode,200);assert.equal(response.json().model,'gpt-5.6-luna');
    const invalid=await f.app.inject({method:'POST',url:'/v1/tasks',headers:f.headers,payload:{...body,modelTier:'other'}});
    assert.equal(invalid.statusCode,422);
    assert.equal((await f.app.inject({url:'/v1/agent/contract'})).statusCode,401);
    assert.equal((await f.app.inject({url:'/v1/agent/contract',headers:f.headers})).json().liveReads,true);
  } finally {await f.clean();}
});
test('同档追问继续原会话，跨档开启新模型会话且保留对话资料',async()=>{
  const f=fixture();try {
    const first=f.store.createTask({prompt:'逐组反馈',contextIDs:['workout'],requestID:'first',focus:{workoutID:'workout',exerciseID:'ex',setID:'s1'}},f.owner);
    const claimed=f.store.claim(f.worker)!;
    f.store.workerEvent(first.id,claimed.leaseToken!,f.worker,'thread',{threadID:'luna-thread'});
    f.store.finish(first.id,claimed.leaseToken!,f.worker,'succeeded',JSON.stringify({summary:'已读第 1 版',questions:[],referencedRecordIDs:['workout']}),null);
    const follow=await f.app.inject({method:'POST',url:'/v1/tasks/'+first.id+'/messages',headers:f.headers,payload:{prompt:'再看一下',requestID:'follow'}});
    const resumed=f.store.claim(f.worker)!;assert.equal(resumed.id,follow.json().id);assert.equal(resumed.threadID,'luna-thread');
    f.store.finish(resumed.id,resumed.leaseToken!,f.worker,'succeeded',JSON.stringify({summary:'继续',questions:[],referencedRecordIDs:[]}),null);
    const plan=await f.app.inject({method:'POST',url:'/v1/tasks/'+resumed.id+'/messages',headers:f.headers,payload:{prompt:'请制定完整训练计划',requestID:'plan'}});
    assert.equal(plan.json().model,'gpt-5.6-terra');assert.equal(plan.json().focus,null);
    const switched=f.store.claim(f.worker)!;assert.equal(switched.threadID,null);assert.equal(switched.conversationID,first.conversationID);
    assert.equal(f.store.conversationTurns(first.conversationID).length,3);
  } finally {await f.clean();}
});
test('MCP 结构化读取实时更新，未知实际为 null，单组修改保留其他数据并拒绝旧版本',async()=>{
  const f=fixture(),client=await connectMCP(f.app,f.headers);
  try {
    const tools=await client.listTools();assert.ok(tools.tools.find(tool=>tool.name==='get_workout_progress')?.outputSchema);
    let result=await client.callTool({name:'get_workout_progress',arguments:{workoutID:'workout'}});
    const before=result.structuredContent as any;
    assert.equal(before.version,1);assert.equal(before.completedSets,1);assert.equal(before.exercises[0].sets[0].actual.exertion,0);
    assert.equal(before.exercises[0].sets[1].actual.weightKg,null);assert.equal(before.exercises[0].targets.weightKg,40);
    f.store.saveRecord({id:'workout',kind:'workout',data:{...f.workout,notes:'用户刚刚更新的内容'},expectedVersion:1,requestID:'owner-update'},{actor:f.owner});
    result=await client.callTool({name:'get_workout_progress',arguments:{workoutID:'workout'}});
    assert.equal((result.structuredContent as any).version,2);assert.equal((result.structuredContent as any).notes,'用户刚刚更新的内容');
    const input={workoutID:'workout',exerciseID:'ex',setID:'s2',expectedVersion:2,requestID:randomUUID(),values:{completed:true,weightKg:47,reps:9,exertion:7,notes:'用户口述测试'}};
    const saved=await client.callTool({name:'update_training_set',arguments:input});assert.equal(saved.isError,undefined);
    const record=saved.structuredContent as any;assert.equal(record.version,3);assert.equal(record.data.notes,'用户刚刚更新的内容');
    assert.deepEqual(record.data.exercises[0].targets,{weightKg:40,reps:8});assert.equal(record.data.exercises[0].sets[0].weightKg,45);
    const repeated=await client.callTool({name:'update_training_set',arguments:input});assert.equal((repeated.structuredContent as any).version,3);
    const stale=await client.callTool({name:'update_training_set',arguments:{...input,requestID:randomUUID(),values:{completed:false}}});
    assert.equal(stale.isError,true);assert.match((stale.content as any[])[0].text,/version_conflict/);
    const invalid=await client.callTool({name:'update_training_set',arguments:{...input,expectedVersion:3,requestID:randomUUID(),values:{exertion:11}}});assert.equal(invalid.isError,true);
    assert.equal(f.store.getRecord('workout').version,3);
  } finally {await client.close();await f.clean();}
});
test('MCP save_workout 写入开始结束时间，进度仅在两者都有时给分钟时长',async()=>{
  const f=fixture(),client=await connectMCP(f.app,f.headers);
  try {
    const startedAt='2026-10-22T10:00:00.000Z',endedAt='2026-10-22T10:45:59.000Z';
    const saved=await client.callTool({name:'save_workout',arguments:{id:'timed-workout',data:{...f.workout,startedAt,endedAt},expectedVersion:0,requestID:randomUUID()}});
    assert.equal(saved.isError,undefined);assert.equal((saved.structuredContent as any).data.startedAt,startedAt);assert.equal((saved.structuredContent as any).data.endedAt,endedAt);
    const progress=await client.callTool({name:'get_workout_progress',arguments:{workoutID:'timed-workout'}});
    assert.equal((progress.structuredContent as any).startedAt,startedAt);assert.equal((progress.structuredContent as any).endedAt,endedAt);assert.equal((progress.structuredContent as any).durationMinutes,45);
    f.store.saveRecord({id:'ended-only',kind:'workout',data:{...f.workout,endedAt},expectedVersion:0,requestID:'ended-only'},{actor:f.owner});
    const endedOnly=await client.callTool({name:'get_workout_progress',arguments:{workoutID:'ended-only'}});
    assert.equal((endedOnly.structuredContent as any).endedAt,endedAt);assert.equal((endedOnly.structuredContent as any).startedAt,undefined);assert.equal((endedOnly.structuredContent as any).durationMinutes,undefined);
  } finally {await client.close();await f.clean();}
});
test('逐组结果必须对应正确的组和完成状态，失败不得冒充成功',async()=>{
  const f=fixture();try {
    const task=f.store.createTask({prompt:'这一组',contextIDs:['workout'],requestID:'focused',focus:{workoutID:'workout',exerciseID:'ex',setID:'s1'}},f.owner);
    const claimed=f.store.claim(f.worker)!;
    const payload={leaseToken:claimed.leaseToken,status:'succeeded',result:JSON.stringify({schemaVersion:'1.0',summary:'测试',questions:[],referencedRecordIDs:['workout'],evidence:[{recordID:'workout',version:1}],setFeedback:{workoutID:'workout',exerciseID:'ex',setID:'s1',recordVersion:1,completed:false,summary:'测试',nextStep:'测试'}}),error:null};
    const headers={authorization:'Bearer '+f.worker.token};
    assert.equal((await f.app.inject({method:'POST',url:'/v1/worker/tasks/'+task.id+'/finish',headers,payload})).statusCode,422);
    const parsed=JSON.parse(payload.result);parsed.setFeedback.completed=true;payload.result=JSON.stringify(parsed);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/worker/tasks/'+task.id+'/finish',headers,payload})).statusCode,200);
  } finally {await f.clean();}
});
test('逐组任务只提供五个相关工具，续接的用量基线来自真实前序累计值',async()=>{
  const f=fixture();let client:Client|undefined;
  try {
    const task=f.store.createTask({prompt:'单组测试',contextIDs:['workout'],requestID:'scoped',focus:{workoutID:'workout',exerciseID:'ex',setID:'s1'}},f.owner);
    const claimed=f.store.claim(f.worker)!;
    client=await connectMCP(f.app,{authorization:'Bearer '+f.worker.token,'X-Boji-Task-ID':task.id,'X-Boji-Lease':claimed.leaseToken!},'scoped-test');
    const tools=await client.listTools();assert.deepEqual(tools.tools.map(tool=>tool.name).sort(),['get_agent_contract','get_context','get_record','get_workout_progress','update_training_set'].sort());
    f.store.workerEvent(task.id,claimed.leaseToken!,f.worker,'thread',{threadID:'thread-scope'});
    f.store.workerEvent(task.id,claimed.leaseToken!,f.worker,'execution',{durationMs:1000,inputTokens:100,cachedInputTokens:40,outputTokens:20,toolCalls:2,usageScope:'turn',sdkInputTokens:100,sdkCachedInputTokens:40,sdkOutputTokens:20});
    f.store.finish(task.id,claimed.leaseToken!,f.worker,'succeeded',JSON.stringify({summary:'测试',questions:[],referencedRecordIDs:[]}),null);
    f.store.createTask({prompt:'继续',contextIDs:['workout'],conversationID:task.conversationID,requestID:'scoped-2'},f.owner);
    const next=f.store.claim(f.worker)!;assert.deepEqual(next.usageBaseline,{inputTokens:100,cachedInputTokens:40,outputTokens:20});
  } finally {await client?.close();await f.clean();}
});

test('客户端返回创建与最近活动时间，鉴权活动在一分钟内节流，并可升级旧库',async()=>{
  const legacyRoot=mkdtempSync(resolve(tmpdir(),'boji-legacy-client-'));
  const legacy=new DatabaseSync(resolve(legacyRoot,'workspace.sqlite'));
  legacy.exec('CREATE TABLE clients (id TEXT PRIMARY KEY,name TEXT NOT NULL,role TEXT NOT NULL,token_hash TEXT NOT NULL UNIQUE,revoked INTEGER NOT NULL DEFAULT 0)');
  legacy.close();
  const migrated=new Store(legacyRoot);
  try { assert.ok((migrated.db.prepare('PRAGMA table_info(clients)').all() as any[]).some(column=>column.name==='created_at')); }
  finally {migrated.close();rmSync(legacyRoot,{recursive:true,force:true});}
  const f=fixture();try {
    const client=f.store.createClient('Claude 桌面','agent');
    const initial=f.store.listClients().find(row=>row.id===client.id)!;
    assert.ok(initial.createdAt);assert.equal(initial.lastSeenAt,null);assert.equal(initial.revoked,false);
    await f.app.inject({url:'/v1/agent/contract',headers:{authorization:'Bearer '+client.token}});
    const seen=f.store.listClients().find(row=>row.id===client.id)!;
    assert.ok(seen.lastSeenAt);
    await f.app.inject({url:'/v1/agent/contract',headers:{authorization:'Bearer '+client.token}});
    assert.equal(f.store.listClients().find(row=>row.id===client.id)!.lastSeenAt,seen.lastSeenAt);
    const response=await f.app.inject({url:'/v1/clients',headers:f.headers});
    assert.equal(response.statusCode,200);assert.equal(response.json().clients.find((row:any)=>row.id===client.id).revoked,false);
  } finally {await f.clean();}
});

test('状态返回执行端最后在线时间',async()=>{
  const f=fixture();try {
    const result=await f.app.inject({method:'POST',url:'/v1/worker/heartbeat',headers:{authorization:'Bearer '+f.worker.token},payload:{authReady:true}});
    assert.equal(result.statusCode,200);assert.match(result.json().workers[0].lastSeenAt,/Z$/);
    const status=await f.app.inject({url:'/v1/status',headers:f.headers});
    assert.match(status.json().workers[0].lastSeenAt,/Z$/);
  } finally {await f.clean();}
});

test('Agent 动态按任务分组翻页，过滤 owner 并标识已撤销修改',async()=>{
  const f=fixture();try {
    const page=(title:string)=>({title,category:'note' as const,body:'正文',linkedRecordIDs:[],active:true});
    const task=f.store.createTask({prompt:'整理训练计划',contextIDs:[],requestID:'activity-task'},f.owner);
    const lease=f.store.claim(f.worker)!,leaseToken=lease.leaseToken!;
    f.store.saveRecord({id:'agent-page-a',kind:'page',data:page('五分化'),expectedVersion:0,requestID:'activity-a'},{actor:f.worker,taskID:task.id,leaseToken});
    f.store.saveRecord({id:'agent-page-b',kind:'page',data:page('饮食计划'),expectedVersion:0,requestID:'activity-b'},{actor:f.worker,taskID:task.id,leaseToken});
    f.store.finish(task.id,leaseToken,f.worker,'succeeded',JSON.stringify({summary:'已生成计划',questions:[],referencedRecordIDs:[]}),null);
    f.store.saveRecord({id:'owner-page',kind:'page',data:page('用户笔记'),expectedVersion:0,requestID:'owner-page'},{actor:f.owner});
    const changes=f.store.changes(task.id),undone=changes.find(change=>change.recordID==='agent-page-a')!;
    f.store.undoChanges([undone.id],'activity-undo',f.owner);
    const first=await f.app.inject({url:'/v1/agent/activity?limit=1',headers:f.headers});
    assert.equal(first.statusCode,200);assert.equal(first.json().groups.length,1);assert.equal(first.json().groups[0].id,'task:'+task.id);
    assert.equal(first.json().groups[0].summary,'已生成计划');assert.equal(first.json().groups[0].changes[0].recordTitle,'饮食计划');assert.ok(first.json().nextBefore);
    const second=await f.app.inject({url:'/v1/agent/activity?before='+first.json().nextBefore+'&limit=2',headers:f.headers});
    assert.equal(second.json().groups[0].changes[0].undone,true);assert.equal(second.json().groups[0].undoable,false);
  } finally {await f.clean();}
});

test('按任务撤销支持成功、空任务、冲突回滚与不存在任务',async()=>{
  const f=fixture();try {
    const page=(title:string)=>({title,category:'note' as const,body:'正文',linkedRecordIDs:[],active:true});
    const task=f.store.createTask({prompt:'写两条资料',contextIDs:[],requestID:'undo-task'},f.owner),lease=f.store.claim(f.worker)!,leaseToken=lease.leaseToken!;
    f.store.saveRecord({id:'undo-one',kind:'page',data:page('一'),expectedVersion:0,requestID:'undo-one'},{actor:f.worker,taskID:task.id,leaseToken});
    f.store.saveRecord({id:'undo-two',kind:'page',data:page('二'),expectedVersion:0,requestID:'undo-two'},{actor:f.worker,taskID:task.id,leaseToken});
    const success=await f.app.inject({method:'POST',url:'/v1/tasks/'+task.id+'/undo',headers:f.headers,payload:{requestID:'undo-success'}});
    assert.equal(success.statusCode,200);assert.equal(success.json().undoneChangeIDs.length,2);assert.equal(f.store.getRecord('undo-one').archived,true);
    const repeated=await f.app.inject({method:'POST',url:'/v1/tasks/'+task.id+'/undo',headers:f.headers,payload:{requestID:'undo-success'}});
    assert.equal(repeated.statusCode,200);assert.deepEqual(repeated.json(),success.json());
    const empty=await f.app.inject({method:'POST',url:'/v1/tasks/'+task.id+'/undo',headers:f.headers,payload:{requestID:'undo-empty'}});
    assert.equal(empty.statusCode,409);assert.equal(empty.json().error,'nothing_to_undo');
    f.store.finish(task.id,leaseToken,f.worker,'succeeded',JSON.stringify({summary:'完成',questions:[],referencedRecordIDs:[]}),null);
    const conflictTask=f.store.createTask({prompt:'冲突测试',contextIDs:[],requestID:'conflict-task'},f.owner),conflictLease=f.store.claim(f.worker)!,conflictLeaseToken=conflictLease.leaseToken!;
    f.store.saveRecord({id:'conflict-one',kind:'page',data:page('甲'),expectedVersion:0,requestID:'conflict-one'},{actor:f.worker,taskID:conflictTask.id,leaseToken:conflictLeaseToken});
    f.store.saveRecord({id:'conflict-two',kind:'page',data:page('乙'),expectedVersion:0,requestID:'conflict-two'},{actor:f.worker,taskID:conflictTask.id,leaseToken:conflictLeaseToken});
    // 较早修改发生冲突：最新一项会先尝试撤销，随后必须随整批事务一起回滚。
    f.store.saveRecord({id:'conflict-one',kind:'page',data:page('甲-用户更新'),expectedVersion:1,requestID:'conflict-owner'},{actor:f.owner});
    const beforeConflict=f.store.changes().length;
    const conflict=await f.app.inject({method:'POST',url:'/v1/tasks/'+conflictTask.id+'/undo',headers:f.headers,payload:{requestID:'undo-conflict'}});
    assert.equal(conflict.statusCode,409);assert.equal(conflict.json().error,'undo_conflict');assert.equal(f.store.getRecord('conflict-one').archived,false);
    assert.equal(conflict.json().details.latest.id,'conflict-one');
    assert.equal(f.store.getRecord('conflict-two').archived,false);assert.equal(f.store.getRecord('conflict-two').version,1);
    assert.equal(f.store.changes().length,beforeConflict,'事务回滚不能留下部分撤销的历史。');
    const missing=await f.app.inject({method:'POST',url:'/v1/tasks/not-a-task/undo',headers:f.headers,payload:{requestID:'undo-missing'}});
    assert.equal(missing.statusCode,404);
  } finally {await f.clean();}
});

test('Agent 管理接口只允许 owner，外部 Agent 和 worker 不能查看连接或撤销任务',async()=>{
  const f=fixture();try {
    const agent=f.store.createClient('外部 Agent','agent');
    for(const token of [agent.token,f.worker.token]) {
      const headers={authorization:'Bearer '+token};
      for(const url of ['/v1/clients','/v1/agent/activity?limit=30']) {
        assert.equal((await f.app.inject({url,headers})).statusCode,403);
      }
      assert.equal((await f.app.inject({method:'POST',url:'/v1/tasks/not-a-task/undo',headers,payload:{requestID:randomUUID()}})).statusCode,403);
    }
  } finally {await f.clean();}
});
