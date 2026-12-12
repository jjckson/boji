import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import assert from 'node:assert/strict';
import { setTimeout as wait } from 'node:timers/promises';

const root=resolve('validation/live-codex');
mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store);
const owner=store.createClient('接口测试','owner'),worker=store.createClient('测试执行端','worker');
const who={id:owner.id,name:owner.name,role:'owner' as const};
const id='integration-note';
if(!store.listRecords().some(record=>record.id===id)){
  store.saveRecord({id,kind:'page',data:{title:'协作接口测试',category:'note',body:'这是接口测试，不代表真实训练或饮食建议。',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'seed-note'},{actor:who});
}
await app.listen({port:8788,host:'127.0.0.1'});
const configPath=resolve(root,'worker.secret.json');
writeFileSync(configPath,JSON.stringify({baseURL:'http://127.0.0.1:8788',token:worker.token,id:worker.id}),{mode:0o600});
const task=store.createTask({prompt:'这是协作接口测试，不代表真实训练或饮食建议。请读取 integration-note，然后在其正文末尾增加一行：手机到 Codex 的协作链路已通过真实读写测试。保留原始正文和标题、category、active、linkedRecordIDs。只修改此页面，不修改其他资料，不制定训练饮食建议。完成后核对已保存的修改，返回简短中文结果，不需要追问。',contextIDs:[id],requestID:'live-'+Date.now()},who);
const output=resolve(root,'worker.log');
const child=spawn(process.execPath,['--import','tsx','worker/main.ts'],{
  cwd:resolve('.'),env:{...process.env,BOJI_WORKER_CONFIG:configPath,BOJI_AGENT_DIR:resolve(root,'agent'),BOJI_REASONING_EFFORT:'medium',BOJI_TASK_TIMEOUT_MS:'240000'},stdio:['ignore','pipe','pipe'],
});
let log='';child.stdout.on('data',chunk=>{log+=chunk.toString();writeFileSync(output,log,{mode:0o600});});child.stderr.on('data',chunk=>{log+=chunk.toString();writeFileSync(output,log,{mode:0o600});});
console.log('正在验证一条真实 Codex 读写任务。');
try{
  const deadline=Date.now()+260000;
  while(Date.now()<deadline){
    const current=store.getTask(task.id);
    if(!['queued','running'].includes(current.status)){
      assert.equal(current.status,'succeeded',current.error??'任务未成功。');
      assert.match((store.getRecord(id).data as any).body,/手机到 Codex 的协作链路已通过真实读写测试/);
      assert.equal(store.changes(task.id).length,1);
      assert.ok(current.threadID);
      writeFileSync(resolve(root,'receipt.json'),JSON.stringify({verifiedAt:new Date().toISOString(),taskID:task.id,status:current.status,threadID:current.threadID,changes:store.changes(task.id).length,recordVersion:store.getRecord(id).version,result:JSON.parse(current.result!)},null,2),{mode:0o600});
      console.log('真实 Codex 读写、修改历史与结果回传已通过。');break;
    }
    await wait(1500);
  }
  assert.equal(store.getTask(task.id).status,'succeeded','真实任务验证超时。');
}finally{
  child.kill('SIGTERM');await wait(500);await app.close();
}
