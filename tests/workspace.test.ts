import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { Store, DomainError } from '../service/store.js';
import { createApp } from '../service/app.js';
import type { Actor } from '../service/schema.js';

function fixture(options?:{leaseMilliseconds?:number}) {
  const root=mkdtempSync(resolve(tmpdir(),'boji-test-'));
  const store=new Store(root,options);
  const client=store.createClient('测试手机','owner'),who:Actor={id:client.id,name:client.name,role:'owner'};
  return {store,who,token:client.token,clean:()=>{store.close();rmSync(root,{recursive:true,force:true});}};
}
const page=(title:string)=>({title,category:'note' as const,body:'这是接口测试，不代表真实训练或饮食建议。',linkedRecordIDs:[],active:false});
test('重复提交只产生一次修改，同一编号不同内容被拒绝',()=>{
  const f=fixture();
  try{
    const input={id:'note',kind:'page' as const,data:page('测试'),expectedVersion:0,requestID:'create'};
    const first=f.store.saveRecord(input,{actor:f.who}),second=f.store.saveRecord(input,{actor:f.who});
    assert.deepEqual(first,second);assert.equal(f.store.changes().length,1);
    assert.throws(()=>f.store.saveRecord({...input,data:page('不同内容')},{actor:f.who}),(e:any)=>e.code==='request_reused');
  }finally{f.clean();}
});
test('冲突不会覆盖新版本，撤销也不覆盖撤销目标后的新修改',()=>{
  const f=fixture();
  try{
    f.store.saveRecord({id:'note',kind:'page',data:page('原始'),expectedVersion:0,requestID:'one'},{actor:f.who});
    const target=f.store.changes()[0].id;
    f.store.saveRecord({id:'note',kind:'page',data:page('用户新改'),expectedVersion:1,requestID:'two'},{actor:f.who});
    assert.throws(()=>f.store.saveRecord({id:'note',kind:'page',data:page('过时改动'),expectedVersion:1,requestID:'three'},{actor:f.who}),(e:any)=>e.code==='version_conflict');
    assert.throws(()=>f.store.undoChanges([target],'undo',f.who),(e:any)=>e.code==='undo_conflict');
    assert.equal((f.store.getRecord('note').data as any).title,'用户新改');
  }finally{f.clean();}
});
test('撤销一组连续修改会恢复原内容并保留新历史',()=>{
  const f=fixture();
  try{
    f.store.saveRecord({id:'note',kind:'page',data:page('原始'),expectedVersion:0,requestID:'one'},{actor:f.who});
    f.store.saveRecord({id:'note',kind:'page',data:page('Agent 改一'),expectedVersion:1,requestID:'two'},{actor:f.who});
    f.store.saveRecord({id:'note',kind:'page',data:page('Agent 改二'),expectedVersion:2,requestID:'three'},{actor:f.who});
    const ids=f.store.changes().slice(0,2).map(change=>change.id);
    f.store.undoChanges(ids,'undo',f.who);
    assert.equal((f.store.getRecord('note').data as any).title,'原始');
    assert.equal(f.store.changes().length,5);
    const sync=f.store.sync(0);assert.equal(sync.records.length,1);assert.equal(sync.records[0].version,5);
  }finally{f.clean();}
});
test('取消或过期任务不能继续写入或续租，已保存的修改不会丢失',async()=>{
  const f=fixture({leaseMilliseconds:20});
  try{
    const client=f.store.createClient('测试 Mac','worker'),worker:Actor={id:client.id,name:client.name,role:'worker'};
    const task=f.store.createTask({prompt:'接口测试',contextIDs:[],requestID:'job'},f.who);
    const claimed=f.store.claim(worker)!;assert.equal(claimed.id,task.id);
    const context={actor:worker,taskID:task.id,leaseToken:claimed.leaseToken!};
    f.store.saveRecord({id:'note',kind:'page',data:page('已保存'),expectedVersion:0,requestID:'before'},context);
    await new Promise(resolve=>setTimeout(resolve,30));
    assert.throws(()=>f.store.keepLease(task.id,claimed.leaseToken!,worker),(e:any)=>e.code==='lease_invalid');
    assert.throws(()=>f.store.saveRecord({id:'note',kind:'page',data:page('过期写入'),expectedVersion:1,requestID:'after'},context),(e:any)=>e.code==='lease_invalid');
    f.store.expireLeases();assert.equal(f.store.getTask(task.id).status,'interrupted');
    assert.equal((f.store.getRecord('note').data as any).title,'已保存');
    const next=f.store.createTask({prompt:'下一条',contextIDs:[],requestID:'next'},f.who);
    const second=f.store.claim(worker)!;f.store.cancel(next.id);
    assert.throws(()=>f.store.keepLease(next.id,second.leaseToken!,worker),(e:any)=>e.code==='lease_invalid');
  }finally{f.clean();}
});
test('HTTP 入口检查身份、配对一次性、图片格式与数据来源',async()=>{
  const f=fixture(),app=createApp(f.store);
  try{
    assert.equal((await app.inject({url:'/v1/records'})).statusCode,401);
    const pairing=f.store.createPairing('测试手机','owner');
    assert.equal((await app.inject({method:'POST',url:'/v1/pair',payload:{code:pairing.code}})).statusCode,200);
    assert.equal((await app.inject({method:'POST',url:'/v1/pair',payload:{code:pairing.code}})).statusCode,401);
    const headers={authorization:'Bearer '+f.token};
    assert.equal((await app.inject({method:'PUT',url:'/v1/attachments/test',headers:{...headers,'content-type':'image/jpeg'},payload:Buffer.from('not jpeg')})).statusCode,422);
    const response=await app.inject({method:'POST',url:'/v1/records',headers,payload:{
      id:'meal',kind:'meal',expectedVersion:0,requestID:'meal-one',data:{
        title:'测试餐',occurredAt:new Date().toISOString(),status:'candidate',notes:'接口测试',
        attachmentIDs:[],foods:[{id:'food',name:'测试食物',quantity:'未知',proteinG:{value:10,source:'agent_estimate',basis:'接口测试估算'}}],
      },
    }});
    assert.equal(response.statusCode,200);assert.equal(response.json().data.status,'candidate');
    const worker=f.store.createClient('Mac','worker');
    assert.equal((await app.inject({method:'POST',url:'/v1/tasks',headers:{authorization:'Bearer '+worker.token},payload:{prompt:'不允许',contextIDs:[],requestID:'bad'}})).statusCode,403);
    const all=await app.inject({url:'/v1/changes',headers});assert.equal(all.json().changes[0].actorRole,'owner');
  }finally{await app.close();rmSync(f.store.root,{recursive:true,force:true});}
});
test('Mac 停机的任务留在队列，暂停会停止当前任务并拒绝 Agent 写入',async()=>{
  const f=fixture(),app=createApp(f.store),headers={authorization:'Bearer '+f.token};
  try{
    const response=await app.inject({method:'POST',url:'/v1/tasks',headers,payload:{prompt:'测试',contextIDs:[],requestID:'queued'}});
    assert.equal(response.json().status,'queued');assert.equal(f.store.status().workerOnline,false);
    const client=f.store.createClient('Mac','worker'),worker:Actor={id:client.id,name:client.name,role:'worker'};
    const task=f.store.claim(worker)!;
    await app.inject({method:'PUT',url:'/v1/settings',headers,payload:{agentPaused:true}});
    assert.equal(f.store.getTask(task.id).status,'cancelled');
    const agent=f.store.createClient('Codex','agent');
    assert.throws(()=>f.store.saveRecord({id:'blocked',kind:'page',data:page('不应保存'),expectedVersion:0,requestID:'blocked'},{actor:{id:agent.id,name:agent.name,role:'agent'}}),(e:any)=>e.code==='agent_paused');
    const paused=await app.inject({url:'/v1/status',headers});assert.equal(paused.json().agentPaused,true);
  }finally{await app.close();rmSync(f.store.root,{recursive:true,force:true});}
});
test('训练开始结束时间校验、旧记录同步兼容，目标与实际逐组保留，力竭指数限于 0–10',()=>{
  const f=fixture();
  try{
    const old={title:'旧记录',occurredAt:new Date().toISOString(),status:'in_progress',notes:'',exercises:[{id:'ex',name:'腿举',kind:'strength',sets:[{id:'set',completed:false}]}]};
    f.store.saveRecord({id:'old',kind:'workout',data:old,expectedVersion:0,requestID:'old'},{actor:f.who});
    assert.deepEqual(f.store.sync(0).records[0]?.data,old);
    const timed={...old,startedAt:'2026-10-22T10:00:00.000Z',endedAt:'2026-10-22T10:45:59.000Z'};
    const timedSaved=f.store.saveRecord({id:'timed',kind:'workout',data:timed,expectedVersion:0,requestID:'timed'},{actor:f.who});
    assert.equal((timedSaved.data as any).startedAt,timed.startedAt);assert.equal((timedSaved.data as any).endedAt,timed.endedAt);
    assert.throws(()=>f.store.saveRecord({id:'backward',kind:'workout',data:{...timed,endedAt:'2026-10-22T09:59:59.000Z'},expectedVersion:0,requestID:'backward'},{actor:f.who}));
    const next={...old,status:'planned',exercises:[{...old.exercises[0],catalogID:'leg-press',equipment:'腿举机',bodyPart:'legs',targets:{weightKg:40,reps:8},sets:[{id:'set',completed:false,exertion:0,notes:'大腿前侧有发力感'}]}]};
    const saved=f.store.saveRecord({id:'plan',kind:'workout',data:next,expectedVersion:0,requestID:'plan'},{actor:f.who});
    const exercise=(saved.data as any).exercises[0];
    assert.equal(exercise.targets.weightKg,40);assert.equal(exercise.sets[0].weightKg,undefined);
    assert.equal(exercise.sets[0].completed,false);assert.equal(exercise.sets[0].exertion,0);
    assert.match(exercise.sets[0].notes,/大腿前侧/);
    assert.throws(()=>f.store.saveRecord({id:'bad',kind:'workout',data:{...next,exercises:[{...exercise,sets:[{id:'set',completed:true,exertion:11}]}]},expectedVersion:0,requestID:'bad'},{actor:f.who}));
  }finally{f.clean();}
});
test('器械识别引用已上传照片，只读执行且拒绝动作库以外的结果',async()=>{
  const f=fixture(),app=createApp(f.store),headers={authorization:'Bearer '+f.token};
  const worker=f.store.createClient('识别 Mac','worker'),who:Actor={id:worker.id,name:worker.name,role:'worker'};
  try{
    const missing=await app.inject({method:'POST',url:'/v1/tasks',headers,payload:{prompt:'看器械',contextIDs:[],requestID:'missing',purpose:'identify_equipment',attachmentIDs:[]}});
    assert.equal(missing.statusCode,422);
    const absent=await app.inject({method:'POST',url:'/v1/tasks',headers,payload:{prompt:'看器械',contextIDs:[],requestID:'absent',purpose:'identify_equipment',attachmentIDs:['missing']}});
    assert.equal(absent.statusCode,404);
    await app.inject({method:'PUT',url:'/v1/attachments/photo',headers:{...headers,'content-type':'image/jpeg'},payload:Buffer.from([255,216,255,217])});
    const payload={prompt:'看器械',contextIDs:[],requestID:'photo-task',purpose:'identify_equipment',attachmentIDs:['photo']};
    const first=await app.inject({method:'POST',url:'/v1/tasks',headers,payload});
    const repeat=await app.inject({method:'POST',url:'/v1/tasks',headers,payload});
    assert.equal(first.json().id,repeat.json().id);
    const claimed=f.store.claim(who)!;assert.deepEqual(claimed.attachmentIDs,['photo']);
    assert.throws(()=>f.store.saveRecord({id:'forbidden',kind:'page',data:page('不应修改'),expectedVersion:0,requestID:'forbidden'},{actor:who,taskID:claimed.id,leaseToken:claimed.leaseToken!}),(e:any)=>e.code==='recognition_read_only');
    const result={summary:'看见推胸机铭牌',questions:[],referencedRecordIDs:[],equipmentRecognition:{equipmentName:'推胸机',visibleText:'CHEST PRESS',confidence:'high',needsClearerPhoto:false,matches:[{catalogID:'outside-catalog',reason:'测试无效编号'}]}};
    const finish=(value:unknown)=>app.inject({method:'POST',url:'/v1/worker/tasks/'+claimed.id+'/finish',headers:{authorization:'Bearer '+worker.token},payload:{leaseToken:claimed.leaseToken,status:'succeeded',result:JSON.stringify(value),error:null}});
    assert.equal((await finish(result)).statusCode,422);
    result.equipmentRecognition.matches=[{catalogID:'machine-chest-press',reason:'可见铭牌对应坐姿推胸'}];
    assert.equal((await finish(result)).statusCode,200);
    assert.equal(f.store.changes(claimed.id).length,0);
  }finally{await app.close();rmSync(f.store.root,{recursive:true,force:true});}
});
test('旧数据库升级保留记录、设备凭据和既有任务',()=>{
  const root=mkdtempSync(resolve(tmpdir(),'boji-migration-'));
  let store=new Store(root);
  try{
    const owner=store.createClient('旧手机','owner'),actor:Actor={id:owner.id,name:owner.name,role:'owner'};
    store.saveRecord({id:'old-note',kind:'page',data:page('旧资料'),expectedVersion:0,requestID:'record'},{actor});
    const task=store.createTask({prompt:'旧任务',contextIDs:['old-note'],requestID:'task'},actor);
    store.db.exec('ALTER TABLE tasks DROP COLUMN purpose; ALTER TABLE tasks DROP COLUMN attachments_json');
    store.close();store=new Store(root);
    assert.equal((store.getRecord('old-note').data as any).title,'旧资料');
    assert.equal(store.authenticate(owner.token).id,owner.id);
    assert.equal(store.getTask(task.id).purpose,'general');
    assert.deepEqual(store.getTask(task.id).attachmentIDs,[]);
    assert.equal(store.changes().length,1);
  }finally{store.close();rmSync(root,{recursive:true,force:true});}
});
