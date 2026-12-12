import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { httpsSender, isPrivateAddress, validateWebhookURL, type WebhookDelivery } from '../service/agent-feed.js';
import { connectMCP } from './mcp-client.js';

const iso=(offsetMs=0)=>new Date(Date.now()+offsetMs).toISOString();
function workout(status:'in_progress'|'completed',occurredAt=iso(-3600000)) {
  return {title:'腿日',occurredAt,status,notes:'',exercises:[{id:'ex',name:'深蹲',kind:'strength',sets:[
    {id:'s1',completed:true,weightKg:60,reps:8,firstCompletedAt:iso(-3000000)},
    {id:'s2',completed:status==='completed',weightKg:60,reps:8,...(status==='completed'?{firstCompletedAt:iso(-2800000)}:{})},
    {id:'s3',completed:false,skipped:true},
  ]}]};
}
const meal=(status:'planned'|'eaten')=>({title:'午饭',occurredAt:iso(-600000),status,notes:'',foods:[],attachmentIDs:[]});

function fixture(responses:number[]=[]) {
  const root=mkdtempSync(resolve(tmpdir(),'boji-feed-')),store=new Store(root);
  const sent:(WebhookDelivery&{payload:any})[]=[];
  const app=createApp(store,{hooks:{quietMs:5,retryMs:[5,5],send:async(delivery)=>{
    sent.push({...delivery,payload:JSON.parse(delivery.body)});
    return {status:responses.shift()??200};
  }}});
  const owner=store.createClient('测试手机','owner'),agent=store.createClient('测试 Agent','agent');
  const headers={authorization:'Bearer '+owner.token};
  let n=0;
  const save=(id:string,kind:'workout'|'meal'|'body'|'page',data:unknown)=>{
    const version=(()=>{try{return store.getRecord(id).version;}catch{return 0;}})();
    return store.saveRecord({id,kind,data,expectedVersion:version,requestID:'req-'+(++n)},{actor:owner});
  };
  return {root,store,app,owner,agent,headers,sent,save,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
async function until(check:()=>boolean,label:string) {
  const deadline=Date.now()+3000;
  while(!check()){if(Date.now()>deadline)throw new Error('等待超时：'+label);await new Promise(r=>setTimeout(r,10));}
}
const settle=()=>new Promise(r=>setTimeout(r,80));

test('逐组进度带每组首次完成时间，未完成为 null',async()=>{
  const f=fixture();try {
    f.save('w','workout',workout('in_progress'));
    const client=await connectMCP(f.app,f.headers);
    const progress=(await client.callTool({name:'get_workout_progress',arguments:{workoutID:'w'}})).structuredContent as any;
    const sets=progress.exercises[0].sets;
    assert.equal(typeof sets[0].firstCompletedAt,'string');
    assert.equal(sets[1].firstCompletedAt,null);
    await client.close();
  } finally {await f.clean();}
});

test('get_changes_since 按 cursor 增量读取：合并同一资料、区分用户修改、分页与筛选',async()=>{
  const f=fixture();try {
    const client=await connectMCP(f.app,f.headers);
    f.save('old','meal',meal('eaten'));
    const start=((await client.callTool({name:'get_context',arguments:{}})).structuredContent as any).cursor;
    f.save('w','workout',workout('in_progress'));
    f.save('w','workout',workout('completed'));
    f.save('m','meal',meal('eaten'));
    const agentClient=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token},'agent');
    const task=((await agentClient.callTool({name:'begin_external_task',arguments:{prompt:'写复盘',provider:'claude',requestID:'begin-1'}})).structuredContent as any).task;
    const note=await agentClient.callTool({name:'save_page',arguments:{id:'note',data:{title:'复盘',category:'review',body:'今天腿日完成',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'note-1',taskID:task.id}});
    assert.equal(note.isError,undefined,JSON.stringify(note.content));

    const all=(await client.callTool({name:'get_changes_since',arguments:{cursor:start}})).structuredContent as any;
    assert.equal(all.fromCursor,start);assert.equal(all.hasMore,false);assert.equal(all.cursor,all.latestCursor);
    assert.deepEqual(all.records.map((r:any)=>r.recordID),['w','m','note']);
    const w=all.records[0];
    assert.equal(w.version,2);assert.equal(w.change.count,2);assert.equal(w.title,'腿日');assert.equal(w.data.status,'completed');
    assert.deepEqual(all.records[2].change.by,[{name:'测试 Agent',role:'agent'}]);

    const mine=(await client.callTool({name:'get_changes_since',arguments:{cursor:start,userOnly:true,includeData:false}})).structuredContent as any;
    assert.deepEqual(mine.records.map((r:any)=>r.recordID),['w','m']);
    assert.equal(mine.records[0].data,undefined);

    const meals=(await client.callTool({name:'get_changes_since',arguments:{cursor:start,kinds:['meal']}})).structuredContent as any;
    assert.deepEqual(meals.records.map((r:any)=>r.recordID),['m']);

    const first=(await client.callTool({name:'get_changes_since',arguments:{cursor:start,limit:2}})).structuredContent as any;
    assert.equal(first.hasMore,true);assert.deepEqual(first.records.map((r:any)=>r.recordID),['w']);
    const second=(await client.callTool({name:'get_changes_since',arguments:{cursor:first.cursor,limit:2}})).structuredContent as any;
    assert.equal(second.hasMore,false);assert.deepEqual(second.records.map((r:any)=>r.recordID),['m','note']);

    const none=(await client.callTool({name:'get_changes_since',arguments:{cursor:all.cursor}})).structuredContent as any;
    assert.deepEqual(none.records,[]);assert.equal(none.cursor,all.cursor);
    const ahead=await client.callTool({name:'get_changes_since',arguments:{cursor:all.cursor+100}});
    assert.equal(ahead.isError,true);assert.match(JSON.stringify(ahead.content),/cursor_ahead/);

    const rest=await f.app.inject({url:`/v1/changes/since?cursor=${start}&kinds=workout,meal&userOnly=true&includeData=false`,headers:f.headers});
    assert.equal(rest.statusCode,200);assert.deepEqual(rest.json().records.map((r:any)=>r.recordID),['w','m']);
    assert.equal((await f.app.inject({url:'/v1/changes/since?cursor=0'})).statusCode,401);
    await client.close();await agentClient.close();
  } finally {await f.clean();}
});

test('推送地址只接受公网 https，不能带账号密码',()=>{
  for(const address of ['127.0.0.1','10.1.2.3','172.20.0.1','192.168.1.1','169.254.169.254','100.64.0.1','::1','fd00::1','fe80::1','::ffff:127.0.0.1','0.0.0.0'])assert.equal(isPrivateAddress(address),true,address);
  for(const address of ['8.8.8.8','1.1.1.1','2606:4700:4700::1111'])assert.equal(isPrivateAddress(address),false,address);
  assert.equal(validateWebhookURL('https://hooks.example.com/x?y=1').host,'hooks.example.com');
  for(const [url,code] of [['http://hooks.example.com/','webhook_url_insecure'],['https://localhost/','webhook_url_private'],['https://mac.local/','webhook_url_private'],['https://10.0.0.5/','webhook_url_private'],['https://[::1]/','webhook_url_private'],['https://a:b@hooks.example.com/','webhook_url_credentials'],['不是地址','webhook_url_invalid']])
    assert.throws(()=>validateWebhookURL(url),(error:any)=>error.code===code,url);
});

test('推送：只在用户新完成训练、吃过饭、记体重时通知，带密钥与读取指引',async()=>{
  const f=fixture();try {
    f.save('history','workout',workout('completed'));
    const created=await f.app.inject({method:'POST',url:'/v1/agent/webhooks',headers:f.headers,payload:{name:'Grok Bot',url:'https://hooks.example.com/routine/abc',secret:'grok-key',instruction:'练完帮我复盘'}});
    assert.equal(created.statusCode,200,created.body);
    const hook=created.json().webhook;
    assert.equal(hook.secretSet,true);assert.equal(hook.secret,undefined);assert.deepEqual(hook.kinds,['workout','meal','body']);
    assert.doesNotMatch((await f.app.inject({url:'/v1/agent/webhooks',headers:f.headers})).body,/grok-key/);

    // 训练中逐组保存、未吃的饭、很久以前的训练（如导入）都不叫醒 agent。
    f.save('w','workout',workout('in_progress'));
    f.save('p','meal',meal('planned'));
    f.save('imported','workout',workout('completed','2025-03-01T08:00:00.000Z'));
    await settle();
    assert.equal(f.sent.length,0);

    f.save('w','workout',workout('completed'));
    f.save('m','meal',meal('eaten'));
    f.save('b','body',{occurredAt:iso(-60000),weightKg:70.2,source:'user',notes:''});
    await until(()=>f.sent.length===1,'第一次推送');
    const delivery=f.sent[0];
    assert.equal(delivery.url,'https://hooks.example.com/routine/abc');
    assert.equal(delivery.headers.authorization,'Bearer grok-key');
    assert.equal(delivery.payload.event,'boji.records.updated');
    assert.deepEqual(delivery.payload.items.map((i:any)=>i.recordID),['w','m','b']);
    assert.match(delivery.payload.items[0].summary,/1 个动作 · 2 组/);
    assert.match(delivery.payload.message,new RegExp(`get_changes_since，传 cursor=${delivery.payload.fromCursor}`));
    assert.match(delivery.payload.message,/练完帮我复盘/);
    assert.doesNotMatch(delivery.payload.message,/history/);

    // 已完成的训练再改数字、记录被 Agent 写入，都不再推送。
    f.save('w','workout',{...workout('completed'),notes:'改了备注'});
    await settle();
    assert.equal(f.sent.length,1);
    const listed=(await f.app.inject({url:'/v1/agent/webhooks',headers:f.headers})).json().webhooks[0];
    assert.equal(listed.lastStatus,'delivered');assert.equal(typeof listed.lastDeliveredAt,'string');
  } finally {await f.clean();}
});

test('推送失败会重试，用尽后记录失败并继续；暂停 Agent 时不推送',async()=>{
  const f=fixture([500,503,500]);try {
    const hook=(await f.app.inject({method:'POST',url:'/v1/agent/webhooks',headers:f.headers,payload:{name:'dot',url:'https://hooks.example.com/dot',kinds:['meal']}})).json().webhook;
    f.save('m1','meal',meal('eaten'));
    await until(()=>f.sent.length===3,'重试三次');
    await settle();
    let row=(await f.app.inject({url:'/v1/agent/webhooks',headers:f.headers})).json().webhooks[0];
    assert.equal(row.lastStatus,'failed');assert.equal(row.lastError,'http_500');
    assert.equal(f.sent[0].headers.authorization,undefined);

    f.save('m2','meal',meal('eaten'));
    await until(()=>f.sent.length===4,'失败后继续推送新记录');
    assert.deepEqual(f.sent[3].payload.items.map((i:any)=>i.recordID),['m2']);

    assert.equal((await f.app.inject({method:'PUT',url:'/v1/settings',headers:f.headers,payload:{agentPaused:true}})).statusCode,200);
    f.save('m3','meal',meal('eaten'));
    await settle();
    assert.equal(f.sent.length,4);
    assert.equal((await f.app.inject({method:'PUT',url:'/v1/settings',headers:f.headers,payload:{agentPaused:false}})).statusCode,200);
    f.save('m4','meal',meal('eaten'));
    await until(()=>f.sent.length===5,'恢复后推送');
    assert.deepEqual(f.sent[4].payload.items.map((i:any)=>i.recordID),['m4']);

    const tested=await f.app.inject({method:'POST',url:`/v1/agent/webhooks/${hook.id}/test`,headers:f.headers});
    assert.equal(tested.json().ok,true);assert.equal(f.sent[5].payload.event,'boji.test');
    row=(await f.app.inject({url:'/v1/agent/webhooks',headers:f.headers})).json().webhooks[0];
    assert.equal(row.lastStatus,'delivered');
  } finally {await f.clean();}
});

test('推送管理只给手机 owner，数量有上限，可删除',async()=>{
  const f=fixture();try {
    const agentHeaders={authorization:'Bearer '+f.agent.token};
    assert.equal((await f.app.inject({url:'/v1/agent/webhooks',headers:agentHeaders})).statusCode,403);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/agent/webhooks',headers:agentHeaders,payload:{name:'x',url:'https://hooks.example.com/'}})).statusCode,403);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/agent/webhooks',headers:f.headers,payload:{name:'x',url:'http://hooks.example.com/'}})).json().error,'webhook_url_insecure');
    const ids:string[]=[];
    for(let i=0;i<5;i++)ids.push((await f.app.inject({method:'POST',url:'/v1/agent/webhooks',headers:f.headers,payload:{name:'h'+i,url:'https://hooks.example.com/'+i}})).json().webhook.id);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/agent/webhooks',headers:f.headers,payload:{name:'h6',url:'https://hooks.example.com/6'}})).json().error,'webhook_limit');
    assert.equal((await f.app.inject({method:'DELETE',url:'/v1/agent/webhooks/'+ids[0],headers:f.headers})).statusCode,200);
    assert.equal((await f.app.inject({method:'DELETE',url:'/v1/agent/webhooks/'+ids[0],headers:f.headers})).statusCode,404);
    assert.equal((await f.app.inject({url:'/v1/agent/webhooks',headers:f.headers})).json().webhooks.length,4);
    // 声明 JSON 却没有请求体的旧客户端删除请求：返回 400 而不是 500。
    const empty=await f.app.inject({method:'DELETE',url:'/v1/agent/webhooks/'+ids[1],headers:{...f.headers,'content-type':'application/json'}});
    assert.equal(empty.statusCode,400);assert.equal(empty.json().error,'bad_request');
  } finally {await f.clean();}
});

test('真实发送在连接时拒绝解析到本机的地址',async()=>{
  await assert.rejects(httpsSender({url:'https://localhost:9/',headers:{},body:'{}'}),/webhook_private_address/);
});

test('训练完成、Routine 提问、手机回答、第二轮跟进共用任务，重送不重复提问', async () => {
  const f = fixture([503, 200]);
  const client=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token},'routine');
  const call=async(name:string,args:Record<string,unknown>)=>{
    const result=await client.callTool({name,arguments:args});
    assert.notEqual(result.isError,true,JSON.stringify(result.content));
    return result.structuredContent as any;
  };
  try {
    const hook = await f.app.inject({ method:'POST', url:'/v1/agent/webhooks', headers:f.headers,
      payload:{name:'训练跟进',url:'https://example.org/routine',kinds:['followup']} });
    assert.equal(hook.statusCode,200);
    f.save('leg-day','workout',workout('completed'));
    await until(()=>f.sent.length===2,'失败后重新送达');
    const eventID=f.sent[0].payload.items[0].routineEventID;
    assert.ok(eventID);assert.equal(f.sent[1].payload.items[0].routineEventID,eventID);
    const begin=(id:string,requestID:string,run:string,actor=f.agent)=>f.store.beginExternal({
      routineEventID:id,provider:'other',requestID,externalSessionID:run,prompt:'训练跟进'},actor);
    const task=(await call('begin_external_task',{routineEventID:eventID,provider:'other',requestID:'first',externalSessionID:'run-one',prompt:'训练跟进'})).task;
    const delta=await call('get_changes_since',{cursor:f.sent[0].payload.fromCursor,kinds:['workout']});
    assert.equal(delta.records[0].data.exercises[0].sets[0].weightKg,60);
    assert.equal(begin(eventID,'duplicate','duplicate-run').id,task.id);
    assert.equal((begin(eventID,'first','run-one') as any).alreadyHandled,true);
    assert.deepEqual(task.contextIDs,['leg-day']);
    const result={schemaVersion:'1.0',summary:'训练复盘',questions:['最后一组为什么提前结束？'],referencedRecordIDs:['leg-day'],evidence:[{recordID:'leg-day',version:1}]};
    await call('finish_external_task',{requestID:'ask',taskID:task.id,result});
    const path='/v1/agent/followups/'+task.id+'/answer';
    const answer={method:'POST' as const,url:path,headers:f.headers,payload:{answer:'时间不够'}};
    assert.equal((await f.app.inject({...answer,headers:{authorization:'Bearer '+f.agent.token}})).statusCode,403);
    assert.equal((await f.app.inject(answer)).statusCode,200);
    assert.equal((await f.app.inject(answer)).statusCode,200);
    await until(()=>f.sent.some(d=>d.payload.event==='boji.workout.answered'),'回答事件');
    const wake=f.sent.find(d=>d.payload.event==='boji.workout.answered')!.payload;
    assert.ok(!JSON.stringify(wake).includes('时间不够'));
    const other=f.store.createClient('另一个 Agent','agent');
    assert.throws(()=>begin(wake.routineEventID,'wrong','other-run',other));
    const next=(await call('begin_external_task',{routineEventID:wake.routineEventID,provider:'other',requestID:'resume',externalSessionID:'run-two',prompt:'跟进回答'})).task;
    assert.equal(next.id,task.id);assert.equal(next.answer,'时间不够');assert.equal(next.question,result.questions[0]);
    await call('finish_external_task',{requestID:'done',taskID:task.id,result:{...result,questions:[],summary:'下次提前安排最后一组'}});
    const inbox=(await f.app.inject({url:'/v1/agent/followups',headers:f.headers})).json().questions;
    assert.equal(inbox.length,1);assert.equal(inbox[0].status,'succeeded');assert.equal(inbox[0].answer,'时间不够');
    assert.equal(inbox[0].summary,'下次提前安排最后一组');
    assert.equal(f.store.db.prepare('SELECT second_run_id FROM routine_followups').get()?.second_run_id,'run-two');
  } finally {await client.close();await f.clean();}
});

test('推送复盘翻过饮食干扰项，只引用本次实际完成量及其记录版本', async () => {
  const f = fixture();
  try {
    const press = (daysAgo: number, reps: number) => ({
      title: '推日', occurredAt: iso(-daysAgo * 86400000), status: 'completed', notes: '',
      exercises: [{
        id: 'press', name: '杠铃卧推', kind: 'strength', targets: { weightKg: 60, reps: 8 },
        sets: [
          { id: 'warmup', completed: true, weightKg: 20, reps: 10, notes: '热身组' },
          { id: 'counted', completed: true, weightKg: 50, reps },
          { id: 'unfinished', completed: false },
          { id: 'skipped', completed: false, skipped: true, weightKg: 60, reps: 8 },
        ],
      }],
    });
    f.save('previous', 'workout', press(3, 4));
    const start = f.store.changeCursor;
    f.save('meal', 'meal', meal('eaten'));
    f.save('latest', 'workout', press(1, 5));
    const client = await connectMCP(f.app, { authorization: 'Bearer ' + f.agent.token }, 'agent');
    try {
      const read = async (name: string, args: Record<string, unknown>) => {
        const response = await client.callTool({ name, arguments: args });
        assert.ok(!response.isError, JSON.stringify(response.content));
        return response.structuredContent as any;
      };
      const { task } = await read('begin_external_task', { prompt: '复盘这次训练', provider: 'codex', requestID: 'begin' });
      const first = await read('get_changes_since', { cursor: start, limit: 1 });
      assert.deepEqual([first.hasMore, first.records[0].kind], [true, 'meal']);
      const next = await read('get_changes_since', { cursor: first.cursor, limit: 1 });
      assert.deepEqual([next.hasMore, next.records[0].recordID], [false, 'latest']);
      const detail = await read('get_workout_progress', { workoutID: next.records[0].recordID });
      assert.equal(detail.completedSets, 2);
      assert.equal(detail.exercises[0].sets[1].actual.exertion, null);
      const history = await read('get_exercise_history', { name: '杠铃卧推' });
      assert.deepEqual(history.sessions.map((s: {volumeKg: number}) => s.volumeKg), [450, 400]);
      const result = await read('finish_external_task', { taskID: task.id, requestID: 'finish',
        result: { schemaVersion: '1.0', summary: '完成两组，共 450 kg。', questions: [],
          referencedRecordIDs: [detail.recordID], evidence: [{ recordID: detail.recordID, version: detail.version }] },
      });
      assert.deepEqual(result.changes, []);
      assert.equal(f.store.changeCursor, next.cursor);
    } finally {
      await client.close();
    }
  } finally {
    await f.clean();
  }
});

test('0 组完成的误触训练不触发推送；训练跟进推送带私人力量教练指导提示词', async () => {
  const f = fixture();
  try {
    const hook = await f.app.inject({
      method: 'POST',
      url: '/v1/agent/webhooks',
      headers: f.headers,
      payload: { name: '训练教练', url: 'https://example.org/coach', kinds: ['followup'] },
    });
    assert.equal(hook.statusCode, 200);

    // 误触开始后直接结束（0 组完成）不应触发评价推送
    f.save('empty-workout', 'workout', {
      title: '空训',
      occurredAt: iso(-600000),
      startedAt: iso(-600000),
      endedAt: iso(-500000),
      status: 'completed',
      notes: '',
      exercises: [{ id: 'ex1', name: '深蹲', kind: 'strength', sets: [{ id: 's1', completed: false }] }],
    });
    await settle();
    assert.equal(f.sent.length, 0);

    // 正常完成有有效组的训练会触发推送，并附带私人力量教练复盘要求
    f.save('real-workout', 'workout', workout('completed'));
    await until(() => f.sent.length === 1, '正常训练推送');
    const msg: string = f.sent[0].payload.message;
    assert.match(msg, /私人力量教练/);
    assert.match(msg, /【练前备忘】/);
    assert.match(msg, /严禁把 summary 写成逐组流水账/);
  } finally {
    await f.clean();
  }
});
