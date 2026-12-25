import { acquireIOS, simulatorFlags, legacyDestination } from './ios-queue.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { spawn, spawnSync } from 'node:child_process';
import { mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import assert from 'node:assert/strict';

await acquireIOS();
const destination = legacyDestination();

const stamp=Date.now(),root=resolve('validation/experience-'+stamp);
mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store);
const owner=store.createClient('体验联调','owner'),worker=store.createClient('体验联调 Mac','worker');
const actor={id:owner.id,name:owner.name,role:'owner' as const};
const trainingTitle='体验验证计划-'+stamp,photoWorkoutTitle='体验验证器械填入-'+stamp;
const connectionFile=resolve('ios/BojiUITests/ValidationConnection.json');
let child:ReturnType<typeof spawn>|null=null,test:ReturnType<typeof spawn>|null=null;
const stop=()=>{child?.kill('SIGTERM');test?.kill('SIGTERM');};
process.once('SIGTERM',stop);process.once('SIGINT',stop);
try{
  store.saveRecord({id:'profile',kind:'profile',expectedVersion:0,requestID:'seed',data:{
    goal:'这是接口测试，不代表真实个人目标或训练建议。',
    trainingPreferences:'仅按本次任务明确给出的测试参数验证界面，不需要制定建议。',
    dietPreferences:'',notes:'所有记录仅为测试数据。',
  }},{actor});
  const image=resolve(root,'equipment-label.png');
  const fixture=spawnSync('/usr/bin/swift',['scripts/generate-equipment-fixture.swift',image],{encoding:'utf8'});
  assert.equal(fixture.status,0,fixture.stderr);
  store.addAttachment('equipment-label','image/png',readFileSync(image));
  await app.listen({port:8789,host:'127.0.0.1'});
  const configPath=resolve(root,'worker.secret.json');
  writeFileSync(configPath,JSON.stringify({baseURL:'http://localhost:8789',token:worker.token,id:worker.id}),{mode:0o600});
  child=spawn(process.execPath,['--import','tsx','worker/main.ts'],{cwd:resolve('.'),env:{
    ...process.env,BOJI_WORKER_CONFIG:configPath,BOJI_AGENT_DIR:resolve(root,'agent'),
    BOJI_REASONING_EFFORT:'medium',BOJI_TASK_TIMEOUT_MS:'240000',
  },stdio:['ignore','pipe','pipe']});
  let workerLog='';for(const stream of [child.stdout,child.stderr])stream?.on('data',chunk=>{
    workerLog+=chunk.toString();writeFileSync(resolve(root,'worker.log'),workerLog,{mode:0o600});
  });
  const job=store.createTask({
    prompt:'接口测试，不代表真实训练建议。只创建一次标题为 '+trainingTitle+' 的待开始训练：腿举机上的腿举，动作库 catalogID=leg-press，3 组，明确测试目标每组 40 kg、8 次。目标只写 exercise.targets，每组实际重量、次数、力竭指数、备注均不填，completed=false。status=planned，时间用本任务时间。填好器械名称和身体部位。不要改其他资料、不要追问，不创建额外页面或重复训练。保存后核对。',
    contextIDs:['profile'],requestID:'planned-workout',timeZone:'Asia/Shanghai',
  },actor);
  console.log('正在验证真实 Agent 创建训练清单。');
  const deadline=Date.now()+260000;
  while(store.getTask(job.id).status==='queued'||store.getTask(job.id).status==='running'){
    assert.ok(Date.now()<deadline,'训练任务超时。');await wait(1200);
  }
  assert.equal(store.getTask(job.id).status,'succeeded',store.getTask(job.id).error??'训练任务未成功。');
  const record=store.listRecords('workout').find(record=>(record.data as any).title===trainingTitle);
  assert.ok(record,'Agent 未保存训练。');
  const planned=record.data as any,exercise=planned.exercises[0];
  assert.equal(planned.status,'planned');assert.equal(planned.exercises.length,1);
  assert.equal(exercise.catalogID,'leg-press');assert.equal(exercise.equipment,'腿举机');
  assert.equal(exercise.targets.weightKg,40);assert.equal(exercise.targets.reps,8);
  assert.equal(exercise.sets.length,3);
  for(const set of exercise.sets){assert.equal(set.completed,false);assert.equal(set.weightKg,undefined);assert.equal(set.reps,undefined);assert.equal(set.exertion,undefined);}
  assert.equal(store.changes(job.id).length,1);
  const pairing=store.createPairing('联调模拟器','owner');
  writeFileSync(connectionFile,JSON.stringify({baseURL:'http://localhost:8789',code:pairing.code,trainingTitle,photoWorkoutTitle,equipmentFixtureID:'equipment-label'}),{mode:0o600});
  console.log('Agent 已填好清单；正在验证手机逐组完成与照片识别填入。');
  test=spawn('/usr/bin/xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-configuration','Debug',
    '-destination',destination,'-derivedDataPath','ios/build',
    '-resultBundlePath',resolve(root,'ExperienceUITests.xcresult'),'-only-testing:BojiUITests/BojiUITests/testPreparedTrainingAndEquipmentRecognition','CODE_SIGN_IDENTITY=-','test',
  ],{cwd:resolve('.'),stdio:['ignore','pipe','pipe']});
  let uiLog='';for(const stream of [test.stdout,test.stderr])stream?.on('data',chunk=>{
    uiLog+=chunk.toString();writeFileSync(resolve(root,'uitest.log'),uiLog,{mode:0o600});
  });
  const code=await new Promise<number|null>((res,rej)=>{test!.once('exit',res);test!.once('error',rej);});
  assert.equal(code,0,'体验联调未通过，见 '+resolve(root,'uitest.log'));
  for(let i=0;i<15;i++){if(store.listRecords('workout').some(record=>(record.data as any).title===photoWorkoutTitle))break;await wait(1000);}
  const actual=store.getRecord(record.id).data as any;
  assert.equal(actual.status,'in_progress');assert.equal(actual.exercises[0].targets.weightKg,40);
  const sets=actual.exercises[0].sets;
  assert.equal(sets[0].completed,true);assert.equal(sets[0].weightKg,45);assert.equal(sets[0].reps,10);
  assert.equal(sets[0].exertion,8);assert.match(sets[0].notes,/体验验证/);
  assert.equal(sets[1].completed,false);assert.equal(sets[1].weightKg,undefined);
  assert.ok(new Date(actual.occurredAt).getTime()>=new Date(job.createdAt).getTime());
  const photoTask=store.listTasks().filter(task=>task.purpose==='identify_equipment');
  assert.equal(photoTask.length,1);assert.ok(['succeeded','needs_input'].includes(photoTask[0].status),photoTask[0].error??'识别任务未返回有效结果。');
  const recognition=JSON.parse(photoTask[0].result!).equipmentRecognition;
  assert.ok(recognition.matches.some((match:any)=>match.catalogID==='machine-chest-press'));
  assert.match(recognition.visibleText.toLowerCase(),/chest\s*press/);
  assert.equal(store.changes(photoTask[0].id).length,0);
  const filled=store.listRecords('workout').find(record=>(record.data as any).title===photoWorkoutTitle)?.data as any;
  assert.ok(filled);assert.equal(filled.exercises[0].name,'坐姿推胸');
  assert.equal(filled.exercises[0].catalogID,'machine-chest-press');assert.equal(filled.exercises[0].sets.length,3);
  const receipt={
    verifiedAt:new Date().toISOString(),status:'passed',realCodex:true,phoneUI:'iOS Simulator',
    preparedWorkoutID:record.id,plannedBefore:planned,actualAfter:actual,
    equipmentTaskID:photoTask[0].id,equipmentStatus:photoTask[0].status,equipmentRecognition:recognition,filledWorkout:filled,
    fixture:'synthetic equipment label, not a real gym photo',realCameraAccuracyVerified:false,
  };
  writeFileSync(resolve(root,'receipt.json'),JSON.stringify(receipt,null,2),{mode:0o600});
  writeFileSync(resolve('validation/latest-experience.txt'),root);
  console.log('真实 Agent 安排、手机逐组记录、图片识别与自动填动作已通过。真实器械照片准确率未在本次测试中验证。');
}finally{
  stop();await wait(500);
  writeFileSync(connectionFile,JSON.stringify({baseURL:'http://localhost:8789',code:''}),{mode:0o600});
  await app.close();
}
