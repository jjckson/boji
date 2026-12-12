import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { parseCSV, parseStrong, parseHevy, matchCatalog, importWorkouts, exportWorkoutsCSV, exportMealsCSV, exportJSON, parseBojiCSV } from '../service/import-export.js';

function fixture() {
  const root=mkdtempSync(resolve(tmpdir(),'boji-import-test-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('测试手机','owner'),agent=store.createClient('测试 Agent','agent');
  return {root,store,app,owner,agent,headers:{authorization:'Bearer '+owner.token},clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
const strongCSV=[
  'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE',
  '2024-03-01 18:20:00,Push Day,1h 2m,Bench Press (Barbell),W,40,10,0,0,,"Felt strong, ""good"" day",',
  '2024-03-01 18:20:00,Push Day,1h 2m,Bench Press (Barbell),1,60,8,0,0,paused reps,"Felt strong, ""good"" day",8',
  '2024-03-01 18:20:00,Push Day,1h 2m,Bench Press (Barbell),2,60,7,0,0,,"Felt strong, ""good"" day",9',
  '2024-03-01 18:20:00,Push Day,1h 2m,Lateral Raise (Dumbbell),1,8,15,0,0,,"Felt strong, ""good"" day",',
  '2024-03-01 18:20:00,Push Day,1h 2m,Treadmill,1,0,0,2.5,900,,"Felt strong, ""good"" day",',
  '2024-03-03 09:00:00,Pull Day,45m,Mystery Machine Pull,1,30,12,0,0,,,',
].join('\n');
const strongSemicolonLb=[
  'Date;Workout Name;Exercise Name;Set Order;Weight;Weight Unit;Reps;RPE;Distance;Distance Unit;Seconds;Notes;Workout Notes;Workout Duration',
  '2024-05-10 07:30:00;Legs;Squat (Barbell);1;225;lbs;5;9;0;mi;0;;;50m',
].join('\n');
const hevyCSV=[
  '"title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"',
  '"Leg Day","1 Mar 2024, 18:20","1 Mar 2024, 19:10","PR attempt","Leg Press","","seat position 3","0","warmup","80","12","","",""',
  '"Leg Day","1 Mar 2024, 18:20","1 Mar 2024, 19:10","PR attempt","Leg Press","","seat position 3","1","normal","140","10","","","8"',
  '"Leg Day","1 Mar 2024, 18:20","1 Mar 2024, 19:10","PR attempt","Leg Press","","seat position 3","2","failure","140","9","","","10"',
  '"Leg Day","1 Mar 2024, 18:20","1 Mar 2024, 19:10","PR attempt","Plank","","","0","normal","","","","60",""',
].join('\n');

test('CSV 解析处理引号、转义、分号分隔与 BOM',()=>{
  const rows=parseCSV('﻿a,b\n"x, y","say ""hi"""\r\n1,2\n');
  assert.deepEqual(rows,[['a','b'],['x, y','say "hi"'],['1','2']]);
  assert.deepEqual(parseCSV('a;b\n1;2')[1],['1','2']);
});
test('动作名称按别名匹配动作库，匹配不到时保留原名',()=>{
  assert.equal(matchCatalog('Bench Press (Barbell)')?.id,'barbell-bench-press');
  assert.equal(matchCatalog('Lat Pulldown (Cable)')?.id,'lat-pulldown');
  assert.equal(matchCatalog('卧推')?.id,'barbell-bench-press');
  assert.equal(matchCatalog('Mystery Machine Pull'),null);
});
test('Strong 导出按训练分组，热身组保留并标注，磅与英里换算为公制',()=>{
  const workouts=parseStrong(strongCSV);
  assert.equal(workouts.length,2);
  const push=workouts[0]!;
  assert.equal(push.title,'Push Day');assert.equal(push.exercises.length,3);
  assert.equal(push.exercises[0]!.sets.length,3);assert.match(push.exercises[0]!.sets[0]!.notes??'',/热身组/);
  assert.equal(push.exercises[0]!.sets[1]!.exertion,8);assert.equal(push.exercises[0]!.sets[1]!.notes,'paused reps');
  assert.equal(push.exercises[2]!.sets[0]!.distanceKm,2.5);assert.equal(push.exercises[2]!.sets[0]!.durationSeconds,900);
  assert.equal(push.endedAt,new Date(Date.parse(push.occurredAt)+62*60*1000).toISOString());
  const legs=parseStrong(strongSemicolonLb)[0]!;
  assert.equal(legs.exercises[0]!.sets[0]!.weightKg,102.06);
});
test('Hevy 导出解析日期、热身与失败组、单位已为公制',()=>{
  const workouts=parseHevy(hevyCSV);
  assert.equal(workouts.length,1);
  const legs=workouts[0]!;
  assert.equal(legs.notes,'PR attempt');assert.equal(legs.exercises.length,2);
  assert.equal(legs.exercises[0]!.sets.length,3);assert.match(legs.exercises[0]!.sets[0]!.notes??'',/热身组/);
  assert.equal(legs.exercises[0]!.sets[2]!.notes,'failure');assert.equal(legs.exercises[0]!.sets[2]!.exertion,10);
  assert.equal(legs.exercises[1]!.sets[0]!.durationSeconds,60);
  assert.ok(legs.endedAt&&Date.parse(legs.endedAt)-Date.parse(legs.occurredAt)===50*60*1000);
});
test('导入写入已完成训练，稳定编号避免重复导入，试运行不写入',async()=>{
  const f=fixture();try{
    const dry=importWorkouts(f.store,{source:'strong',csv:strongCSV,dryRun:true},f.owner);
    assert.equal(dry.workouts,2);assert.equal(dry.imported,2);assert.deepEqual(dry.unmatchedExercises,['Mystery Machine Pull']);
    assert.equal(f.store.listRecords('workout').length,0);
    const first=importWorkouts(f.store,{source:'strong',csv:strongCSV,dryRun:false},f.owner);
    assert.equal(first.imported,2);
    const records=f.store.listRecords('workout');
    assert.equal(records.length,2);
    const push=records.find(record=>(record.data as any).title==='Push Day')!;
    const data=push.data as any;
    assert.equal(data.status,'completed');assert.equal(data.exercises[0].catalogID,'barbell-bench-press');assert.equal(data.exercises[0].name,'杠铃卧推');
    assert.equal(data.exercises[0].replacementNote,'原名称：Bench Press (Barbell)');
    assert.equal(data.exercises[2].kind,'cardio');assert.equal(data.exercises[2].catalogID,'treadmill');
    assert.ok(data.exercises[0].sets.every((set:any)=>set.completed===true));
    assert.match(data.notes,/Felt strong, "good" day/);assert.match(data.notes,/由 Strong 导入/);
    const again=importWorkouts(f.store,{source:'strong',csv:strongCSV,dryRun:false},f.owner);
    assert.equal(again.imported,0);assert.equal(again.skipped,2);
    assert.equal(f.store.listRecords('workout').length,2);
    assert.equal(f.store.getRecord(push.id).version,1);
  }finally{await f.clean();}
});
test('导入导出接口仅限 owner，导出 JSON 与 CSV 能回导',async()=>{
  const f=fixture();try{
    const forbidden=await f.app.inject({method:'POST',url:'/v1/import',headers:{authorization:'Bearer '+f.agent.token},payload:{source:'hevy',csv:hevyCSV}});
    assert.equal(forbidden.statusCode,403);
    const bad=await f.app.inject({method:'POST',url:'/v1/import',headers:f.headers,payload:{source:'strong',csv:'foo,bar\n1,2'}});
    assert.equal(bad.statusCode,422);assert.equal(bad.json().error,'import_format');
    const ok=await f.app.inject({method:'POST',url:'/v1/import',headers:f.headers,payload:{source:'hevy',csv:hevyCSV}});
    assert.equal(ok.statusCode,200);assert.equal(ok.json().imported,1);
    f.store.saveRecord({id:'meal-1',kind:'meal',data:{title:'午餐',occurredAt:'2024-03-01T12:00:00.000Z',status:'eaten',notes:'',attachmentIDs:[],foods:[{id:'f1',name:'鸡胸, 烤',quantity:'150 g',caloriesKcal:{value:250,source:'label'},proteinG:{value:45,source:'agent_estimate',basis:'按 150 g 估'}}]},expectedVersion:0,requestID:'meal'},{actor:f.owner});
    const json=await f.app.inject({url:'/v1/export',headers:f.headers});
    assert.equal(json.statusCode,200);assert.match(json.headers['content-disposition'] as string,/boji-.*\.json/);
    assert.equal(json.json().records.length,2);assert.equal(json.json().records.find((r:any)=>r.kind==='workout').version,1);
    const csv=await f.app.inject({url:'/v1/export?format=workouts.csv',headers:f.headers});
    assert.equal(csv.statusCode,200);assert.match(csv.headers['content-type'] as string,/text\/csv/);
    const lines=parseCSV(csv.body);
    assert.equal(lines.length,5);assert.equal(lines[0]![0],'workout_id');assert.equal(lines[1]![5],'腿举');assert.equal(lines[1]![6],'leg-press');
    assert.match(lines[1]![18]!,/PR attempt\n由 Hevy 导入/);
    const meals=await f.app.inject({url:'/v1/export?format=meals.csv',headers:f.headers});
    assert.match(meals.body,/"鸡胸, 烤",150 g,250,label,45,agent_estimate/);
    // Round trip: the exported CSV imports into an empty workspace with the same sets.
    const g=fixture();try{
      const back=importWorkouts(g.store,{source:'boji',csv:csv.body,dryRun:false},g.owner);
      assert.equal(back.imported,1);
      const imported=g.store.listRecords('workout')[0]!.data as any,original=f.store.listRecords('workout')[0]!.data as any;
      assert.deepEqual(imported.exercises.map((e:any)=>e.sets.map((s:any)=>[s.weightKg??null,s.reps??null,s.durationSeconds??null,s.exertion??null])),original.exercises.map((e:any)=>e.sets.map((s:any)=>[s.weightKg??null,s.reps??null,s.durationSeconds??null,s.exertion??null])));
      assert.equal(parseBojiCSV(exportWorkoutsCSV(g.store)).length,1);
      assert.equal(parseCSV(exportMealsCSV(g.store)).length,1);
      assert.equal(exportJSON(g.store).records.length,1);
    }finally{await g.clean();}
  }finally{await f.clean();}
});
