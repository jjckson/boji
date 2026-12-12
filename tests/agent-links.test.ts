import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer, type Server } from 'node:http';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import type { FastifyInstance } from 'fastify';
import { PublicAuth } from '../service/public-auth.js';
import { publicGateway } from '../service/public-gateway.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { AccountHub, createHostedApp } from '../service/hub.js';

const page=(title:string)=>({title,category:'note',body:title,linkedRecordIDs:[],active:false});
const meal=(title:string)=>({title,occurredAt:new Date().toISOString(),status:'eaten',foods:[],attachmentIDs:[],notes:''});
async function listen(app:FastifyInstance){await app.listen({host:'127.0.0.1',port:0});return 'http://127.0.0.1:'+(app.server.address() as any).port;}
// The gateway checks Host against the issuer, so the issuer must name the gateway's own port.
async function gatewayServer(){
  const server:Server=createServer();
  await new Promise<void>(r=>server.listen(0,'127.0.0.1',r));
  const origin='http://127.0.0.1:'+(server.address() as any).port;
  return {server,origin,issuer:origin+'/boji'};
}
async function connect(url:string,headers:Record<string,string>={}){
  const client=new Client({name:'personal-agent',version:'1'});
  await client.connect(new StreamableHTTPClientTransport(new URL(url),{requestInit:{headers:{'user-agent':'openai-mcp/1.0',...headers}}}));
  return client;
}
async function call(client:Client,name:string,args:Record<string,unknown>){
  const r=await client.callTool({name,arguments:args});
  return {error:r.isError===true,value:r.isError?JSON.parse((r.content as any)[0].text):r.structuredContent as any};
}
async function value(client:Client,name:string,args:Record<string,unknown>){
  const r=await call(client,name,args);assert.equal(r.error,false,JSON.stringify(r.value));return r.value;
}

async function selfHosted(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-links-')),store=new Store(resolve(root,'data'));
  const g=await gatewayServer();let base:string|null=null;
  const app=createApp(store,{hooks:false,agentLinks:{publicBase:()=>base}}),upstream=await listen(app);
  const auth=new PublicAuth(resolve(root,'oauth.sqlite'),g.issuer,g.issuer+'/mcp');g.server.on('request',publicGateway(auth,upstream));
  const owner=store.createClient('手机','owner'),headers={authorization:'Bearer '+owner.token};
  const api=async(method:string,url:string,body?:unknown,h:Record<string,string>=headers)=>{
    const r=await fetch(upstream+url,{method,headers:{...h,...(body===undefined?{}:{'content-type':'application/json'})},body:body===undefined?undefined:JSON.stringify(body)});
    return {status:r.status,body:await r.json().catch(()=>null) as any};
  };
  const actor={id:owner.id,name:owner.name,role:'owner' as const};
  store.saveRecord({id:'note-1',kind:'page',data:page('训练笔记'),expectedVersion:0,requestID:randomUUID()},{actor});
  store.saveRecord({id:'meal-1',kind:'meal',data:meal('午饭'),expectedVersion:0,requestID:randomUUID()},{actor});
  return {root,store,g,auth,app,upstream,api,owner,setBase:(value:string)=>{base=value;},
    close:async()=>{await new Promise<void>(r=>g.server.close(()=>r()));auth.close();await app.close();rmSync(root,{recursive:true,force:true});}};
}

test('邀请说明页可公开读取，但不会领取邀请、批准或绕过 MCP OAuth',async()=>{
  const f=await selfHosted();
  try{
    f.setBase(f.g.issuer);
    const created=(await f.api('POST','/v1/agent/invites',{name:'介绍页测试'})).body;
    const token=created.url.split('/i/')[1].split('/')[0];
    for(const url of [f.g.issuer+'/',f.g.issuer+'/about.txt',created.url]){
      const r=await fetch(url);assert.equal(r.status,200);
      const body=await r.text();assert.match(body,/get_agent_contract/);assert.match(body,/App 确认/);
      assert.ok(!body.includes(token));assert.ok(!body.includes('训练笔记'));
      assert.equal(r.headers.get('cache-control'),'no-store');
    }
    assert.equal((await f.api('GET','/v1/agent/approvals')).body.approvals.length,0);
    assert.equal((await f.api('GET','/v1/agent/links')).body.invites.length,1);
    for(const accept of ['application/json','text/event-stream']){
      const r=await fetch(created.url,{headers:{accept}});assert.equal(r.status,401);
      assert.match(r.headers.get('www-authenticate')??'',/resource_metadata/);
    }
    assert.equal((await fetch(created.url,{method:'POST',headers:{'content-type':'application/json'},body:'{}'})).status,401);
    assert.equal((await fetch(created.url,{headers:{authorization:'Bearer invalid'}})).status,401);
    assert.equal((await fetch(f.g.issuer+'/i/invalid/mcp')).status,404);
  }finally{await f.close();}
});

test('链接：首次使用要在手机批准，只开放所选资料，来源变化要重新批准，拒绝即失效',async()=>{
  const f=await selfHosted();
  try{
    assert.equal((await f.api('GET','/v1/agent/links')).body.available,false);
    assert.equal((await f.api('POST','/v1/agent/links',{name:'dots'})).status,503);
    f.setBase(f.g.issuer+'/');
    const created=await f.api('POST','/v1/agent/links',{name:'dots',access:'read',kinds:['meal']});assert.equal(created.status,200,JSON.stringify(created.body));
    const {url,link}=created.body;
    assert.match(url,new RegExp('^'+f.g.issuer+'/c/[A-Za-z0-9_-]{43}/mcp$'));
    assert.equal(link.access,'read');assert.deepEqual(link.kinds,['meal']);assert.equal(link.approved,false);
    const token=url.split('/c/')[1].split('/')[0];
    assert.doesNotMatch(JSON.stringify((await f.api('GET','/v1/agent/links')).body),new RegExp(token));

    // First use: every tool answers with the pair code until the phone approves.
    const waiting=await connect(url);
    assert.match(waiting.getInstructions()!,/还没被批准/);
    const blocked=await call(waiting,'list_records',{kind:'meal'});
    assert.equal(blocked.error,true);assert.equal(blocked.value.error,'link_pending_approval');
    const approvals=(await f.api('GET','/v1/agent/approvals')).body.approvals;
    assert.equal(approvals.length,1);assert.equal(blocked.value.pairCode,undefined);assert.match(blocked.value.message,/确认波吉账户/);
    assert.equal(approvals[0].reason,'first_use');assert.equal(approvals[0].name,'dots');assert.equal(approvals[0].client,'openai-mcp');
    assert.equal(f.store.updateState().approvalsPending,1);
    await waiting.close();
    assert.equal((await f.api('POST','/v1/agent/approvals/'+approvals[0].id,{decision:'allow'})).body.status,'approved');
    assert.equal((await f.api('GET','/v1/agent/approvals')).body.approvals.length,0);

    // Approved: only meals are visible, no writing tools, notes are hidden even by id.
    const agent=await connect(url);
    const names=(await agent.listTools()).tools.map(t=>t.name);
    assert.ok(names.includes('list_records')&&names.includes('read_attachment')&&names.includes('begin_external_task'));
    assert.ok(!names.some(n=>n.startsWith('save_')||['archive_record','get_workout_progress','get_exercise_history','list_tasks','list_changes'].includes(n)),names.join());
    assert.match(agent.getInstructions()!,/只开放了这些资料：饮食/);
    assert.deepEqual((await value(agent,'list_records',{})).records.map((r:any)=>r.id),['meal-1']);
    assert.equal((await call(agent,'get_record',{id:'note-1'})).value.error,'record_not_found');
    const since=await value(agent,'get_changes_since',{cursor:0});assert.deepEqual(since.records.map((r:any)=>r.recordID),['meal-1']);
    await agent.close();
    // Access log counts tool calls per day.
    const log=(await f.api('GET','/v1/agent/links/'+link.id+'/access')).body;
    assert.equal(log.entries.find((e:any)=>e.tool==='list_records').count,1);
    assert.equal((await f.api('GET','/v1/agent/links')).body.links[0].calls7d,3);
    // A link credential cannot use the private REST API at all.
    assert.equal((await f.api('GET','/v1/records',undefined,{authorization:'Bearer '+token})).body.error,'mcp_only');

    // Source changes: a different client product needs approval again; denying revokes the link.
    const other=await connect(url,{'user-agent':'curl/8.0'});
    const again=await call(other,'list_records',{});assert.equal(again.value.error,'link_pending_approval');
    await other.close();
    const second=(await f.api('GET','/v1/agent/approvals')).body.approvals;
    assert.equal(second[0].reason,'source_changed');assert.equal(second[0].client,'curl');
    await f.api('POST','/v1/agent/approvals/'+second[0].id,{decision:'deny'});
    const gone=await fetch(url,{method:'POST',headers:{'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'ping'})});
    assert.equal(gone.status,404);assert.equal(gone.headers.get('www-authenticate'),null);assert.equal((await gone.json() as any).error,'link_revoked');
    assert.equal((await f.api('GET','/v1/agent/links')).body.links.length,0);

    // Write link with all kinds: saves through an external task.
    const write=(await f.api('POST','/v1/agent/links',{name:'Grok Bot',access:'write',expiresInDays:null})).body;
    assert.equal(write.link.kinds,null);
    const w=await connect(write.url);await call(w,'get_context',{});await w.close();
    const pending=(await f.api('GET','/v1/agent/approvals')).body.approvals[0];
    await f.api('POST','/v1/agent/approvals/'+pending.id,{decision:'allow'});
    const writer=await connect(write.url);
    const {task}=await value(writer,'begin_external_task',{prompt:'记一条笔记',provider:'other',requestID:randomUUID()});
    assert.equal((await value(writer,'save_page',{taskID:task.id,id:'note-2',data:page('Agent 记的'),expectedVersion:0,requestID:randomUUID()})).version,1);
    await writer.close();
    // Expired links stop at the gateway; malformed ones never reach the data service.
    const old=f.store.createClient('过期','agent',{access:'read',expiresAt:new Date(Date.now()-1000).toISOString(),via:'link',approval:'approved'});
    assert.equal((await fetch(f.g.issuer+'/c/'+old.token+'/mcp',{method:'POST',headers:{'content-type':'application/json'},body:'{}'})).status,404);
    assert.equal((await fetch(f.g.issuer+'/c/not-a-token/mcp',{method:'POST',body:'{}'})).status,404);
    assert.equal((await f.api('POST','/v1/agent/links',{name:'x',expiresInDays:5})).status,422);
  }finally{await f.close();}
});

async function register(issuer:string){
  const r=await fetch(issuer+'/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({client_name:'ChatGPT',redirect_uris:['https://chatgpt.com/connector/oauth/callback'],token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token']})});
  assert.equal(r.status,201);return await r.json() as any;
}
async function authorize(issuer:string,client:any,resource:string){
  const verifier=randomBytes(32).toString('base64url'),challenge=createHash('sha256').update(verifier).digest('base64url');
  const r=await fetch(issuer+'/authorize?'+new URLSearchParams({client_id:client.client_id,response_type:'code',code_challenge:challenge,code_challenge_method:'S256',redirect_uri:client.redirect_uris[0],resource,state:'kept',scope:'boji'}),{redirect:'manual'});
  const html=await r.text();
  return {status:r.status,html,verifier,id:/name="transaction" value="([^"]+)"/.exec(html)?.[1]??'',cookie:r.headers.get('set-cookie')?.split(';')[0]??'',code:/class="code">(\d+)</.exec(html)?.[1]};
}
async function token(issuer:string,client:any,code:string,verifier:string,resource:string){
  const r=await fetch(issuer+'/token',{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded'},body:new URLSearchParams({grant_type:'authorization_code',client_id:client.client_id,code,code_verifier:verifier,redirect_uri:client.redirect_uris[0],resource})});
  assert.equal(r.status,200,await r.clone().text());return await r.json() as any;
}

test('邀请：Agent 打开授权页显示账户确认，手机批准后才发放 OAuth 凭据；邀请只能用一次',async()=>{
  const f=await selfHosted();
  try{
    f.setBase(f.g.issuer);
    const created=await f.api('POST','/v1/agent/invites',{name:'dots',access:'read',kinds:['meal','page']});assert.equal(created.status,200,JSON.stringify(created.body));
    const inviteURL=created.body.url as string;assert.match(inviteURL,new RegExp('^'+f.g.issuer+'/i/[A-Za-z0-9_-]{43}/mcp$'));
    assert.equal((await f.api('GET','/v1/agent/links')).body.invites.length,1);
    assert.ok(created.body.invite.createdAt&&created.body.invite.expiresAt);
    // Unauthenticated MCP call points at the invite's own protected-resource metadata.
    const unauth=await fetch(inviteURL,{method:'POST',headers:{'content-type':'application/json'},body:'{}'});
    assert.equal(unauth.status,401);
    const metadataURL=/resource_metadata="([^"]+)"/.exec(unauth.headers.get('www-authenticate')!)![1]!;
    const metadata=await (await fetch(metadataURL)).json() as any;
    assert.equal(metadata.resource,inviteURL);assert.deepEqual(metadata.authorization_servers,[f.g.issuer]);

    const client=await register(f.g.issuer),p=await authorize(f.g.issuer,client,inviteURL);
    assert.equal(p.status,200,p.html);assert.match(p.html,/打开波吉 App 的 Personal Agent/);assert.match(p.html,/http-equiv="refresh"/);
    const approvals=(await f.api('GET','/v1/agent/approvals')).body.approvals;
    assert.equal(approvals.length,1);assert.equal(p.code,undefined);assert.doesNotMatch(p.html,/class="code"|你的配对码/);assert.equal(approvals[0].client,'ChatGPT');assert.equal(approvals[0].origin,'https://chatgpt.com');
    // Still waiting: the page keeps refreshing; the old connection-code form cannot skip the phone.
    const wait=()=>fetch(f.g.issuer+'/consent/wait?transaction='+p.id,{headers:{cookie:p.cookie},redirect:'manual'});
    const still=await wait();assert.equal(still.status,200);assert.match(await still.text(),/确认账户与权限/);
    const bypass=await fetch(f.g.issuer+'/consent',{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',cookie:p.cookie,origin:f.g.origin},body:new URLSearchParams({transaction:p.id,connection_code:'x',decision:'allow'}),redirect:'manual'});
    assert.equal(bypass.status,400);
    assert.equal((await fetch(f.g.issuer+'/consent/wait?transaction='+p.id,{redirect:'manual'})).status,400);

    assert.equal((await f.api('POST','/v1/agent/approvals/'+approvals[0].id,{decision:'allow'})).body.status,'approved');
    const done=await wait();assert.equal(done.status,302);
    const redirect=new URL(done.headers.get('location')!);assert.equal(redirect.searchParams.get('state'),'kept');
    const tokens=await token(f.g.issuer,client,redirect.searchParams.get('code')!,p.verifier,inviteURL);
    // A token for this invite does not work on the fixed resource.
    assert.equal((await fetch(f.g.issuer+'/mcp',{method:'POST',headers:{authorization:'Bearer '+tokens.access_token,'content-type':'application/json'},body:'{}'})).status,401);
    const agent=await connect(inviteURL,{authorization:'Bearer '+tokens.access_token});
    assert.deepEqual((await value(agent,'list_records',{})).records.map((r:any)=>r.id).sort(),['meal-1','note-1']);
    await agent.close();
    const connections=(await f.api('GET','/v1/agent/links')).body;
    assert.equal(connections.invites.length,0);assert.equal(connections.links[0].via,'invite');assert.deepEqual(connections.links[0].kinds,['meal','page']);

    // The invite is single use: a leaked copy only gets an error page.
    const reuse=await authorize(f.g.issuer,await register(f.g.issuer),inviteURL);
    assert.equal(reuse.status,400);assert.match(reuse.html,/已经用过/);
    // Denying a request on the phone sends the agent back with access_denied.
    const second=(await f.api('POST','/v1/agent/invites',{name:'Claude'})).body.url as string;
    const c2=await register(f.g.issuer),p2=await authorize(f.g.issuer,c2,second);
    const a2=(await f.api('GET','/v1/agent/approvals')).body.approvals[0];
    await f.api('POST','/v1/agent/approvals/'+a2.id,{decision:'deny'});
    const denied=await fetch(f.g.issuer+'/consent/wait?transaction='+p2.id,{headers:{cookie:p2.cookie},redirect:'manual'});
    assert.equal(new URL(denied.headers.get('location')!).searchParams.get('error'),'access_denied');
    // Revoking the connection in the App ends the OAuth session at the next call.
    await f.api('DELETE','/v1/agent/links/'+connections.links[0].id);
    const after=await fetch(inviteURL,{method:'POST',headers:{authorization:'Bearer '+tokens.access_token,'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'ping'})});
    assert.equal(after.status,401);
    // Unused invites can be revoked.
    const spare=(await f.api('POST','/v1/agent/invites',{name:'Muse'})).body.invite;
    assert.equal((await f.api('DELETE','/v1/agent/invites/'+spare.id)).status,200);
    assert.equal((await f.api('DELETE','/v1/agent/invites/'+spare.id)).status,404);
  }finally{await f.close();}
});

test('托管：邀请与链接都带账号前缀，批准后经网关只读到本账号资料',async()=>{
  const root=mkdtempSync(resolve(tmpdir(),'boji-links-hosted-'));
  const g=await gatewayServer();
  const hub=new AccountHub(root,{agentLinkBase:g.issuer});
  const app=createHostedApp(hub,{verifier:{async verify(token){return {sub:token,emailVerified:true};}}});
  const upstream=await listen(app);
  const auth=new PublicAuth(resolve(root,'oauth.sqlite'),g.issuer,g.issuer+'/mcp');g.server.on('request',publicGateway(auth,upstream));
  const login=async(subject:string)=>(await (await fetch(upstream+'/v1/accounts/apple',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({identityToken:subject+'-identity'})})).json()) as any;
  try{
    const a=await login('user-a'),b=await login('user-b');
    const api=async(t:string,method:string,url:string,body?:unknown)=>(await fetch(upstream+url,{method,headers:{authorization:'Bearer '+t,...(body===undefined?{}:{'content-type':'application/json'})},body:body===undefined?undefined:JSON.stringify(body)})).json() as Promise<any>;
    await api(a.token,'POST','/v1/records',{id:'a-note',kind:'page',data:page('A 的笔记'),expectedVersion:0,requestID:randomUUID()});
    await api(b.token,'POST','/v1/records',{id:'b-note',kind:'page',data:page('B 的笔记'),expectedVersion:0,requestID:randomUUID()});
    // Invite flow.
    const {url}=await api(a.token,'POST','/v1/agent/invites',{name:'dots'});
    assert.ok(url.startsWith(g.issuer+'/i/'+a.accountID+'.'),url);
    const client=await register(g.issuer),p=await authorize(g.issuer,client,url);assert.equal(p.status,200,p.html);
    const approval=(await api(a.token,'GET','/v1/agent/approvals')).approvals[0];assert.equal(p.code,undefined);assert.doesNotMatch(p.html,/class="code"/);
    assert.equal((await api(b.token,'GET','/v1/agent/approvals')).approvals.length,0);
    await api(a.token,'POST','/v1/agent/approvals/'+approval.id,{decision:'allow'});
    const done=await fetch(g.issuer+'/consent/wait?transaction='+p.id,{headers:{cookie:p.cookie},redirect:'manual'});
    const tokens=await token(g.issuer,client,new URL(done.headers.get('location')!).searchParams.get('code')!,p.verifier,url);
    const agent=await connect(url,{authorization:'Bearer '+tokens.access_token});
    assert.deepEqual((await value(agent,'list_records',{kind:'page'})).records.map((r:any)=>r.id),['a-note']);
    await agent.close();
    // Link flow.
    const link=await api(a.token,'POST','/v1/agent/links',{name:'Grok Bot'});
    assert.ok(link.url.startsWith(g.issuer+'/c/'+a.accountID+'.'));
    const first=await connect(link.url);await call(first,'list_records',{});await first.close();
    const pending=(await api(a.token,'GET','/v1/agent/approvals')).approvals[0];
    await api(a.token,'POST','/v1/agent/approvals/'+pending.id,{decision:'allow'});
    const bot=await connect(link.url);
    assert.deepEqual((await value(bot,'list_records',{kind:'page'})).records.map((r:any)=>r.id),['a-note']);
    await bot.close();
  }finally{await new Promise<void>(r=>g.server.close(()=>r()));auth.close();await app.close();rmSync(root,{recursive:true,force:true});}
});


test('新邀请默认读写，明确选择只读仍保留；授权页样式符合 CSP',async()=>{
 const f=await selfHosted();
 try {
  f.setBase(f.g.issuer);
  for(const access of [undefined,'read'] as const){
   const created=(await f.api('POST','/v1/agent/invites',{name:'Muse',...(access?{access}:{})})).body;
   assert.equal(created.invite.access,access??'write');
   const client=await register(f.g.issuer),p=await authorize(f.g.issuer,client,created.url);
   assert.match(p.html,/href="\/boji\/pairing.css"/);assert.ok(!p.html.includes('<style>'));
   assert.match(p.html,access?/仅允许读取/:/读取和写入/);
   const r=await fetch(f.g.issuer+'/consent/wait?transaction='+p.id,{headers:{cookie:p.cookie}});
   assert.match(r.headers.get('content-security-policy')??'',/style-src 'self'/);
   assert.ok(!(r.headers.get('content-security-policy')??'').includes('unsafe-inline'));
  }
  const css=await fetch(f.g.issuer+'/pairing.css');assert.equal(css.status,200);assert.match(css.headers.get('content-type')??'',/text\/css/);
  assert.match(await css.text(),/#d2f53c/);
 }finally{await f.close();}
});

test('无需命名邀请，自动采用每个授权请求返回的 Agent 名称',async()=>{
 const f=await selfHosted();
 try{
  f.setBase(f.g.issuer);
  const created=(await f.api('POST','/v1/agent/invites',{})).body;
  assert.equal(created.invite.name,'Personal Agent');
  const client=await register(f.g.issuer);client.client_name='Muse';
  // Registration metadata is what the server trusts for display, not request query strings.
  const r=await fetch(f.g.issuer+'/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({client_name:'Muse',redirect_uris:client.redirect_uris,token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token']})});
  const muse=await r.json() as any;
  const p=await authorize(f.g.issuer,muse,created.url);assert.equal(p.status,200);assert.match(p.html,/Muse/);
  const approvals=(await f.api('GET','/v1/agent/approvals')).body.approvals;
  assert.equal(approvals[0].name,'Muse');
  await f.api('POST','/v1/agent/approvals/'+approvals[0].id,{decision:'allow'});
  const links=(await f.api('GET','/v1/agent/links')).body.links;assert.equal(links[0].name,'Muse');assert.equal(links[0].access,'write');
  const guide=await fetch(created.url.replace(/\/mcp$/,''));assert.equal(guide.status,200);assert.match(await guide.text(),/401 invalid_token 是正常/);
 }finally{await f.close();}
});


test('清理测试动态只隐藏指定事件，保留同步历史与其他记录',async()=>{
 const f=await selfHosted();
 try{
  const agent=f.store.createClient('测试 Agent','agent');
  f.store.saveRecord({id:'test-note',kind:'page',data:page('测试笔记'),expectedVersion:0,requestID:randomUUID()},{actor:{id:agent.id,name:agent.name,role:'owner'}});
  f.store.saveRecord({id:'real-note',kind:'page',data:page('真实笔记'),expectedVersion:0,requestID:randomUUID()},{actor:{id:agent.id,name:agent.name,role:'owner'}});
  f.store.db.prepare("UPDATE changes SET actor_role='agent' WHERE actor_id=?").run(agent.id);
  const before=f.store.sync(0),events=f.store.agentActivity(undefined,30);
  const hidden=events.groups.find((g:any)=>g.changes[0].recordID==='test-note')!;
  f.store.db.prepare('INSERT INTO agent_activity_hidden VALUES(?)').run(hidden.changes[0].id);
  const after=f.store.agentActivity(undefined,30);assert.equal(after.groups.length,1);assert.equal(after.groups[0].changes[0].recordID,'real-note');
  assert.deepEqual(f.store.sync(0),before);
 }finally{await f.close();}
});


test('撤销邀请连接后刷新直接失败，同一 OAuth 客户端可用新邀请重新配对',async()=>{
 const f=await selfHosted();
 try{
  f.setBase(f.g.issuer);const client=await register(f.g.issuer);
  const pair=async()=>{
   const created=(await f.api('POST','/v1/agent/invites',{})).body;
   const p=await authorize(f.g.issuer,client,created.url);
   assert.equal(p.status,200);
   const a=(await f.api('GET','/v1/agent/approvals')).body.approvals[0];
   await f.api('POST','/v1/agent/approvals/'+a.id,{decision:'allow'});
   const done=await fetch(f.g.issuer+'/consent/wait?transaction='+p.id,{headers:{cookie:p.cookie},redirect:'manual'});
   const tokens=await token(f.g.issuer,client,new URL(done.headers.get('location')!).searchParams.get('code')!,p.verifier,created.url);
   return {url:created.url,tokens};
  };
  const old=await pair();const connection=(await f.api('GET','/v1/agent/links')).body.links[0];
  await f.api('DELETE','/v1/agent/links/'+connection.id);
  // Refresh first, before any resource access has discovered the revocation.
  const refresh=await fetch(f.g.issuer+'/token',{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded'},body:new URLSearchParams({grant_type:'refresh_token',client_id:client.client_id,refresh_token:old.tokens.refresh_token,resource:old.url})});
  assert.equal(refresh.status,400);assert.equal((await refresh.json() as any).error,'invalid_grant');
  assert.equal((await fetch(old.url,{headers:{authorization:'Bearer '+old.tokens.access_token}})).status,401);
  const fresh=await pair();
  assert.equal((await fetch(fresh.url,{headers:{authorization:'Bearer '+old.tokens.access_token}})).status,401);
  const agent=await connect(fresh.url,{authorization:'Bearer '+fresh.tokens.access_token});
  assert.equal((await value(agent,'list_records',{})).records.length,2);await agent.close();
 }finally{await f.close();}
});

test('邀请防抖去重、非浏览器返回纯文本说明、无闪烁状态轮询与 MCP 权限自检',async()=>{
  const f=await selfHosted();
  try{
    f.setBase(f.g.issuer);
    const created=(await f.api('POST','/v1/agent/invites',{name:'Antigravity',access:'read',kinds:['workout','meal']})).body;
    // Non-browser Accept gets concise plain text instead of full marketing HTML.
    const plain=await fetch(created.url,{headers:{accept:'*/*'}});
    assert.equal(plain.status,200);
    assert.match(plain.headers.get('content-type')??'',/text\/plain/);
    const plainText=await plain.text();
    assert.match(plainText,/mcp-remote/);assert.ok(!plainText.includes('<!doctype html>'));
    // Browser Accept still gets the HTML introduction page.
    const browser=await fetch(created.url,{headers:{accept:'text/html'}});
    assert.equal(browser.status,200);assert.match(browser.headers.get('content-type')??'',/text\/html/);

    // Same client/origin repeating /authorize reuses the single pending approval instead of spamming or 429.
    const client=await register(f.g.issuer);
    const p1=await authorize(f.g.issuer,client,created.url);
    const p2=await authorize(f.g.issuer,client,created.url);
    assert.equal(p1.status,200);assert.equal(p2.status,200);
    assert.match(p2.html,/pairing\.js/);assert.match(p2.html,/data-status-url=/);
    const approvals=(await f.api('GET','/v1/agent/approvals')).body.approvals;
    assert.equal(approvals.length,1);

    // JSON /consent/status returns pending, then approved with redirect once phone approves.
    const statusPending=await fetch(f.g.issuer+'/consent/status?transaction='+p2.id,{headers:{cookie:p2.cookie}});
    assert.equal(statusPending.status,200);assert.deepEqual(await statusPending.json(),{status:'pending'});
    const js=await fetch(f.g.issuer+'/pairing.js');assert.equal(js.status,200);assert.match(js.headers.get('content-type')??'',/javascript/);

    await f.api('POST','/v1/agent/approvals/'+approvals[0].id,{decision:'allow'});
    const statusDone=await fetch(f.g.issuer+'/consent/status?transaction='+p2.id,{headers:{cookie:p2.cookie}});
    assert.equal(statusDone.status,200);
    const doneBody=await statusDone.json() as any;
    assert.equal(doneBody.status,'approved');assert.ok(doneBody.redirect);
    const code=new URL(doneBody.redirect).searchParams.get('code')!;
    const tokens=await token(f.g.issuer,client,code,p2.verifier,created.url);

    // get_agent_contract exposes actual granted access & kinds for external agents.
    const agent=await connect(created.url,{authorization:'Bearer '+tokens.access_token});
    const contract=await value(agent,'get_agent_contract',{});
    assert.deepEqual(contract.connection,{name:'Antigravity',access:'read',kinds:['workout','meal'],via:'invite',pendingApproval:false});
    await agent.close();
  }finally{await f.close();}
});

test('暂时无法检查凭据不会永久撤销有效 OAuth 授权',async()=>{
 const f=await selfHosted();
 try{
  f.setBase(f.g.issuer);const created=(await f.api('POST','/v1/agent/invites',{})).body,client=await register(f.g.issuer);
  const p=await authorize(f.g.issuer,client,created.url),a=(await f.api('GET','/v1/agent/approvals')).body.approvals[0];
  await f.api('POST','/v1/agent/approvals/'+a.id,{decision:'allow'});
  const done=await fetch(f.g.issuer+'/consent/wait?transaction='+p.id,{headers:{cookie:p.cookie},redirect:'manual'});
  const tokens=await token(f.g.issuer,client,new URL(done.headers.get('location')!).searchParams.get('code')!,p.verifier,created.url);
  const check=f.auth.credentialActive!;
  const {TemporarilyUnavailableError}=await import('@modelcontextprotocol/sdk/server/auth/errors.js');
  f.auth.credentialActive=async()=>{throw new TemporarilyUnavailableError('offline');};
  assert.equal((await fetch(created.url,{headers:{authorization:'Bearer '+tokens.access_token}})).status,503);
  f.auth.credentialActive=check;
  const agent=await connect(created.url,{authorization:'Bearer '+tokens.access_token});await agent.close();
 }finally{await f.close();}
});
