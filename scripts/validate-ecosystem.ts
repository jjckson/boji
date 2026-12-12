import assert from 'node:assert/strict';
import { mkdirSync, writeFileSync, readFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { Codex } from '@openai/codex-sdk';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { taskOutputJSONSchema } from '../service/schema.js';

// Run after deploying, from a local project task with TCP and Codex access.
// All records and execution files are isolated from the user's live workspace.
const root=resolve('validation/ecosystem-live-'+Date.now());mkdirSync(root,{recursive:true,mode:0o700});
const store=new Store(resolve(root,'data')),app=createApp(store);
const owner=store.createClient('接口测试手机','owner'),agent=store.createClient('接口测试外部 Codex','agent');
const work=resolve(root,'agent-workspace');mkdirSync(work,{recursive:true,mode:0o700});
const marker='外部任务回写接口测试-'+Date.now();
store.saveRecord({id:'test-page',kind:'page',data:{title:'外部任务接口测试',category:'note',body:'这是接口测试，不代表真实用户资料。',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'seed'},{actor:owner});
const initialCursor=store.changeCursor;
const codexPath=process.env.BOJI_CODEX_PATH??'/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex';
if(!existsSync(codexPath))throw new Error('找不到本机 Codex。');
const shellQuote=(text:string)=>"'"+text.replaceAll("'","'\\''")+"'";
const wrapper=resolve(work,'codex-isolated.sh');writeFileSync(wrapper,'#!/bin/sh\nexec '+shellQuote(codexPath)+' "$@" --ignore-user-config\n',{mode:0o700});
let authStore='auto';try{authStore=/^cli_auth_credentials_store\s*=\s*"([^"]+)"/m.exec(readFileSync(resolve(process.env.HOME??'','.codex/config.toml'),'utf8'))?.[1]??'auto';}catch{}
const env=Object.fromEntries(Object.entries(process.env).filter(([key,value])=>value!==undefined&&!/^(OPENAI_API_KEY|CODEX_API_KEY|CODEX_ACCESS_TOKEN)$/.test(key))) as Record<string,string>;
env.BOJI_MCP_TOKEN=agent.token;
const abort=new AbortController(),deadline=setTimeout(()=>abort.abort(),600000);
let commitAt:number|undefined,pushAt:number|undefined,threadID:string|undefined,toolCalls:string[]=[];
let push:Promise<void>|undefined;
store.updates.on('update',()=>{if(!commitAt&&store.changeCursor>initialCursor)commitAt=Date.now();});
try{
  await app.listen({host:'127.0.0.1',port:0});
  const baseURL=app.listeningOrigin;
  const stream=await fetch(baseURL+'/v1/updates',{headers:{Authorization:'Bearer '+owner.token},signal:abort.signal});assert.equal(stream.status,200);
  push=(async()=>{
    let response=stream;
    while(!pushAt){
      const reader=response.body!.getReader(),decoder=new TextDecoder();let buffer='';
      try{while(!pushAt){const {value,done}=await reader.read();if(done)break;buffer+=decoder.decode(value,{stream:true});let end;
        while((end=buffer.indexOf('\n\n'))>=0){const message=buffer.slice(0,end);buffer=buffer.slice(end+2);const data=message.split('\n').find(line=>line.startsWith('data: '));if(data&&JSON.parse(data.slice(6)).recordsCursor>initialCursor){pushAt=Date.now();break;}}
      }}finally{await reader.cancel();}
      if(!pushAt)response=await fetch(baseURL+'/v1/updates',{headers:{Authorization:'Bearer '+owner.token},signal:abort.signal});
    }
  })();
  void push.catch(()=>{});
  const codex=new Codex({codexPathOverride:wrapper,env,config:{cli_auth_credentials_store:authStore,mcp_servers:{boji:{url:baseURL+'/mcp',bearer_token_env_var:'BOJI_MCP_TOKEN',required:true,default_tools_approval_mode:'approve',startup_timeout_sec:30,tool_timeout_sec:45}}}});
  const thread=codex.startThread({workingDirectory:work,skipGitRepoCheck:true,model:'gpt-5.6-luna',modelReasoningEffort:'low',sandboxMode:'read-only',approvalPolicy:'never',webSearchMode:'disabled',networkAccessEnabled:false,threadSource:'boji-external-validation'});
  const run=await thread.runStreamed('这是外部 Codex 调用波吉的接口测试，不代表真实训练或饮食。按照服务 instructions 自动登记 provider=codex 的外部任务，prompt 为“接口测试：更新测试页并交回结果”，contextIDs 包含 test-page。先 get_context 传 taskID，再读取 test-page；用 save_page 把 body 改成“'+marker+'”，其余字段保留，写入传 taskID/expectedVersion/requestID。保存后核对版本，再必须调用 finish_external_task，把 summary、空 questions、引用的 test-page 和正确版本交回 App。不要只在最终聊天中报告，不修改本机文件。最后返回 schemaVersion=1.0 的简短中文结果。',{outputSchema:taskOutputJSONSchema,signal:abort.signal});
  for await(const event of run.events){if(event.type==='thread.started')threadID=event.thread_id;if(event.type==='item.completed'&&event.item.type==='mcp_tool_call')toolCalls.push(event.item.tool);if(event.type==='turn.failed'||event.type==='error')throw new Error(event.type==='error'?event.message:event.error.message);}
  await push;
  const tasks=store.taskRows().filter(task=>task.origin==='external');assert.equal(tasks.length,1);assert.equal(tasks[0].status,'succeeded');
  assert.equal((store.getRecord('test-page').data as any).body,marker);assert.equal(store.getRecord('test-page').version,2);
  assert.equal(store.changes(tasks[0].id).length,1);assert.ok(toolCalls.includes('begin_external_task'));assert.ok(toolCalls.includes('finish_external_task'));
  assert.ok(commitAt&&pushAt);assert.ok(pushAt-commitAt<1000);
  const sync=await fetch(baseURL+'/v1/sync?after='+initialCursor,{headers:{Authorization:'Bearer '+owner.token}}).then(response=>response.json()) as any;
  assert.equal(sync.records[0].version,2);
  writeFileSync(resolve(root,'receipt.json'),JSON.stringify({status:'passed',verifiedAt:new Date().toISOString(),isolated:true,realCodex:true,phoneUISyncVerified:false,threadID,toolCalls,externalTaskID:tasks[0].id,recordVersion:2,taskResult:JSON.parse(tasks[0].result!),pushDelayMs:pushAt-commitAt},null,2),{mode:0o600});
  console.log('真实外部 Codex 自动登记、修改、交回结果和 HTTP 实时推送已通过。证据：'+root);
}catch(error){writeFileSync(resolve(root,'failure.json'),JSON.stringify({status:'failed',error:String(error),threadID,toolCalls},null,2),{mode:0o600});throw error;}
finally{clearTimeout(deadline);abort.abort();await push?.catch(()=>{});await app.close();}
