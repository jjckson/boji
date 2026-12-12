import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { recordAccess } from '../service/agent-access.js';

test('Agent 统计覆盖全部修改而非动态首页，隔离身份并排除隐藏测试和撤销的连接',async()=>{
 const root=mkdtempSync(resolve(tmpdir(),'boji-summary-')),store=new Store(root),app=createApp(store,{hooks:false});
 try{
  const owner=store.createClient('手机','owner'),agent=store.createClient('Muse','agent'),other=store.createClient('Grok','agent');
  const task=store.beginExternal({provider:'other',prompt:'合成统计验收',contextIDs:[],requestID:randomUUID()},agent);
  for(let i=0;i<45;i++)store.saveRecord({id:'note',kind:'page',data:{title:'计划',category:'note',body:String(i),linkedRecordIDs:[],active:false},expectedVersion:i,requestID:randomUUID()},{actor:agent,taskID:task.id});
  const hidden=store.db.prepare('SELECT id FROM changes ORDER BY seq LIMIT 1').get() as any;
  store.db.prepare('INSERT INTO agent_activity_hidden(change_id) VALUES(?)').run(hidden.id);
  const old=store.db.prepare('SELECT id FROM changes ORDER BY seq LIMIT 1 OFFSET 1').get() as any;
  store.db.prepare('UPDATE changes SET created_at=? WHERE id=?').run('2020-01-01T00:00:00.000Z',old.id);
  recordAccess(store,agent.id,'get_context');recordAccess(store,agent.id,'get_context');recordAccess(store,agent.id,'save_page');
  recordAccess(store,other.id,'list_records');
  const headers={authorization:'Bearer '+owner.token};
  const r=await app.inject({url:'/v1/agent/summary',headers});assert.equal(r.statusCode,200,r.body);
  const body=r.json();assert.equal(body.agents.length,2);assert.equal(body.totals.calls,4);assert.equal(body.totals.changes,43);
  const a=body.agents.find((a:any)=>a.connection.id===agent.id);assert.equal(a.changes7d,43);assert.equal(a.records7d,1);assert.equal(a.connection.calls7d,3);
  assert.ok(!r.body.includes(agent.token));assert.ok(!r.body.includes('token_hash'));
  assert.equal((await app.inject({url:'/v1/agent/summary',headers:{authorization:'Bearer '+agent.token}})).statusCode,403);
  assert.equal((await app.inject({url:'/v1/agent/summary'})).statusCode,401);
  store.revokeClient(other.id,owner);
  const after=(await app.inject({url:'/v1/agent/summary',headers})).json();assert.equal(after.agents.length,1);assert.equal(after.totals.calls,3);
 }finally{await app.close();rmSync(root,{recursive:true,force:true});}
});
