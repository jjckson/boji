import assert from 'node:assert/strict';
import { readFileSync,writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { UnauthorizedError,type OAuthClientProvider } from '@modelcontextprotocol/sdk/client/auth.js';
import type { OAuthClientInformationMixed,OAuthTokens } from '@modelcontextprotocol/sdk/shared/auth.js';
const dir=resolve('validation/phone-getboji-20261031');
const resource=readFileSync('/private/tmp/boji-phone-resource.secret','utf8').trim();
assert.ok(resource.startsWith('https://getboji.com/boji/i/'));
const session=randomUUID(),redirect='http://127.0.0.1:8800/callback';
let information:OAuthClientInformationMixed|undefined,tokens:OAuthTokens|undefined,verifier='';
let authorization:URL|undefined;
const provider:OAuthClientProvider={redirectUrl:redirect,clientMetadata:{client_name:'Boji Phone QA',redirect_uris:[redirect],token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token'],response_types:['code'],scope:'boji'},clientInformation:()=>information,saveClientInformation:v=>{information=v},tokens:()=>tokens,saveTokens:v=>{tokens=v},saveCodeVerifier:v=>{verifier=v},codeVerifier:()=>verifier,redirectToAuthorization:v=>{authorization=v},state:()=>session};
const timed:typeof fetch=(input,init)=>fetch(input,{...init,signal:AbortSignal.timeout(15000)});
let deliver:(value:string)=>void;
const callback=new Promise<string>(done=>{deliver=done});
const server=createServer((req,res)=>{
 const url=new URL(req.url!,redirect);
 if(url.pathname!=='/callback'||url.searchParams.get('state')!==session||!url.searchParams.get('code')){res.writeHead(400);res.end('Invalid callback');return;}
 res.writeHead(200,{'content-type':'text/html; charset=utf-8','cache-control':'no-store'});res.end('<title>波吉真机验收</title><h1>手机授权成功</h1><p>已通过 getboji.com 返回临时测试客户端。</p>');deliver(url.searchParams.get('code')!);
});
await new Promise<void>((done,reject)=>{server.once('error',reject);server.listen(8800,'127.0.0.1',done)});
const first=new Client({name:'boji-phone-qa',version:'1'}),client=new Client({name:'boji-phone-qa',version:'1'});
let receipt:Record<string,unknown>|undefined;
try {
 const transport=new StreamableHTTPClientTransport(new URL(resource),{authProvider:provider,fetch:timed});
 try{await first.connect(transport);assert.fail('Connected without phone approval')}catch(e){if(!(e instanceof UnauthorizedError))throw e;}
 assert.ok(authorization&&information);
 writeFileSync('/private/tmp/boji-phone-authorization.secret',authorization.toString(),{mode:0o600});
 console.log('WAITING_FOR_REAL_PHONE_APPROVAL');
 const code=await Promise.race([callback,new Promise<never>((_,reject)=>{const timer=setTimeout(()=>reject(Error('Phone approval timeout')),10*60000);timer.unref()})]);
 await transport.finishAuth(code);await first.close();
 await client.connect(new StreamableHTTPClientTransport(new URL(resource),{authProvider:provider,fetch:timed}));
 const tools=await client.listTools();assert.ok(tools.tools.some(t=>t.name==='get_context'));assert.ok(!tools.tools.some(t=>t.name.startsWith('save_')||t.name==='read_attachment'));
 const call=async(name:string,args:Record<string,unknown>)=>{const r=await client.callTool({name,arguments:args});assert.ok(!r.isError,'Tool failed: '+name);return r.structuredContent as any};
 await call('get_agent_contract',{});
 const begin=await call('begin_external_task',{prompt:'真实 iPhone getboji.com 邀请授权验收：只验证连接与结果回传，不修改健身记录。',provider:'other',externalSessionID:session,requestID:randomUUID()});
 await call('get_context',{taskID:begin.task.id,recentLimit:0});
 const finish=await call('finish_external_task',{taskID:begin.task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'真实 iPhone 生成的新域名邀请已通过手机界面批准、OAuth PKCE 及临时测试客户端连接；未修改健身记录。',questions:[],referencedRecordIDs:[],evidence:[]}});
 assert.equal(finish.task.status,'succeeded');assert.equal(finish.changes.length,0);
 const wrong=await timed('https://getboji.com/boji/mcp',{method:'POST',headers:{authorization:'Bearer '+tokens!.access_token,'content-type':'application/json'},body:'{}'});assert.equal(wrong.status,401);
 const reused=await timed(authorization,{redirect:'manual'});assert.equal(reused.status,400);
 receipt={at:new Date().toISOString(),issuer:'https://getboji.com/boji',physicalDevice:'iPhone 16 Pro Max',invitationCreatedOnPhone:true,automaticDiscovery:true,dynamicRegistration:true,pkceAuthorization:true,phoneApprovalSimulated:false,browserCallback:true,readOnlyScope:true,kinds:['page'],resourceBoundToken:true,singleUseInvite:true,taskResultInLocalStore:true,taskID:begin.task.id,recordWrites:0,realVendorTest:false};
 writeFileSync(resolve(dir,'public-receipt.json'),JSON.stringify(receipt,null,2)+'\n',{mode:0o600});
 console.log('CONNECTED_AND_VERIFIED_WAITING_FOR_PHONE_REVOCATION');
 for(let i=0;i<600;i++){
  const r=await timed(resource,{method:'POST',headers:{authorization:'Bearer '+tokens!.access_token,'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/list',params:{}})});
  if(r.status===401){receipt.revocationVerifiedByPublic401=true;writeFileSync(resolve(dir,'public-receipt.json'),JSON.stringify(receipt,null,2)+'\n',{mode:0o600});console.log('PUBLIC_REVOCATION_VERIFIED');break;}
  await new Promise(done=>setTimeout(done,1000));
 }
 assert.equal(receipt.revocationVerifiedByPublic401,true,'Revoke temporary QA connection in phone UI');
} finally {await first.close().catch(()=>{});await client.close().catch(()=>{});await new Promise<void>(done=>server.close(()=>done()));}
