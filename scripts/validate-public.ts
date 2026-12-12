import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { UnauthorizedError, type OAuthClientProvider } from '@modelcontextprotocol/sdk/client/auth.js';
import type { OAuthClientInformationMixed, OAuthTokens } from '@modelcontextprotocol/sdk/shared/auth.js';
import { PublicAuth } from '../service/public-auth.js';
import { runtimeRoot, dataRoot } from '../service/paths.js';
const issuer=process.env.BOJI_PUBLIC_ISSUER??'https://getboji.com/boji',resource=issuer+'/mcp',base='http://127.0.0.1:8787';
const owner=JSON.parse(readFileSync(resolve(dataRoot,'owner.secret.json'),'utf8'));
const timed:typeof fetch=(input,init)=>fetch(input,{...init,signal:AbortSignal.timeout(15000)});
const request=async(path:string,body:unknown)=>{
  const r=await timed(base+path,{method:'POST',headers:{authorization:'Bearer '+owner.token,'content-type':'application/json'},body:JSON.stringify(body)});if(!r.ok)throw new Error('本机准备失败。');return await r.json() as any;
};
const pairing=await request('/v1/pairing',{name:'公网连接验收（临时）',role:'agent'}),credential=await request('/v1/pair',{code:pairing.code});
const localAuth=new PublicAuth(resolve(runtimeRoot,'public-auth','oauth.sqlite'),issuer,resource);
const connection=localAuth.issueConnectionCode(credential);localAuth.close();
let clientInfo:OAuthClientInformationMixed|undefined,tokens:OAuthTokens|undefined,verifier='',authorizationURL:URL|undefined;
const provider:OAuthClientProvider={
  redirectUrl:'http://127.0.0.1:8800/callback',
  clientMetadata:{client_name:'波吉公网接口验收',redirect_uris:['http://127.0.0.1:8800/callback'],token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token'],response_types:['code'],scope:'boji'},
  clientInformation:()=>clientInfo,saveClientInformation:value=>{clientInfo=value;},tokens:()=>tokens,saveTokens:value=>{tokens=value;},
  saveCodeVerifier:value=>{verifier=value;},codeVerifier:()=>verifier,redirectToAuthorization:value=>{authorizationURL=value;},state:()=>session,
};
const session=randomUUID(),initial=new Client({name:'boji-public-validation',version:'1'}),transport=new StreamableHTTPClientTransport(new URL(resource),{authProvider:provider,fetch:timed});
const client=new Client({name:'boji-public-validation',version:'1'});
let receipt:Record<string,unknown>|undefined;
try{
  const health=await timed(issuer+'/health');if(!health.ok)throw new Error('公网健康检查失败。');
  try{await initial.connect(transport);throw new Error('未经授权的连接不应成功。');}catch(e){if(!(e instanceof UnauthorizedError))throw e;}
  if(!authorizationURL||!clientInfo)throw new Error('SDK 未自动发现授权入口或注册客户端。');
  const page=await timed(authorizationURL,{redirect:'manual'});if(page.status!==200)throw new Error('授权页面无法打开。');
  const html=await page.text(),transaction=/name="transaction" value="([^"]+)"/.exec(html)?.[1],cookie=page.headers.get('set-cookie')?.split(';')[0];
  if(!transaction||!cookie)throw new Error('授权页面缺少防伪信息。');
  const consent=await timed(issuer+'/consent',{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',cookie,origin:new URL(issuer).origin},body:new URLSearchParams({transaction,connection_code:connection.code,decision:'allow'}),redirect:'manual'});
  if(consent.status!==302)throw new Error('一次性连接码授权失败。');
  const callback=new URL(consent.headers.get('location')!);if(callback.searchParams.get('state')!==session)throw new Error('OAuth state 不匹配。');
  await transport.finishAuth(callback.searchParams.get('code')!);await initial.close();
  await client.connect(new StreamableHTTPClientTransport(new URL(resource),{authProvider:provider,fetch:timed}));
  const tools=await client.listTools();if(tools.tools.length!==20)throw new Error('公网工具列表不完整。');
  if(!client.getInstructions()?.includes('finish_external_task'))throw new Error('缺少结构化回写规则。');
  const call=async(name:string,args:Record<string,unknown>)=>{const r=await client.callTool({name,arguments:args});if(r.isError)throw new Error('公网工具调用失败：'+name);return r.structuredContent as any;};
  const begin=await call('begin_external_task',{prompt:'公网接口验收：自动发现、登录授权、实时读取和任务结果回写。不修改训练、饮食或个人目标。',provider:'other',externalSessionID:session,requestID:randomUUID()});
  const context=await call('get_context',{taskID:begin.task.id,recentLimit:0});
  const finish=await call('finish_external_task',{taskID:begin.task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'公网接口验收通过：SDK 自动发现授权服务并注册客户端，完成 PKCE 登录，读到 20 个工具和实时资料覆盖范围，任务结果已交回同一份波吉资料库。',questions:[],referencedRecordIDs:[],evidence:[]}});
  if(finish.task.status!=='succeeded'||finish.changes.length)throw new Error('公网任务回写状态不正确。');
  const stored=await timed(base+'/v1/tasks/'+begin.task.id,{headers:{authorization:'Bearer '+owner.token}});const task=await stored.json() as any;
  if(task.status!=='succeeded'||!task.result?.includes('公网接口验收通过'))throw new Error('同一资料库未收到公网结果。');
  receipt={at:new Date().toISOString(),url:resource,health:true,automaticDiscovery:true,dynamicRegistration:true,pkceAuthorization:true,toolCount:tools.tools.length,instructionsPresent:true,visibleRecordCount:context.coverage.totalVisibleRecords,recordWrites:finish.changes.length,taskID:begin.task.id,taskResultInLocalStore:true,chatgptAccountConnection:false,claudeAccountConnection:false};
}finally{
  await initial.close().catch(()=>{});await client.close().catch(()=>{});
  await request('/v1/clients/'+credential.id+'/revoke',{});
}
if(!tokens||!receipt)throw new Error('验收没有完整结束。');
const denied=await timed(resource,{method:'POST',headers:{authorization:'Bearer '+tokens.access_token,'content-type':'application/json',accept:'application/json, text/event-stream'},body:JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/list',params:{}})});
if(denied.status!==401)throw new Error('撤销身份后仍可访问。');
receipt.temporaryIdentityRevoked=true;
mkdirSync(resolve('validation'),{recursive:true});writeFileSync(resolve('validation/public-receipt.json'),JSON.stringify(receipt,null,2)+'\n');console.log(JSON.stringify(receipt));
