import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {randomUUID} from 'node:crypto';
import {Store} from '../service/store.js';
import {createApp} from '../service/app.js';

for(const via of ['invite','link'] as const)test(`${via}: scoped tasks, conversations, photos and write errors cannot expose other data`,async()=>{
  const root=mkdtempSync(join(tmpdir(),'boji-scope-')),store=new Store(root),app=createApp(store,{hooks:false});
  const full=store.createClient('full','agent');
  const limited=store.createClient('meal-only','agent',{via,access:'write',kinds:['meal'],approval:'approved',fingerprint:'scope-test'});
  const owner=store.createClient('phone','owner'),actor=store.authenticate(owner.token);
  let sequence=0;
  async function call(token:string,name:string,args:object){
    const response=await app.inject({method:'POST',url:'/mcp',headers:{authorization:'Bearer '+token,accept:'application/json, text/event-stream','content-type':'application/json','user-agent':'scope-test/1','mcp-protocol-version':'2025-03-26'},payload:{jsonrpc:'2.0',id:++sequence,method:'tools/call',params:{name,arguments:args}}});
    const result=response.json().result;assert.ok(result,response.body);return result;
  }
  async function allowed(name:string,args:object){const r=await call(limited.token,name,args);assert.ok(!r.isError,JSON.stringify(r));return r.structuredContent;}
  async function denied(name:string,args:object,code:string){const r=await call(limited.token,name,args);assert.equal(r.isError,true);assert.equal(JSON.parse(r.content[0].text).error,code);assert.ok(!JSON.stringify(r).includes('PRIVATE_MARKER'));}
  const begin=(extra:object={})=>({prompt:'Review meals',provider:'other',requestID:randomUUID(),...extra});
  const meal={title:'Lunch',occurredAt:new Date().toISOString(),status:'eaten',foods:[],notes:'',attachmentIDs:['meal-photo']};
  try {
    store.addAttachment('meal-photo','image/png',Buffer.from('meal'));
    store.addAttachment('private-photo','image/png',Buffer.from('PRIVATE_MARKER'));
    store.saveRecord({id:'meal',kind:'meal',data:meal,expectedVersion:0,requestID:randomUUID()},{actor});
    store.saveRecord({id:'private-note',kind:'page',data:{title:'PRIVATE_MARKER',category:'note',body:'PRIVATE_MARKER',active:false,linkedRecordIDs:[]},expectedVersion:0,requestID:randomUUID()},{actor});
    const foreign=store.beginExternal(begin({prompt:'PRIVATE_MARKER'}),store.authenticate(full.token));
    await denied('get_context',{taskID:foreign.id},'task_not_found');
    await denied('begin_external_task',begin({conversationID:foreign.conversationID}),'conversation_not_found');
    await denied('begin_external_task',begin({contextIDs:['private-note']}),'record_not_found');
    const {task}=await allowed('begin_external_task',begin({contextIDs:['meal']}));
    assert.equal((await allowed('get_context',{taskID:task.id})).relatedRecords[0].id,'meal');
    const next=(await allowed('begin_external_task',begin({conversationID:task.conversationID}))).task;
    assert.equal((await allowed('get_context',{taskID:next.id})).conversation[0].id,task.id);
    await denied('read_attachment',{id:'private-photo'},'attachment_not_found');
    assert.equal((await call(limited.token,'read_attachment',{id:'meal-photo'})).content[0].type,'image');
    // A writer must not attach an unknown photo to its own meal to acquire read access.
    await denied('save_meal',{taskID:task.id,id:'meal',data:{...meal,attachmentIDs:['private-photo']},expectedVersion:1,requestID:randomUUID()},'attachment_not_found');
    // Conflict responses previously exposed the entire out-of-scope record.
    await denied('save_meal',{taskID:task.id,id:'private-note',data:meal,expectedVersion:0,requestID:randomUUID()},'record_not_found');
    await denied('archive_record',{taskID:task.id,id:'private-note',expectedVersion:99,requestID:randomUUID()},'record_not_found');
    await denied('finish_external_task',{taskID:task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'done',questions:[],referencedRecordIDs:['private-note'],evidence:[]}},'record_not_found');
    await allowed('save_meal',{taskID:task.id,id:'meal',data:{...meal,title:'Updated lunch'},expectedVersion:1,requestID:randomUUID()});
    await allowed('finish_external_task',{taskID:task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'done',questions:[],referencedRecordIDs:['meal'],evidence:[{recordID:'meal',version:2}]}});
    // Unrestricted connections retain the established conversation and equipment-photo workflow.
    assert.ok(!(await call(full.token,'get_context',{taskID:foreign.id})).isError);
    assert.equal((await call(full.token,'read_attachment',{id:'private-photo'})).content[0].type,'image');
    store.archiveRecord('meal',2,randomUUID(),{actor});
    await denied('read_attachment',{id:'meal-photo'},'attachment_not_found');
  } finally {await app.close();rmSync(root,{recursive:true,force:true});}
});
