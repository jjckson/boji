import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { taskResultSchema, type Task } from '../service/schema.js';
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync, readFileSync, readdirSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { setTimeout as wait } from 'node:timers/promises';
import assert from 'node:assert/strict';

const root=resolve('validation/models-'+Date.now());mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store);
const owner=store.createClient('模型接口测试','owner'),worker=store.createClient('模型测试 Mac','worker');
const baseURL='http://127.0.0.1:8788',headers={Authorization:'Bearer '+owner.token,'Content-Type':'application/json'};
const seed={title:'模型逐组接口测试',occurredAt:new Date().toISOString(),status:'in_progress',notes:'这是接口测试，不代表真实训练或饮食建议。',exercises:[{id:'test-ex',name:'腿举机',kind:'strength',catalogID:'leg-press',equipment:'腿举机',bodyPart:'legs',targets:{weightKg:40,reps:8},sets:[{id:'test-set-1',completed:false},{id:'test-set-2',completed:false},{id:'test-set-3',completed:false}]}]};
store.saveRecord({id:'test-workout',kind:'workout',data:seed,expectedVersion:0,requestID:'seed-workout'},{actor:owner});
store.saveRecord({id:'profile',kind:'profile',data:{goal:'仅用于接口测试：每周两次全身器械训练，每次 45 分钟。',trainingPreferences:'接口参数：仅使用腿举、坐姿推胸、高位下拉；不做有氧。本次计划重量依据测试记录，未知留空。',dietPreferences:'这是接口测试，不生成饮食建议。',notes:'以下测试数据不是用户个人健康资料。'},expectedVersion:0,requestID:'seed-profile'},{actor:owner});
let updatedAfterContext=false,lunaID='';
app.addHook('preHandler',async(request)=>{
  const body=request.body as any;
  if(request.url==='/mcp'&&body?.method==='tools/call'&&body.params?.name==='get_workout_progress'&&request.headers['x-boji-task-id']===lunaID&&!updatedAfterContext) {
    assert.ok(store.events(lunaID).some(event=>event.type==='tool'&&(event.payload as any).tool==='get_context'&&(event.payload as any).state==='completed'),'应先读取旧上下文，再测试用户更新。');
    updatedAfterContext=true;
    const record=store.getRecord('test-workout'),data=structuredClone(record.data) as any;
    Object.assign(data.exercises[0].sets[0],{completed:true,weightKg:47,reps:9,exertion:7,notes:'首次实时标记 A5937'});
    const response=await fetch(baseURL+'/v1/records',{method:'POST',headers,body:JSON.stringify({id:record.id,kind:'workout',data,expectedVersion:record.version,requestID:randomUUID()})});
    assert.equal(response.status,200);
  }
});
await app.listen({port:8788,host:'127.0.0.1'});
const config=resolve(root,'worker.secret.json');writeFileSync(config,JSON.stringify({baseURL,token:worker.token,id:worker.id}),{mode:0o600});
const child=spawn(process.execPath,['--import','tsx','worker/main.ts'],{cwd:resolve('.'),env:{...process.env,BOJI_WORKER_CONFIG:config,BOJI_AGENT_DIR:resolve(root,'agent'),BOJI_TASK_TIMEOUT_MS:'300000'},stdio:['ignore','pipe','pipe']});
let log='';for(const stream of [child.stdout,child.stderr])stream?.on('data',chunk=>{log+=chunk.toString();writeFileSync(resolve(root,'worker.log'),log,{mode:0o600});});
const observations:any[]=[];
async function request(path:string,body:unknown) {
  const response=await fetch(baseURL+path,{method:'POST',headers,body:JSON.stringify(body)});
  assert.equal(response.status,200,await response.clone().text());return response.json() as Promise<Task>;
}
function observedModel(task:Task) {
  // Inspect only this test's own Codex thread; never scan unrelated transcript contents.
  const sessionRoot=resolve(process.env.CODEX_HOME??resolve(process.env.HOME??'','.codex'),'sessions');
  for(const offset of [0,-1,1]) {
    const date=new Date(Date.parse(task.createdAt)+offset*86400000).toISOString().slice(0,10),dir=resolve(sessionRoot,...date.split('-'));
    if(!existsSync(dir))continue;
    const file=readdirSync(dir).find(name=>name.endsWith(task.threadID+'.jsonl'));
    if(!file)continue;
    const turns=readFileSync(resolve(dir,file),'utf8').split('\n').filter(Boolean).map(line=>JSON.parse(line)).filter(item=>item.type==='turn_context');
    assert.ok(turns.length,'缺少 Codex 实际回合元数据。');
    return {model:turns.at(-1).payload.model,reasoningEffort:turns.at(-1).payload.effort,source:'own_codex_turn_context'};
  }
  throw new Error('未找到本次测试线程的模型证据。');
}
async function completed(task:Task) {
  const deadline=Date.now()+320000;
  while(Date.now()<deadline) {
    const current=store.getTask(task.id);
    if(!['queued','running'].includes(current.status)) {
      assert.equal(current.status,'succeeded',current.error??JSON.stringify(current.result));
      const output=taskResultSchema.parse(JSON.parse(current.result!)),actual=observedModel(current);
      assert.equal(actual.model,current.model,'实际执行模型与指定模型不一致。');
      assert.equal(output.schemaVersion,'1.0');assert.ok(current.execution);
      observations.push({taskID:current.id,conversationID:current.conversationID,threadID:current.threadID,intent:current.intent,requestedModel:current.model,actualModel:actual,execution:current.execution,output,tools:store.events(current.id).filter(event=>event.type==='tool'&&(event.payload as any).state==='completed').map(event=>(event.payload as any).tool)});
      console.log(current.model+' 完成：'+Math.round(current.execution!.durationMs/1000)+' 秒，'+current.execution!.toolCalls+' 次工具调用。');
      return {task:current,output};
    }
    await wait(1000);
  }
  throw new Error('模型任务超时：'+task.model);
}
try {
  console.log('开始隔离测试：真实 Luna 逐组反馈、Terra 完整计划、Sol 综合复盘。');
  const luna=await request('/v1/tasks',{prompt:'这是接口测试。先调用 get_context，再调用 get_workout_progress 读取 test-workout。只读反馈，不修改资料。请在 summary 中逐字报告第 1 组最新备注，并说明该组是否完成、实际重量次数和力竭指数。其他组仍未知。下一步仅写“继续按测试流程操作”，不制定健康建议，不需要追问。',contextIDs:['test-workout'],requestID:randomUUID(),intent:'routine',focus:{workoutID:'test-workout',exerciseID:'test-ex',setID:'test-set-1'}});
  lunaID=luna.id;
  const first=await completed(luna);assert.equal(updatedAfterContext,true);assert.match(first.output.summary,/首次实时标记 A5937/);assert.equal(first.output.setFeedback?.recordVersion,2);assert.equal(first.output.setFeedback?.completed,true);assert.equal(store.changes(luna.id).length,0);
  const record=store.getRecord('test-workout'),data=structuredClone(record.data) as any;
  Object.assign(data.exercises[0].sets[0],{weightKg:49,reps:6,exertion:9,notes:'追问实时标记 B7081'});
  const update=await fetch(baseURL+'/v1/records',{method:'POST',headers,body:JSON.stringify({id:record.id,kind:'workout',data,expectedVersion:record.version,requestID:randomUUID()})});assert.equal(update.status,200);
  const second=await completed(await request('/v1/tasks/'+luna.id+'/messages',{prompt:'继续只读接口测试。用户记录已经更新，必须重新调用 get_workout_progress。summary 逐字报告当前最新备注、实际重量次数和力竭指数，不沿用之前的数据，不修改资料，不需要提问。',requestID:randomUUID()}));
  assert.match(second.output.summary,/追问实时标记 B7081/);assert.equal(second.output.setFeedback?.recordVersion,3);assert.equal(first.task.threadID,second.task.threadID);assert.equal(store.changes(second.task.id).length,0);
  assert.equal(second.task.execution?.usageScope,'turn');
  assert.equal(second.task.execution!.inputTokens,second.task.execution!.sdkInputTokens!-first.task.execution!.sdkInputTokens!);
  if(process.argv.includes('--routine-only')) {
    writeFileSync(resolve(root,'receipt.json'),JSON.stringify({verifiedAt:new Date().toISOString(),status:'passed',routineOnly:true,isolated:true,liveReadAfterInitialContext:true,resumedThreadSeesLatest:true,observations},null,2),{mode:0o600});
    writeFileSync(resolve('validation/latest-routine-models.txt'),root);console.log('精简后的 Luna 实时逐组反馈和本次任务用量统计已通过。');
  } else {
  const title='Terra 完整计划接口测试';
  const plan=await completed(await request('/v1/tasks/'+second.task.id+'/messages',{prompt:'接口测试：按测试 profile 制定完整的下一次全身训练计划，并保存成一条 status=planned 的 workout，标题为“'+title+'”。使用 get_exercise_catalog，至少包含腿举、坐姿推胸、高位下拉，每个动作 3 组，目标次数 8，重量未知留空；所有实际参数、力竭指数、备注保持未知，completed=false。原始 test-workout 不改。仅测试数据，不代表健康建议。不需要追问。',requestID:randomUUID()}));
  assert.equal(plan.task.model,'gpt-5.6-terra');assert.notEqual(plan.task.threadID,second.task.threadID);assert.equal(plan.task.focus,null);
  const planned=store.listRecords('workout').find(item=>(item.data as any).title===title);assert.ok(planned);
  const workout=planned.data as any;assert.equal(workout.status,'planned');assert.ok(workout.exercises.length>=3);
  for(const exercise of workout.exercises){assert.ok(exercise.catalogID);assert.equal(exercise.sets.length,3);assert.equal(exercise.targets.reps,8);for(const set of exercise.sets){assert.equal(set.completed,false);assert.equal(set.weightKg,undefined);assert.equal(set.reps,undefined);assert.equal(set.exertion,undefined);}}
  const analysis=await completed(await request('/v1/tasks/'+plan.task.id+'/messages',{prompt:'只读综合复盘接口测试：比较实际 test-workout 与刚刚保存的 Terra 完整计划。通过 MCP 重新读取两条记录，summary 必须逐字包含最新备注，说明只有实际记录第 1 组完成，计划的所有组都未完成，未知重量保持未知。以资料版本作 evidence。不要改记录、不提健康建议，不需要追问。',requestID:randomUUID()}));
  assert.equal(analysis.task.model,'gpt-6.1-sol');assert.notEqual(analysis.task.threadID,plan.task.threadID);assert.match(analysis.output.summary,/追问实时标记 B7081/);assert.ok(analysis.output.evidence?.some(item=>item.recordID==='test-workout'&&item.version===3));assert.ok(analysis.output.evidence?.some(item=>item.recordID===planned.id));assert.equal(store.changes(analysis.task.id).length,0);
  writeFileSync(resolve(root,'receipt.json'),JSON.stringify({verifiedAt:new Date().toISOString(),status:'passed',isolated:true,liveReadAfterInitialContext:true,resumedThreadSeesLatest:true,crossModelConversationPreserved:true,plannedRecord:planned,observations},null,2),{mode:0o600});
  writeFileSync(resolve('validation/latest-models.txt'),root);
  console.log('三档实际模型、结构化回传、实时读取和跨档追问全部通过。');
  }
} catch(error) {
  writeFileSync(resolve(root,'failure.json'),JSON.stringify({verifiedAt:new Date().toISOString(),error:String(error),observations},null,2),{mode:0o600});throw error;
} finally {child.kill('SIGTERM');await wait(500);await app.close();}
