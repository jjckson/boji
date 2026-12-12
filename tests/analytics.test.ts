import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { exerciseHistory, personalRecords, trainingVolume, roundTenth } from '../service/analytics.js';
import type { WorkspaceRecord } from '../service/schema.js';
import { connectMCP } from './mcp-client.js';

// The fixture is the shared answer key; the iOS app checks the same file.
const fixture=JSON.parse(readFileSync(resolve('shared/fixtures/analytics-cases.json'),'utf8'));
const records:WorkspaceRecord[]=fixture.workouts.map((w:any)=>({...w,kind:'workout',createdAt:w.data.occurredAt,updatedAt:w.data.occurredAt}));
const options={now:new Date(fixture.asOf),timeZone:fixture.timeZone};
const analyticsTools=['get_exercise_history','get_personal_records','get_training_volume'];

test('训练分析与共用 fixture 逐字段一致：历史、个人纪录、每周训练量',()=>{
  for(const [key,expected] of Object.entries<any>(fixture.expected.history)){
    const selector=expected.exercise.catalogID?{catalogID:key}:{name:key};
    assert.deepEqual(exerciseHistory(records,selector,{},options),expected,key);
  }
  assert.deepEqual(personalRecords(records,{},options),fixture.expected.personalRecords);
  assert.deepEqual(trainingVolume(records,fixture.weeks,options),fixture.expected.trainingVolume);
});
test('分析口径边界：取整、名称归并、分页与过滤、按动作筛选纪录',()=>{
  assert.equal(roundTenth(67.65),67.7);assert.equal(roundTenth(76),76);assert.equal(roundTenth(133.333),133.3);
  // Name keys ignore case and surrounding whitespace, like the reference implementation.
  assert.equal(exerciseHistory(records,{name:'  BARBELL SQUAT '},{},options).total,1);
  const limited=exerciseHistory(records,{catalogID:'barbell-bench-press'},{limit:2},options);
  assert.equal(limited.sessions.length,2);assert.equal(limited.total,3);assert.equal(limited.hasMore,true);
  assert.equal(limited.sessions[0]!.workoutID,'w-push-1022');
  const ranged=exerciseHistory(records,{catalogID:'barbell-bench-press'},{from:'2026-10-14T00:00:00Z',to:'2026-10-21T00:00:00Z'},options);
  assert.deepEqual(ranged.sessions.map(s=>s.workoutID),['w-push-1020']);
  // Unknown exercise: empty history, name falls back to what the caller asked for.
  assert.deepEqual(exerciseHistory(records,{name:'Sled Push'},{},options),{exercise:{key:'sled push',name:'Sled Push',catalogID:null},sessions:[],total:0,hasMore:false});
  assert.deepEqual(exerciseHistory(records,{catalogID:'hip-thrust'},{},options).exercise,{key:'hip-thrust',name:'臀推',catalogID:'hip-thrust'});
  const bench=personalRecords(records,{catalogID:'barbell-bench-press'},options);
  assert.equal(bench.length,1);assert.equal(bench[0]!.heaviest!.weightKg,70);assert.equal(bench[0]!.heaviest!.workoutID,'w-push-1013');
  // A different "now" moves the week window and excludes later workouts.
  const earlier=trainingVolume(records,2,{now:new Date('2026-10-14T00:00:00Z'),timeZone:'Asia/Shanghai'});
  assert.deepEqual(earlier.map(w=>w.weekStart),['2026-10-05','2026-10-12']);
  assert.equal(earlier[1]!.sessions,1);
  // Time zone decides which week a late-evening session belongs to.
  const utc=trainingVolume(records,fixture.weeks,{...options,timeZone:'UTC'});
  assert.notDeepEqual(utc.map(w=>w.sessions),fixture.expected.trainingVolume.map((w:any)=>w.sessions));
});

function workspace(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-analytics-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('测试手机','owner'),agent=store.createClient('测试 Agent','agent'),worker=store.createClient('测试 Mac','worker');
  // w-future is "future" only relative to the fixture's asOf; against the real clock it eventually becomes past.
  for(const record of fixture.workouts.filter((w:any)=>w.id!=='w-future')){
    store.saveRecord({id:record.id,kind:'workout',data:record.data,expectedVersion:0,requestID:'seed-'+record.id},{actor:owner});
    if(record.archived)store.archiveRecord(record.id,1,'archive-'+record.id,{actor:owner});
  }
  return {root,store,app,owner,agent,worker,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
test('三个分析工具经 MCP 返回结构化结果，与纯函数一致，缺少动作时报错',async()=>{
  const f=workspace(),client=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token});
  try{
    const listed=(await client.listTools()).tools;
    for(const name of analyticsTools){const tool=listed.find(t=>t.name===name);assert.ok(tool?.outputSchema,name);assert.equal(tool.annotations?.readOnlyHint,true);}
    const now={now:new Date(),timeZone:'Asia/Shanghai'};
    const stored=f.store.listRecords('workout');
    const strip=(value:any)=>{const {readAt,cursor,schemaVersion,...rest}=value;assert.equal(schemaVersion,'1.0');assert.equal(typeof readAt,'string');assert.equal(cursor,f.store.changeCursor);return rest;};
    const history=await client.callTool({name:'get_exercise_history',arguments:{catalogID:'barbell-bench-press'}});
    assert.equal(history.isError,undefined);
    // Stored versions start at 1; the fixture's versions are part of its own answer key, so compare against the stored records.
    assert.deepEqual(strip(history.structuredContent),exerciseHistory(stored,{catalogID:'barbell-bench-press'},{},now));
    assert.equal((history.structuredContent as any).sessions.length,3);
    const prs=await client.callTool({name:'get_personal_records',arguments:{}});
    assert.deepEqual(strip(prs.structuredContent),{records:personalRecords(stored,{},now)});
    const volume=await client.callTool({name:'get_training_volume',arguments:{weeks:4}});
    const {timeZone,...weeks}=strip(volume.structuredContent);assert.equal(timeZone,'Asia/Shanghai');
    assert.deepEqual(weeks,{weeks:trainingVolume(stored,4,now)});
    const missing=await client.callTool({name:'get_exercise_history',arguments:{}});
    assert.equal(missing.isError,true);assert.match((missing.content as any[])[0].text,/analytics_key_required/);
    const badZone=await client.callTool({name:'get_training_volume',arguments:{timeZone:'Mars/Olympus'}});
    assert.equal(badZone.isError,true);assert.match((badZone.content as any[])[0].text,/time_zone_invalid/);
    // Archived workouts never leak into analytics.
    assert.ok(!JSON.stringify(prs.structuredContent).includes('w-archived'));
  }finally{await client.close();await f.clean();}
});
test('器械识别任务与逐组任务看不到分析工具',async()=>{
  const f=workspace();
  try{
    f.store.addAttachment('photo','image/jpeg',Buffer.from([255,216,255,0]));
    const equipment=f.store.createTask({prompt:'看器械',contextIDs:[],requestID:'equipment',purpose:'identify_equipment',attachmentIDs:['photo']},f.owner);
    let claimed=f.store.claim(f.worker)!;assert.equal(claimed.id,equipment.id);
    let client=await connectMCP(f.app,{authorization:'Bearer '+f.worker.token,'X-Boji-Task-ID':equipment.id,'X-Boji-Lease':claimed.leaseToken!},'equipment');
    let names=(await client.listTools()).tools.map(t=>t.name);await client.close();
    assert.ok(analyticsTools.every(name=>!names.includes(name)));
    f.store.finish(equipment.id,claimed.leaseToken!,f.worker,'failed',null,'测试结束');
    const focused=f.store.createTask({prompt:'这一组',contextIDs:['w-push-1020'],requestID:'focused',focus:{workoutID:'w-push-1020',exerciseID:'e1',setID:'s2'}},f.owner);
    claimed=f.store.claim(f.worker)!;assert.equal(claimed.id,focused.id);
    client=await connectMCP(f.app,{authorization:'Bearer '+f.worker.token,'X-Boji-Task-ID':focused.id,'X-Boji-Lease':claimed.leaseToken!},'focused');
    names=(await client.listTools()).tools.map(t=>t.name);await client.close();
    assert.ok(analyticsTools.every(name=>!names.includes(name)));assert.ok(names.includes('get_workout_progress'));
  }finally{await f.clean();}
});
