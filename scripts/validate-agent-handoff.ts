// macOS only. Run from the project root. All records and both Agent identities are synthetic.
import {execFileSync,spawn} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
import {Store} from '../service/store.js';
import {createApp} from '../service/app.js';
import {connectMCP} from '../service/local-mcp-client.js';

const live=process.argv.includes('--live');
const resilience=live||process.argv.includes('--resilience');
const p6=resilience||process.argv.includes('--collaboration');
const root=mkdtempSync(join(tmpdir(),'boji-handoff-ui-'));
const store=new Store(root),app=createApp(store,{hooks:false});
let unavailable=resilience,blocked=0,workoutOffline=false,progressAtSubmission=-1;
if(resilience){
  app.addHook('onRequest',async(req,reply)=>{
    if(workoutOffline&&req.url.startsWith('/v1/'))return reply.code(503).send({error:'offline',message:'Test service unavailable'});
    if(unavailable&&req.method==='POST'&&req.url==='/v1/collaboration/requests'){
      blocked++;
      return reply.code(503).send({error:'offline',message:'Test service unavailable'});
    }
  });
  app.addHook('preHandler',async req=>{
    if(req.url==='/v1/collaboration/requests'&&(req.body as any)?.source==='workout_editor'){
      const w=store.getRecord('once').data as any;
      progressAtSubmission=w.exercises[0].sets.filter((s:any)=>s.completed).length;
    }
  });
  app.get('/fixture/offline',async()=>{workoutOffline=true;return {ok:true};});
  app.get('/fixture/reconnect',async()=>{unavailable=false;workoutOffline=false;return {ok:true};});
  app.get('/fixture/checked',async()=>({ok:progressAtSubmission===2}));
}
const phone=store.createClient('fixture','owner');
const writer=store.createClient('A','agent',{kinds:['workout','page']});
const reader=store.createClient('B','agent',{kinds:['workout','page'],access:'read'});
const codes=store.createPairing('iOS simulator','owner');
const simctl=(...args:string[])=>execFileSync('xcrun',['simctl',...args],{encoding:'utf8'}).trim();
let device='';
const a=await connectMCP(app,{authorization:'Bearer '+writer.token});
const b=await connectMCP(app,{authorization:'Bearer '+reader.token});
async function call(client:typeof a,name:string,args:Record<string,unknown>){
  const response=await client.callTool({name,arguments:args});
  assert.ok(!response.isError,JSON.stringify(response.content));
  return response.structuredContent as any;
}
try {
  const url=await app.listen({host:'127.0.0.1',port:0});
  const movement={name:'高位下拉',catalogID:'lat-pulldown',kind:'strength'};
  store.saveRecord({id:'program',kind:'page',requestID:'setup',expectedVersion:0,
    data:{title:'常规计划',category:'training_plan',active:true,body:'',linkedRecordIDs:[],trainingProgram:{schedule:'cycle',days:[
      {id:'pull',title:'拉日',rest:false,notes:'',template:{weekdays:[],exercises:[{...movement,setCount:4,targetReps:10,targetWeightKg:60}]}}
    ]}}},{actor:phone});
  const {task}=await call(a,'begin_external_task',{provider:'other',prompt:'只调整这次',requestID:'begin'});
  const data={title:'本次训练',status:'planned',planID:'program',planDayID:'pull',planVersion:1,notes:'',
    occurredAt:new Date().toISOString(),exercises:[{...movement,id:'lat',sourceExerciseIndex:0,targets:{weightKg:60,reps:10},
      sets:Array.from({length:4},(_,i)=>({id:'s'+i,completed:false}))}]};
  await call(a,'save_workout',{taskID:task.id,id:'once',expectedVersion:0,requestID:'once',data});
  data.exercises[0].sets.pop();
  if(!p6)await call(a,'propose_workout_change',{taskID:task.id,workoutID:'once',baseVersion:1,data,summary:'本次少一组',requestID:'reduce'});
  await call(a,'finish_external_task',{taskID:task.id,requestID:'finish',result:{schemaVersion:'1.0',
    referencedRecordIDs:['once'],evidence:[{recordID:'once',version:1}],questions:[],summary:'等待手机确认'}});
  device=simctl('create','Boji-Handoff-Validation',process.env.BOJI_TEST_DEVICE??'com.apple.CoreSimulator.SimDeviceType.iPhone-17',
    process.env.BOJI_TEST_RUNTIME??'com.apple.CoreSimulator.SimRuntime.iOS-27-0');
  console.log('Created temporary simulator',device);
  const child=spawn('xcodebuild',['-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+device,
    '-derivedDataPath',process.env.BOJI_TEST_BUILD??join(root,'Build'),'-parallel-testing-enabled','NO',
    '-only-testing:BojiUITests/BojiUITests/testAgentPhoneHandoff','test'],{
    env:{...process.env,TEST_RUNNER_BOJI_TEST_LIVE:live?'1':'0',TEST_RUNNER_BOJI_TEST_RESILIENCE:resilience?'1':'0',TEST_RUNNER_BOJI_TEST_COLLABORATION:p6?'1':'0',TEST_RUNNER_BOJI_TEST_URL:url,TEST_RUNNER_BOJI_TEST_CODE:codes.code},stdio:['ignore','pipe','pipe']});
  for(const stream of [child.stdout,child.stderr]) stream.on('data',chunk=>{
    for(const line of String(chunk).split('\n'))if(/error:|Test Case|\*\* TEST|skipped|failed|Waiting .* to exist/.test(line))
      console.log(line.replaceAll(codes.code,'[redacted]').slice(0,260));
  });
  let request='',firstRound='',busy=false,failed:unknown;
  const timer=p6?setInterval(async()=>{
    if(request||busy||failed)return;
    busy=true;
    try{
      const {requests}=await call(a,'list_requests',{});
      if(!requests.length)return;
      request=requests[0].id;
      const r=await call(a,'get_request',{id:request});
      assert.equal(r.source,'training_home');
      assert.equal(r.context.workoutID,'once');
      assert.equal(r.mode,'proposal');
      assert.equal((await call(b,'list_requests',{})).requests.length,0);
      const {task}=await call(a,'claim_request',{id:request,expectedRevision:r.revision,requestID:'receive'+r.revision});
      if(resilience&&!firstRound){
        firstRound=request; request='';
        await call(a,'finish_external_task',{taskID:task.id,requestID:'ask',result:{schemaVersion:'1.0',
          referencedRecordIDs:['once'],evidence:[{recordID:'once',version:1}],questions:['多少分钟？'],summary:'请补充时间'}});
        return;
      }
      if(resilience){
        assert.equal(firstRound,request);
        assert.equal(r.messages.at(-1).body,'30');
        assert.ok(blocked>0);
        assert.equal(store.collaboration.list(phone,{status:'all'}).requests.length,1);
        console.log('PASS: interrupted send → app relaunch → one request → follow-up to same recipient');
      }
      await call(a,'propose_workout_change',{taskID:task.id,workoutID:'once',baseVersion:1,data,summary:'本次少一组',requestID:'reduce'});
      await call(a,'finish_external_task',{taskID:task.id,requestID:'reply',result:{schemaVersion:'1.0',
        referencedRecordIDs:['once'],evidence:[{recordID:'once',version:1}],questions:[],summary:'已核对本次训练'}});
      console.log('PASS: iOS request → private MCP inbox → claim → pending proposal');
    }catch(error){failed=error;console.error(error);}finally{busy=false;}
  },500):undefined;
  const exit=await new Promise(resolve=>child.on('close',resolve));
  clearInterval(timer);
  if(failed)throw failed;
  assert.equal(exit,0);
  if(p6)assert.ok((await call(a,'get_request',{id:request})).messages.some((m:any)=>m.kind==='accept'));
  else assert.equal((await call(a,'get_context',{view:'training'})).snapshot.decisions[0]?.status,'accepted');
  if(live){
    assert.equal(progressAtSubmission,2);
    const items=store.collaboration.list(phone,{status:'all'}).requests;
    assert.equal(items.length,2);
    assert.equal(items.find(x=>x.source==='workout_editor')?.status,'expired');
    console.log('PASS: offline workout → send during rest → finish second set → synced progress precedes request → expired at finish');
  }
  store.revokeClient(writer.id,phone);
  const {snapshot}=await call(b,'get_context',{view:'review'});
  assert.equal(snapshot.latest?.id,'once');
  const ex=snapshot.latest.exercises[0];
  assert.deepEqual([ex.templateSets,ex.totalSets,ex.completed],[4,3,2]);
  assert.equal(store.getRecord('program').version,1);
  assert.equal(store.listRecords('workout').length,1);
  console.log('PASS: Agent A → iOS accepted 3/4 → completed 2 → A revoked → B read same ID, template v1 unchanged');
} finally {
  await a.close();await b.close();await app.close();
  if (device) {
    try {
      if(simctl('list','devices','booted').includes(device)) simctl('shutdown',device);
    } finally { simctl('delete',device); }
    assert.ok(!simctl('list','devices').includes(device));
    console.log('Removed temporary simulator',device);
  }
  rmSync(root,{recursive:true,force:true});
}
