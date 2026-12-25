import {pickup,sendReply} from '../service/reply-channel.js';
import {test,type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as uid} from 'node:crypto';
import {mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {setTimeout as sleep} from 'node:timers/promises';
import {Store} from '../service/store.js';
import {createApp} from '../service/app.js';
import {connectMCP} from '../service/local-mcp-client.js';
const path='/v1/collaboration/checks';
const key='synthetic_value_1234';
const fields={url:'https://api2.cursor.sh/boji-fixture',authorization:'Authorization: Bearer '+key};
async function setup(t:TestContext,disabled=false){
  const dir=mkdtempSync(join(tmpdir(),'boji-check-')),db=new Store(dir);
  const phone=db.createClient('test','owner'),bot=db.createClient('grok','agent',{access:'read',kinds:['workout']}),other=db.createClient('other','agent');
  const sent:{body:any;authorization:string}[]=[];
  const app=createApp(db,{hooks:disabled?false:{quietMs:20,retryMs:[],send:async d=>{
    sent.push({body:JSON.parse(d.body),authorization:d.headers.authorization});return {status:200};
  }}});
  const auth=(token:string)=>({authorization:'Bearer '+token});
  const mcp=await connectMCP(app,auth(bot.token));
  t.after(async()=>{await mcp.close();await app.close();rmSync(dir,{recursive:true,force:true});});
  const start={actorID:bot.id,requestID:uid(),grok:fields};
  async function api(url:string,payload?:object,status=200,token=phone.token){
    const res=await app.inject({method:payload?'POST':'GET',url,payload,headers:auth(token)});
    assert.equal(res.statusCode,status,res.body);assert(!res.body.includes(key));
    return res.json();
  }
  async function post(){
    const check=await api(path,start);
    for(let i=0;!sent.length&&i<100;i++)await sleep(10);
    assert.equal(sent.length,1);
    return {check,event:sent[0].body,status:()=>api(path+'/'+check.id)};
  }
  async function reply(event:any,value:string){
    const r=await mcp.callTool({name:'claim_request',arguments:{id:event.requestID,expectedRevision:event.revision,requestID:event.deliveryID}});
    assert(!r.isError);
    const taskID=(r.structuredContent as any).task.id;
    assert.equal((await api(path+'/'+event.requestID)).state,'claimed');
    const f=await mcp.callTool({name:'finish_external_task',arguments:{taskID,requestID:uid(),
      result:{schemaVersion:'1.0',summary:value,questions:[],referencedRecordIDs:[],evidence:[]}}});
    assert(!f.isError);
  }
  return {db,bot,other,api,start,post,sent,reply,phone};
}
test('首连只验证定向推送和同一接收者的完整回执，HTTP 200 不算通过',async t=>{
  const {post,api,bot,other,start,db,sent,reply}=await setup(t);
  const {event,check,status}=await post();
  assert.equal(sent[0].authorization,'Bearer '+key);
  assert.equal(event.event,'boji.request.queued');
  assert.equal(event.requestID,check.id);
  assert.match(event.deliveryID,/^bj_[0-9a-f]{24}$/);
  assert.equal((await status()).verified,false);
  assert(!JSON.stringify(db.collaboration.detail(check.id,bot)).includes(event.deliveryID));
  assert.throws(()=>db.collaboration.claim({id:check.id,expectedRevision:1,requestID:uid()},other));
  assert.deepEqual(await api(path,start),check);
  await api(path,{actorID:bot.id,hookID:check.hookID,requestID:uid()},429);
  await reply(event,'PONG '+event.deliveryID);
  const s=await status();assert.equal(s.verified,true);assert(s.sentAt&&s.claimedAt&&s.finishedAt);
  await api('/v1/collaboration/delivery',{actorID:bot.id,hookID:null});
  assert.equal((await status()).state,'binding_changed');
  assert.equal(sent.length,1);
});
test('回执编号错误时即使正常完成也不能通过',async t=>{
  const {post,reply}=await setup(t);
  const {event,status}=await post();await reply(event,'PONG '+event.requestID);
  assert.equal((await status()).state,'mismatch');
});
test('仅 owner 可用，不覆盖现有推送，拒绝非官方地址及带换行的标头',async t=>{
  const {api,start,bot,other,db}=await setup(t);
  await api(path,start,403,bot.token);
  await api(path+'/'+uid(),undefined,403,other.token);
  for(const url of ['http://api2.cursor.sh/x','https://api2.cursor.sh@invalid.example/test','https://api2.cursor.sh.example/test','https://127.0.0.1/x'])
    await api(path,{...start,grok:{...fields,url}},422);
  await api(path,{...start,grok:{...fields,authorization:key+'\nX-Test: bad'}},422);
  assert.equal(db.db.prepare('SELECT COUNT(*) n FROM agent_webhooks').get()!.n,0);
  const hook=await api('/v1/agent/webhooks',{name:'original',url:'https://example.org/events',kinds:['collaboration']});
  await api('/v1/collaboration/delivery',{actorID:bot.id,hookID:hook.webhook.id});
  await api(path,start,409);
  await api(path,{actorID:bot.id,hookID:uid(),requestID:uid()},409);
  const check=await api(path,{actorID:bot.id,hookID:hook.webhook.id,requestID:uid()});
  assert.equal(check.hookID,hook.webhook.id);
  await api(path+'/'+uid(),undefined,404);
  assert.equal(db.db.prepare('SELECT COUNT(*) n FROM agent_webhooks').get()!.n,1);
});
test('禁止未处理的旧事项随首连发送，禁用通知时不创建验证事项',async t=>{
  const {start,db,phone,bot,api}=await setup(t);
  db.collaboration.create({requestID:uid(),assignedActorID:bot.id,prompt:'旧问题'},phone);
  await api(path,start,409);
  assert.equal(db.db.prepare('SELECT COUNT(*) n FROM agent_webhooks').get()!.n,0);
  const off=await setup(t,true);await off.api(path,off.start,503);
});
test('等待超时和手动取消不误判为成功',async t=>{
  const {db,post}=await setup(t);
  const {check,status}=await post();
  db.db.prepare("UPDATE collaboration_requests SET expires='2020-01-01T00:00:00Z' WHERE id=?").run(check.id);
  assert.equal((await status()).state,'expired');
  const other=await setup(t);
  const c=await other.post();
  other.db.collaboration.change(c.check.id,'cancel',{expectedRevision:1,requestID:uid()},other.phone);
  assert.equal((await c.status()).state,'cancelled');
});

for(const outcome of ['verified','mismatch','disconnected'])test('Grokbot 首连不需要训练资料 · '+outcome,async t=>{
  const {db,api,start,sent}=await setup(t);
  const agent=db.createClient('Grokbot','agent',{via:'invite',kinds:['workout'],approval:'approved'});
  const actor=db.authenticate(agent.token);
  db.db.prepare("INSERT INTO reply_invites(invite_id,provider,client_id) VALUES(?,'grok',?)").run(uid(),actor.id);
  const request={...start,actorID:actor.id};
  await api('/v1/collaboration/requests',{assignedActorID:actor.id,prompt:'ordinary',requestID:uid()},403);
  const check=await api(path,request);
  assert.deepEqual(await api(path,request),check);
  for(let i=0;!sent.length&&i<100;i++)await sleep(10);
  assert.equal(sent.length,1);
  const event=sent[0].body;
  assert.equal((await api(path+'/'+check.id)).verified,false);
  assert.equal(pickup(db,actor,{}).state,'empty');
  const args={requestID:event.requestID,revision:1};
  const result=pickup(db,actor,args);
  assert.ok('taskID' in result && 'question' in result && 'baseVersion' in result);
  assert.ok(result.taskID);
  assert.ok(String(result.question).includes('boji_reply'));
  assert.ok(!JSON.stringify(result).includes(event.deliveryID));
  assert.deepEqual(pickup(db,actor,args),result);
  const reply={taskID:result.taskID,baseVersion:1,summary:'PONG '+(outcome==='mismatch'?event.requestID:event.deliveryID)};
  assert.throws(()=>sendReply(db,actor,{...reply,question:'change?'}));
  assert.throws(()=>sendReply(db,actor,{...reply,baseVersion:2}));
  if(outcome==='disconnected'){
    await api('/v1/collaboration/delivery',{actorID:actor.id,hookID:null});
    assert.throws(()=>sendReply(db,actor,reply));
  }else sendReply(db,actor,reply);
  const status=await api(path+'/'+check.id);
  assert.equal(status.state,outcome==='disconnected'?'binding_changed':outcome);
  assert.equal(status.verified,outcome==='verified');
  assert.equal(db.db.prepare('SELECT COUNT(*) n FROM grok_pending_hooks').get()!.n,outcome==='verified'?0:1);
  assert.equal(db.db.prepare('SELECT COUNT(*) n FROM records').get()!.n,0);
});
