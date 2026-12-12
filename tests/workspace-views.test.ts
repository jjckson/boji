import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { createDemoServer } from '../service/demo-server.js';
import { connectMCP } from './mcp-client.js';
import { readView } from '../service/context-views.js';
import { taskContext } from '../service/agent-data.js';
import { exerciseHistory, personalRecords, trainingVolume } from '../service/analytics.js';

async function call(client:Client,name:string,args:Record<string,unknown>={}) {
  const result=await client.callTool({name,arguments:args});
  assert.ok(!result.isError,JSON.stringify(result.content));
  return result.structuredContent as any;
}

test('Agent A via HTTP proposes, phone accepts and logs two sets, scoped Agent B via stdio takes over',async()=>{
  const root=mkdtempSync(join(tmpdir(),'boji-handoff-'));
  const store=new Store(root),app=createApp(store,{hooks:false});
  const phone=store.createClient('phone','owner'),a=store.createClient('A','agent');
  const b=store.createClient('B','agent',{access:'read',kinds:['workout','page']});
  const writer=await connectMCP(app,{authorization:'Bearer '+a.token});
  const reader=new Client({name:'handoff-reader',version:'1'});
  try {
    const baseURL=await app.listen({host:'127.0.0.1',port:0});
    const config=join(root,'bridge.json');
    writeFileSync(config,JSON.stringify({...b,baseURL}),{mode:0o600});
    await reader.connect(new StdioClientTransport({command:process.execPath,
      args:['--import','tsx','scripts/mcp-bridge.ts'],env:{BOJI_DESKTOP_CONFIG:config},stderr:'pipe'}));
    const owner={actor:phone};
    const template={name:'高位下拉',catalogID:'lat-pulldown',kind:'strength',setCount:4,targetReps:10,targetWeightKg:60};
    const plan={title:'常规',category:'training_plan',body:'',active:true,linkedRecordIDs:[],trainingProgram:{schedule:'cycle',
      days:[{id:'upper',title:'拉',rest:false,notes:'',template:{weekdays:[],exercises:[template]}}]}};
    store.saveRecord({id:'program',kind:'page',expectedVersion:0,requestID:randomUUID(),data:plan},owner);
    const draft={title:'上肢',notes:'',status:'planned',occurredAt:new Date().toISOString(),planID:'program',planDayID:'upper',planVersion:1,
      exercises:[{id:'lat',catalogID:'lat-pulldown',name:'高位下拉',kind:'strength',sourceExerciseIndex:0,targets:{reps:10,weightKg:60},
        sets:Array.from({length:4},(_,i)=>({id:'s'+i,completed:false}))}]};
    const {task}=await call(writer,'begin_external_task',{provider:'codex',prompt:'PRIVATE_TASK',requestID:randomUUID()});
    const saved=await call(writer,'save_workout',{taskID:task.id,id:'once',data:draft,expectedVersion:0,requestID:randomUUID()});
    assert.notEqual(saved.delivery.phoneState,'phone_saved');
    const three=structuredClone(draft);
    three.notes='只减本次'; three.exercises[0].sets.pop();
    const args={taskID:task.id,workoutID:'once',baseVersion:1,data:three,summary:'PRIVATE_PROPOSAL',requestID:randomUUID()};
    const {proposal}=await call(writer,'propose_workout_change',args);
    assert.equal((await call(writer,'propose_workout_change',args)).proposal.id,proposal.id);
    assert.equal((await call(writer,'get_context',{view:'pending'})).snapshot.pending[0].id,proposal.id);
    assert.deepEqual((await call(reader,'get_context',{view:'pending'})).snapshot.pending,[]);
    assert.equal((await call(reader,'get_context',{view:'next'})).snapshot.next.exercises[0].totalSets,4);
    const headers={authorization:'Bearer '+phone.token};
    const accept={decision:'accept',expectedVersion:1,requestID:randomUUID()};
    for(let i=0;i<2;i++) {
      const res=await app.inject({method:'POST',url:'/v1/workout-proposals/'+proposal.id+'/resolve',headers,payload:accept});
      assert.equal(res.statusCode,200,res.body);
      assert.equal(res.json().record.version,2);
    }
    const snapshot=(await call(writer,'get_context',{view:'training'})).snapshot;
    assert.equal(snapshot.decisions[0].status,'accepted');
    assert.equal(snapshot.next.exercises[0].totalSets,3);
    assert.equal(snapshot.next.exercises[0].templateSets,4);
    await call(writer,'finish_external_task',{taskID:task.id,requestID:randomUUID(),result:{
      schemaVersion:'1.0',summary:'PRIVATE_TASK',questions:[],referencedRecordIDs:['once'],evidence:[{recordID:'once',version:2}]}});
    store.revokeClient(a.id,phone);
    const actual={...three,status:'completed',exercises:three.exercises.map(ex=>({...ex,
      sets:ex.sets.map((s,i)=>i===2 ? {...s,skipped:true} : {...s,completed:true,reps:10,weightKg:60})}))};
    const res=await app.inject({method:'POST',url:'/v1/records',headers,payload:{
      id:'once',kind:'workout',data:actual,expectedVersion:2,requestID:randomUUID()}});
    assert.equal(res.statusCode,200,res.body);
    const result=await call(reader,'get_context',{view:'review'});
    assert.ok(!JSON.stringify(result).includes('PRIVATE_'));
    assert.equal(result.snapshot.latest.id,'once');
    assert.equal(result.snapshot.latest.notes,'只减本次');
    const ex=result.snapshot.latest.exercises[0];
    assert.deepEqual([ex.templateSets,ex.totalSets,ex.completed,ex.skipped],[4,3,2,1]);
    assert.equal(store.getRecord('program').version,1);
    assert.equal((await call(reader,'get_context',{view:'next'})).snapshot.next,null);
    assert.equal((await reader.callTool({name:'get_context',arguments:{view:'nutrition'}})).isError,true);
    const {workflow}=await call(reader,'get_agent_contract');
    assert.ok(workflow.views.includes('review'));
    assert.ok(!workflow.views.includes('nutrition'));
    assert.equal(workflow.replacement,undefined);
    assert.doesNotMatch(reader.getInstructions() ?? '',/propose_workout_change|get_phone_delivery|read_conversation|replace_workout_exercise/);
    assert.doesNotMatch(writer.getInstructions() ?? '',/私人力量教练/);
    const tools=(await reader.listTools()).tools;
    assert.ok(!tools.some(t=>t.name==='save_workout'||t.name==='propose_workout_change'));
    assert.equal((await app.inject({url:'/v1/status',headers:{authorization:'Bearer '+a.token}})).statusCode,401);
  } finally { await reader.close(); await writer.close(); await app.close(); rmSync(root,{recursive:true,force:true}); }
});

test('backfills, assisted load, local dates and unknown nutrition preserve their meaning',()=>{
  const root=mkdtempSync(join(tmpdir(),'boji-views-')),store=new Store(root);
  try {
    const actor=store.createClient('phone','owner');
    const now=new Date('2026-12-08T17:00:00Z'),timeZone='Asia/Taipei',options={now,timeZone};
    const exercise={id:'ex',name:'辅助引体向上',kind:'strength',catalogID:'assisted-pull-up',
      sets:[{id:'s',reps:8,weightKg:40,completed:true}]};
    store.saveRecord({kind:'workout',id:'w',requestID:'save',expectedVersion:0,
      data:{title:'拉',occurredAt:now.toISOString(),status:'completed',notes:'',exercises:[exercise]}},{actor});
    const records=store.listRecords('workout');
    const [entry]=exerciseHistory(records,{name:'助力引体'},{},options).sessions;
    assert.deepEqual([entry.completedSets,entry.volumeKg,entry.estimated1RMKg,entry.bestSet],[1,0,null,null]);
    const [pr]=personalRecords(records,{},options);
    assert.deepEqual([pr.heaviest,pr.bestSetVolume,pr.bestEstimated1RM],[null,null,null]);
    assert.equal(trainingVolume(records,1,options)[0].volumeKg,0);
    const meal={title:'晚餐',status:'eaten',foods:[{id:'f',name:'米饭',quantity:'一碗'}],notes:'',attachmentIDs:[]};
    for(let i=0;i<9;i++)store.saveRecord({kind:'meal',id:'m'+i,requestID:'m'+i,expectedVersion:0,
      data:{...meal,occurredAt:'2026-10-05T11:00:00Z'}},{actor});
    assert.equal(taskContext(store,null).recentRecords[0].id,'w');
    store.saveRecord({kind:'meal',id:'recent',requestID:'recent',expectedVersion:0,data:{...meal,occurredAt:'2026-12-08T16:30:00Z'}},{actor});
    const meals=readView(store,actor,'nutrition',timeZone,now) as any;
    assert.equal(meals.today,'2026-12-09');
    assert.equal(meals.meals.length,1);
    assert.deepEqual(meals.totals.caloriesKcal,{knownSubtotal:null,unknownFoods:1,estimates:0});
    assert.equal((readView(store,actor,'today','America/New_York',new Date('2026-12-09T14:00Z')) as any).total,0);
  } finally {store.close();rmSync(root,{recursive:true,force:true});}
});

test('Demo contract and CLI read the same scheduled record, history by name resolves canonical catalog ID',async()=>{
  const demo=createDemoServer();
  const client=await connectMCP(demo.app,{});
  try {
    const contract=await call(client,'get_agent_contract');
    assert.equal(contract.workflow.external,undefined);
    assert.ok(!client.getInstructions()?.includes('begin_external_task'));
    const next=(await call(client,'get_context',{view:'next'})).snapshot.next;
    const output=JSON.parse(execFileSync(process.execPath,['--import','tsx','scripts/boji.ts','workout','next','--demo','--json'],{encoding:'utf8'}));
    assert.equal(output.demo,true);
    assert.equal(output.snapshot.next.id,next.id);
    assert.equal(output.snapshot.next.exercises[0].totalSets,3);
    for(const name of ['深蹲','杠铃深蹲','barbell-squat']) {
      assert.equal((await call(client,'get_exercise_history',{name})).total,4);
    }
  } finally {await client.close();await demo.close();}
});
