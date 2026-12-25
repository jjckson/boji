import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {resolve} from 'node:path';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {AccountHub} from '../service/hub.js';
import {solveHumanChallenge} from '../service/email-identity.js';
import {generateReviewer} from '../service/chatgpt/review.js';
import {pluginGateway,type Screen} from '../service/chatgpt/gateway.js';

const redirect='https://chatgpt.com/connector_platform_oauth_redirect';
const headers={'content-type':'application/json',accept:'application/json, text/event-stream'};
async function fixture(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-plugin-')),hub=new AccountHub(resolve(root,'accounts'));
  const server=createServer();server.listen(0,'127.0.0.1');await once(server,'listening');
  const origin='http://127.0.0.1:'+(server.address() as {port:number}).port;
  const issuer=origin+'/boji/chatgpt',resource=issuer+'/mcp';
  const {credentials,config}=generateReviewer();
  let code='';
  const g=pluginGateway({hub,root:resolve(root,'plugin'),issuer,review:config,redirects:[redirect],
    sender:{async send(_,value){code=value;}},
    views:{render:JSON.stringify,script:'',style:'',assets:{}}});
  server.on('request',g.app);
  async function register(uri=redirect){
    return fetch(issuer+'/register',{method:'POST',headers,body:JSON.stringify({client_name:'Boji tests',redirect_uris:[uri],grant_types:['authorization_code','refresh_token'],response_types:['code'],token_endpoint_auth_method:'none'})});
  }
  const registration=await register();
  const clientID=(await registration.json() as any).client_id;
  assert.ok(clientID);
  const verifier=randomBytes(32).toString('base64url');
  const params={client_id:clientID,redirect_uri:redirect,response_type:'code',resource,scope:'boji',state:'state-abc',code_challenge_method:'S256',code_challenge:createHash('sha256').update(verifier).digest('base64url')};
  async function begin(remembered=''){
    const r=await fetch(issuer+'/authorize?'+new URLSearchParams(params),{headers:{cookie:remembered},redirect:'manual'});
    assert.equal(r.status,200);
    const screen:Screen=JSON.parse(await r.text());
    const cookie=r.headers.get('set-cookie')!.split(';')[0];
    const submit=(action:string,fields:Record<string,string>={},cookieHeader=cookie,from=origin)=>fetch(issuer+'/consent',{
      redirect:'manual',method:'POST',body:new URLSearchParams({transaction:screen.transaction,action,...fields}),headers:{cookie:cookieHeader,origin:from}});
    return {screen,cookie,submit};
  }
  const exchange=(code:string,proof=verifier)=>fetch(issuer+'/token',{method:'POST',body:new URLSearchParams({grant_type:'authorization_code',code,redirect_uri:redirect,resource,client_id:clientID,code_verifier:proof})});
  async function complete(flow:Awaited<ReturnType<typeof begin>>){
    const r=await flow.submit('confirm');assert.equal(r.status,303);
    const url=new URL(r.headers.get('location')!);
    assert.equal(url.searchParams.get('state'),'state-abc');assert.equal(url.searchParams.get('iss'),issuer);
    assert.equal(url.origin+url.pathname,redirect);
    const value=url.searchParams.get('code')!;
    const result=await exchange(value);
    assert.equal(result.status,200);
    const tokens=await result.json() as any;
    return {...tokens,authorization:value,remember:r.headers.getSetCookie().find(x=>x.startsWith('boji_plugin_session='))?.split(';')[0]};
  }
  async function demo(){
    const flow=await begin();
    const r=await flow.submit('review',credentials);
    assert.equal((await r.json() as Screen).page,'consent');
    return complete(flow);
  }
  let id=0;
  async function rpc(token:string,method:string,params:object={}){
    return fetch(resource,{method:'POST',headers:{...headers,authorization:'Bearer '+token},body:JSON.stringify({jsonrpc:'2.0',id:++id,method,params})});
  }
  async function tool(token:string,name:string,args:object={},error=false){
    const r=await rpc(token,'tools/call',{name,arguments:args});
    const body=await r.json() as any;
    assert.equal(Boolean(body.result?.isError||body.error),error,JSON.stringify(body).slice(0,300));
    assert.doesNotMatch(JSON.stringify(body),/PRIVATE_FIXTURE_NOTE|@example|externalActorID|token_hash|firstCompletedAt|actorID|review-live|review-last/);
    return error?null:JSON.parse(body.result.content[0].text);
  }
  const close=async()=>{server.close();await once(server,'close');g.close();await hub.close();rmSync(root,{recursive:true,force:true});};
  return {begin,register,rpc,tool,exchange,complete,demo,credentials,hub,origin,issuer,resource,close,clientID,code:()=>code};
}
test('ChatGPT 插件 · 公开发现、回调白名单、明确确认、取消、跨站及重放保护',async t=>{
  const f=await fixture();t.after(f.close);
  assert.equal((await f.register('https://example.com/callback')).status,400);
  const challenge=await f.rpc('','tools/list');assert.equal(challenge.status,401);
  const metadata=challenge.headers.get('www-authenticate')!.match(/resource_metadata="([^"]+)"/)![1];
  assert.equal((await (await fetch(metadata)).json() as any).resource,f.resource);
  const x=await f.begin();
  assert.equal((await x.submit('confirm')).status,400);
  assert.equal((await x.submit('review',f.credentials,'')).status,400);
  assert.equal((await x.submit('review',f.credentials,x.cookie,'https://example.com')).status,400);
  assert.equal((await (await x.submit('review',{...f.credentials,password:'invalid'})).json() as Screen).page,'review');
  const cancel=await x.submit('cancel');assert.match(cancel.headers.get('location')!,/access_denied/);assert.equal(new URL(cancel.headers.get('location')!).searchParams.get('iss'),f.issuer);
  assert.equal((await x.submit('confirm')).status,400);
  const d=await f.demo();
  assert.equal((await f.exchange(d.authorization)).status,400);
  assert.equal(d.remember,undefined);
});
test('ChatGPT 插件 · 审核库、四工具、历史对比、替代动作、幂等提案、保护已完成组',async t=>{
  const f=await fixture();t.after(f.close);
  const {access_token:key}=await f.demo();
  const init=await f.rpc(key,'initialize',{protocolVersion:'2025-03-26',clientInfo:{name:'review',version:'1'},capabilities:{}});
  assert.equal((await init.json() as any).result.serverInfo.name,'boji');
  const tools=(await (await f.rpc(key,'tools/list')).json() as any).result.tools;
  assert.deepEqual(tools.map((t:any)=>t.name).sort(),['get_exercise_alternatives','get_workout_progress','list_workouts','propose_workout_change']);
  for(const t of tools){assert.equal(t.annotations.openWorldHint,false);assert.equal(t.annotations.readOnlyHint,t.name!=='propose_workout_change');assert.equal(typeof t.annotations.destructiveHint,'boolean');}
  const {workouts:[live,last]}=await f.tool(key,'list_workouts');
  const ref=live.ref;
  assert.equal(live.status,'in_progress');assert.equal(last.status,'completed');
  const before=await f.tool(key,'get_workout_progress',{ref});
  assert.equal(before.exercises[0].completed,2);assert.equal(before.exercises[0].sets[1].kg,45);
  assert.equal((await f.tool(key,'get_workout_progress',{ref:last.ref})).exercises[0].sets[3].reps,10);
  const alternatives=await f.tool(key,'get_exercise_alternatives',{ref,exercise:2});
  assert.ok(alternatives.alternatives.length>0);
  assert.ok(alternatives.alternatives.some((v:any)=>v.equipment.includes('哑铃')));
  const proposal={ref,omit:[{exercise:2,sets:[3]},{exercise:3,sets:[1,2,3]}]};
  const response=await f.tool(key,'propose_workout_change',proposal);
  assert.equal(response.omittedSets,4);assert.equal(response.applied,false);
  assert.deepEqual(await f.tool(key,'propose_workout_change',proposal),response);
  await f.tool(key,'propose_workout_change',{ref,omit:[{exercise:1,sets:[2]}]},true);
  await f.tool(key,'propose_workout_change',{...proposal,ref:last.ref},true);
  await f.tool(key,'archive_record',{ref},true);
  await f.tool(key,'list_records',{},true);
  assert.deepEqual(await f.tool(key,'get_workout_progress',{ref}),before);
  assert.equal(f.hub.db.prepare('SELECT count(*) AS n FROM accounts').get()!.n,0);
});
test('ChatGPT 插件 · 邮箱验证只连接原账户，短期登录、跨库拒绝、撤销即时生效',async t=>{
  const f=await fixture();t.after(f.close);
  const {accountID}=f.hub.createInvitedAccount('fixture');
  const email='boji@example.com';f.hub.db.prepare('UPDATE accounts SET email=? WHERE id=?').run(email,accountID);
  const x=await f.begin(),c=x.screen.challenge!;
  const challenge=await x.submit('send',{email,challengeID:c.challengeID,nonce:String(solveHumanChallenge(c.salt,c.difficulty)),signature:c.signature});
  assert.equal((await challenge.json() as Screen).page,'code');
  const other=await f.begin();assert.equal((await other.submit('verify',{code:f.code()})).status,400);
  const verified=await x.submit('verify',{code:f.code()});
  assert.equal((await verified.json() as Screen).page,'consent');
  const {access_token:key,remember}=await f.complete(x);
  assert.equal((await x.submit('confirm')).status,400);
  assert.equal((await f.begin(remember)).screen.page,'consent');
  assert.deepEqual(await f.tool(key,'list_workouts'),{workouts:[]});
  const review=await f.demo(),ref=(await f.tool(review.access_token,'list_workouts')).workouts[0].ref;
  await f.tool(key,'get_workout_progress',{ref},true);
  const store=f.hub.tenant(accountID).store;
  store.revokeAgentLink(store.listAgentLinks()[0].id);
  assert.equal((await f.rpc(key,'tools/list')).status,401);
  assert.equal((await f.begin(remember)).screen.page,'email');
});

test('ChatGPT 插件 · 刷新令牌、资源绑定与从平台断开',async t=>{
  const f=await fixture();t.after(f.close);
  const session=await f.demo();
  const refresh=(resource:string)=>fetch(f.issuer+'/token',{method:'POST',body:new URLSearchParams({
    grant_type:'refresh_token',refresh_token:session.refresh_token,client_id:f.clientID,resource
  })});
  assert.equal((await refresh(f.origin+'/boji/mcp')).status,400);
  const r=await refresh(f.resource);
  assert.equal(r.status,200);
  const active=await r.json() as any;
  assert.notEqual(session.refresh_token,active.refresh_token);
  assert.equal((await f.rpc(active.access_token,'tools/list')).status,200);
  const revoke=await fetch(f.issuer+'/revoke',{method:'POST',body:new URLSearchParams({client_id:f.clientID,token:active.refresh_token,token_type_hint:'refresh_token'})});
  assert.equal(revoke.status,200);
  assert.equal((await f.rpc(active.access_token,'tools/list')).status,401);
  assert.equal((await f.rpc(session.access_token,'tools/list')).status,401);
});

test('ChatGPT 插件 · 只返回最近十次结构化训练，隐藏自由文本和草稿，采纳前保护进度',async t=>{
  const f=await fixture();t.after(f.close);
  const {accountID}=f.hub.createInvitedAccount('demo'),email='temp@example.com';
  f.hub.db.prepare('UPDATE accounts SET email=? WHERE id=?').run(email,accountID);
  const x=await f.begin(),c=x.screen.challenge!;
  await x.submit('send',{email,challengeID:c.challengeID,nonce:String(solveHumanChallenge(c.salt,c.difficulty)),signature:c.signature});
  await x.submit('verify',{code:f.code()});
  const {access_token:key}=await f.complete(x);
  const store=f.hub.tenant(accountID).store,owner=store.createClient('test','owner');
  const stamp=(j:number)=>new Date(Date.UTC(2026,10,j+1)).toISOString();
  const secret='PRIVATE_FIXTURE_NOTE';
  const workout={title:secret,notes:secret,occurredAt:stamp(11),startedAt:stamp(11),status:'in_progress',
    exercises:[{id:'e',name:secret,kind:'strength',sets:[{id:'1',completed:true,reps:10},{id:'2',completed:false,reps:99,notes:secret},{id:'3',completed:false},{id:'4',completed:false}]}]};
  for(let j=11;j>=0;j--){
    store.saveRecord({id:'sample'+j,requestID:'seed'+j,kind:'workout',expectedVersion:0,data:{...workout,occurredAt:stamp(j),startedAt:stamp(j)}},{actor:owner});
  }
  const {workouts}=await f.tool(key,'list_workouts');
  assert.equal(workouts.length,10);assert.equal(workouts[9].dayUTC,'2026-11-03');
  const ref=workouts[0].ref;
  const item=await f.tool(key,'get_workout_progress',{ref});
  assert.equal(item.exercises[0].name,'Custom exercise');
  assert.deepEqual(item.exercises[0].sets[1],{number:2,state:'draft'});
  await f.tool(key,'propose_workout_change',{ref,omit:[{exercise:1,sets:[2]}]},true);
  const trim={ref,omit:[{exercise:1,sets:[4]}]};
  await f.tool(key,'propose_workout_change',trim);await f.tool(key,'propose_workout_change',trim);
  const pending=store.listWorkoutProposals(owner);
  assert.equal(pending.length,1);assert.equal(store.getRecord('sample11').version,1);
  const updated=structuredClone(workout);
  updated.exercises[0].sets[3]={id:'4',completed:true,reps:9};
  store.saveRecord({id:'sample11',kind:'workout',requestID:'record',expectedVersion:1,data:updated},{actor:owner});
  await f.tool(key,'propose_workout_change',trim,true);
  assert.equal(store.getRecord('sample11').version,2);
  store.setSetting('agentPaused','true');await f.tool(key,'list_workouts',{},true);
});
