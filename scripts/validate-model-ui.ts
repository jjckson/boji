import { acquireIOS, simulatorFlags, legacyDestination } from './ios-queue.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import assert from 'node:assert/strict';
import { taskResultSchema } from '../service/schema.js';

await acquireIOS();
const destination = legacyDestination();

const root=resolve('validation/model-ui-'+Date.now());mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store),owner=store.createClient('模型界面测试','owner'),worker=store.createClient('模型界面 Mac','worker');
const baseURL='http://localhost:8789',pair=store.createPairing('模型界面 iPhone','owner'),title='模型界面训练 '+Date.now();
store.saveRecord({id:'model-ui-workout',kind:'workout',expectedVersion:0,requestID:'ui-seed',data:{title,occurredAt:new Date().toISOString(),status:'in_progress',notes:'这是接口测试，不代表真实训练或健康建议。',exercises:[{id:'ui-ex',name:'腿举机',kind:'strength',catalogID:'leg-press',equipment:'腿举机',bodyPart:'legs',targets:{reps:8,weightKg:40},sets:[{id:'ui-set',completed:true,reps:9,weightKg:47,exertion:7,notes:'界面测试：大腿前侧有感受，无疼痛，仅为接口参数。'}]}]}},{actor:owner});
await app.listen({port:8789,host:'127.0.0.1'});
const config=resolve(root,'worker.secret.json');writeFileSync(config,JSON.stringify({baseURL,token:worker.token,id:worker.id}),{mode:0o600});
writeFileSync(resolve('ios/BojiUITests/ValidationConnection.json'),JSON.stringify({baseURL,code:pair.code,modelTrainingTitle:title}),{mode:0o600});
const child=spawn(process.execPath,['--import','tsx','worker/main.ts'],{cwd:resolve('.'),env:{...process.env,BOJI_WORKER_CONFIG:config,BOJI_AGENT_DIR:resolve(root,'agent'),BOJI_TASK_TIMEOUT_MS:'240000'},stdio:['ignore','pipe','pipe']});
let log='';for(const stream of [child.stdout,child.stderr])stream?.on('data',chunk=>{log+=chunk.toString();writeFileSync(resolve(root,'worker.log'),log,{mode:0o600});});
let test:ReturnType<typeof spawn>|null=null;
try {
  console.log('开始手机界面测试：自动分档、手动选择、每组入口、真实 Luna 反馈。');
  test=spawn('/usr/bin/xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-configuration','Debug','-destination',destination,'-derivedDataPath','ios/build','-resultBundlePath',resolve(root,'ModelUITests.xcresult'),'-only-testing:BojiUITests/BojiUITests/testModelRoutingAndSetFeedback','CODE_SIGN_IDENTITY=-','test'],{cwd:resolve('.'),stdio:['ignore','pipe','pipe']});
  let output='';for(const stream of [test.stdout,test.stderr])stream?.on('data',chunk=>{output+=chunk.toString();writeFileSync(resolve(root,'uitest.log'),output,{mode:0o600});});
  const exitCode=await new Promise<number|null>((done,reject)=>{test!.once('exit',done);test!.once('error',reject);});assert.equal(exitCode,0,'模型界面测试未通过：'+root);
  const tasks=store.listTasks();assert.equal(tasks.length,1);assert.equal(tasks[0].model,'gpt-5.6-luna');assert.equal(tasks[0].status,'succeeded');
  const result=taskResultSchema.parse(JSON.parse(tasks[0].result!));assert.equal(result.setFeedback?.completed,true);assert.equal(result.setFeedback?.setID,'ui-set');assert.equal(store.changes(tasks[0].id).length,0);
  writeFileSync(resolve(root,'receipt.json'),JSON.stringify({status:'passed',verifiedAt:new Date().toISOString(),nativeUI:true,automaticTiersVerified:true,manualModelSelectionVerified:true,task:tasks[0],result},null,2),{mode:0o600});writeFileSync(resolve('validation/latest-model-ui.txt'),root);
  console.log('模型选择和手机到真实 Luna 的逐组反馈已通过。');
} finally {child.kill('SIGTERM');test?.kill('SIGTERM');await wait(500);writeFileSync(resolve('ios/BojiUITests/ValidationConnection.json'),JSON.stringify({baseURL,code:''}),{mode:0o600});await app.close();}
