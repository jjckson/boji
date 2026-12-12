import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { connectMCP } from './mcp-client.js';
import { taskContext } from '../service/agent-data.js';
import { findRecords, readConversation } from '../service/workspace-queries.js';
import { codexConnection, mergeCodexConnection, claudeConnection, mergeClaudeConnection } from '../scripts/connector-config.js';

function fixture(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-ecosystem-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('接口测试手机','owner'),agent=store.createClient('接口测试外部入口','agent'),worker=store.createClient('接口测试 Mac','worker');
  return {store,app,owner,agent,worker,close:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
const page=(body='这是接口测试，不代表真实资料')=>({title:'接口测试资料',category:'note',body,active:false,linkedRecordIDs:[]});
const result=(recordID?:string,version=1)=>({schemaVersion:'1.0',summary:'这是接口测试：结果已交回波吉。',questions:[],referencedRecordIDs:recordID?[recordID]:[],evidence:recordID?[{recordID,version}]:[]});
async function value(client:any,name:string,args:unknown={}){const response=await client.callTool({name,arguments:args});assert.notEqual(response.isError,true,JSON.stringify(response.content));return response.structuredContent as any;}

test('三个生态来源字段的隔离 MCP 回写流程；修改关联任务且不重复执行',async()=>{
  const f=fixture(),client=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token});
  try{
    assert.match(client.getInstructions()??'',/finish_external_task/);
    const { tools } = await client.listTools();
    for (const tool of tools.filter(t => t.annotations?.readOnlyHint && t.name !== 'read_attachment')) {
      assert.equal(tool.outputSchema?.type, 'object', tool.name);
    }
    for(const provider of ['codex','chatgpt','claude']){
      const input={prompt:'接口测试：保存资料并交回结果',provider,requestID:'begin-'+provider};
      const {task}=await value(client,'begin_external_task',input);
      assert.equal(task.origin,'external');assert.equal(task.provider,provider);assert.equal(task.status,'running');assert.equal(task.leaseToken,undefined);
      assert.equal((await value(client,'begin_external_task',input)).task.id,task.id);
      const cursor=f.store.changeCursor;
      const saved=await value(client,'save_page',{taskID:task.id,id:'page-'+provider,data:page(),expectedVersion:0,requestID:'save-'+provider});
      await value(client,'report_external_progress',{taskID:task.id,requestID:'progress-'+provider,summary:'接口测试：已保存，正在核对。'});
      const output={taskID:task.id,requestID:'finish-'+provider,result:result(saved.id)};
      const finished=await value(client,'finish_external_task',output);
      assert.equal(finished.task.status,'succeeded');assert.equal(finished.changes.length,1);assert.equal(finished.changes[0].taskID,task.id);
      assert.deepEqual((await value(client,'finish_external_task',output)),finished);
      const sync=await f.app.inject({url:'/v1/sync?after='+cursor,headers:{authorization:'Bearer '+f.owner.token}});
      assert.equal(sync.json().records[0].id,saved.id);
      const tasks=await f.app.inject({url:'/v1/tasks',headers:{authorization:'Bearer '+f.owner.token}});
      assert.ok(tasks.json().tasks.some((t:any)=>t.id===task.id&&JSON.parse(t.result).summary.includes('交回波吉')));
      assert.equal(f.store.claim(f.worker),null);
    }
    const own=f.store.createTask({prompt:'接口测试 App 任务',contextIDs:[],requestID:'app-task'},f.owner);
    f.store.beginExternal({prompt:'接口测试同时执行',provider:'claude',requestID:'another'},f.agent);
    assert.equal(f.store.claim(f.worker)?.id,own.id);
  }finally{await client.close();await f.close();}
});

test('Codex 与 Claude 配置只更新波吉连接，保留其他服务器且不写入令牌',()=>{
  const current='model = "test-model"\n[mcp_servers.other]\ncommand = "other"\n[mcp_servers.boji]\ncommand = "old"\n[mcp_servers.boji.env]\nOLD = "old"\n[features]\nflag = true\n';
  const merged=mergeCodexConnection(current,codexConnection('/node','/bridge','com.boji.desktop.codex'));
  assert.match(merged,/model = "test-model"/);assert.match(merged,/\[mcp_servers.other\]/);assert.match(merged,/\[features\]/);
  assert.doesNotMatch(merged,/command = "old"/);assert.equal((merged.match(/\[mcp_servers.boji\]/g)??[]).length,1);
  const other={mcpServers:{other:{command:'other'}},preferences:{keep:true}};
  const claude=mergeClaudeConnection(other,claudeConnection('/node','/bridge','com.boji.desktop.claude'));
  assert.deepEqual(claude.mcpServers.other,other.mcpServers.other);assert.deepEqual(claude.preferences,other.preferences);
  assert.doesNotMatch(JSON.stringify(claude),/Bearer|token/);
});

test('外部任务拒绝越权、暂停和停止后的写入；无任务写入不能形成无关联修改',async()=>{
  const f=fixture(),client=await connectMCP(f.app,{authorization:'Bearer '+f.agent.token});
  try{
    const {task}=await value(client,'begin_external_task',{prompt:'接口测试',provider:'codex',requestID:'begin'});
    const other=f.store.createClient('另一外部入口','agent');
    assert.throws(()=>f.store.progressExternal({taskID:task.id,requestID:'attack',summary:'越权'},other),(e:any)=>e.code==='external_task_owner');
    const args={id:'record',data:page(),expectedVersion:0,requestID:'save'};
    assert.equal((await client.callTool({name:'save_page',arguments:args})).isError,true);
    f.store.setSetting('agentPaused','true');
    assert.equal((await client.callTool({name:'save_page',arguments:{...args,taskID:task.id}})).isError,true);
    f.store.setSetting('agentPaused','false');f.store.cancel(task.id);
    assert.equal((await client.callTool({name:'save_page',arguments:{...args,taskID:task.id}})).isError,true);
    assert.equal(f.store.listRecords().length,0);
  }finally{await client.close();await f.close();}
});

test('外部入口中断后任务过期并拒绝写入，已有修改继续保留',async()=>{
  const f=fixture();try{
    const task=f.store.beginExternal({prompt:'接口测试中断',provider:'codex',requestID:'begin'},f.agent);
    f.store.saveRecord({id:'retained',kind:'page',data:page(),expectedVersion:0,requestID:'save'},{actor:f.agent,taskID:task.id});
    f.store.db.prepare('UPDATE tasks SET lease_expires=? WHERE id=?').run(Date.now()-1,task.id);
    f.store.expireLeases();assert.equal(f.store.getTask(task.id).status,'interrupted');
    assert.throws(()=>f.store.saveRecord({id:'retained',kind:'page',data:page('不得覆盖'),expectedVersion:1,requestID:'late'},{actor:f.agent,taskID:task.id}),(e:any)=>e.code==='task_stopped');
    assert.equal(f.store.getRecord('retained').version,1);
  }finally{await f.close();}
});

test('事务回滚不会向实时流广播尚未提交的数据',async()=>{
  const f=fixture();try{
    let updates=0;f.store.updates.on('update',()=>updates++);
    assert.throws(()=>f.store.transaction(()=>{f.store.setSetting('agentPaused','true');throw new Error('接口测试回滚');}));
    await new Promise(resolve=>setImmediate(resolve));
    assert.equal(f.store.paused,false);assert.equal(updates,0);
  }finally{await f.close();}
});

test('结果回写处理待补充与失败，并拒绝不存在的证据版本和额外聊天字段',async()=>{
  const f=fixture();try{
    const task=f.store.beginExternal({prompt:'接口测试',provider:'claude',requestID:'begin'},f.agent);
    assert.throws(()=>f.store.finishExternal({taskID:task.id,requestID:'invalid',result:{...result(),chatHistory:'无关聊天'}},f.agent));
    const needs=f.store.finishExternal({taskID:task.id,requestID:'questions',result:{...result(),questions:['接口测试：请补充条件。']}},f.agent);
    assert.equal(needs.task.status,'needs_input');
    const next=f.store.beginExternal({prompt:'接口测试补充',provider:'claude',conversationID:task.conversationID,requestID:'followup'},f.agent);
    f.store.saveRecord({id:'test',kind:'page',data:page(),expectedVersion:0,requestID:'seed'},{actor:f.owner});
    assert.throws(()=>f.store.finishExternal({taskID:next.id,requestID:'bad-version',result:result('test',99)},f.agent),(e:any)=>e.code==='invalid_evidence');
    const failed=f.store.finishExternal({taskID:next.id,requestID:'failed',status:'failed',error:'接口测试：任务中断。'},f.agent);
    assert.equal(failed.task.result,null);assert.equal(failed.task.status,'failed');
  }finally{await f.close();}
});

test('资料分页和时间筛选覆盖全部记录与归档；分页期间修改返回冲突',async()=>{
  const f=fixture();try{
    for(let i=0;i<12;i++)f.store.saveRecord({id:'workout-'+i,kind:'workout',data:{title:'接口测试',occurredAt:new Date(Date.UTC(2026,9,i+1)).toISOString(),status:'planned',notes:'测试',exercises:[]},expectedVersion:0,requestID:'seed-'+i},{actor:f.owner});
    f.store.archiveRecord('workout-0',1,'archive',{actor:f.owner});
    let token:string|undefined;const ids:string[]=[];
    do{const page=findRecords(f.store,{kind:'workout',includeArchived:true,limit:3,pageToken:token});ids.push(...page.records.map(record=>record.id));token=page.nextPageToken??undefined;}while(token);
    assert.equal(ids.length,12);assert.equal(new Set(ids).size,12);
    assert.equal(findRecords(f.store,{kind:'workout',from:'2026-10-03T00:00:00Z',to:'2026-10-05T23:59:59Z'}).total,3);
    const first=findRecords(f.store,{limit:2});f.store.saveRecord({id:'new',kind:'page',data:page(),expectedVersion:0,requestID:'new'},{actor:f.owner});
    assert.throws(()=>findRecords(f.store,{limit:2,pageToken:first.nextPageToken!}),(e:any)=>e.code==='workspace_changed');
  }finally{await f.close();}
});

test('上下文声明省略范围并展开关联正文；完整会话分页无截断，外部入口可续接 App 会话',async()=>{
  const f=fixture();try{
    f.store.saveRecord({id:'linked',kind:'page',data:page('完整说明'.repeat(1100)),expectedVersion:0,requestID:'linked'},{actor:f.owner});
    f.store.saveRecord({id:'plan',kind:'page',data:{...page(),active:true,linkedRecordIDs:['linked']},expectedVersion:0,requestID:'plan'},{actor:f.owner});
    let conversationID:string|undefined;
    for(let i=0;i<8;i++){
      const task=f.store.createTask({prompt:'完整请求'.repeat(1100),contextIDs:['plan'],requestID:'turn-'+i,...(conversationID?{conversationID}:{})},f.owner),claimed=f.store.claim(f.worker)!;
      f.store.finish(task.id,claimed.leaseToken!,f.worker,'succeeded',JSON.stringify({...result(),summary:'完整结果'.repeat(1100)}),null);conversationID=task.conversationID;
    }
    const task=f.store.beginExternal({prompt:'接口测试继续 App 会话',provider:'codex',conversationID,requestID:'external'},f.agent);
    const context=taskContext(f.store,f.store.getTask(task.id));
    assert.equal(context.linkedRecords[0].data&&JSON.stringify(context.linkedRecords[0].data).includes('完整说明'),true);
    assert.equal(context.coverage.conversation.total,8);assert.equal(context.coverage.conversation.included,5);assert.equal(context.coverage.conversation.contentTruncated,true);
    let beforeID:string|undefined;const turns:any[]=[];
    do{const page=readConversation(f.store,{conversationID,limit:3,beforeID});turns.push(...page.turns);beforeID=page.nextBeforeID??undefined;}while(beforeID);
    assert.equal(turns.length,9);assert.equal(new Set(turns.map(turn=>turn.id)).size,9);
    assert.equal(turns.filter(turn=>turn.origin==='app').every(turn=>turn.prompt.length===4400&&JSON.parse(turn.result).summary.length===4400),true);
    assert.equal(turns.every(turn=>turn.leaseToken===undefined),true);
  }finally{await f.close();}
});

test('实时流在提交后立即发送版本；不发送正文，断线清理订阅且未鉴权不可连接',async()=>{
  const f=fixture();try{
    f.app.addHook('preHandler',async(request,reply)=>{
      if(request.url==='/v1/updates'&&request.headers.authorization==='Bearer '+f.owner.token){
        setImmediate(()=>{
          f.store.saveRecord({id:'push',kind:'page',data:page('不应在事件中泄露正文'),expectedVersion:0,requestID:'push'},{actor:f.owner});
          queueMicrotask(()=>reply.raw.end());
        });
      }
    });
    assert.equal((await f.app.inject({url:'/v1/updates'})).statusCode,401);
    const baseline=f.store.updates.listenerCount('update');
    const started=Date.now(),response=await f.app.inject({url:'/v1/updates',headers:{authorization:'Bearer '+f.owner.token}});
    assert.equal(response.statusCode,200);assert.match(String(response.headers['content-type']),/text\/event-stream/);
    const updates=response.body.split('\n').filter(line=>line.startsWith('data: ')).map(line=>JSON.parse(line.slice(6)));
    assert.ok(updates.some(update=>update.recordsCursor===1));assert.ok(Date.now()-started<1000);
    assert.doesNotMatch(response.body,/不应在事件中泄露正文/);assert.equal(f.store.updates.listenerCount('update'),baseline);
  }finally{await f.close();}
});
