// macOS only. Run from the project root. All records and both Agent identities are synthetic.
import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import {execFileSync,spawn} from 'node:child_process';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import assert from 'node:assert/strict';
import {Store} from '../service/store.js';
import {AccountHub,createHostedApp} from '../service/hub.js';
import {createApp} from '../service/app.js';
import {connectMCP} from '../service/local-mcp-client.js';

await acquireIOS();

const live=process.argv.includes('--live');
const workoutHelp=process.argv.includes('--workout-help');
const composer=process.argv.includes('--composer');
const resilience=live||process.argv.includes('--resilience');
const p6=resilience||process.argv.includes('--collaboration');
const root=mkdtempSync(join(tmpdir(),'boji-handoff-ui-'));
let pickup=false,answerReady=false;
// Pairing alone cannot sync a workout. Use a real session from a disposable
// local account and capture the verification code in memory.
async function workoutAccount(){
  const hub=new AccountHub(root);
  let code='';
  const server=createHostedApp(hub,{requireHumanVerification:false,emailSender:{async send(_email,value){code=value;}}});
  server.addHook('onRequest',async req=>{
    if(req.url==='/health?fixture=pickup')pickup=true;
    if(req.url==='/health?fixture=answer')answerReady=true;
  });
  const challenge=await server.inject({method:'POST',url:'/v1/accounts/email/start',payload:{email:'workout@example.test'}});
  assert.equal(challenge.statusCode,200);
  const login=await server.inject({method:'POST',url:'/v1/accounts/email/verify',payload:{challengeID:challenge.json().challengeID,code}});
  assert.equal(login.statusCode,200);
  const tenant=hub.tenant(login.json().accountID);
  return {server,tenant,session:login.body};
}
const fixture=workoutHelp?await workoutAccount():undefined;
const store=fixture?.tenant.store??new Store(root),app=fixture?.server??createApp(store,{hooks:false});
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
let heartbeats: NodeJS.Timeout | undefined;
if(workoutHelp){
  const online=store.createClient('Mac A','worker'),signedOut=store.createClient('Mac B','worker');
  store.createClient('Mac C','worker');
  const beat=()=>{store.heartbeat(online,true);store.heartbeat(signedOut,false);};
  beat();heartbeats=setInterval(beat,5000);
}
const codes=store.createPairing('iOS simulator','owner');
const simctl=(...args:string[])=>execFileSync('xcrun',['simctl',...args],{encoding:'utf8'}).trim();
let device='';
const a=await connectMCP(fixture?.tenant.app??app,{authorization:'Bearer '+writer.token});
const b=await connectMCP(fixture?.tenant.app??app,{authorization:'Bearer '+reader.token});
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
  if(!p6&&!workoutHelp&&!composer)await call(a,'propose_workout_change',{taskID:task.id,workoutID:'once',baseVersion:1,data,summary:'本次少一组',requestID:'reduce'});
  await call(a,'finish_external_task',{taskID:task.id,requestID:'finish',result:{schemaVersion:'1.0',
    referencedRecordIDs:['once'],evidence:[{recordID:'once',version:1}],questions:[],summary:'等待手机确认'}});
  device=simctl('create','Boji-Handoff-Validation',process.env.BOJI_TEST_DEVICE??'com.apple.CoreSimulator.SimDeviceType.iPhone-17',
    process.env.BOJI_TEST_RUNTIME??'com.apple.CoreSimulator.SimRuntime.iOS-27-0');
  console.log('Created temporary simulator',device);
  readySimulator(device);
  const child=spawn('xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+device,
    '-derivedDataPath',process.env.BOJI_TEST_BUILD??join(root,'Build'),
    '-only-testing:BojiUITests/BojiUITests/'+(composer?'testAgentKeyboard':workoutHelp?'testWorkoutHelp':'testAgentPhoneHandoff'),'test'],{
    env:{...process.env,TEST_RUNNER_BOJI_TEST_SESSION:fixture?.session,TEST_RUNNER_BOJI_TEST_LIVE:live?'1':'0',TEST_RUNNER_BOJI_TEST_RESILIENCE:resilience?'1':'0',TEST_RUNNER_BOJI_TEST_COLLABORATION:p6?'1':'0',TEST_RUNNER_BOJI_TEST_URL:url,TEST_RUNNER_BOJI_TEST_CODE:codes.code},stdio:['ignore','pipe','pipe']});
  for(const stream of [child.stdout,child.stderr]) stream.on('data',chunk=>{
    for(const line of String(chunk).split('\n'))if(/error:|Test Case|\*\* TEST|skipped|failed|Waiting .* to exist/.test(line))
      console.log(line.replaceAll(codes.code,'[redacted]').slice(0,260));
  });
  let request='',firstRound='',busy=false,failed:unknown;
  let active:{taskID:string,version:number,workout:any}|undefined;
  let proposed=false,advised=false,adviceID='',round=0;
  const timer=workoutHelp?setInterval(async()=>{
    if(!pickup||busy||failed||advised)return;
    busy=true;
    try{
      if(!active){
        const row=(await call(a,'list_requests',{})).requests[0];
        if(!row)return;
        const r=await call(a,'get_request',{id:row.id});
        assert.equal(r.context.workoutID,'once');
        assert.equal(r.context.exerciseID,'lat');
        assert.equal(r.context.setID,'s0','The quoted completed set must survive automatic advance');
        assert.equal(r.source,'workout_editor');
        assert.equal(r.mode,'proposal');
        assert.match(r.messages[0].body,/太重.*调低/);
        assert.equal((await call(b,'list_requests',{})).requests.length,0);
        request=r.id;
        const {task}=await call(a,'claim_request',{id:r.id,expectedRevision:r.revision,requestID:'pickup'});
        const w=await call(a,'get_record',{id:'once'});
        assert.equal(w.data.exercises[0].sets.filter((s:any)=>s.completed).length,1);
        active={taskID:task.id,version:w.version,workout:w.data};
        return;
      }
      if(!proposed){
        const current=store.getRecord('once').data as typeof data;
        if(current.exercises[0].sets.filter(s=>s.completed).length!==2)return;
        const {taskID,version,workout}=active;
        workout.exercises[0].targets.weightKg=55;
        const {proposal}=await call(a,'propose_workout_change',{taskID,workoutID:'once',baseVersion:version,
          data:workout,summary:'剩余 3 组调到 55 kg。',requestID:'weight'});
        assert.equal(proposal.data.exercises[0].sets.filter((s:any)=>s.completed).length,2);
        await call(a,'finish_external_task',{taskID,requestID:'proposed',result:{schemaVersion:'1.0',
          referencedRecordIDs:['once'],evidence:[{recordID:'once',version}],questions:[],summary:'请核对本次剩余组的目标重量。'}});
        proposed=true;
        console.log('PASS: paused question → pickup → second set during processing → proposal preserved both sets');
        return;
      }
      if(!answerReady)return;
      const row=(await call(b,'list_requests',{})).requests[0];
      if(!row)return;
      const r=await call(b,'get_request',{id:row.id});
      assert.equal(r.mode,'advice');
      assert.equal(r.messages[0].body,'Next?');
      assert.equal(r.context.workoutID,'once');
      if(!round)adviceID=r.id;
      assert.equal(r.id,adviceID);
      assert.equal(r.messages.at(-1).body,['Next?','Weight?','5 kg'][round]);
      const {task}=await call(b,'claim_request',{id:r.id,expectedRevision:r.revision,requestID:'read-only-'+round});
      await call(b,'finish_external_task',{taskID:task.id,requestID:'advised-'+round,result:{schemaVersion:'1.0',
        referencedRecordIDs:['once'],evidence:[],questions:round===1?['这台器械每档能调多少？']:[],
        summary:['本次还剩两组高位下拉。','请确认器械的重量间隔。','收到，每档 5 kg。本次目标仍为 55 kg。'][round]}});
      advised=++round===3;
    }catch(error){failed=error;console.error(error);}finally{busy=false;}
  },350):p6?setInterval(async()=>{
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
  if(composer){
    const rows=store.collaboration.list(phone,{status:'all'}).requests;
    assert.equal(rows.length,1);
    assert.equal(rows[0].assignedActorID,writer.id);
    assert.equal(rows[0].status,'queued');
    assert.equal(rows[0].source,'agent');
    console.log('PASS: typing, keyboard dismissal, draft persistence, one visible receipt in the chosen inbox');
  } else {
  if(workoutHelp){
    assert.ok(proposed&&advised);
    assert.equal(store.collaboration.list(phone,{status:'all'}).requests.length,2);
    console.log('PASS: ordinary reply → follow-up → clarification → final answer in the same read-only request');
  }
  if(p6||workoutHelp)assert.ok((await call(a,'get_request',{id:request})).messages.some((m:any)=>m.kind==='accept'));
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
  assert.deepEqual([ex.templateSets,ex.totalSets,ex.completed],[4,workoutHelp?4:3,2]);
  if(workoutHelp){
    assert.equal(ex.targets.weightKg,55);
    assert.deepEqual(ex.actual.map((s:any)=>s.weightKg),[60,60]);
  }
  assert.equal(store.getRecord('program').version,1);
  assert.equal(store.listRecords('workout').length,1);
  console.log('PASS: Agent A → iOS accepted → completed 2 → A revoked → B read same ID, template v1 unchanged');
  }
} finally {
  clearInterval(heartbeats);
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
