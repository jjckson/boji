import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { pageSchema, workoutSchema } from '../service/schema.js';
import { exerciseCatalog } from '../service/catalog.js';
import { exerciseAlternatives, replaceWorkoutExercise } from '../service/training.js';
import { taskContext, workoutProgress } from '../service/agent-data.js';
import { createApp } from '../service/app.js';
import { connectMCP } from './mcp-client.js';
import { matchCatalog } from '../service/import-export.js';

const template = {weekdays:[],exercises:[{name:'坐姿推胸',kind:'strength',catalogID:'machine-chest-press',setCount:3,targetWeightKg:40,targetReps:10}]};
const program = {title:'五分化测试',category:'training_plan',body:'测试用，不是训练建议',active:true,linkedRecordIDs:[],trainingProgram:{schedule:'cycle',days:['胸','背','腿','肩','手臂'].map((title,i)=>({id:'day-'+i,title,rest:false,notes:'',template}))}};
function fixture() {
  const root=mkdtempSync(resolve(tmpdir(),'boji-training-')),store=new Store(root),owner=store.createClient('训练测试','owner');
  store.saveRecord({id:'program',kind:'page',expectedVersion:0,requestID:'program',data:program},{actor:owner});
  const workout={title:'本次训练',occurredAt:new Date().toISOString(),status:'in_progress',notes:'独立于模板',planID:'program',planDayID:'day-0',planVersion:1,
    exercises:[{id:'press',name:'坐姿推胸',kind:'strength',catalogID:'machine-chest-press',sourceExerciseIndex:0,targets:{weightKg:40,reps:10},sets:[
      {id:'done',completed:true,weightKg:37.5,reps:9,exertion:7,notes:'保留'},
      {id:'draft',completed:false,weightKg:38,notes:'未做的草稿'},
      {id:'blank',completed:false},
    ]}]};
  store.saveRecord({id:'workout',kind:'workout',expectedVersion:0,requestID:'workout',data:workout},{actor:owner});
  return {store,owner,workout,root,close:()=>{store.close();rmSync(root,{recursive:true,force:true});}};
}
test('最后动作操作时间随训练保存同步，结束时长仍用开始与结束时间；旧记录兼容',()=>{
  const f=fixture();try {
    const startedAt='2026-10-01T08:00:00Z',lastInteractionAt='2026-10-01T08:42:00Z';
    const data=workoutSchema.parse({...f.workout,startedAt,lastInteractionAt,endedAt:lastInteractionAt,status:'completed'});
    const saved=f.store.saveRecord({id:'timing',kind:'workout',expectedVersion:0,requestID:'timing',data},{actor:f.owner});
    assert.equal((saved.data as any).lastInteractionAt,lastInteractionAt);
    assert.equal(workoutProgress(f.store,'timing').durationMinutes,42);
    assert.equal(workoutProgress(f.store,'timing').lastInteractionAt,lastInteractionAt);
    assert.equal(workoutSchema.parse(f.workout).lastInteractionAt,undefined);
    assert.throws(()=>workoutSchema.parse({...f.workout,lastInteractionAt:'not-a-date'}));
    assert.deepEqual((saved.data as any).exercises,f.workout.exercises);
  }finally{f.close();}
});
test('完整计划支持五分化、循环休息日与固定星期；旧训练日兼容',()=>{
  assert.equal(pageSchema.parse(program).trainingProgram?.days.length,5);
  const rest={id:'rest',title:'休息',rest:true,notes:'',template:{weekdays:[],exercises:[]}};
  assert.equal(pageSchema.parse({...program,trainingProgram:{...program.trainingProgram,days:[...program.trainingProgram.days,rest]}}).trainingProgram?.days.length,6);
  assert.throws(()=>pageSchema.parse({...program,trainingProgram:{schedule:'weekdays',days:program.trainingProgram.days}}));
  assert.equal(pageSchema.parse({...program,trainingProgram:{schedule:'weekdays',days:program.trainingProgram.days.map((d,i)=>({...d,template:{...d.template,weekdays:[i+1]}}))}}).trainingProgram?.schedule,'weekdays');
  assert.throws(()=>pageSchema.parse({...program,trainingProgram:{schedule:'cycle',days:[rest,rest]}}));
  const {trainingProgram,...legacy}=program;assert.ok(pageSchema.parse({...legacy,trainingTemplate:template}).trainingTemplate);
});
test('替换保留完成与草稿、新器械重量为空、长期计划不变、重试幂等且拒绝旧版本',()=>{
  const f=fixture();try {
    const input={workoutID:'workout',exerciseID:'press',catalogID:'dumbbell-bench-press',reason:'没有器械',expectedVersion:1,requestID:'replacement'};
    const result=replaceWorkoutExercise(f.store,input,{actor:f.owner});
    const workout=result.data as any;
    assert.deepEqual(workout.exercises[0].sets[0],f.workout.exercises[0].sets[0]);
    assert.equal(workout.exercises[0].sets[1].skipped,true);assert.equal(workout.exercises[0].sets[1].weightKg,38);
    assert.equal(workout.exercises[1].sets.length,2);assert.equal(workout.exercises[1].targets.weightKg,undefined);
    assert.equal(workout.exercises[1].targets.reps,10);assert.equal(workout.exercises[1].sourceExerciseIndex,0);
    assert.ok(workout.exercises[1].sets.every((set:any)=>Object.keys(set).sort().join(',')==='completed,id'));
    assert.deepEqual(f.store.getRecord('program').data,program);
    assert.deepEqual(replaceWorkoutExercise(f.store,input,{actor:f.owner}),result);
    assert.equal(workoutProgress(f.store,'workout').totalSets,3);
    assert.equal(workoutProgress(f.store,'workout').completedSets,1);
    assert.throws(()=>replaceWorkoutExercise(f.store,{...input,requestID:'stale'},{actor:f.owner}),(e:any)=>e.code==='version_conflict');
    assert.throws(()=>replaceWorkoutExercise(f.store,{...input,reason:'不同请求'},{actor:f.owner}),(e:any)=>e.code==='request_reused');
  } finally {f.close();}
});
test('替代按动作方式匹配，膝屈伸与膝弯举不会因为同为腿部混用',()=>{
  assert.ok(!exerciseAlternatives('leg-extension').alternatives.some(item=>item.id==='seated-leg-curl'));
  assert.ok(exerciseAlternatives('machine-chest-press',['push-up']).alternatives.every(item=>item.id!=='push-up'));
  const f=fixture();try{
    assert.throws(()=>replaceWorkoutExercise(f.store,{workoutID:'workout',exerciseID:'press',catalogID:'pec-deck',reason:'测试',expectedVersion:1,requestID:'incompatible'},{actor:f.owner}),(e:any)=>e.code==='incompatible_exercise');
    assert.equal(f.store.getRecord('workout').version,1);
  }finally{f.close();}
});
test('MCP 返回实时完整计划并提供受版本保护的替换工具',async()=>{
  const f=fixture(),app=createApp(f.store),client=await connectMCP(app,{authorization:'Bearer '+f.owner.token});
  try{
    const tools=await client.listTools();assert.ok(tools.tools.some(tool=>tool.name==='replace_workout_exercise'));
    const result=await client.callTool({name:'get_exercise_alternatives',arguments:{catalogID:'machine-chest-press'}});
    assert.ok((result.structuredContent as any).alternatives.length>=2);
    const task=f.store.createTask({prompt:'看看今天',contextIDs:['workout'],requestID:'context'},f.owner);
    assert.equal((taskContext(f.store,task).linkedRecords.find(item=>item.id==='program')?.data as any)?.trainingProgram?.days.length??(taskContext(f.store,task).activePlans[0].data as any).trainingProgram.days.length,5);
  }finally{await client.close();await app.close();rmSync(f.root,{recursive:true,force:true});}
});
test('目录每个动作有可离线加载的原创图示，旧素材仍可追溯来源',()=>{
  const sources=JSON.parse(readFileSync(resolve('shared/exercise-media-sources.json'),'utf8'));
  const manifest=JSON.parse(readFileSync(resolve('ios/Boji/ExerciseVectors/manifest.json'),'utf8'));
  assert.equal(new Set(exerciseCatalog.map(entry=>entry.id)).size,exerciseCatalog.length);
  assert.deepEqual(manifest.entries.map((item:any)=>item.catalogID),exerciseCatalog.map(entry=>entry.id));
  const labels=new Map<string,string>();
  for(const entry of exerciseCatalog){
    const svg=readFileSync(resolve('ios/Boji/ExerciseVectors',entry.id+'.svg'),'utf8');
    assert.match(svg,/data-primary="[^"]+"/,entry.id);
    assert.ok(entry.movement&&entry.movementLabel,entry.id);
    assert.ok([undefined,'bodyweight','assisted','timed'].includes((entry as any).load),entry.id);
    assert.equal(labels.get(entry.movement)??entry.movementLabel,entry.movementLabel,entry.id);labels.set(entry.movement,entry.movementLabel);
    // Older entries keep their historical media record; it is no longer bundled.
    for(const frame of (entry as any).media?.frames??[]){assert.ok(existsSync(resolve('ios/Boji/ExerciseMedia',frame)),frame);assert.ok(sources.some((item:any)=>item.filename===frame&&item.sha256),frame);}
  }
});
test('自重与计时动作在目录中标明，不要求填写重量',()=>{
  const load=(id:string)=>(exerciseCatalog.find(entry=>entry.id===id) as any)?.load;
  for(const id of ['push-up','pull-up','hanging-knee-raise','crunch','dip','ab-wheel','dead-bug'])assert.equal(load(id),'bodyweight',id);
  for(const id of ['plank','side-plank'])assert.equal(load(id),'timed',id);
  assert.equal(load('assisted-pull-up'),'assisted');
  for(const id of ['barbell-squat','lat-pulldown','dumbbell-curl'])assert.equal(load(id),undefined,id);
});
test('外部导入的动作名对应到最具体的目录动作，新增动作不抢走原有对应',()=>{
  const cases:[string,string][]=[
    ['Bench Press (Barbell)','barbell-bench-press'],['Incline Bench Press (Barbell)','incline-barbell-press'],['Incline Bench Press (Dumbbell)','incline-dumbbell-press'],
    ['Lateral Raise (Dumbbell)','lateral-raise'],['Lateral Raise (Cable)','cable-lateral-raise'],['Bicep Curl (Dumbbell)','dumbbell-curl'],
    ['Hammer Curl (Dumbbell)','hammer-curl'],['Bicep Curl (Barbell)','barbell-curl'],['Preacher Curl (Barbell)','preacher-curl'],['Bicep Curl (Cable)','cable-curl'],
    ['Deadlift (Barbell)','barbell-deadlift'],['Romanian Deadlift (Barbell)','romanian-deadlift'],['Romanian Deadlift (Dumbbell)','dumbbell-romanian-deadlift'],
    ['Bent Over Row (Barbell)','barbell-row'],['Overhead Press (Barbell)','barbell-overhead-press'],['Shoulder Press (Machine)','machine-shoulder-press'],
    ['Chest Fly (Dumbbell)','dumbbell-fly'],['Chest Fly','pec-deck'],['Reverse Fly (Dumbbell)','bent-over-reverse-fly'],['Front Squat (Barbell)','front-squat'],
    ['Squat (Barbell)','barbell-squat'],['Skullcrusher (Barbell)','lying-triceps-extension'],['Triceps Extension (Machine)','machine-triceps-extension'],
    ['Straight Arm Lat Pulldown (Cable)','straight-arm-pulldown'],['Lat Pulldown (Cable)','lat-pulldown'],['Shrug (Dumbbell)','dumbbell-shrug'],
    ['Bulgarian Split Squat (Dumbbell)','bulgarian-split-squat'],['Goblet Squat (Kettlebell)','goblet-squat'],['Triceps Dip','dip'],['Plank','plank'],['Side Plank','side-plank'],
  ];
  for(const [name,id] of cases)assert.equal(matchCatalog(name)?.id,id,name);
});

test('内置教练只接收 App 回写流程，不要求调用外部任务工具',async()=>{
  const f=fixture(),app=createApp(f.store),worker=f.store.createClient('内置教练','worker');
  const task=f.store.createTask({prompt:'核对计划',contextIDs:['program'],requestID:'app-contract',intent:'plan'},f.owner);
  const claimed=f.store.claim(worker)!;
  const client=await connectMCP(app,{authorization:'Bearer '+worker.token,'X-Boji-Task-ID':task.id,'X-Boji-Lease':claimed.leaseToken!});
  try{
    assert.match(client.getInstructions()??'',/执行端负责写回 App/);
    assert.doesNotMatch(client.getInstructions()??'',/finish_external_task|begin_external_task/);
    const contract=(await client.callTool({name:'get_agent_contract',arguments:{}})).structuredContent as any;
    const tools = (await client.listTools()).tools;
    for (const name of ['get_agent_contract', 'get_context', 'get_workout_progress', 'get_changes_since']) {
      const unitFields = tools.find(tool => tool.name === name)?.outputSchema?.properties?.units as {
        properties?: Record<string, { const?: string; enum?: string[] }>;
      } | undefined;
      const weight = unitFields?.properties?.weight;
      assert.equal(weight?.const ?? weight?.enum?.[0], 'kg', name);
    }
    assert.equal(contract.workflow.external,undefined);
    assert.ok(contract.workflow.app.some((step:string)=>step.includes('输出结果 JSON')));
    assert.ok(!(await client.listTools()).tools.some(tool=>tool.name==='finish_external_task'));
  }finally{await client.close();await app.close();rmSync(f.root,{recursive:true,force:true});}
});

test('新增动作覆盖常见缺口，别名唯一且不会丢失负重模式',()=>{
  const added = ['incline-push-up','chest-supported-dumbbell-row','single-arm-cable-row','dumbbell-pullover','cable-reverse-fly','overhead-dumbbell-extension','concentration-curl','seated-calf-raise','reverse-lunge','step-up','cable-glute-kickback','bird-dog','reverse-crunch','pallof-press'];
  const seen=new Map<string,string>();
  for(const item of exerciseCatalog){for(const label of [item.name,...item.aliases]){
    const key=label.toLowerCase().replace(/[^\p{L}\p{N}]/gu,'');
    assert.ok(!seen.has(key)||seen.get(key)===item.id,`${label}: ${seen.get(key)} / ${item.id}`);seen.set(key,item.id);
  }}
  for(const id of [...added,'face-pull','bent-over-reverse-fly','hip-abduction','russian-twist','pec-deck','dumbbell-fly']){assert.match(readFileSync(resolve('ios/Boji/ExerciseVectors',id+'.svg'),'utf8'),/fill="#(?:E4572E|9E3F24)"/,id+' has a visible primary-muscle layer');}
  for(const id of added){const entry=exerciseCatalog.find(item=>item.id===id)!;assert.ok(entry,id);assert.equal(matchCatalog(entry.name)?.id,id);for(const alias of entry.aliases)assert.equal(matchCatalog(alias)?.id,id,alias);}
  for(const id of ['incline-push-up','bird-dog','reverse-crunch'])assert.equal((exerciseCatalog.find(item=>item.id===id) as any).load,'bodyweight');
  assert.ok(!exerciseAlternatives('pallof-press').alternatives.some(item=>item.id==='russian-twist'),'抗旋转不替换成旋转');
});
