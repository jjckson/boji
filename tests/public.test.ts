import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer, request } from 'node:http';
import { randomBytes, createHash } from 'node:crypto';
import { mkdtempSync, rmSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { PublicAuth } from '../service/public-auth.js';
import { publicGateway } from '../service/public-gateway.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

async function fixture(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-public-')),store=new Store(resolve(root,'data')),upstream=createApp(store);
  await upstream.listen({host:'127.0.0.1',port:0});
  const agent=store.createClient('公网隔离测试','agent'),server=createServer();
  await new Promise<void>(r=>server.listen(0,'127.0.0.1',r));
  const origin='http://127.0.0.1:'+(server.address() as any).port,issuer=origin+'/boji',resource=issuer+'/mcp';
  const auth=new PublicAuth(resolve(root,'oauth.sqlite'),issuer,resource);
  server.on('request',publicGateway(auth,'http://127.0.0.1:'+(upstream.server.address() as any).port));
  const post=(path:string,body:Record<string,string>,headers:Record<string,string>={})=>fetch(origin+path,{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',...headers},body:new URLSearchParams(body),redirect:'manual'});
  return {root,store,agent,auth,origin,issuer,resource,post,close:async()=>{await new Promise<void>(r=>server.close(()=>r()));auth.close();await upstream.close();rmSync(root,{recursive:true,force:true});}};
}
async function register(f:Awaited<ReturnType<typeof fixture>>,method='none'){
  const r=await fetch(f.issuer+'/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({client_name:'接口测试 <script>',redirect_uris:['http://127.0.0.1:9999/callback'],token_endpoint_auth_method:method,grant_types:['authorization_code','refresh_token']})});
  assert.equal(r.status,201);return await r.json() as any;
}
async function pending(f:Awaited<ReturnType<typeof fixture>>,client:any,resource=f.resource){
  const verifier=randomBytes(32).toString('base64url'),challenge=createHash('sha256').update(verifier).digest('base64url');
  const url=f.issuer+'/authorize?'+new URLSearchParams({client_id:client.client_id,response_type:'code',code_challenge:challenge,code_challenge_method:'S256',redirect_uri:client.redirect_uris[0],resource,state:'state-kept',scope:'boji'});
  const r=await fetch(url,{redirect:'manual'});const html=await r.text();
  return {r,html,verifier,id:/name="transaction" value="([^"]+)"/.exec(html)?.[1]??'',cookie:r.headers.get('set-cookie')?.split(';')[0]??''};
}
async function authorize(f:Awaited<ReturnType<typeof fixture>>,client:any){
  const p=await pending(f,client);assert.equal(p.r.status,200);assert.match(p.html,/&lt;script&gt;/);assert.doesNotMatch(p.html,/<script>/);
  const connection=f.auth.issueConnectionCode(f.agent);
  const consent=await f.post('/boji/consent',{transaction:p.id,connection_code:connection.code,decision:'allow'},{cookie:p.cookie,origin:f.origin});
  assert.equal(consent.status,302);const redirect=new URL(consent.headers.get('location')!);assert.equal(redirect.searchParams.get('state'),'state-kept');
  return {...p,code:redirect.searchParams.get('code')!,connection};
}
function exchange(f:Awaited<ReturnType<typeof fixture>>,client:any,p:{code:string,verifier:string},extra:Record<string,string>={}){
  return f.post('/boji/token',{grant_type:'authorization_code',client_id:client.client_id,...(client.client_secret?{client_secret:client.client_secret}:{}),code:p.code,code_verifier:p.verifier,redirect_uri:client.redirect_uris[0],resource:f.resource,...extra});
}

test('公网 OAuth 完整发现、授权、MCP 读写、结构化任务回写与同一数据库通知',async()=>{
  const f=await fixture(),client=new Client({name:'公网测试',version:'1'});
  try{
    const unauth=await fetch(f.resource,{method:'POST',headers:{'content-type':'application/json'},body:'{}'});assert.equal(unauth.status,401);assert.match(unauth.headers.get('www-authenticate')!,/oauth-protected-resource\/boji\/mcp/);
    const metadata=await (await fetch(f.origin+'/.well-known/oauth-protected-resource/boji/mcp')).json() as any;
    assert.equal(metadata.resource,f.resource);assert.deepEqual(metadata.authorization_servers,[f.issuer]);
    const discovery=await(await fetch(f.origin+'/.well-known/oauth-authorization-server/boji')).json() as any;assert.equal(discovery.registration_endpoint,f.issuer+'/register');
    const c=await register(f),p=await authorize(f,c),response=await exchange(f,c,p);assert.equal(response.status,200);const tokens=await response.json() as any;
    assert.notEqual(tokens.access_token,f.agent.token);assert.doesNotMatch(JSON.stringify(tokens),new RegExp(f.agent.token));
    await client.connect(new StreamableHTTPClientTransport(new URL(f.resource),{requestInit:{headers:{authorization:'Bearer '+tokens.access_token,'x-boji-task-id':'injected','x-boji-lease':'injected'}}}));
    assert.match(client.getInstructions()!,/finish_external_task/);const names=(await client.listTools()).tools.map(tool=>tool.name);assert.equal(names.length,32);assert.ok(['list_requests','get_request','claim_request'].every(n=>names.includes(n)));assert.ok(names.includes('propose_workout_change'));assert.ok(names.includes('get_changes_since'));assert.ok(names.includes('save_body'));assert.ok(['get_exercise_history','get_personal_records','get_training_volume'].every(name=>names.includes(name)));assert.ok(names.includes('replace_workout_exercise'));assert.ok(names.includes('get_exercise_alternatives'));assert.ok(names.includes('get_phone_delivery'));
    const value=async(name:string,args:Record<string,unknown>)=>{const r=await client.callTool({name,arguments:args});assert.notEqual(r.isError,true,JSON.stringify(r.content));return r.structuredContent as any;};
    const {task}=await value('begin_external_task',{prompt:'公网隔离测试：保存资料并回写',provider:'chatgpt',requestID:'public-begin'});
    const context=await value('get_context',{taskID:task.id});assert.equal(context.coverage.totalVisibleRecords,0);
    let notices=0;f.store.updates.on('update',()=>notices++);
    const record=await value('save_page',{taskID:task.id,id:'public-test-record',data:{title:'公网接口测试',body:'仅隔离测试数据',category:'note',active:false,linkedRecordIDs:[]},expectedVersion:0,requestID:'public-save'});
    assert.equal(f.store.getRecord(record.id).version,1);assert.ok(notices>0);
    assert.equal(record.delivery.serverSaved,true);assert.equal(record.delivery.phoneState,"no_registered_phone");
    const phone=f.store.createClient('回执手机','owner');f.store.registerPhone(phone);
    const repeatArgs={taskID:task.id,id:'public-test-record',data:record.data,expectedVersion:0,requestID:'public-save'};
    assert.equal((await value('save_page',repeatArgs)).delivery.phoneState,'awaiting_receipt');
    f.store.acknowledgePhone([{recordID:record.id,version:1}],phone);
    assert.equal((await value('save_page',repeatArgs)).delivery.phoneState,'phone_saved');
    assert.equal(f.store.getRecord(record.id).version,1);
    const finish=await value('finish_external_task',{taskID:task.id,requestID:'public-finish',result:{schemaVersion:'1.0',summary:'公网接口测试成功',questions:[],referencedRecordIDs:[record.id],evidence:[{recordID:record.id,version:1}]}});
    assert.equal(finish.task.status,'succeeded');assert.equal(finish.changes.length,1);assert.equal(f.store.getTask(task.id).origin,'external');
    assert.equal((await exchange(f,c,p)).status,400);
    const refreshed=await f.post('/boji/token',{grant_type:'refresh_token',client_id:c.client_id,refresh_token:tokens.refresh_token,resource:f.resource});assert.equal(refreshed.status,200);
    const next=await refreshed.json() as any;assert.notEqual(next.refresh_token,tokens.refresh_token);
    assert.equal((await f.post('/boji/token',{grant_type:'refresh_token',client_id:c.client_id,refresh_token:tokens.refresh_token,resource:f.resource})).status,400);
    assert.equal((await fetch(f.resource,{headers:{authorization:'Bearer '+next.access_token}})).status,401);
  }finally{await client.close();await f.close();}
});

test('拒绝 PKCE、回调、客户端和资源替换；拒绝授权页面跨站及连接码复用',async()=>{
  const f=await fixture();try{
    const c=await register(f),other=await register(f),p=await authorize(f,c);
    assert.equal((await exchange(f,c,p,{code_verifier:randomBytes(32).toString('base64url')})).status,400);
    assert.equal((await exchange(f,c,p,{resource:'https://attacker.invalid/mcp'})).status,400);
    assert.equal((await exchange(f,c,p,{redirect_uri:'https://attacker.invalid/callback'})).status,400);
    assert.equal((await exchange(f,other,p)).status,400);
    assert.equal((await exchange(f,c,p)).status,200);
    const unknown=await fetch(f.issuer+'/authorize?'+new URLSearchParams({client_id:c.client_id,redirect_uri:'https://attacker.invalid/callback',response_type:'code'}),{redirect:'manual'});assert.equal(unknown.status,400);assert.equal(unknown.headers.get('location'),null);
    const wrong=await pending(f,c,'https://attacker.invalid/mcp');assert.equal(wrong.r.status,302);assert.match(wrong.r.headers.get('location')!,/invalid_target/);
    const fresh=await pending(f,c),connection=f.auth.issueConnectionCode(f.agent),body={transaction:fresh.id,connection_code:connection.code,decision:'allow'};
    assert.equal((await f.post('/boji/consent',body,{cookie:fresh.cookie,origin:'https://attacker.invalid'})).status,403);
    assert.equal((await f.post('/boji/consent',body,{origin:f.origin})).status,400);
    assert.equal((await f.post('/boji/consent',body,{cookie:fresh.cookie,origin:f.origin})).status,302);
    const again=await pending(f,c);assert.equal((await f.post('/boji/consent',{...body,transaction:again.id},{cookie:again.cookie,origin:f.origin})).status,400);
  }finally{await f.close();}
});

test('Owner 权限、私有 API、伪造 Host、过期连接码和过期访问凭据均不能进入公网',async()=>{
  const f=await fixture();try{
    assert.throws(()=>f.auth.issueConnectionCode(f.store.createClient('owner test','owner')),/Agent/);
    assert.equal((await fetch(f.origin+'/v1/clients')).status,404);
    const spoofed=await new Promise<number>(r=>{request(f.issuer+'/health',{headers:{host:'attacker.invalid'}},response=>{response.resume();r(response.statusCode!);}).end();});
    assert.equal(spoofed,421);
    const c=await register(f),p=await pending(f,c),expired=f.auth.issueConnectionCode(f.agent,-1);
    assert.equal((await f.post('/boji/consent',{transaction:p.id,connection_code:expired.code,decision:'allow'},{cookie:p.cookie,origin:f.origin})).status,400);
    const valid=await authorize(f,c),tokens=await(await exchange(f,c,valid)).json() as any;
    f.auth.db.prepare("UPDATE auth_entries SET expires=? WHERE kind='access'").run(Date.now()-1);
    assert.equal((await fetch(f.resource,{headers:{authorization:'Bearer '+tokens.access_token}})).status,401);
    const bad=await fetch(f.issuer+'/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({redirect_uris:['http://attacker.invalid/cb']})});assert.equal(bad.status,400);
  }finally{await f.close();}
});

test('App 撤销公网 Agent 身份后，仍在有效期内的 OAuth 凭据不能调用工具',async()=>{
  const f=await fixture();try{
    const c=await register(f),p=await authorize(f,c),tokens=await(await exchange(f,c,p)).json() as any;
    f.store.revokeClient(f.agent.id,f.store.createClient('接口测试管理员','owner'));
    const response=await fetch(f.resource,{method:'POST',headers:{authorization:'Bearer '+tokens.access_token,'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/list',params:{}})});
    assert.equal(response.status,401);
    const refresh=await f.post('/boji/token',{grant_type:'refresh_token',client_id:c.client_id,refresh_token:tokens.refresh_token,resource:f.resource});
    assert.equal(refresh.status,400);assert.equal((await refresh.json() as any).error,'invalid_grant');
  }finally{await f.close();}
});

test('机密 OAuth 客户端凭据校验与主动撤销同时适用于公网路由',async()=>{
  const f=await fixture();try{
    const c=await register(f,'client_secret_post'),p=await authorize(f,c);assert.ok(c.client_secret);
    const incorrect=await exchange(f,c,p,{client_secret:'incorrect'});assert.equal(incorrect.status,400);assert.equal((await incorrect.json() as any).error,'invalid_client');
    const response=await exchange(f,c,p);assert.equal(response.status,200);const tokens=await response.json() as any;
    const revoked=await f.post('/boji/revoke',{client_id:c.client_id,client_secret:c.client_secret,token:tokens.refresh_token});assert.equal(revoked.status,200);
    assert.equal((await fetch(f.resource,{headers:{authorization:'Bearer '+tokens.access_token}})).status,401);
  }finally{await f.close();}
});

// Protect the marketing/assets boundary from the existing invitation protocol.
test('官网使用原始 App logo，邀请和 MCP 仍需授权且不被索引',async()=>{
  const f=await fixture();try{
    const home=await fetch(f.issuer+'/');
    assert.equal(home.status,200);assert.equal(home.headers.get('x-robots-tag'),null);
    assert.match(home.headers.get('content-security-policy')!,/img-src 'self'/);
    const html=await home.text();assert.match(html,/真正参与每一次进步/);assert.doesNotMatch(html,/<script|style=/);
    const logo=await fetch(f.issuer+'/logo.png');assert.equal(logo.headers.get('content-type'),'image/png');
    assert.deepEqual(Buffer.from(await logo.arrayBuffer()),readFileSync('ios/Boji/Assets.xcassets/AppIcon.appiconset/AppIcon.png'));
    const url=f.issuer+'/i/'+'A'.repeat(43)+'/mcp';
    const invite=await fetch(url,{headers:{accept:'text/html'}});assert.equal(invite.status,200);assert.equal(invite.headers.get('x-robots-tag'),'noindex, nofollow');
    const mcp=await fetch(url,{method:'POST',headers:{'content-type':'application/json'},body:'{}'});assert.equal(mcp.status,401);assert.match(mcp.headers.get('www-authenticate')!,/resource_metadata/);
    assert.match(await(await fetch(f.issuer+'/about.txt')).text(),/PKCE/);
  }finally{await f.close();}
});

test('临时授权检查故障只重试检查，不消费刷新凭据；恢复后原 refresh 仍可用',async()=>{
  const f=await fixture();
  try {
    const c=await register(f),p=await authorize(f,c),response=await exchange(f,c,p),tokens=await response.json() as any;
    let calls=0;
    publicGateway(f.auth,'http://temporary.invalid',async()=>{calls++;return new Response('{}',{status:503});});
    const input={grant_type:'refresh_token',client_id:c.client_id,refresh_token:tokens.refresh_token,resource:f.resource};
    const failure=await f.post('/boji/token',input);
    assert.equal((await failure.json() as any).error,'temporarily_unavailable');assert.equal(calls,2);
    calls=0;
    publicGateway(f.auth,'http://temporary.invalid',async()=>{calls++;return new Response('{}',{status:calls===1?503:200});});
    const success=await f.post('/boji/token',input);assert.equal(success.status,200);assert.equal(calls,2);
    const next=await success.json() as any;assert.ok(next.refresh_token);
    publicGateway(f.auth,'http://temporary.invalid',async()=>new Response('{}',{status:401}));
    const revoked=await f.post('/boji/token',{...input,refresh_token:next.refresh_token});
    assert.equal((await revoked.json() as any).error,'invalid_grant');
  } finally {await f.close();}
});
