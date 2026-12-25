import assert from 'node:assert/strict';
import {randomUUID as uid} from 'node:crypto';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {test,type TestContext} from 'node:test';
import {createApp} from '../service/app.js';
import {workoutSchema} from '../service/schema.js';
import {Store} from '../service/store.js';
import {connectMCP} from './mcp-client.js';

const path='/v1/collaboration/requests';
const reply=(taskID:string,summary:string,questions:string[]=[])=>({
  taskID,requestID:uid(),result:{schemaVersion:'1.0',summary,questions,evidence:[],referencedRecordIDs:[]}
});
const noOwnerFields=(value:object)=>{
  assert(!Object.hasOwn(value,'workoutID'));
  assert(!Object.hasOwn(value,'latestAgentMessageID'));
};

function fixture(t:TestContext){
  const root=mkdtempSync(join(tmpdir(),'boji-replies-'));
  const store=new Store(root),app=createApp(store);
  t.after(async()=>{await app.close();rmSync(root,{recursive:true,force:true});});
  const owner=store.createClient('phone','owner'),agent=store.createClient('coach','agent');
  const auth=(who=owner)=>({authorization:'Bearer '+who.token});
  const api=async(url:string,payload?:object,expected=200,who=owner)=>{
    const res=await app.inject({method:payload?'POST':'GET',url,payload,headers:auth(who)});
    assert.equal(res.statusCode,expected,res.body);
    return res.json();
  };
  const workout=workoutSchema.parse({title:'训练',status:'in_progress',startedAt:new Date().toISOString(),occurredAt:new Date().toISOString(),notes:'',
    exercises:[{id:'press',kind:'strength',name:'卧推',sets:[0,1,2].map(j=>({id:'s'+j,completed:j===0}))}]});
  const save=(version:number)=>store.saveRecord({id:'w',kind:'workout',expectedVersion:version,requestID:uid(),data:workout},{actor:owner});
  save(0);
  const requests=store.collaboration;
  const create=(recipient=agent,mode='advice',context:object={workoutID:'w'})=>requests.create({
    assignedActorID:recipient.id,requestID:uid(),mode,source:'workout_editor',context,prompt:'看下这次训练'
  },owner);
  const claim=(row:{id:string;revision:number},who=agent)=>requests.claim({
    id:row.id,expectedRevision:row.revision,requestID:uid()
  },who).task.id;
  const get=async(id:string,after=0)=>{
    const [list,detail]=await Promise.all([api(path+'?after='+after),api(path+'/'+id)]);
    const summary=list.requests.find((r:{id:string})=>r.id===id);
    assert.ok(summary);
    for(const key of ['workoutID','latestAgentMessageID']){
      assert.equal(summary[key],detail[key]);
      assert.equal(Object.hasOwn(summary,key),detail[key]!==undefined);
      assert.equal(Object.hasOwn(detail,key),detail[key]!==undefined);
    }
    return detail;
  };
  const propose=()=>{
    const row=create(agent,'proposal'),taskID=claim(row),data=structuredClone(workout);
    data.exercises[0].sets.pop();
    const proposal=store.createWorkoutProposal({recordID:'w',baseVersion:1,data,summary:'少做一组',requestID:uid()},{actor:agent,taskID});
    store.finishExternal(reply(taskID,'少做一组'),agent);
    return {id:row.id,taskID,resolve:'/v1/workout-proposals/'+proposal.id+'/resolve'};
  };
  return {store,owner,agent,auth,app,api,requests,create,claim,get,propose,workout,save};
}

test('owner reply ID follows substantive answers, not progress, retries, transfers or cursor changes',async t=>{
  const {store,agent,requests,create,claim,get,api}=fixture(t);
  const row=create(),task=claim(row);
  store.progressExternal({taskID:task,requestID:uid(),summary:'正在核对'},agent);
  const running=await get(row.id);
  assert.equal(running.workoutID,'w');
  assert.equal(running.latestAgentMessageID,undefined);
  const result=reply(task,'',['需要哪些器械？']);
  store.finishExternal(result,agent);
  const first=await get(row.id,running.cursor);
  assert.equal(first.status,'needs_input');
  const firstID=first.messages.at(-1).id;
  assert.equal(typeof firstID,'number');
  assert.equal(first.latestAgentMessageID,firstID);
  store.finishExternal(result,agent);
  const follow=await api(path+'/'+row.id+'/messages',{requestID:uid(),expectedRevision:first.revision,prompt:'哑铃'});
  assert.equal(follow.latestAgentMessageID,firstID);
  const next=claim(follow);
  store.finishExternal({taskID:next,requestID:uid(),status:'failed',error:'未能完成'},agent);
  const failed=await get(row.id,first.cursor);
  assert.equal(failed.latestAgentMessageID,firstID);
  assert.ok(failed.cursor>firstID);
  const retried=await api(path+'/'+row.id+'/retry',{requestID:uid(),expectedRevision:failed.revision});
  assert.equal(retried.latestAgentMessageID,firstID);
  const second=store.createClient('other','agent');
  const transfer=await api(path+'/'+row.id+'/transfer',{requestID:uid(),expectedRevision:retried.revision,
    assignedActorID:second.id,prompt:'重新评估'});
  assert.equal(transfer.latestAgentMessageID,firstID);
  assert.throws(()=>requests.detail(row.id,agent),{code:'request_not_found'});
  const other=requests.detail(row.id,second);
  noOwnerFields(other);
  assert(!other.messages.some(m=>m.id===firstID));
  store.finishExternal(reply(claim(transfer,second),'可以用哑铃。'),second);
  const last=await get(row.id,transfer.cursor);
  assert.equal(last.status,'completed');
  assert.equal(last.latestAgentMessageID,last.messages.at(-1).id);
  assert.ok(last.latestAgentMessageID>firstID);
  const page=await api(path+'?limit=1');
  assert.equal(page.nextBefore,last.cursor);
  assert.equal((await api(path+'?after='+last.cursor)).requests.length,0);
});

test('unlinked requests omit workoutID and blank or fallback completions do not create unread replies',async t=>{
  const {store,agent,create,claim,get,api}=fixture(t);
  const row=create(agent,'advice',{recordIDs:['w']});
  store.finishExternal(reply(claim(row),''),agent);
  const empty=await get(row.id);
  noOwnerFields(empty);
  const another=create();
  store.finishExternal(reply(claim(another),' \t\n　'),agent);
  assert.equal((await get(another.id)).latestAgentMessageID,undefined);
  const page=await api(path+'?limit=1');
  assert.equal(page.hasMore,true);
  const previous=await api(path+'?limit=1&before='+page.nextBefore);
  assert.equal(previous.requests[0].id,row.id);
  noOwnerFields(previous.requests[0]);
});

test('read-only MCP gets no owner routing fields and cannot submit or decide proposals',async t=>{
  const {app,api,store,auth,create,get,agent}=fixture(t);
  const reader=store.createClient('read','agent',{access:'read',kinds:['workout']});
  const client=await connectMCP(app,auth(reader));
  const call=async(name:string,args:Record<string,unknown>)=>{
    const res=await client.callTool({name,arguments:args});
    assert(!res.isError,JSON.stringify(res.content));
    return res.structuredContent as any;
  };
  try{
    const row=create(reader);
    assert.throws(()=>create(reader,'proposal'),{code:'proposal_forbidden'});
    await api(path,undefined,403,reader);
    await api(path+'/'+row.id,undefined,403,agent);
    const claimed=await call('claim_request',{id:row.id,expectedRevision:row.revision,requestID:uid()});
    noOwnerFields(claimed.request);
    const taskID=claimed.task.id;
    noOwnerFields((await call('get_context',{taskID})).collaboration);
    assert(!(await client.listTools()).tools.some(x=>x.name==='propose_workout_change'));
    await call('finish_external_task',reply(taskID,'维持重量。'));
    const result=await get(row.id);
    assert.equal(result.latestAgentMessageID,result.messages.at(-1).id);
    noOwnerFields((await call('list_requests',{status:'all'})).requests[0]);
    const detail=await call('get_request',{id:row.id});
    noOwnerFields(detail);
    assert.equal(detail.context.workoutID,'w');
    await api('/v1/workout-proposals/unknown/resolve',{decision:'accept'},403,reader);
  }finally{await client.close();}
});

test('worker reply reaches owner, not worker summary, and revocation does not mint a new ID',async t=>{
  const {store,owner,requests,create,get}=fixture(t);
  const worker=store.createClient('Mac','worker');
  const row=create(worker),task=store.claim(worker)!;
  store.finish(task.id,task.leaseToken!,worker,'needs_input',JSON.stringify({summary:'',questions:['还有多久？']}),null);
  const before=await get(row.id);
  assert.equal(before.latestAgentMessageID,before.messages.at(-1).id);
  noOwnerFields(requests.detail(row.id,worker));
  noOwnerFields(requests.list(worker,{status:'all'}).requests[0]);
  store.revokeClient(worker.id,owner);
  const after=await get(row.id,before.cursor);
  assert.equal(after.status,'cancelled');
  assert.equal(after.latestAgentMessageID,before.latestAgentMessageID);
});

test('rebase, stale approval, acceptance and undo preserve the original proposal reply',async t=>{
  const {api,get,propose,workout,save,store,owner}=fixture(t);
  const {id,taskID,resolve}=propose();
  const before=await get(id),marker=before.latestAgentMessageID;
  assert.equal(before.status,'awaiting_approval');
  assert.equal(marker,before.messages.at(-1).id);
  workout.exercises[0].sets[1].completed=true;
  save(1);
  const newer=await get(id,before.cursor);
  assert.equal(newer.messages.at(-1).kind,'rebased');
  assert.equal(newer.latestAgentMessageID,marker);
  assert.equal(newer.proposal.baseVersion,2);
  await api(resolve,{expectedVersion:1,decision:'accept',requestID:uid()},409);
  await api(resolve,{expectedVersion:2,decision:'accept',requestID:uid()});
  const accepted=await get(id,newer.cursor);
  assert.equal(accepted.status,'completed');
  assert.equal(accepted.latestAgentMessageID,marker);
  store.undoTaskChanges(taskID,uid(),owner);
  const undone=await get(id,accepted.cursor);
  assert.equal(undone.messages.at(-1).kind,'undo');
  assert.equal(undone.latestAgentMessageID,marker);
  assert.deepEqual(store.getRecord('w').data,workout);
});

test('workout closure expires pending changes but keeps the reply and blocks late approval',async t=>{
  const {api,get,propose,workout,save}=fixture(t);
  const {id,resolve}=propose(),before=await get(id);
  workout.status='completed';save(1);
  const expired=await get(id,before.cursor);
  assert.equal(expired.status,'expired');
  assert.equal(expired.proposal,null);
  assert.equal(expired.latestAgentMessageID,before.latestAgentMessageID);
  await api(resolve,{expectedVersion:1,decision:'accept',requestID:uid()},409);
});

test('rejecting or requeuing a conflicting proposal is not a new answer',async t=>{
  const {api,get,propose,workout,save,claim,store,agent}=fixture(t);
  const rejected=propose(),original=await get(rejected.id);
  await api(rejected.resolve,{decision:'reject',requestID:uid()});
  const closed=await get(rejected.id,original.cursor);
  assert.equal(closed.latestAgentMessageID,original.latestAgentMessageID);
  assert.equal(closed.proposal,null);
  const conflict=propose(),sent=await get(conflict.id);
  workout.exercises[0].sets[2].weightKg=42;
  save(1);
  const queued=await get(conflict.id,sent.cursor);
  assert.equal(queued.status,'queued');
  assert.equal(queued.latestAgentMessageID,sent.latestAgentMessageID);
  assert.equal(queued.proposal,null);
  await api(conflict.resolve,{expectedVersion:2,decision:'accept',requestID:uid()},409);
  store.finishExternal(reply(claim(queued),'已更新，请保留本组。'),agent);
  const next=await get(conflict.id,queued.cursor);
  assert.ok(next.latestAgentMessageID>sent.latestAgentMessageID);
  assert.deepEqual(store.getRecord('w').data,workout);
});

test('undo after further progress fails without fabricating a new reply',async t=>{
  const {api,get,propose,workout,save,store,owner}=fixture(t);
  const {id,taskID,resolve}=propose(),before=await get(id);
  const {record}=await api(resolve,{expectedVersion:1,decision:'accept',requestID:uid()});
  workout.exercises=record.data.exercises;
  workout.exercises[0].sets[1].completed=true;
  save(2);
  assert.throws(()=>store.undoTaskChanges(taskID,uid(),owner),{code:'undo_conflict'});
  const after=await get(id);
  assert.equal(after.latestAgentMessageID,before.latestAgentMessageID);
  assert.equal(after.messages.at(-1).kind,'accept');
  assert.deepEqual(store.getRecord('w').data,workout);
});

test('another owner cannot approve a rebased proposal during a set or replay a timer from history',async t=>{
  const {api,get,propose,workout,save,store}=fixture(t);
  const second=store.createClient('second','owner');
  const {id,resolve}=propose();
  const set=workout.exercises[0].sets[1];
  set.setStartedAt=new Date().toISOString();
  save(1);
  const blocked=await api(resolve,{expectedVersion:2,decision:'accept',requestID:uid()},409,second);
  assert.match(JSON.stringify(blocked),/active_set|当前组/);
  assert.equal((await get(id)).status,'awaiting_approval');
  assert.equal(store.getRecord('w').version,2);
  const undo=()=>store.undoChanges([store.changes()[0].id],uid(),second);
  assert.throws(undo,{code:'active_set'});
  delete set.setStartedAt;
  save(2);
  assert.throws(undo,{code:'active_set'});
  await api(resolve,{expectedVersion:3,decision:'accept',requestID:uid()},200,second);
  assert.equal((await get(id)).status,'completed');
});

test('a running set is not editable, cannot be duplicated and does not prevent rejection',async t=>{
  const {api,propose,workout,save,store}=fixture(t);
  const {resolve}=propose();
  const sets=workout.exercises[0].sets;
  sets[1].setStartedAt=new Date().toISOString();
  save(1);
  const {adjustWorkout}=await import('../service/live-workout.js');
  assert.throws(()=>adjustWorkout(workout,{action:'trim',omit:[{exerciseID:'press',setIDs:['s1']}]},'缩短'),{code:'protected_set'});
  sets[2].setStartedAt=sets[1].setStartedAt;
  assert.equal(workoutSchema.safeParse(workout).success,false);
  delete sets[2].setStartedAt;
  sets[1].completed=true;
  assert.equal(workoutSchema.safeParse(workout).success,false);
  await api(resolve,{decision:'reject',requestID:uid()});
  assert.equal(store.getRecord('w').version,2);
});

test('standalone approval, agent save cannot bypass a started set; owner discard remains available',async t=>{
  const {store,agent,owner,workout,save}=fixture(t);
  const task=store.beginExternal({provider:'other',prompt:'下一组调整',requestID:uid()},agent);
  const ctx={actor:agent,taskID:task.id};
  workout.exercises[0].sets[1].setStartedAt=new Date().toISOString();
  save(1);
  const {workoutProgress}=await import('../service/agent-data.js');
  assert.ok(workoutProgress(store,'w').exercises[0].sets[1].setStartedAt);
  const edited=structuredClone(workout);
  delete edited.exercises[0].sets[1].setStartedAt;
  const p=store.createWorkoutProposal({recordID:'w',baseVersion:2,data:edited,summary:'调整训练',requestID:uid()},ctx);
  assert.throws(()=>store.resolveWorkoutProposal(p.id,{decision:'accept',expectedVersion:2,mergedData:edited},owner),{code:'active_set'});
  assert.throws(()=>store.saveRecord({id:'w',kind:'workout',expectedVersion:2,data:edited,requestID:uid()},ctx),{code:'active_set'});
  store.archiveRecord('w',2,uid(),{actor:owner});
  store.undoChanges([store.changes()[0].id],uid(),owner);
  assert.equal(store.getRecord('w').archived,false);
  assert.equal(workoutProgress(store,'w').exercises[0].sets[1].setStartedAt,undefined);
});

test('task and single-change undo cannot undo an approval after the next set started',async t=>{
  const {store,owner,propose,api}=fixture(t);
  const {resolve,taskID}=propose();
  const {record}=await api(resolve,{expectedVersion:1,decision:'accept',requestID:uid()});
  const changeID=store.changes(taskID)[0].id;
  record.data.exercises[0].sets[1].setStartedAt=new Date().toISOString();
  store.saveRecord({id:'w',kind:'workout',expectedVersion:2,data:record.data,requestID:uid()},{actor:owner});
  assert.throws(()=>store.undoTaskChanges(taskID,uid(),owner),{code:'undo_conflict'});
  assert.throws(()=>store.undoChanges([changeID],uid(),owner),{code:'undo_conflict'});
  assert.deepEqual(store.getRecord('w').data,record.data);
});
