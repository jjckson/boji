import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { exportJSON } from '../service/import-export.js';
import { connectMCP } from './mcp-client.js';

const base={goal:'增肌',trainingPreferences:'',dietPreferences:'',notes:''};
function fixture(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-targets-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('测试手机','owner'),agent=store.createClient('测试 Agent','agent');
  const save=(data:unknown,expectedVersion:number,requestID:string)=>app.inject({method:'POST',url:'/v1/records',headers:{authorization:'Bearer '+owner.token},payload:{id:'profile',kind:'profile',data,expectedVersion,requestID}});
  return {root,store,app,owner,agent,save,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}

test('profile.nutritionTargets 可完整、部分或不填；负数、超限与多余键被拒',async()=>{
  const f=fixture();try{
    assert.equal((await f.save(base,0,'old-format')).statusCode,200);
    const full={...base,nutritionTargets:{caloriesKcal:2200,proteinG:140,carbsG:250,fatG:70,basis:'按体重 70 kg、增肌目标估算'}};
    const saved=await f.save(full,1,'full');assert.equal(saved.statusCode,200,saved.body);
    assert.deepEqual(saved.json().data.nutritionTargets,full.nutritionTargets);
    assert.equal((await f.save({...base,nutritionTargets:{proteinG:120}},2,'partial')).statusCode,200);
    assert.equal((await f.save({...base,nutritionTargets:{}},3,'empty-object')).statusCode,200);
    for(const [targets,label] of [[{proteinG:-1},'negative'],[{caloriesKcal:100001},'too-large'],[{sugarG:30},'extra-key'],[{basis:'x'.repeat(2001)},'long-basis'],[{fatG:'70'},'string']] as const){
      const rejected=await f.save({...base,nutritionTargets:targets},4,'bad-'+label);
      assert.equal(rejected.statusCode,422,label);
    }
    assert.equal(f.store.getRecord('profile').version,4);
  }finally{await f.clean();}
});
test('Agent 可通过 MCP 写入营养目标并在 get_context 读回；导出包含该字段',async()=>{
  const f=fixture(),client=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token});
  try{
    const call=async(name:string,args:Record<string,unknown>)=>{const r=await client.callTool({name,arguments:args});assert.notEqual(r.isError,true,JSON.stringify(r.content));return r.structuredContent as any;};
    const {task}=await call('begin_external_task',{prompt:'按我的体重设定蛋白质目标',provider:'claude',requestID:'targets-begin'});
    const targets={proteinG:140,basis:'用户确认：体重 70 kg × 2 g'};
    await call('save_profile',{taskID:task.id,id:'profile',data:{...base,nutritionTargets:targets},expectedVersion:0,requestID:'targets-save'});
    const context=await call('get_context',{taskID:task.id});
    assert.deepEqual(context.profile.data.nutritionTargets,targets);
    assert.match(client.getInstructions()!,/nutritionTargets/);
    assert.deepEqual((exportJSON(f.store).records.find(record=>record.kind==='profile')!.data as any).nutritionTargets,targets);
  }finally{await client.close();await f.clean();}
});
test('服务端整体替换：不含 nutritionTargets 的保存会移除该字段（手机端由 F-0 负责保留）',async()=>{
  const f=fixture();try{
    await f.save({...base,nutritionTargets:{caloriesKcal:2000}},0,'with-targets');
    const replaced=await f.save({...base,goal:'减脂'},1,'old-client');
    assert.equal(replaced.statusCode,200);
    assert.equal(replaced.json().data.nutritionTargets,undefined);
    assert.equal(replaced.json().data.goal,'减脂');
  }finally{await f.clean();}
});
