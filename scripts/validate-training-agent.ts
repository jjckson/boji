import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdirSync, readFileSync, readdirSync, existsSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { setTimeout as wait } from 'node:timers/promises';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { taskResultSchema, type Task } from '../service/schema.js';

const root=resolve('validation/training-agent-'+Date.now());mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store),owner=store.createClient('协议测试','owner'),worker=store.createClient('模型测试','worker');
const baseURL='http://127.0.0.1:8792',observations:any[]=[];
store.saveRecord({id:'profile',kind:'profile',data:{goal:'合成软件接口测试，不是用户身体资料或训练建议。',trainingPreferences:'测试固定输入：五个训练日，胸/背/腿/肩/手臂，每天一个目录动作各3组10次，重量未知；第六天休息，按六天循环。',dietPreferences:'',notes:'只根据这些固定输入验证数据格式。'},expectedVersion:0,requestID:'profile'},{actor:owner});
store.saveRecord({id:'actual',kind:'workout',data:{title:'合成实际记录',occurredAt:new Date().toISOString(),status:'in_progress',notes:'实测标记 T8316',exercises:[{id:'press',name:'坐姿推胸',kind:'strength',catalogID:'machine-chest-press',sets:[{id:'set',completed:true,reps:9,weightKg:37.5,exertion:7}]}]},expectedVersion:0,requestID:'actual'},{actor:owner});
await app.listen({port:8792,host:'127.0.0.1'});
const config=resolve(root,'worker.secret.json');writeFileSync(config,JSON.stringify({baseURL,token:worker.token,id:worker.id}),{mode:0o600});
const child=spawn(process.execPath,['--import','tsx','worker/main.ts'],{cwd:resolve('.'),env:{...process.env,BOJI_WORKER_CONFIG:config,BOJI_AGENT_DIR:resolve(root,'agent'),BOJI_TASK_TIMEOUT_MS:'240000'},stdio:['ignore','pipe','pipe']});
let log='';for(const stream of [child.stdout,child.stderr])stream?.on('data',b=>{log+=b;writeFileSync(resolve(root,'worker.log'),log,{mode:0o600});});
function actualModel(task:Task) {
 const base=resolve(process.env.CODEX_HOME??resolve(process.env.HOME??'','.codex'),'sessions');
 for(const offset of [-1,0,1]){
  const dir=resolve(base,...new Date(Date.parse(task.createdAt)+offset*86400000).toISOString().slice(0,10).split('-'));
  if(!existsSync(dir))continue;const name=readdirSync(dir).find(n=>n.endsWith(task.threadID+'.jsonl'));if(!name)continue;
  const contexts=readFileSync(resolve(dir,name),'utf8').split('\n').filter(Boolean).map(line=>JSON.parse(line)).filter(value=>value.type==='turn_context');
  return contexts.at(-1)?.payload.model;
 }
 throw new Error('没有找到本次独立测试线程的模型记录。');
}
async function complete(task:Task){
 const deadline=Date.now()+255000;
 while(Date.now()<deadline){
  const current=store.getTask(task.id);
  if(!['queued','running'].includes(current.status)){
   assert.equal(current.status,'succeeded',current.error??current.result??'failed');
   const result=taskResultSchema.parse(JSON.parse(current.result!));assert.doesNotMatch(result.summary,/finish_external_task|begin_external_task/);const observedModel=actualModel(current);assert.equal(observedModel,current.model);
   observations.push({id:current.id,model:current.model,observedModel,threadID:current.threadID,execution:current.execution,result,changes:store.changes(current.id)});
   console.log(current.model+' 实际执行通过');return {task:current,result};
  }
  await wait(1000);
 }
 throw new Error('执行超时。');
}
try{
 console.log('隔离验证 Terra 创建完整五分化程序、Sol 读取程序与实际记录。');
 const first=await complete(store.createTask({prompt:'这是软件接口测试，不是健康建议。按 profile 固定输入创建完整长期计划，标题必须为“完整五分化程序测试”，page.trainingProgram.schedule=cycle，days 包含胸/背/腿/肩/手臂五个训练日及第六个休息日；每个训练日只用一个合适 catalogID 动作，3组10次，重量未知留空；每一天含稳定 id、title、rest、notes、template。必须调用 get_exercise_catalog、save_page，并 get_record 核对。不要创建实际训练或修改 actual。不要追问，测试输入已经齐全。',contextIDs:['profile'],requestID:randomUUID(),intent:'plan'},owner));
 const page=store.listRecords('page').find(p=>(p.data as any).title==='完整五分化程序测试');assert.ok(page);
 const program=(page.data as any).trainingProgram;assert.equal(program.schedule,'cycle');assert.equal(program.days.length,6);assert.equal(program.days.filter((d:any)=>!d.rest).length,5);
 assert.equal(new Set(program.days.map((d:any)=>d.id)).size,6);
 for(const day of program.days.filter((d:any)=>!d.rest)){assert.equal(day.template.exercises.length,1);assert.equal(day.template.exercises[0].setCount,3);assert.equal(day.template.exercises[0].targetReps,10);assert.equal(day.template.exercises[0].targetWeightKg,undefined);}
 const analysis=await complete(store.createTask({prompt:'这是只读综合复盘接口测试，不是健康建议。请读取刚创建的完整计划和 actual，summary 明确写出计划有5个训练日和1个休息日、实际完成1组，并逐字包含“实测标记 T8316”。以实际读到的两条资料版本作为 evidence。只读，不修改资料，不追问。',contextIDs:[page.id,'actual'],conversationID:first.task.conversationID,requestID:randomUUID(),intent:'analysis'},owner));
 assert.match(analysis.result.summary,/实测标记 T8316/);assert.ok(analysis.result.evidence?.some(e=>e.recordID===page.id));assert.ok(analysis.result.evidence?.some(e=>e.recordID==='actual'));assert.equal(store.changes(analysis.task.id).length,0);assert.notEqual(first.task.threadID,analysis.task.threadID);
 writeFileSync(resolve(root,'receipt.json'),JSON.stringify({status:'passed',verifiedAt:new Date().toISOString(),isolated:true,observations,program:page},null,2),{mode:0o600});
 writeFileSync('validation/latest-training-agent.txt',root);
 console.log('完整计划与复盘模型联调通过：'+root);
}catch(error){writeFileSync(resolve(root,'failure.json'),JSON.stringify({error:String(error),observations},null,2),{mode:0o600});throw error;}
finally{child.kill('SIGTERM');await wait(600);await app.close();}
