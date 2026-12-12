import assert from 'node:assert/strict';
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { UnauthorizedError, type OAuthClientProvider } from '@modelcontextprotocol/sdk/client/auth.js';
import type { OAuthClientInformationMixed, OAuthTokens } from '@modelcontextprotocol/sdk/shared/auth.js';
import { dataRoot } from '../service/paths.js';

// Uses the real public route and a temporary, read-only invitation. Approval is
// simulated through the owner API; this does not certify a phone or vendor UI.
const issuer=process.env.BOJI_PUBLIC_ISSUER??'https://getboji.com/boji';
const owner=JSON.parse(readFileSync(resolve(dataRoot,'owner.secret.json'),'utf8'));
const timed:typeof fetch=(input,init)=>fetch(input,{...init,signal:AbortSignal.timeout(15000)});
async function local(method:string,path:string,body?:unknown) {
  const r=await timed((process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787')+path,{method,headers:{authorization:'Bearer '+owner.token,...(body===undefined?{}:{'content-type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)})});
  assert.equal(r.status,200,'Local validation API failed: '+path);
  return await r.json() as any;
}
const session=randomUUID(),name='公网邀请验收（临时）'+session.slice(0,8);
let clientInfo:OAuthClientInformationMixed|undefined,tokens:OAuthTokens|undefined,verifier='',authorizationURL:URL|undefined;
const provider:OAuthClientProvider={
  redirectUrl:'http://127.0.0.1:8800/callback',
  clientMetadata:{client_name:name,redirect_uris:['http://127.0.0.1:8800/callback'],token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token'],response_types:['code'],scope:'boji'},
  clientInformation:()=>clientInfo,saveClientInformation:v=>{clientInfo=v;},tokens:()=>tokens,saveTokens:v=>{tokens=v;},
  saveCodeVerifier:v=>{verifier=v;},codeVerifier:()=>verifier,redirectToAuthorization:v=>{authorizationURL=v;},state:()=>session,
};
const created=await local('POST','/v1/agent/invites',{name,access:'read',kinds:['page']});
const resource=created.url as string;
const initial=new Client({name:'boji-public-invite-validation',version:'1'});
const client=new Client({name:'boji-public-invite-validation',version:'1'});
const transport=new StreamableHTTPClientTransport(new URL(resource),{authProvider:provider,fetch:timed});
let identity:string|undefined,receipt:Record<string,unknown>|undefined;
try {
  assert.ok(resource.startsWith(issuer+'/i/'));
  assert.equal((await timed(issuer+'/health')).status,200);
  try {await initial.connect(transport);assert.fail('Unapproved invitation connected');}
  catch(e){if(!(e instanceof UnauthorizedError))throw e;}
  assert.ok(authorizationURL&&clientInfo,'SDK discovery and registration');
  const page=await timed(authorizationURL,{redirect:'manual'});
  assert.equal(page.status,200);
  const html=await page.text(),transaction=/name="transaction" value="([^"]+)"/.exec(html)?.[1];
  const cookie=page.headers.get('set-cookie')?.split(';')[0];
  assert.ok(transaction&&cookie,'Account confirmation page and cookie');assert.doesNotMatch(html,/class="code"/);
  const approvals=(await local('GET','/v1/agent/approvals')).approvals;
  const approval=approvals.find((a:any)=>a.name===name&&a.client===name);
  assert.ok(approval,'Public request reached the correct workspace and is waiting for account approval');
  assert.deepEqual(approval.kinds,['page']);assert.equal(approval.access,'read');
  const wait=()=>timed(issuer+'/consent/wait?transaction='+transaction,{headers:{cookie},redirect:'manual'});
  assert.equal((await wait()).status,200,'Authorization must wait for phone approval');
  const decision=await local('POST','/v1/agent/approvals/'+approval.id,{decision:'allow'});
  identity=decision.clientID;assert.ok(identity);
  const done=await wait();assert.equal(done.status,302);
  const callback=new URL(done.headers.get('location')!);assert.equal(callback.searchParams.get('state'),session);
  await transport.finishAuth(callback.searchParams.get('code')!);await initial.close();
  await client.connect(new StreamableHTTPClientTransport(new URL(resource),{authProvider:provider,fetch:timed}));
  const tools=await client.listTools();assert.ok(tools.tools.some(t=>t.name==='get_context'));
  assert.ok(!tools.tools.some(t=>t.name.startsWith('save_')||t.name==='read_attachment'));
  const call=async(name:string,args:Record<string,unknown>)=>{
    const r=await client.callTool({name,arguments:args});assert.ok(!r.isError,'MCP call failed: '+name);return r.structuredContent as any;
  };
  const begin=await call('begin_external_task',{prompt:'公网邀请配对验收：仅验证发现、手机批准接口、只读权限和结果回执，不修改个人资料。',provider:'other',externalSessionID:session,requestID:randomUUID()});
  await call('get_context',{taskID:begin.task.id,recentLimit:0});
  const finish=await call('finish_external_task',{taskID:begin.task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'公网邀请配对接口验收通过；本次以脚本模拟手机批准，不代表真实 personal agent 或手机界面验收。',questions:[],referencedRecordIDs:[],evidence:[]}});
  assert.equal(finish.task.status,'succeeded');assert.equal(finish.changes.length,0);
  assert.equal((await local('GET','/v1/tasks/'+begin.task.id)).status,'succeeded');
  assert.equal((await timed(issuer+'/mcp',{method:'POST',headers:{authorization:'Bearer '+tokens!.access_token,'content-type':'application/json'},body:'{}'})).status,401);
  const reused=await timed(authorizationURL,{redirect:'manual'});assert.equal(reused.status,400);assert.match(await reused.text(),/已经用过/);
  receipt={at:new Date().toISOString(),issuer,automaticDiscovery:true,dynamicRegistration:true,accountConfirmation:true,waitedForApproval:true,pkceAuthorization:true,readOnlyScope:true,resourceBoundToken:true,singleUseInvite:true,taskResultInLocalStore:true,recordWrites:0,taskID:begin.task.id,toolCount:tools.tools.length,phoneApprovalSimulated:true,realVendorTest:false};
} finally {
  await initial.close().catch(()=>{});await client.close().catch(()=>{});
  // Recover the client ID if approval succeeded but its response was interrupted.
  const connections=await local('GET','/v1/agent/links');
  identity??=connections.links.find((c:any)=>c.name===name)?.id;
  if(identity)await local('DELETE','/v1/agent/links/'+identity);
  else if(connections.invites.some((i:any)=>i.id===created.invite.id))await local('DELETE','/v1/agent/invites/'+created.invite.id);
}
assert.ok(tokens&&receipt,'Public invitation validation incomplete');
assert.equal((await timed(resource,{method:'POST',headers:{authorization:'Bearer '+tokens.access_token,'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/list',params:{}})})).status,401);
receipt.temporaryIdentityRevoked=true;
mkdirSync(resolve('validation'),{recursive:true});
writeFileSync(resolve('validation/public-invite-receipt.json'),JSON.stringify(receipt,null,2)+'\n',{mode:0o600});
console.log(JSON.stringify(receipt,null,2));
