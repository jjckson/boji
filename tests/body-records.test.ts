import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { Store, DomainError } from '../service/store.js';
import { createApp } from '../service/app.js';
import { taskContext } from '../service/agent-data.js';
import { findRecords } from '../service/workspace-queries.js';
import { parseCSV } from '../service/import-export.js';
import { connectMCP } from './mcp-client.js';

const body={occurredAt:'2026-10-24T08:00:00Z',weightKg:70.2,bodyFatPercent:18.5,source:'user',notes:''};
function fixture(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-body-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('测试手机','owner'),agent=store.createClient('测试 Agent','agent');
  const headers={authorization:'Bearer '+owner.token};
  const save=(id:string,data:unknown=body,expectedVersion=0,requestID=id)=>app.inject({method:'POST',url:'/v1/records',headers,payload:{id,kind:'body',data,expectedVersion,requestID}});
  const archive=(id:string,expectedVersion=1)=>app.inject({method:'POST',url:'/v1/records/'+id+'/archive',headers,payload:{expectedVersion,requestID:'archive-'+id}});
  return {store,app,owner,agent,headers,save,archive,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}

test('体重 schema 校验范围、来源、时间、长度与 strict；体重体脂可只填一个',async()=>{
  const f=fixture();try{
    const {weightKg,bodyFatPercent,...base}=body;
    for(const [i,data] of [body,{...base,weightKg:0.01},{...base,weightKg:500},{...base,bodyFatPercent:1},{...base,bodyFatPercent:75},{...body,source:'healthkit',healthKitUUID:'x'.repeat(100),notes:'记'.repeat(2000)},{...body,source:'agent'}].entries()){
      const response=await f.save('valid-'+i,data);assert.equal(response.statusCode,200,response.body);
    }
    const {source,...noSource}=body,{notes,...noNotes}=body;
    const invalid=[base,{...body,weightKg:0},{...body,weightKg:-1},{...body,weightKg:500.01},{...body,bodyFatPercent:0.99},{...body,bodyFatPercent:75.01},{...body,weightKg:null},{...body,weightKg:'70'},{...body,source:'scale'},noSource,noNotes,{...body,occurredAt:'昨天'},{...body,healthKitUUID:'x'.repeat(101)},{...body,notes:'记'.repeat(2001)},{...body,title:'额外字段'}];
    for(const [i,data] of invalid.entries()){
      const response=await f.save('invalid-'+i,data);assert.equal(response.statusCode,422,JSON.stringify(data));
    }
    assert.equal(f.store.listRecords('body').length,7);
  }finally{await f.clean();}
});

test('体重保存读取、幂等、版本冲突、REST 类型查询与归档增量同步',async()=>{
  const f=fixture();try{
    const first=await f.save('body-1');assert.equal(first.statusCode,200,first.body);
    assert.deepEqual((await f.save('body-1')).json(),first.json());assert.equal(f.store.changes().length,1);
    const get=await f.app.inject({url:'/v1/records/body-1',headers:f.headers});assert.deepEqual(get.json(),first.json());
    const listing=await f.app.inject({url:'/v1/records?kind=body',headers:f.headers});
    assert.equal(listing.statusCode,200,listing.body);assert.deepEqual(listing.json().records,[first.json()]);
    const sync=await f.app.inject({url:'/v1/sync?after=0',headers:f.headers});assert.deepEqual(sync.json().records,[first.json()]);
    const changed=await f.save('body-1',{...body,weightKg:71},1,'update');assert.equal(changed.statusCode,200);
    const stale=await f.save('body-1',body,1,'stale');assert.equal(stale.statusCode,409);assert.equal(stale.json().error,'version_conflict');
    const archived=await f.archive('body-1',2);assert.equal(archived.statusCode,200);assert.equal(archived.json().version,3);
    assert.deepEqual((await f.app.inject({url:'/v1/records?kind=body',headers:f.headers})).json().records,[]);
    assert.deepEqual((await f.app.inject({url:'/v1/records?kind=body&archived=true',headers:f.headers})).json().records,[archived.json()]);
    const delta=await f.app.inject({url:'/v1/sync?after='+sync.json().cursor,headers:f.headers});assert.deepEqual(delta.json().records,[archived.json()]);
  }finally{await f.clean();}
});

test('HealthKit UUID 去重覆盖更新、归档后重用、恢复与撤销；失败不产生修改',async()=>{
  const f=fixture();try{
    const data={...body,source:'healthkit',healthKitUUID:'sample-uuid'};
    assert.equal((await f.save('original',data)).statusCode,200);
    assert.equal((await f.save('original',{...data,weightKg:71},1,'update')).statusCode,200);
    const cursor=f.store.changeCursor;
    const duplicate=await f.save('duplicate',data);assert.equal(duplicate.statusCode,409);
    assert.equal(duplicate.json().error,'body_duplicate');assert.deepEqual(duplicate.json().details,{existingID:'original'});assert.equal(f.store.changeCursor,cursor);
    await f.save('other');
    const duplicateUpdate=await f.save('other',data,1,'duplicate-update');assert.equal(duplicateUpdate.statusCode,409);assert.equal(f.store.getRecord('other').version,1);
    await f.archive('original',2);const archiveChange=f.store.changes().find(change=>change.recordID==='original'&&change.reason==='archive')!;
    assert.equal((await f.save('duplicate',data)).statusCode,200);
    const restore=await f.save('original',data,3,'restore');assert.equal(restore.statusCode,409);assert.equal(f.store.getRecord('original').archived,true);
    const beforeUndo=f.store.changeCursor;
    assert.throws(()=>f.store.undoChanges([archiveChange.id],'undo-archive',f.owner),(error:unknown)=>error instanceof DomainError&&error.status===409&&error.code==='body_duplicate'&&(error.details as any).existingID==='duplicate');
    assert.equal(f.store.changeCursor,beforeUndo);assert.equal(f.store.getRecord('original').archived,true);
    await f.archive('duplicate');
    assert.equal((await f.save('original',data,3,'restore')).statusCode,200);
    // Missing UUIDs do not collide; an explicitly supplied empty string still has one owner.
    assert.equal((await f.save('no-uuid')).statusCode,200);
    assert.equal((await f.save('empty-uuid',{...body,healthKitUUID:''})).statusCode,200);
    assert.equal((await f.save('empty-duplicate',{...body,healthKitUUID:''})).statusCode,409);
  }finally{await f.clean();}
});

test('MCP save_body / get_record / list_records / get_context 通过 SDK 输出校验，动态有中文标题',async()=>{
  const f=fixture();let client:Awaited<ReturnType<typeof connectMCP>>|undefined;
  try{
    client=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token});
    const call=async(name:string,args:Record<string,unknown>)=>{const response=await client!.callTool({name,arguments:args});assert.equal(response.isError,undefined,JSON.stringify(response.content));return response.structuredContent as any;};
    const tools=(await client.listTools()).tools;
    assert.ok(tools.some(tool=>tool.name==='save_body'));
    for(const name of ['get_record','list_records','get_context']){const tool=tools.find(tool=>tool.name===name)!;assert.ok(tool.outputSchema);assert.equal(tool.annotations?.readOnlyHint,true);}
    const {task}=await call('begin_external_task',{prompt:'记录今天的体重',provider:'codex',requestID:'begin'});
    const data={...body,occurredAt:new Date().toISOString(),source:'agent'};
    for (const invalid of [{...data,source:'user'},{...data,source:'healthkit'},{...data,healthKitUUID:'sample'}]){
      const denied=await client.callTool({name:'save_body',arguments:{taskID:task.id,id:'false-origin',data:invalid,expectedVersion:0,requestID:'invalid-'+invalid.source}});
      assert.equal(denied.isError,true);
    }
    const missingTask=await client.callTool({name:'save_body',arguments:{id:'mcp-body',data,expectedVersion:0,requestID:'save'}});assert.equal(missingTask.isError,true);
    const saved=await call('save_body',{taskID:task.id,id:'mcp-body',data,expectedVersion:0,requestID:'save'});assert.equal(saved.kind,'body');
    assert.equal(saved.delivery.serverSaved,true);assert.equal(saved.delivery.phoneState,'no_registered_phone');
    const {delivery,...stored}=saved;
    assert.deepEqual(await call('get_record',{id:'mcp-body'}),stored);
    const listing=await call('list_records',{kind:'body',from:data.occurredAt,to:data.occurredAt});assert.deepEqual(listing.records,[stored]);assert.equal(listing.total,1);assert.ok(listing.readAt);assert.ok(listing.cursor);
    const context=await call('get_context',{taskID:task.id});assert.deepEqual(context.recentBody,[stored]);assert.equal(context.coverage.recentBody.total,1);
    const activity=await f.app.inject({url:'/v1/agent/activity',headers:f.headers});assert.equal(activity.statusCode,200,activity.body);
    const change=activity.json().groups.flatMap((group:any)=>group.changes).find((change:any)=>change.recordID===saved.id);assert.equal(change.recordTitle,'体重记录');assert.equal(change.recordKind,'body');
    const archived=await call('archive_record',{taskID:task.id,id:saved.id,expectedVersion:1,requestID:'archive'});assert.equal(archived.archived,true);
    assert.equal((await call('list_records',{kind:'body'})).total,0);
    assert.equal((await call('list_records',{kind:'body',includeArchived:true})).total,1);
  }finally{await client?.close();await f.clean();}
});

test('get_context 最近体重限 30 天与 60 条，按测量时间排序且 coverage 给出截断前总数',async(t)=>{
  const asOf=Date.parse('2026-10-25T00:00:00Z');t.mock.timers.enable({apis:['Date'],now:asOf});
  const f=fixture();try{
    assert.deepEqual(taskContext(f.store,null).recentBody,[]);
    const save=(id:string,occurredAt:string)=>f.store.saveRecord({id,kind:'body',data:{...body,occurredAt},expectedVersion:0,requestID:id},{actor:f.owner});
    for(let i=0;i<64;i++)save('body-'+i,new Date(asOf-i*3600000).toISOString());
    save('cutoff',new Date(asOf-30*86400000).toISOString());
    save('old',new Date(asOf-30*86400000-1).toISOString());save('future',new Date(asOf+1).toISOString());
    save('archived',new Date(asOf).toISOString());f.store.archiveRecord('archived',1,'archive',{actor:f.owner});
    const context=taskContext(f.store,null,0);
    assert.equal(context.recentBody.length,60);assert.equal(context.recentBody[0].id,'body-0');assert.equal(context.recentBody.at(-1)!.id,'body-59');
    assert.deepEqual(context.coverage.recentBody,{included:60,total:65,hasMore:true});
    assert.ok(context.recentBody.every(record=>!['old','future','archived'].includes(record.id)));
    f.store.archiveRecord('body-0',1,'archive-first',{actor:f.owner});
    const boundary=taskContext(f.store,null);assert.equal(boundary.coverage.recentBody.total,64);
    // Query dates use occurredAt (with offsets), independently of updatedAt and pagination.
    const query=findRecords(f.store,{kind:'body',from:'2026-10-24T09:00:00+08:00',to:'2026-10-24T10:00:00+08:00',limit:1});
    assert.equal(query.total,2);assert.equal(query.hasMore,true);assert.equal(query.records.length,1);
    const next=findRecords(f.store,{kind:'body',from:'2026-10-24T09:00:00+08:00',to:'2026-10-24T10:00:00+08:00',limit:1,pageToken:query.nextPageToken!});assert.equal(next.records.length,1);assert.notEqual(next.records[0].id,query.records[0].id);assert.equal(next.hasMore,false);
  }finally{await f.clean();}
});

test('JSON 导出保留体重与归档历史，body.csv 列、空值及引号换行转义正确',async()=>{
  const f=fixture();try{
    const {weightKg,bodyFatPercent,...base}=body;
    await f.save('weight-only',{...base,weightKg,notes:'晨起，备注 "原样"\n第二行,保留'});
    await f.save('fat-only',{...base,occurredAt:'2026-10-23T08:00:00Z',bodyFatPercent,source:'healthkit'});
    await f.save('archived');await f.archive('archived');
    const exported=await f.app.inject({url:'/v1/export?format=json',headers:f.headers});assert.equal(exported.statusCode,200);
    assert.equal(exported.json().records.filter((record:any)=>record.kind==='body').length,3);assert.equal(exported.json().records.find((record:any)=>record.id==='archived').archived,true);
    const csv=await f.app.inject({url:'/v1/export?format=body.csv',headers:f.headers});assert.equal(csv.statusCode,200,csv.body);assert.match(String(csv.headers['content-type']),/text\/csv/);assert.match(String(csv.headers['content-disposition']),/boji-body-/);
    assert.deepEqual(parseCSV(csv.body,','),[
      ['body_id','occurred_at','weight_kg','body_fat_percent','source','notes'],
      ['fat-only','2026-10-23T08:00:00Z','',String(bodyFatPercent),'healthkit',''],
      ['weight-only',body.occurredAt,String(weightKg),'','user','晨起，备注 "原样"\n第二行,保留'],
    ]);
  }finally{await f.clean();}
});

test('旧数据库直接打开保留原记录与表结构，可写入体重、重启读取及去重',()=>{
  const root=mkdtempSync(resolve(tmpdir(),'boji-body-legacy-'));
  const legacy=new DatabaseSync(resolve(root,'workspace.sqlite'));
  legacy.exec('CREATE TABLE records (id TEXT PRIMARY KEY,kind TEXT NOT NULL,data TEXT NOT NULL,version INTEGER NOT NULL,archived INTEGER NOT NULL DEFAULT 0,created_at TEXT NOT NULL,updated_at TEXT NOT NULL)');
  const data={title:'旧笔记',category:'note',body:'保留',linkedRecordIDs:[],active:false};
  legacy.prepare('INSERT INTO records VALUES(?,?,?,?,?,?,?)').run('old-note','page',JSON.stringify(data),4,0,body.occurredAt,body.occurredAt);
  const definition=legacy.prepare("SELECT sql FROM sqlite_master WHERE name='records'").get();legacy.close();
  let store=new Store(root);
  try{
    const owner=store.createClient('旧设备','owner');assert.deepEqual(store.getRecord('old-note').data,data);assert.equal(store.getRecord('old-note').version,4);
    const sample={...body,healthKitUUID:'persistent-sample'};
    const saved=store.saveRecord({id:'new-body',kind:'body',data:sample,expectedVersion:0,requestID:'save'},{actor:owner});
    store.close();store=new Store(root);
    assert.deepEqual(store.db.prepare("SELECT sql FROM sqlite_master WHERE name='records'").get(),definition);
    assert.equal(store.authenticate(owner.token).id,owner.id);assert.deepEqual(store.getRecord('new-body'),saved);assert.deepEqual(store.getRecord('old-note').data,data);
    assert.throws(()=>store.saveRecord({id:'duplicate',kind:'body',data:sample,expectedVersion:0,requestID:'duplicate'},{actor:owner}),(error:unknown)=>error instanceof DomainError&&error.code==='body_duplicate');
  }finally{store.close();rmSync(root,{recursive:true,force:true});}
});
