import {test,type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {randomUUID as uid} from 'node:crypto';
import {backup} from 'node:sqlite';
import {Readable} from 'node:stream';
import {Store} from '../service/store.js';
import {createApp} from '../service/app.js';
import {connectMCP} from './mcp-client.js';
import {inbox} from '../scripts/inbox.js';

const path='/v1/collaboration/requests';
const initial=()=>({title:'拉日',notes:'',status:'in_progress',occurredAt:new Date().toISOString(),
  exercises:[{id:'lat',name:'高位下拉',kind:'strength',sets:Array.from({length:5},(_,i)=>({id:'s'+i,completed:i<2}))}]});
async function fixture(t:TestContext) {
  const root=mkdtempSync(join(tmpdir(),'p6-')),s=new Store(root),sent:any[]=[];
  const app=createApp(s,{hooks:{quietMs:200,send:async d=>{sent.push(JSON.parse(d.body));return {status:200};}}});
  const phone=s.createClient('phone','owner'),a=s.createClient('Agent','agent'),b=s.createClient('Agent','agent');
  const read=s.createClient('read','agent',{access:'read',kinds:['workout']});
  const auth=(x=phone)=>({authorization:'Bearer '+x.token});
  const clients=await Promise.all([a,b,read].map(actor=>connectMCP(app,auth(actor))));
  t.after(async()=>{for(const c of clients)await c.close();await app.close();rmSync(root,{recursive:true,force:true});});
  async function api(url:string,payload?:object,status=200,who=phone){
    const response=await app.inject({method:payload?'POST':'GET',url,headers:auth(who),payload});
    assert.equal(response.statusCode,status,response.body);return response.json();
  }
  async function m(name:string,args:Record<string,unknown>={},index=0,error=false){
    const res=await clients[index].callTool({name,arguments:args});
    assert.equal(!!res.isError,error,JSON.stringify(res.content));return res.structuredContent as any;
  }
  const w=initial();
  const save=(data:unknown,version:number)=>s.saveRecord({kind:'workout',id:'w',expectedVersion:version,data,requestID:uid()},{actor:phone});
  save(w,0);
  const create=(who=a,mode='proposal')=>api(path,{requestID:uid(),prompt:'SECRET_25_MINUTES',assignedActorID:who.id,
    mode,source:'workout_editor',context:{workoutID:'w',recordVersion:1,exerciseID:'lat',setID:'s0',timeZone:'Asia/Taipei'}});
  const claim=(r:any,index=0)=>m('claim_request',{id:r.id,expectedRevision:r.revision,requestID:uid()},index).then(x=>x.task.id);
  const finish=(taskID:string,questions:string[]=[],index=0)=>m('finish_external_task',{taskID,requestID:uid(),
    result:{schemaVersion:'1.0',questions,summary:'PRIVATE_REPLY',evidence:[],referencedRecordIDs:[]}},index);
  const propose=(taskID:string,data:unknown,baseVersion=1,error=false)=>m('propose_workout_change',{
    taskID,requestID:uid(),workoutID:'w',summary:'少一组',baseVersion,data},0,error);
  return {s,a,b,read,phone,api,sent,m,w,save,create,claim,finish,propose};
}

test('P6 assigned inbox, legacy access isolation, claim race, follow-up and private transfer',async t=>{
  const {s,b,api,m,create,claim,finish}=await fixture(t);
  const r=await create();
  assert.equal((await m('list_requests')).requests[0].id,r.id);
  assert.equal((await m('list_requests',{},1)).requests.length,0);
  await m('get_request',{id:r.id},1,true);
  const worker=s.createClient('Mac','worker');
  assert.equal(s.claim(worker),null);
  const race=await Promise.allSettled([claim(r),claim(r)]);
  assert.equal(race.filter(x=>x.status==='fulfilled').length,1);
  const taskID=(await api(path+'/'+r.id)).activeTaskID;
  const conversationID=s.getTask(taskID).conversationID;
  for(const [tool,args] of [['get_task',{taskID}],['get_context',{taskID}]] as const)await m(tool,args,1,true);
  await api('/v1/tasks/'+taskID,undefined,404,b);
  assert.ok(!JSON.stringify(await m('list_tasks',{},1)).includes('SECRET'));
  await m('read_conversation',{conversationID},1,true);
  await m('begin_external_task',{requestID:uid(),provider:'other',prompt:'join',conversationID},1,true);
  await finish(taskID,['多少分钟？']);
  const detail=await api(path+'/'+r.id);
  assert.equal(detail.status,'needs_input');
  const reply={requestID:uid(),expectedRevision:detail.revision,prompt:'PRIVATE_30'};
  const next=await api(path+'/'+r.id+'/messages',reply);
  assert.deepEqual(await api(path+'/'+r.id+'/messages',reply),next);
  const second=await claim(next);
  assert.match(s.getTask(second).prompt,/PRIVATE_30/);
  const x=await api(path+'/'+r.id+'/transfer',{requestID:uid(),expectedRevision:next.revision,assignedActorID:b.id,prompt:'只共享这句话'});
  await m('get_request',{id:r.id},0,true);
  await m('report_external_progress',{taskID:second,requestID:uid(),summary:'late'},0,true);
  const third=await claim(x,1);
  assert.doesNotMatch(JSON.stringify(await m('get_context',{taskID:third},1)),/SECRET|PRIVATE/);
  assert.match(s.getTask(third).prompt,/只共享这句话/);
  await finish(third,[],1);
  assert.equal((await api(path+'/'+r.id)).status,'completed');
});

test('P6 live merge protects new progress before submission and confirmation, blocks stale acceptance and unsafe undo',async t=>{
  const {s,phone,w,save,create,claim,m,propose,finish,api}=await fixture(t);
  const r=await create(),taskID=await claim(r);
  const reduction=structuredClone(w);reduction.exercises[0].sets.pop();
  await m('save_workout',{taskID,id:'w',data:reduction,expectedVersion:1,requestID:uid()},0,true);
  const local=structuredClone(w);local.exercises[0].sets[2].completed=true;save(local,1);
  const p=(await propose(taskID,reduction)).proposal;
  assert.equal(p.baseVersion,2);
  await finish(taskID);
  local.exercises[0].sets[3].completed=true;save(local,2);
  const detail=await api(path+'/'+r.id);
  assert.equal(detail.proposal.baseVersion,3);
  assert.equal(detail.proposal.data.exercises[0].sets.filter((v:any)=>v.completed).length,4);
  const url='/v1/workout-proposals/'+p.id+'/resolve';
  await api(url,{expectedVersion:2,decision:'accept',requestID:uid()},409);
  const accept={expectedVersion:3,decision:'accept',requestID:uid()};
  const first=await api(url,accept);
  assert.deepEqual(await api(url,accept),first);
  assert.equal((await api(path+'/'+r.id)).status,'completed');
  save({...first.record.data,notes:'新实绩'},4);
  assert.throws(()=>s.undoTaskChanges(taskID,uid(),phone),{code:'undo_conflict'});
});

test('Accepted target changes prefill untouched sets only, preserving progress and manual entry',async t=>{
  const {s,w,save,api,create,claim,propose,finish,phone}=await fixture(t);
  const ex=w.exercises[0];
  Object.assign(ex,{targets:{weightKg:60,reps:10}});
  Object.assign(ex.sets[0],{weightKg:60,reps:10});
  Object.assign(ex.sets[3],{useTargetValues:false});
  Object.assign(ex.sets[4],{weightKg:57.5});
  save(w,1);
  const r=await create(),taskID=await claim(r);
  const next=structuredClone(w);
  Object.assign(next.exercises[0],{targets:{weightKg:55,reps:10}});
  const p=(await propose(taskID,next,2)).proposal;
  await finish(taskID);
  assert.deepEqual(s.getRecord('w').data,w);
  const result=await api('/v1/workout-proposals/'+p.id+'/resolve',{expectedVersion:2,decision:'accept',requestID:uid()});
  const changed=result.record.data.exercises[0];
  assert.equal(changed.targets.weightKg,55);
  assert.deepEqual(changed.sets,ex.sets.map((set,i)=>i===2?{...set,useTargetValues:true}:set));
  s.undoTaskChanges(taskID,uid(),phone);
  assert.deepEqual(s.getRecord('w').data,w);
});

test('P6 data collision, new user message, rejection, cancel and revocation never discard facts',async t=>{
  const {s,a,phone,w,save,create,api,claim,propose,finish}=await fixture(t);
  const r=await create(),taskID=await claim(r),draft=structuredClone(w);
  draft.exercises[0].sets.pop();
  const p=(await propose(taskID,draft)).proposal;await finish(taskID);
  const next=await api(path+'/'+r.id+'/messages',{requestID:uid(),expectedRevision:2,prompt:'保留卧推'});
  await api('/v1/workout-proposals/'+p.id+'/resolve',{expectedVersion:1,decision:'accept'},409);
  const newTask=await claim(next),p2=(await propose(newTask,draft)).proposal;
  await finish(newTask);
  await api('/v1/workout-proposals/'+p2.id+'/resolve',{decision:'reject',requestID:uid()});
  assert.equal(s.getRecord('w').version,1);
  const t2=await create(),id=await claim(t2);
  w.exercises[0].sets[4].completed=true;save(w,1);
  await propose(id,draft,1,true);
  await api(path+'/'+t2.id+'/cancel',{requestID:uid(),expectedRevision:1});
  await propose(id,draft,1,true);
  const third=await create();await claim(third);
  s.revokeClient(a.id,phone);
  assert.equal((await api(path+'/'+third.id)).status,'cancelled');
  assert.deepEqual(s.getRecord('w').data,w);
});

test('P6 new workout lives outside records until confirmed, duplicate day blocked and backup includes discussion',async t=>{
  const {s,w,phone,a,api,claim,m,finish}=await fixture(t);
  const input={requestID:uid(),assignedActorID:a.id,mode:'proposal',prompt:'明天',context:{timeZone:'Asia/Taipei'}};
  const r=await api(path,input);assert.deepEqual(await api(path,input),r);
  const data={...w,status:'planned',exercises:[{...w.exercises[0],sets:[{id:'future',completed:false}]}]};
  const taskID=await claim(r);
  const args={taskID,workoutID:'new',requestID:uid(),baseVersion:0,data,summary:'先确认'};
  const {proposal}=await m('propose_workout_change',args);
  assert.equal(s.listRecords('workout').length,1);
  await finish(taskID);
  await api('/v1/workout-proposals/'+proposal.id+'/resolve',{expectedVersion:0,decision:'accept',requestID:uid()});
  assert.equal(s.getRecord('new').version,1);
  const second=await api(path,{...input,requestID:uid()});
  await m('propose_workout_change',{...args,taskID:await claim(second),workoutID:'dup',requestID:uid()},0,true);
  const root=mkdtempSync(join(tmpdir(),'p6-restore-'));
  await backup(s.db,join(root,'workspace.sqlite'));
  const restored=new Store(root);
  try{assert.equal(restored.collaboration.detail(r.id,phone).status,'completed');}
  finally{restored.close();rmSync(root,{recursive:true,force:true});}
  s.undoTaskChanges(taskID,uid(),phone);
  assert.equal(s.getRecord('new').archived,true);
});

test('P6 CLI reads and claims with read-only scope, asks for clarification, retries safely',async t=>{
  const {m,api,read,create,w}=await fixture(t);
  const r=await create(read,'advice');
  const cli=(verb:string,data?:object)=>inbox(['inbox',verb,...(verb==='list'?[]:[r.id])],{provider:'codex',stdin:!!data},(n,x)=>m(n,x,2),
    Readable.from([JSON.stringify(data??{})]) as any);
  assert.equal((await cli('list')).requests.length,1);
  const taskID=(await cli('claim')).task.id;
  await m('propose_workout_change',{taskID,workoutID:'w',requestID:uid(),baseVersion:1,data:w,summary:'deny'},2,true);
  await cli('progress',{taskID,requestID:uid(),summary:'正在核对'});
  const body={taskID,requestID:uid(),summary:'需要补充',questions:['时间？']};
  await cli('ask',body);await cli('ask',body);
  assert.equal((await api(path+'/'+r.id)).messages.filter((v:any)=>v.kind==='needs_input').length,1);
});

test('P6 directed webhook has no private content, Worker can only pick up its own assignment',async t=>{
  const {s,a,api,sent,create}=await fixture(t);
  const hook=(await api('/v1/agent/webhooks',{name:'Target',url:'https://example.com/hook',kinds:['meal']})).webhook;
  await api('/v1/collaboration/delivery',{actorID:a.id,hookID:hook.id});
  const r=await create();
  for(let i=0;i<40&&!sent.length;i++)await new Promise(resolve=>setTimeout(resolve,10));
  assert.equal(sent[0]?.requestID,r.id);assert.doesNotMatch(JSON.stringify(sent),/SECRET/);
  assert.equal((await api(path+'/'+r.id)).status,'queued');
  const worker=s.createClient('Mac','worker'),other=s.createClient('Mac','worker');
  const own=await create(worker,'advice');
  assert.equal(s.claim(other),null);
  const task=s.claim(worker)!;
  assert.equal(task.id,(await api(path+'/'+own.id)).activeTaskID);
  s.finish(task.id,task.leaseToken!,worker,'succeeded',JSON.stringify({summary:'完成',questions:[],referencedRecordIDs:[]}),null);
  assert.equal((await api(path+'/'+own.id)).status,'completed');
});

test('P6 lease interruption retries on same recipient, pause stops the new run and late results', async t=>{
  const {s,api,create,claim,m}=await fixture(t);
  const r=await create(),taskID=await claim(r);
  s.db.prepare('UPDATE tasks SET lease_expires=0 WHERE id=?').run(taskID);
  const old=await api(path+'/'+r.id);
  assert.equal(old.status,'failed');
  const retry={requestID:uid(),expectedRevision:old.revision};
  const next=await api(path+'/'+r.id+'/retry',retry);
  assert.deepEqual(await api(path+'/'+r.id+'/retry',retry),next);
  const active=await claim(next);
  await m('report_external_progress',{taskID,requestID:uid(),summary:'late'},0,true);
  s.setSetting('agentPaused','true');
  await m('report_external_progress',{taskID:active,requestID:uid(),summary:'late'},0,true);
  assert.equal((await api(path+'/'+r.id)).status,'cancelled');
  s.setSetting('agentPaused','false');
  assert.equal((await m('list_requests')).requests.length,0);
});

test('P6 no deletion of edited targets, no invented inputs, recheck skipped and unconfirmed data at acceptance',async t=>{
  const {api,w,save,create,claim,propose,finish,s}=await fixture(t);
  const r=await create(),taskID=await claim(r);
  const draft=structuredClone(w);
  draft.exercises[0].sets.pop();
  const invented=structuredClone(draft);
  Object.assign(invented.exercises[0].sets[2],{reps:1});
  await propose(taskID,invented,1,true);
  const p=(await propose(taskID,draft)).proposal;
  await finish(taskID);
  Object.assign(w.exercises[0].sets[4],{useTargetValues:true});
  save(w,1);
  const updated=await api(path+'/'+r.id);
  assert.equal(updated.status,'queued');
  assert.equal(updated.proposal,null);
  await api('/v1/workout-proposals/'+p.id+'/resolve',{expectedVersion:2,decision:'accept',requestID:uid()},409);
  const next=await claim(updated);
  Object.assign(w.exercises[0].sets[4],{skipped:true,weightKg:40,reps:6});
  save(w,2);
  await propose(next,draft,3,true);
  save({...w,endedAt:new Date().toISOString(),status:'completed'},3);
  assert.equal((await api(path+'/'+r.id)).status,'expired');
  assert.deepEqual((s.getRecord('w').data as any).exercises,w.exercises);
});

test('P6 accepted record remains after revocation, transfer gives only confirmed reference, undo is audited',async t=>{
  const {s,a,b,w,api,phone,m,create,claim,propose,finish}=await fixture(t);
  const r=await create(),taskID=await claim(r);
  const draft=structuredClone(w);draft.exercises[0].sets.pop();
  const p=(await propose(taskID,draft)).proposal;await finish(taskID);
  await api('/v1/workout-proposals/'+p.id+'/resolve',{expectedVersion:1,decision:'accept',requestID:uid()});
  const row=await api(path+'/'+r.id);
  s.revokeClient(a.id,phone);
  await api(path+'/'+r.id+'/transfer',{requestID:uid(),expectedRevision:row.revision,prompt:'看已确认调整',assignedActorID:b.id});
  const copy=await m('get_request',{id:r.id},1);
  assert.deepEqual(copy.confirmedRecord,{recordID:'w',version:2});
  assert.doesNotMatch(JSON.stringify(copy),/SECRET|PRIVATE/);
  s.undoTaskChanges(taskID,uid(),phone);
  const after=await api(path+'/'+r.id);
  assert.equal(after.accepted,undefined);
  assert.equal(after.messages.at(-1).kind,'undo');
  assert.deepEqual(s.getRecord('w').data,w);
});


test('P6 collaboration-only hook, incremental owner list and stable CLI claim operation',async t=>{
  const {s,a,api,sent,m,create}=await fixture(t);
  const hook=(await api('/v1/agent/webhooks',{name:'Private',url:'https://example.com/hook',kinds:['collaboration']})).webhook;
  await api('/v1/agent/webhooks/'+hook.id+'/followup',{enabled:true},422);
  await api('/v1/collaboration/delivery',{actorID:a.id,hookID:hook.id});
  const r=await create();
  for(let i=0;i<60&&!sent.length;i++)await new Promise(resolve=>setTimeout(resolve,10));
  assert.deepEqual(Object.keys(sent[0]).sort(),['deliveryID','event','message','requestID','revision','sentAt']);
  const cursor=(await api(path)).cursor;
  assert.deepEqual((await api(path+'?after='+cursor)).requests,[]);
  const cmd=['inbox','claim',r.id],options={provider:'codex','request-id':uid()};
  const claim=await inbox(cmd,options,m);
  assert.deepEqual(await inbox(cmd,options,m),claim);
  await m('claim_request',{id:r.id,expectedRevision:r.revision,requestID:uid()},0,true);
  assert.equal((await api(path+'?after='+cursor)).requests[0].status,'running');
  const body={taskID:claim.task.id,requestID:uid(),status:'failed',error:'无法读取最新记录'};
  await inbox(['inbox','reply',r.id],{provider:'codex',stdin:true},m,Readable.from([JSON.stringify(body)]) as any);
  assert.equal((await api(path+'/'+r.id)).status,'failed');
  assert.equal(s.taskRows().length,1);
});


test('queued event permits claim first, keeps the question private and exposes timings only to owner',async t=>{
  const {a,api,sent,m,create}=await fixture(t);
  const hook=(await api('/v1/agent/webhooks',{name:'Private',url:'https://example.com/hook',kinds:['collaboration']})).webhook;
  await api('/v1/collaboration/delivery',{actorID:a.id,hookID:hook.id});
  const r=await create(a,'advice');
  for(let i=0;i<100&&!sent.length;i++)await new Promise(resolve=>setTimeout(resolve,10));
  const event=sent[0];
  assert.match(event.message,/claim_request/);
  assert.doesNotMatch(JSON.stringify(event),/SECRET/);
  const args={id:event.requestID,expectedRevision:event.revision,requestID:event.deliveryID};
  const claim=await m('claim_request',args);
  assert.equal(claim.request.question,'SECRET_25_MINUTES');
  assert.equal(claim.request.mode,'advice');
  assert.deepEqual(await m('claim_request',args),claim);
  assert.equal((await m('get_request',{id:r.id})).dispatch,undefined);
  const detail=await api(path+'/'+r.id);
  assert.equal(detail.dispatch.length,1);
  const [d]=detail.dispatch;
  assert.equal(d.httpStatus,200);
  assert.ok(d.sent>=d.queued && d.responded>=d.sent);
  assert.ok(d.firstRead>=d.sent && detail.runs[0].claimed>=d.firstRead);
});

test('a second notification during an in-flight send does not wait for the record debounce or bypass retry backoff',async t=>{
  const root=mkdtempSync(join(tmpdir(),'boji-hook-')),s=new Store(root);
  const owner=s.createClient('owner','owner'),a=s.createClient('test','agent');
  let release!:()=>void;
  const gate=new Promise<void>(resolve=>{release=resolve});
  const calls:{id:string,at:number}[]=[];
  const app=createApp(s,{hooks:{quietMs:60000,retryMs:[180],send:async d=>{
    calls.push({id:JSON.parse(d.body).requestID,at:Date.now()});
    if(calls.length===1){await gate;return {status:503};}
    return {status:202};
  }}});
  t.after(async()=>{release();await app.close();rmSync(root,{recursive:true,force:true});});
  const headers={authorization:'Bearer '+owner.token};
  async function post(url:string,payload:object){
    const out=await app.inject({method:'POST',url,headers,payload});assert.equal(out.statusCode,200);return out.json();
  }
  const {webhook}=await post('/v1/agent/webhooks',{name:'sink',url:'https://example.org/webhook',kinds:['collaboration']});
  await post('/v1/collaboration/delivery',{actorID:a.id,hookID:webhook.id});
  const send=()=>post(path,{requestID:uid(),assignedActorID:a.id,mode:'advice',source:'agent',prompt:'PING',context:{timeZone:'Asia/Taipei'}});
  const first=await send();
  const wait=async(n:number)=>{for(let i=0;i<200&&calls.length<n;i++)await new Promise(r=>setTimeout(r,10));assert.equal(calls.length,n);};
  await wait(1);
  const second=await send();
  await new Promise(r=>setTimeout(r,40));
  const at=Date.now();release();
  await wait(3);
  assert.deepEqual(calls.map(x=>x.id),[first.id,second.id,first.id]);
  assert.ok(calls[1].at-at<1000);
  assert.ok(calls[2].at-at>=180);
  const result=(await app.inject({url:path+'/'+first.id,headers})).json();
  assert.deepEqual(result.dispatch.map((d:any)=>d.httpStatus),[503,202]);
});
