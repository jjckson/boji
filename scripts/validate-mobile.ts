import { acquireIOS, simulatorFlags, legacyDestination } from './ios-queue.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import assert from 'node:assert/strict';

await acquireIOS();
const destination = legacyDestination();

const root=resolve('validation/mobile-'+Date.now());
mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store);
const owner=store.createClient('联调模拟器','owner'),worker=store.createClient('联调 Mac','worker');
const pair=store.createPairing('联调 iPhone','owner');
writeFileSync(resolve('ios/BojiUITests/ValidationConnection.json'),JSON.stringify({baseURL:'http://localhost:8789',code:pair.code}),{mode:0o600});
await app.listen({port:8789,host:'127.0.0.1'});
const configPath=resolve(root,'worker.secret.json');
writeFileSync(configPath,JSON.stringify({baseURL:'http://localhost:8789',token:worker.token,id:worker.id}),{mode:0o600});
const child=spawn(process.execPath,['--import','tsx','worker/main.ts'],{cwd:resolve('.'),env:{...process.env,BOJI_WORKER_CONFIG:configPath,BOJI_AGENT_DIR:resolve(root,'agent'),BOJI_REASONING_EFFORT:'medium'},stdio:['ignore','pipe','pipe']});
let log='';for(const stream of [child.stdout,child.stderr])stream?.on('data',chunk=>{log+=chunk.toString();writeFileSync(resolve(root,'worker.log'),log,{mode:0o600});});
let test:ReturnType<typeof spawn>|null=null;
function stop(){child.kill('SIGTERM');test?.kill('SIGTERM');}
process.once('SIGTERM',stop);process.once('SIGINT',stop);
console.log('正在运行 iPhone 界面到真实 Codex 的任务与追问联调。');
try{
  const file=resolve(root,'uitest.log');
  test=spawn('/usr/bin/xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-configuration','Debug','-destination',destination,'-derivedDataPath','ios/build','-resultBundlePath',resolve(root,'MobileUITests.xcresult'),'-only-testing:BojiUITests/BojiUITests/testMobileCodexConversation','CODE_SIGN_IDENTITY=-','test'],{cwd:resolve('.'),stdio:['ignore','pipe','pipe']});
  let output='';for(const stream of [test.stdout,test.stderr])stream?.on('data',chunk=>{output+=chunk.toString();writeFileSync(file,output,{mode:0o600});});
  const code=await new Promise<number|null>((resolveResult,reject)=>{test!.once('exit',resolveResult);test!.once('error',reject);});
  assert.equal(code,0,'iPhone 界面联调未通过，请查看 '+file);
  const tasks=store.listTasks().filter(task=>task.prompt.includes('接口测试'));
  assert.equal(tasks.length,2);assert.ok(tasks.every(task=>task.status==='succeeded'));
  assert.equal(tasks[0].threadID,tasks[1].threadID,'追问没有延续原 Codex 会话。');
  const page=store.listRecords('page').find(record=>(record.data as any).title==='手机协作接口测试');
  assert.ok(page);assert.match((page.data as any).body,/手机协作验证完成/);assert.match((page.data as any).body,/追问验证完成/);
  const changes=tasks.flatMap(task=>store.changes(task.id));assert.equal(changes.length,2);
  writeFileSync(resolve(root,'receipt.json'),JSON.stringify({verifiedAt:new Date().toISOString(),appUI:true,taskCount:tasks.length,threadResumed:true,agentChanges:changes.length,page:page.data,status:'passed'},null,2),{mode:0o600});
  writeFileSync(resolve('validation/latest-mobile.txt'),root);
  console.log('iPhone 发起任务、真实 Agent 保存、结果显示和同会话追问已通过。');
}finally{
  stop();await wait(500);
  writeFileSync(resolve('ios/BojiUITests/ValidationConnection.json'),JSON.stringify({baseURL:'http://localhost:8789',code:''}),{mode:0o600});
  await app.close();
}
