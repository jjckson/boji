import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync, unlinkSync } from 'node:fs';
import { resolve } from 'node:path';
import { spawn, execFileSync } from 'node:child_process';
import { setTimeout as wait } from 'node:timers/promises';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { exerciseCatalog } from '../service/catalog.js';

await acquireIOS();

const setEditing=process.argv.includes('--set-editing'),simpleUI=process.argv.includes('--simple-ui');
assert.ok(!(setEditing&&simpleUI),'一次验证只能选择一种界面模式。');
const root=resolve('validation/'+(simpleUI?'simple-training-ui-':setEditing?'set-editing-':'training-experience-')+Date.now());mkdirSync(root,{recursive:true,mode:0o700});
const simulatorID=process.env.BOJI_PLAN_SIMULATOR_ID??'688A00A9-C9B6-48CD-B9CF-2DA41AA6370E';
const inventory=JSON.parse(execFileSync('/usr/bin/xcrun',['simctl','list','devices','--json'],{encoding:'utf8'}));
const device=(Object.values(inventory.devices).flat() as any[]).find(d=>d.udid===simulatorID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'),'只能使用专用测试模拟器。');
readySimulator(simulatorID, device.state === 'Shutdown');
if(process.argv.includes('--fresh-simulator')){
  try{execFileSync('/usr/bin/xcrun',['simctl','uninstall',simulatorID,'com.jakksey.boji.fitness'],{stdio:'pipe'});}catch(e:any){if(!String(e.stderr).includes('not installed'))throw e;}
}
const store=new Store(resolve(root,'data')),app=createApp(store),owner=store.createClient('体验验证','owner');
// The simplified App flow uses local choices only; this mode never starts a model worker.
const worker=simpleUI?undefined:store.createClient('真实模型验证','worker');
const baseURL='http://localhost:8791',triggerToken=randomUUID();
const makeTemplate=(ids:string[])=>({weekdays:[],exercises:ids.map(id=>{const entry=exerciseCatalog.find(e=>e.id===id)!;return {name:entry.name,kind:entry.kind,catalogID:id,equipment:entry.equipment,bodyPart:entry.bodyParts[0],setCount:id==='plank'?1:3,...(id==='plank'?{targetDurationSeconds:40}:{targetReps:10,targetWeightKg:40})};})});
const program={title:'五分化 · 体验测试',category:'training_plan',active:true,body:'这份合成资料只用于软件测试。',linkedRecordIDs:[],trainingProgram:{schedule:'cycle',days:[
  {id:'chest',title:'胸部与核心',rest:false,notes:'测试动作',template:makeTemplate(setEditing?['machine-chest-press']:['machine-chest-press','plank'])},
  {id:'back',title:'背部',rest:false,notes:'',template:makeTemplate(['lat-pulldown'])},
  {id:'legs',title:'腿部',rest:false,notes:'',template:makeTemplate(['leg-press'])},
  {id:'shoulders',title:'肩部',rest:false,notes:'',template:makeTemplate(['lateral-raise'])},
  {id:'arms',title:'手臂',rest:false,notes:'',template:makeTemplate(['dumbbell-curl'])},
  {id:'rest',title:'休息',rest:true,notes:'',template:{weekdays:[],exercises:[]}},
]}};
const special={title:'历史特殊计划 · 体验测试',category:'training_plan',active:false,body:'历史计划副本，星期一和四训练。',linkedRecordIDs:[],trainingTemplate:{...makeTemplate(['seated-leg-curl']),weekdays:[1,4]}};
for(const [id,data] of [['five-day',program],['historical',special]] as const)store.saveRecord({id,kind:'page',data,expectedVersion:0,requestID:randomUUID()},{actor:owner});
store.saveRecord({id:'profile',kind:'profile',expectedVersion:0,requestID:randomUUID(),data:{goal:'合成软件测试，不代表个人训练情况。',trainingPreferences:'每周五练，所有目录器械可用。本次仅测数据回传，不给真实健康建议。',dietPreferences:'',notes:'所有体重与次数都是测试输入。',activeTrainingProgramID:'five-day'}},{actor:owner});
function snapshot(){
 const workouts=store.listRecords('workout');const current=workouts.find(r=>(r.data as any).planID==='five-day');
 return {workoutCount:workouts.length,currentWorkout:current??null,program:store.getRecord('five-day'),historical:store.getRecord('historical'),profile:store.getRecord('profile'),meals:store.listRecords('meal'),tasks:store.taskRows().map((t:any)=>store.publicTask(store.getTask(t.id)))};
}
app.get('/validation/training-snapshot',async(request,reply)=>request.headers.authorization==='Bearer '+triggerToken?snapshot():reply.code(403).send({error:'forbidden'}));
app.post('/validation/refresh-workout',async(request,reply)=>{
 if(request.headers.authorization!=='Bearer '+triggerToken)return reply.code(403).send({error:'forbidden'});
 const record=store.getRecord((request.body as any).id),data={...(record.data as any),notes:'同步刷新验证'};
 store.saveRecord({id:record.id,kind:'workout',data,expectedVersion:record.version,requestID:randomUUID()},{actor:owner});return snapshot();
});
const connectionFile=resolve('ios/BojiUITests/ValidationConnection.json'),previousConnection=existsSync(connectionFile)?readFileSync(connectionFile):undefined;
let runner:ReturnType<typeof spawn>|undefined,modelWorker:ReturnType<typeof spawn>|undefined;
try{
 await app.listen({port:8791,host:'127.0.0.1'});
 const pair=store.createPairing('专用体验模拟器','owner');
 writeFileSync(connectionFile,JSON.stringify({baseURL,code:pair.code,triggerToken}),{mode:0o600});
 if(worker){
  const config=resolve(root,'worker.secret.json');writeFileSync(config,JSON.stringify({baseURL,token:worker.token,id:worker.id}),{mode:0o600});
  modelWorker=spawn(process.execPath,['--import','tsx','worker/main.ts'],{cwd:resolve('.'),env:{...process.env,BOJI_WORKER_CONFIG:config,BOJI_AGENT_DIR:resolve(root,'agent'),BOJI_TASK_TIMEOUT_MS:'240000'},stdio:['ignore','pipe','pipe']});
  let workerLog='';for(const stream of [modelWorker.stdout,modelWorker.stderr])stream?.on('data',b=>{workerLog+=b;writeFileSync(resolve(root,'worker.log'),workerLog,{mode:0o600});});
 }
 console.log(simpleUI?'开始验证：四栏导航、动作重复点按收起、记录归属、零任务替换、完成与返回、饮食记录。':setEditing?'开始验证：数字点选、单组编辑、数据归属、同步刷新、三组完成后的第四组。':'历史 Agent 界面验证：五分化、分解图、完成庆祝、真实 Luna 内嵌反馈、长期选择与历史计划。');
 runner=spawn('/usr/bin/xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+simulatorID,'-derivedDataPath','/private/tmp/boji-training-ui-build','-resultBundlePath',resolve(root,'TrainingExperience.xcresult'),'-only-testing:BojiUITests/BojiUITests/'+(simpleUI?'testSimpleTrainingFlow':setEditing?'testSetEditingInteractions':'testTrainingExperience'),...(process.env.BOJI_SKIP_TEST_DIAGNOSTICS === '1' ? ['-collect-test-diagnostics', 'never'] : []), 'CODE_SIGN_IDENTITY=-','test'],{stdio:['ignore','pipe','pipe']});
 let log='';for(const stream of [runner.stdout,runner.stderr])stream?.on('data',b=>{log+=b;writeFileSync(resolve(root,'uitest.log'),log,{mode:0o600});});
 assert.equal(await new Promise((done,reject)=>{runner!.on('exit',done);runner!.on('error',reject);}),0,'原生体验验证失败：'+root);
 const result=snapshot(),tasks=store.taskRows().map((row:any)=>store.getTask(row.id));
 if(simpleUI){
  assert.equal(tasks.length,0,'简化流程不应创建模型任务。');
  assert.equal(result.workoutCount,1,'展开动作、记录和返回不应重复创建训练。');
  assert.deepEqual(result.program.data,program,'本次替换或结束训练误改来源计划。');
  assert.deepEqual(result.historical.data,special);assert.equal((result.profile.data as any).activeTrainingProgramID,'five-day');
  const workout=result.currentWorkout?.data as any;assert.equal(workout.status,'completed');
  const original=workout.exercises.find((e:any)=>e.catalogID==='machine-chest-press'),replacement=workout.exercises.find((e:any)=>e.catalogID==='dumbbell-bench-press'),plank=workout.exercises.find((e:any)=>e.catalogID==='plank');
  assert.equal(original.sets.length,1);assert.equal(original.sets[0].weightKg,42.5);assert.equal(original.sets[0].reps,9);assert.equal(original.sets[0].exertion,5);assert.equal(original.sets[0].completed,true);
  assert.equal(replacement.sets.length,3);assert.equal(replacement.targets?.weightKg,undefined);
  for(const set of replacement.sets){assert.equal(set.completed,false);for(const field of ['weightKg','reps','durationSeconds','exertion','notes','firstCompletedAt'])assert.equal(set[field],undefined,'结束训练不能填写未做组实际数据。');}
  assert.equal(plank.sets[0].durationSeconds,35);assert.equal(plank.sets[0].exertion,0);assert.equal(plank.sets[0].completed,true);
  assert.equal(result.meals.length,1);const meal=result.meals[0].data as any;assert.equal(meal.title,'简化动线测试餐');assert.equal(meal.status,'eaten');assert.equal(meal.foods.length,1,'默认单条食物应直接填写，不能留下额外空行。');assert.equal(meal.foods[0].name,'测试米饭');assert.equal(meal.foods[0].quantity,'一碗');assert.equal(meal.foods[0].proteinG,undefined);
 }else if(setEditing){
  const workout=result.currentWorkout?.data as any;assert.equal(workout.status,'in_progress');assert.equal(workout.exercises[0].sets.length,4);
  assert.equal(workout.exercises[0].sets.filter((s:any)=>s.completed).length,3);
  const blank=workout.exercises[0].sets[3];assert.equal(blank.completed,false);
  for(const field of ['reps','weightKg','exertion','notes','firstCompletedAt'])assert.equal(blank[field],undefined);
  assert.deepEqual(result.program.data,program);assert.equal((result.profile.data as any).activeTrainingProgramID,'five-day');
 }else{
 assert.ok(tasks.some(task=>task.model==='gpt-5.6-luna'&&task.status==='succeeded'&&JSON.parse(task.result!).setFeedback?.completed));
 assert.equal((result.profile.data as any).activeTrainingProgramID,'five-day');
 assert.equal((result.program.data as any).trainingProgram.days[0].template.exercises[0].catalogID,'dumbbell-bench-press');
 assert.deepEqual(result.historical.data,special);
 const workout=result.currentWorkout?.data as any;assert.equal(workout.exercises[0].sets[0].completed,true);assert.equal(workout.exercises[1].catalogID,'dumbbell-bench-press');
 assert.ok(workout.exercises[1].sets.every((s:any)=>!s.completed&&s.weightKg===undefined));
 }
 writeFileSync(resolve(root,'receipt.json'),JSON.stringify({status:'passed',verifiedAt:new Date().toISOString(),isolated:true,simulator:true,physicalPhoneVerified:false,setEditing,simpleUI,modelWorkerStarted:!!modelWorker,programDays:6,lunaTasks:tasks.map(t=>({id:t.id,model:t.model,status:t.status,threadID:t.threadID,execution:t.execution})),result},null,2),{mode:0o600});
 writeFileSync(simpleUI?'validation/latest-simple-training-ui.txt':setEditing?'validation/latest-set-editing.txt':'validation/latest-training-experience.txt',root);console.log('训练体验验证通过：'+root);
}catch(error){writeFileSync(resolve(root,'failure.json'),JSON.stringify({error:String(error),snapshot:snapshot()},null,2),{mode:0o600});throw error;}
finally{
 runner?.kill('SIGTERM');modelWorker?.kill('SIGTERM');await wait(600);await app.close();
 if(previousConnection)writeFileSync(connectionFile,previousConnection,{mode:0o600});else if(existsSync(connectionFile))unlinkSync(connectionFile);
}
