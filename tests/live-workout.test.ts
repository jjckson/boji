import {test,type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {randomUUID as uid} from 'node:crypto';
import {Readable} from 'node:stream';
import {Store} from '../service/store.js';
import {createApp} from '../service/app.js';
import {workoutSchema} from '../service/schema.js';
import {adjustWorkout,budgetPlans,timeBudgetSchema} from '../service/live-workout.js';
import {connectMCP} from './mcp-client.js';
import {inbox} from '../scripts/inbox.js';

const base='/v1/collaboration/',requests=base+'requests',policy=base+'review-policy';
const deadline=(seconds=1200)=>new Date(Date.now()+seconds*1000).toISOString();
const budget=()=>({leaveAt:deadline(),setSeconds:90,restSeconds:180,switchSeconds:240});
function original(){
  return workoutSchema.parse({title:'拉日',status:'in_progress',occurredAt:deadline(0),notes:'PRIVATE_NOTE',
    exercises:['高位下拉','坐姿划船','弯举'].map((name,i)=>({
      id:['lat','row','curl'][i],catalogID:i===0?'lat-pulldown':undefined,name,kind:'strength',
      targets:{weightKg:60,reps:10},sets:Array.from({length:i===0?4:3},(_,j)=>i===0&&j<2?
        {id:'s'+j,completed:true,reps:10,weightKg:60,notes:'PRIVATE_SET'}:{id:'s'+j,completed:false})
    }))});
}
async function fixture(t:TestContext){
  const root=mkdtempSync(join(tmpdir(),'boji-live-'));
  const store=new Store(root),app=createApp(store,{hooks:{send:async()=>({status:200})}});
  const phone=store.createClient('phone','owner'),agent=store.createClient('coach','agent');
  const worker=store.createClient('mac','worker'),read=store.createClient('readonly','agent',{access:'read',kinds:['workout']});
  const auth=(who=phone)=>({authorization:'Bearer '+who.token});
  const clients=await Promise.all([agent,read].map(a=>connectMCP(app,auth(a))));
  t.after(async()=>{for(const client of clients)await client.close();await app.close();rmSync(root,{recursive:true,force:true});});
  async function api(url:string,payload?:object,status=200,who=phone){
    const response=await app.inject({method:!payload?'GET':url===policy?'PUT':'POST',url,headers:auth(who),payload});
    assert.equal(response.statusCode,status,response.body);return response.json();
  }
  const call=async(name:string,args:Record<string,unknown>,client=clients[0])=>{
    const res=await client.callTool({name,arguments:args});
    if(res.isError)throw new Error(JSON.parse((res.content as any)[0].text).error);
    return res.structuredContent as any;
  };
  const save=(w:ReturnType<typeof original>,version:number,id='w')=>store.saveRecord({id,kind:'workout',requestID:uid(),expectedVersion:version,data:w},{actor:phone});
  const w=original();save(w,0);
  const create=(who=agent,timeBudget:object|null=budget(),mode='proposal')=>api(requests,{requestID:uid(),prompt:'调整今天',mode,source:'workout_editor',
    assignedActorID:who.id,context:{workoutID:'w',exerciseID:'lat',setID:'s2',recordVersion:1,...(timeBudget?{timeBudget}:{})}});
  const claim=async(r:any,client=clients[0])=>(await call('claim_request',{id:r.id,expectedRevision:r.revision,requestID:uid()},client)).task.id;
  const resolve=(id:string,expectedVersion=1,status=200)=>api('/v1/workout-proposals/'+id+'/resolve',{expectedVersion,decision:'accept',requestID:uid()},status);
  const enable=(who=agent,mode='advice',status=200)=>api(policy,{expectedRevision:0,policy:{assignedActorID:who.id,mode,timeZone:'Asia/Taipei'}},status);
  return {store,app,api,auth,call,save,w,phone,agent,worker,read,clients,create,claim,resolve,enable};
}
const weight={action:'weight',exerciseID:'lat',weightKg:55};
function submit(request:string,taskID:string,adjustment:object=weight,finish=true){
  return {taskID,workoutID:'w',baseVersion:1,summary:'仅调整今天',requestID:uid(),data:{request,finish,adjustment}};
}

test('限时预览、CLI 摘要与原子交回、断线重试、手机确认全流程',async t=>{
  const {api,create,claim,call,resolve,store,w}=await fixture(t);
  const timeBudget=budget();
  const preview=await api(base+'preview',{workoutID:'w',baseVersion:1,timeBudget});
  assert.equal(preview.budget.candidates[0].remainingSets,4);
  assert.equal(preview.budget.candidates[0].seconds,960);
  assert.equal(preview.budget.candidates.length,2);
  const r=await create(undefined,timeBudget),taskID=await claim(r);
  const contract=await call('get_agent_contract',{});
  assert.equal(contract.workflow.liveWorkout.atomicFinish,true);
  const snap=await inbox(['inbox','brief',r.id],{},call);
  assert.equal(snap.taskID,taskID);
  assert(!JSON.stringify(snap).includes('PRIVATE'));
  assert.deepEqual(snap.budget.candidates,preview.budget.candidates);
  const args={workoutID:'w',taskID,baseVersion:1,requestID:uid(),summary:'优先下拉和划船',adjustment:snap.budget.candidates[0].adjustment};
  const send=(value:object)=>inbox(['inbox','respond',r.id],{stdin:true},call,Readable.from([JSON.stringify(value)]) as typeof process.stdin);
  const first=await send(args);assert.deepEqual(await send(args),first);
  await assert.rejects(send({...args,summary:'不同内容'}),/request_reused/);
  assert.equal((await api(requests+'/'+r.id)).status,'awaiting_approval');
  assert.equal(store.getRecord('w').version,1);
  const after=(await resolve(first.proposalID)).record.data;
  assert.deepEqual(after.exercises.map((e:any)=>[e.id,e.sets.length]),[['lat',4],['row',2]]);
  assert.deepEqual(after.exercises[0].sets,w.exercises[0].sets);
  assert.equal(store.getTask(taskID).status,'succeeded');
});

test('草稿、同号组、未知时长、剩余休息与不可行预算',()=>{
  const w=original();
  Object.assign(w.exercises[2].sets[2],{useTargetValues:false});
  const b=timeBudgetSchema.parse({...budget(),restUntil:deadline(1100)});
  assert.equal(budgetPlans(w,b).candidates[0].remainingSets,1);
  assert.throws(()=>adjustWorkout(w,{action:'trim',omit:[{exerciseID:'curl',setIDs:['s2']}]},''),{code:'protected_set'});
  w.exercises[2].kind='cardio';
  assert.equal(budgetPlans(w,b).estimateSeconds,null);
  assert.deepEqual(budgetPlans(w,b).candidates,[]);
  assert.deepEqual(budgetPlans(w,{...b,leaveAt:deadline(-1)}).candidates,[]);
  assert.deepEqual(budgetPlans(original(),{...b,restUntil:undefined,leaveAt:deadline(6000)}).candidates,[]);
});

test('验证截止时间，旧全量提案也不能绕过预算，过迟不能采纳',async t=>{
  const {api,w,create,claim,call,resolve,store}=await fixture(t);
  const r=await create(),id=await claim(r);
  const full={...submit(r.id,id),data:w};
  await assert.rejects(call('propose_workout_change',full),/budget_scope/);
  const one={action:'trim',omit:[{exerciseID:'row',setIDs:['s1']}]};
  await assert.rejects(call('propose_workout_change',submit(r.id,id,one)),/budget_exceeded/);
  await assert.rejects(call('propose_workout_change',submit(r.id,id)),/budget_scope/);
  assert.equal(store.getTask(id).status,'running');
  const {snapshot}=await call('get_context',{taskID:id,view:'live'});
  const {proposal}=await call('propose_workout_change',submit(r.id,id,snapshot.budget.candidates[0].adjustment));
  t.mock.timers.enable({apis:['Date'],now:Date.now()+600000});
  assert.equal((await resolve(proposal.id,1,409)).error,'budget_exceeded');
  assert.equal(store.getRecord('w').version,1);
  t.mock.timers.tick(700000);
  assert.equal((await api(requests+'/'+r.id)).status,'expired');
});

test('范围隔离、只读建议、无授权关联及取消',async t=>{
  const {create,claim,call,read,clients,api}=await fixture(t);
  const r=await create(read,null,'advice'),id=await claim(r,clients[1]);
  const input={taskID:id,view:'live'};
  assert.equal((await call('get_context',input,clients[1])).snapshot.mode,'advice');
  await assert.rejects(call('get_context',input),/task_not_found/);
  await assert.rejects(call('propose_workout_change',submit(r.id,id)),/request_not_found/);
  await api(base+'preview',{workoutID:'w',baseVersion:1,timeBudget:budget()},403,read);
  await api(requests+'/'+r.id+'/cancel',{expectedRevision:r.revision,requestID:uid()});
  await assert.rejects(call('get_context',input,clients[1]),/request_stopped/);
});

test('重读最新进度再改重量，草稿和已完成实绩保持不变',async t=>{
  const {w,create,claim,call,save,resolve}=await fixture(t);
  const r=await create(undefined,null),id=await claim(r);
  const input=submit(r.id,id);
  Object.assign(w.exercises[0].sets[2],{weightKg:58});save(w,1);
  await assert.rejects(call('propose_workout_change',input),/version_conflict/);
  const result=await call('propose_workout_change',{...input,baseVersion:2});
  assert.equal(result.proposal.data,null);
  assert(!JSON.stringify(result).includes('PRIVATE'));
  const lat=(await resolve(result.proposal.id,2)).record.data.exercises[0];
  assert.equal(lat.targets.weightKg,55);
  assert.equal(lat.sets[2].weightKg,58);
  assert.equal(lat.sets[3].useTargetValues,true);
  assert.equal(lat.sets[1].weightKg,60);
});

test('换器械只替换空白组，不继承旧重量',async t=>{
  const {w,create,claim,call,save,resolve}=await fixture(t);
  const r=await create(undefined,null),id=await claim(r);
  w.exercises[0].sets[2].weightKg=50;save(w,1);
  const swap=(catalogID:string)=>call('propose_workout_change',{...submit(r.id,id,{action:'swap',exerciseID:'lat',catalogID}),baseVersion:2});
  await assert.rejects(swap('machine-chest-press'),/incompatible_exercise/);
  const {proposal}=await swap('assisted-pull-up');
  const [lat,next]=(await resolve(proposal.id,2)).record.data.exercises;
  assert.equal(lat.sets.length,3);assert.equal(lat.sets[2].weightKg,50);
  assert.equal(next.targets.weightKg,undefined);assert.equal(next.sets.length,1);
});

test('Worker 只能凭当前租约读取与暂存，完成仍由 Worker 交回',async t=>{
  const {store,create,app,auth,worker,call,api}=await fixture(t);
  const r=await create(worker,null);
  const task=store.claim(worker)!;
  const connect=(lease:string)=>connectMCP(app,{...auth(worker),'x-boji-task-id':task.id,'x-boji-lease':lease});
  const wrong=await connect('wrong'),ok=await connect(task.leaseToken!);
  try{
    await assert.rejects(call('get_context',{view:'live'},wrong),/lease_invalid/);
    await call('get_context',{view:'live'},ok);
    await assert.rejects(call('propose_workout_change',submit(r.id,task.id),ok),/task_scope/);
    const compact={workoutID:'w',baseVersion:1,summary:'仅调整今天',requestID:uid(),data:{adjustment:weight}};
    await assert.rejects(call('propose_workout_change',compact,wrong),/lease_invalid/);
    await assert.rejects(call('propose_workout_change',{...compact,taskID:uid()},ok),/task_scope/);
    await assert.rejects(call('propose_workout_change',submit(uid(),task.id,weight,false),ok),/request_not_found/);
    await assert.rejects(call('propose_workout_change',compact));
    const receipt=await call('propose_workout_change',compact,ok);
    assert.deepEqual(await call('propose_workout_change',compact,ok),receipt);
    assert.equal(receipt.proposal.taskID,task.id);
    assert.equal((await api(requests+'/'+r.id)).status,'running');
    store.finish(task.id,task.leaseToken!,worker,'succeeded',JSON.stringify({summary:'调整',questions:[]}),null);
    assert.equal((await api(requests+'/'+r.id)).status,'awaiting_approval');
  }finally{await wrong.close();await ok.close();}
});

test('已提交的调整只追问是否确认时应出示采纳卡，不能替用户决定',async t=>{
  const {store,create,app,auth,worker,call,api,resolve}=await fixture(t);
  const r=await create(worker,null);
  const task=store.claim(worker)!;
  const client=await connectMCP(app,{...auth(worker),'x-boji-task-id':task.id,'x-boji-lease':task.leaseToken!});
  try{
    await call('propose_workout_change',submit(r.id,task.id,weight,false),client);
    const result={summary:'已提交提案，等待确认。',questions:['是否确认将剩余组目标重量调整为55 kg？']};
    store.finish(task.id,task.leaseToken!,worker,'needs_input',JSON.stringify(result),null);
    const item=await api(requests+'/'+r.id);
    assert.equal(item.status,'awaiting_approval');
    assert.equal(store.getTask(task.id).status,'succeeded');
    assert.deepEqual(JSON.parse(store.getTask(task.id).result!).questions,[]);
    assert.equal(item.proposal.data.exercises[0].targets.weightKg,55);
    assert.equal(store.getRecord('w').version,1);
    const after=(await resolve(item.proposal.id)).record.data;
    assert.equal(after.exercises[0].targets.weightKg,55);
    assert.equal(after.exercises[0].sets[0].weightKg,60);
  }finally{await client.close();}
});

test('外部 Agent 暂存后重复询问采纳，重试只产生一个待确认回复',async t=>{
  const {store,create,api,claim,call}=await fixture(t);
  const row=await create(undefined,null),taskID=await claim(row);
  const {proposal}=await call('propose_workout_change',submit(row.id,taskID,weight,false));
  const payload={taskID,requestID:uid(),result:{schemaVersion:'1.0',summary:'本次剩余组调整为 55 kg',
    questions:['是否采纳本次调整？'],evidence:[{recordID:'w',version:1}],referencedRecordIDs:['w']}};
  const first=await call('finish_external_task',payload);
  assert.equal(first.task.status,'succeeded');
  assert.deepEqual(await call('finish_external_task',payload),first);
  const detail=await api(requests+'/'+row.id);
  assert.equal(detail.status,'awaiting_approval');
  assert.equal(detail.proposal.id,proposal.id);
  assert.equal(detail.messages.filter((m:{kind:string})=>m.kind==='awaiting_approval').length,1);
  assert.equal(store.getRecord('w').version,1);
});

test('不把缺少信息、重量不一致或缺少提案的追问变成确认卡',async t=>{
  for(const questions of [['器械每档多少公斤？'],['是否确认将剩余组目标重量调整为50 kg？'],
      ['是否采纳本次调整？','你还有多久？'],['是否采纳本次调整？']]){
    const {store,create,api,claim,call}=await fixture(t);
    const row=await create(undefined,null),taskID=await claim(row);
    if(questions[0]!=='是否采纳本次调整？'||questions.length>1)
      await call('propose_workout_change',submit(row.id,taskID,weight,false));
    await call('finish_external_task',{taskID,requestID:uid(),result:{schemaVersion:'1.0',summary:'需要确认',questions,evidence:[],referencedRecordIDs:[]}});
    const detail=await api(requests+'/'+row.id);
    assert.equal(detail.status,'needs_input');
    assert.ok(!detail.proposal);
    assert.equal(store.getRecord('w').version,1);
  }
});

test('自动复盘默认关闭、显式启用、一次派发、取消在途任务',async t=>{
  const {w,save,api,enable,worker,store,read}=await fixture(t);
  const done={...w,status:'completed' as const};
  save(done,0,'old');
  assert.equal((await api(policy)).policy,null);
  await enable(read,'proposal',403);
  await enable(worker);
  await api(policy,{expectedRevision:0,policy:null},409);
  save(done,1);save({...done,notes:'补充'},2);
  const list=(await api(requests)).requests;
  assert.equal(list.length,1);assert.equal(list[0].source,'review');
  assert.equal(list[0].mode,'advice');
  const task=store.claim(worker)!;assert.deepEqual(task.contextIDs,['w']);
  await api(policy,{expectedRevision:1,policy:null});
  assert.equal(store.getTask(task.id).status,'cancelled');
  save(done,0,'new');assert.equal(store.claim(worker),null);
});

test('复盘过滤无实绩、历史补录和暂停期间的保存，禁止重复配置',async t=>{
  const {w,save,api,enable,store}=await fixture(t);
  await enable();
  await api('/v1/agent/webhooks',{url:'https://example.org/test',name:'follow',kinds:['followup']},409);
  const done={...w,status:'completed' as const};
  save({...done,occurredAt:deadline(-200000)},0,'older');
  save({...done,exercises:[]},0,'empty');
  store.setSetting('agentPaused','true');save(done,1);store.setSetting('agentPaused','false');
  assert.equal((await api(requests)).requests.length,0);
});

test('练中协作优先于复盘，训练重新打开使复盘失效，撤销授权停止后续派发',async t=>{
  const {store,api,enable,worker,create,save,w,phone}=await fixture(t);
  await enable(worker);
  save({...w,status:'completed'},0,'closed');
  const live=await create(worker);
  const first=store.claim(worker)!;
  assert.equal(first.contextIDs[0],'w');
  await api(requests+'/'+live.id+'/cancel',{requestID:uid(),expectedRevision:1});
  const review=store.claim(worker)!;
  assert.deepEqual(review.contextIDs,['closed']);
  save(w,1,'closed');
  assert.equal(store.getTask(review.id).status,'cancelled');
  store.revokeClient(worker.id,phone);
  assert.equal((await api(policy)).policy,null);
  save({...w,status:'completed'},1);
  assert.equal((await api(requests+'?status=queued')).requests.length,0);
});

test('待采纳时新录组不可被旧方案删除，时间不足的建议在结束时关闭',async t=>{
  const {api,claim,call,create,save,w,resolve}=await fixture(t);
  const r=await create(),id=await claim(r);
  const advice=await create(undefined,budget(),'advice');
  const {snapshot}=await call('get_context',{view:'live',taskID:id});
  const {proposal}=await call('propose_workout_change',submit(r.id,id,snapshot.budget.candidates[0].adjustment));
  Object.assign(w.exercises[2].sets[0],{weightKg:10});save(w,1);
  assert.equal((await api(requests+'/'+r.id)).status,'queued');
  await resolve(proposal.id,2,409);
  save({...w,status:'completed'},2);
  assert.equal((await api(requests+'/'+advice.id)).status,'expired');
  assert.equal((await api(requests+'/'+r.id)).status,'expired');
});

test('自动复盘异常不能阻断用户保存训练，设置不向 Agent 开放',async t=>{
  const {api,agent,enable,save,w,store}=await fixture(t);
  await api(policy,undefined,403,agent);
  await enable();
  store.db.prepare("UPDATE clients SET expires_at=? WHERE id=?").run(deadline(-10),agent.id);
  const saved=save({...w,status:'completed'},1);
  assert.equal(saved.version,2);
  assert.equal((await api(policy)).lastError.code,'recipient_unavailable');
  assert.equal((await api(requests)).requests.length,0);
});

test('自动复盘可提议新建下一次单次训练，确认之前没有新训练记录',async t=>{
  const {api,call,claim,enable,save,w,store,resolve}=await fixture(t);
  await enable(undefined,'proposal');save({...w,status:'completed'},1);
  const [review]=(await api(requests)).requests;
  const taskID=await claim(review);
  const next={...w,status:'planned',occurredAt:deadline(86400),exercises:[w.exercises[1]]};
  const {proposal}=await call('propose_workout_change',{taskID,requestID:uid(),workoutID:'next',baseVersion:0,data:next,summary:'下次练划船'});
  await call('finish_external_task',{taskID,requestID:uid(),result:{schemaVersion:'1.0',summary:'复盘',questions:[],referencedRecordIDs:['w'],evidence:[{recordID:'w',version:2}]}});
  assert.throws(()=>store.getRecord('next'));
  await resolve(proposal.id,0);
  assert.equal((store.getRecord('next').data as any).status,'planned');
  assert.equal(store.getRecord('w').version,2);
});

test('精简提交在交回失败时整笔回滚，重试只产生一条待确认提案',async t=>{
  const {create,claim,call,store}=await fixture(t);
  const r=await create(undefined,null),id=await claim(r),input=submit(r.id,id);
  const fail=t.mock.method(store,'finishExternal',()=>{throw new Error('Injected failure');});
  await assert.rejects(call('propose_workout_change',input),/invalid_request/);
  const count=()=>store.db.prepare('SELECT COUNT(*) n FROM workout_proposals').get()!.n;
  assert.equal(count(),0);assert.equal(store.getTask(id).status,'running');
  fail.mock.restore();
  await call('propose_workout_change',input);
  await call('propose_workout_change',input);
  assert.equal(count(),1);
});

test('100 种剩余时间及优先级组合的候选均能执行且保护历史和草稿',()=>{
  const at=Date.parse('2026-12-16T00:00:00Z');
  let checked=0;
  for(let i=0;i<100;i++){
    const w=original();
    if(i%3===0)w.exercises[2].sets[1].reps=3;
    if(i%4===0)w.exercises[1].sets[0].skipped=true;
    const budget=timeBudgetSchema.parse({leaveAt:new Date(at+(i+1)*18000).toISOString(),setSeconds:40+i,
      restSeconds:90+i,switchSeconds:150,priorityExerciseIDs:i%2?['row']:['lat']});
    const plans=budgetPlans(w,budget,at);
    for(const candidate of plans.candidates){
      const adjusted=adjustWorkout(w,candidate.adjustment,'');
      assert(candidate.seconds<=plans.availableSeconds);
      assert.equal(budgetPlans(adjusted,budget,at).estimateSeconds,candidate.seconds);
      for(const ex of w.exercises)for(const s of ex.sets.filter(x=>x.completed||x.skipped||x.reps!=null)){
        assert.deepEqual(adjusted.exercises.find(e=>e.id===ex.id)?.sets.find(a=>a.id===s.id),s);
      }
      checked++;
    }
  }
  assert(checked>100);
});
