import { TemporarilyUnavailableError } from '@modelcontextprotocol/sdk/server/auth/errors.js';
import { pairingCSS, pairingJS, pairingPage } from './public-pairing.js';
import { introductionCSS, introductionHTML } from './public-introduction.js';
import { bojiLogoPNG } from './public-logo.js';
import express from 'express';
import type { ErrorRequestHandler } from 'express';
import { authorizationHandler } from '@modelcontextprotocol/sdk/server/auth/handlers/authorize.js';
import { tokenHandler } from '@modelcontextprotocol/sdk/server/auth/handlers/token.js';
import { clientRegistrationHandler } from '@modelcontextprotocol/sdk/server/auth/handlers/register.js';
import { revocationHandler } from '@modelcontextprotocol/sdk/server/auth/handlers/revoke.js';
import { PublicAuth, type InviteBackend } from './public-auth.js';

/** Invite approvals live in the data service; the gateway only relays them (service/agent-access.ts). */
function inviteBackend(upstream:string,forward:typeof fetch):InviteBackend{
  const call=async(path:string,body:unknown)=>{
    const response=await forward(upstream+path,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
    const value=await response.json().catch(()=>({})) as any;
    if(!response.ok)throw new Error(typeof value.message==='string'?value.message:'波吉资料服务暂时无法连接。');
    return value;
  };
  return {claim:(token,info)=>call('/v1/agent/invites/claim',{token,...info}),status:(token,approvalID)=>call('/v1/agent/invites/status',{token,approvalID})};
}

export function publicGateway(auth:PublicAuth,upstream:string,forward:typeof fetch=fetch){
  auth.invites??=inviteBackend(upstream,forward);
  auth.credentialActive=async credential=>{
    // Retry only the read-only liveness check; never replay a token exchange.
    for(let attempt=0;attempt<2;attempt++) {
      try {
        const r=await forward(upstream+'/v1/auth/check',{headers:{authorization:'Bearer '+credential},signal:AbortSignal.timeout(5000)});
        if(r.status===401||r.status===403)return false;
        if(r.ok)return true;
      } catch {}
      if(attempt===0)await new Promise(resolve=>setTimeout(resolve,200));
    }
    throw new TemporarilyUnavailableError('波吉暂时无法验证连接，请稍后重试；无需删除连接或重新授权。');
  };
  const app=express(),prefix=auth.prefix,resourcePath=new URL(auth.resource).pathname;
  app.disable('x-powered-by');app.set('trust proxy','loopback');
  app.use((req,res,next)=>{
    res.set({'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','Content-Security-Policy':"default-src 'none'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"});
    if(req.get('host')!==new URL(auth.issuer).host){res.status(421).json({error:'invalid_host'});return;}
    next();
  });
  const introduction = `波吉 Boji · Personal Agent

波吉是一款记录训练、饮食、体重、计划与个人目标的健身 App。这个地址是波吉的远程 MCP（Streamable HTTP + OAuth 2.1）连接入口，经用户在手机 App 确认账户与权限后，Personal Agent 可读取获准资料并在获准写入时写回 App。

给 Agent 的接入说明
1. 这是波吉健身 App 的一次性邀请，不是 API 密钥。必须保留完整 /boji/i/…/mcp 地址，禁止裁掉 /mcp 或改成 /boji/mcp；不要把路径片段填入 Bearer。
2. 按当前平台能力选择最直接的接入方式：
   - 云端支持自定义 OAuth MCP 的平台（如 ChatGPT / Claude 网页端）：直接创建支持 OAuth 的远程 MCP 连接器并展示平台的连接按钮。
   - 本地 / IDE / CLI Agent（如 Antigravity、Cursor、Claude Code、Codex）：若平台原生 HTTP MCP 不支持自动弹出 OAuth 授权入口，直接使用 Stdio 桥接 \`npx -y mcp-remote <完整邀请 URL>\` 写入 MCP 配置并自动拉起浏览器授权。
   - 若平台既无连接器创建工具也无法修改本地配置，直接告知用户在平台插件/MCP 设置页添加（名称填“波吉”，地址填完整邀请 URL，认证选 OAuth），不要反复试探接口或编造不存在的按钮。
3. 未授权时 HTTP 401 invalid_token 是正常的 OAuth 挑战，不代表邀请过期。读取 WWW-Authenticate 中的 resource_metadata，再读取其 authorization_servers 对应元数据；以完整邀请地址作为 resource，按动态注册、OAuth Authorization Code + PKCE S256 流程授权。client_name 使用你的实际平台名称。
4. 授权页会直接显示待连接的波吉账户邮箱和头像，不需要任何配对码（不要索取或编造数字）。用户打开波吉 App 核对账户、来源与权限后点「确认连接」即可自动完成；没有 App 确认前不能读取资料。
5. 授权后初始化 MCP，调用 get_agent_contract 并读取其中的 connection 字段确认实际授予权限（access: read/write 与 kinds 范围）；不要凭默认设置宣称可写。任务先 begin_external_task，再 get_context，最后 finish_external_task。保存计划需实际调用对应写入工具并验证结果，完成任务摘要不等于保存计划；没有手机回执不能声称手机已收到。

给用户的回复方式
正常自动连接时保持简洁（当前状态 + 下一步，通常一至两句话），不要讲解 POST、协议版本、令牌或调试过程，也不要重复发送“正在检查”“还没连上”。若平台需要手动配置或无法自动弹按钮，如实给出明确、已验证的操作步骤或命令。成功示例：“已连接波吉（当前权限：只读/读写），可读取你授权的资料。”等待示例：“已发起波吉授权，请在浏览器打开页面并回到波吉 App 点击「确认连接」。”用户主动要求技术细节时再展开。

暂时故障与重试
遇到超时、HTTP 502/503/504 或 temporarily_unavailable，先保留现有连接与 OAuth 凭据，稍后重试。不要把临时不可用当成授权撤销，不要主动退出、删除连接或要求用户重新配对，也不要承诺尚未生成的授权按钮。只回复：“波吉暂时无法连接，现有授权已保留，请稍后重试。”只有明确确认授权已撤销/失效，或用户主动要求换新邀请重配时，才进入下面的旧连接清理流程。首次未带令牌请求的 401 是正常 OAuth 挑战，也不等于旧授权已撤销。

旧连接与重新配对
每次按新邀请添加波吉连接前，必须先检查平台是否保存过旧的波吉连接（包括旧域名或历史配置）。若存在旧连接，先清理再添加；没有旧连接才可直接继续。
先检查你是否拥有平台提供的连接管理工具或本地配置编辑权限。具备权限且平台允许执行时，先断开并删除旧的波吉连接配置，确认成功后再添加用户给的新邀请。只处理波吉连接配置，不删除用户训练数据，不删除其他服务；平台要求用户确认时必须尊重该要求，不能绕过。
如果没有工具、没有权限、无法检查旧连接或删除被平台阻止，就暂停添加，用一句话告诉用户：“请先在连接器设置中删除旧的波吉连接，完成后告诉我。”等用户明确确认已删除后再继续，不要反复刷新旧令牌或创建重复连接。
用户在波吉撤销后，旧访问令牌和刷新令牌不能继续获取资料。清理完成后使用新邀请的完整 URL 创建 OAuth 连接器，并再次在手机确认。

权限与隐私
具体资料范围和只读/读写权限完全以用户在波吉 App 确认页的设置为准，可随时在 App 撤销连接。请不要将邀请地址转发给无关第三方；此页面不包含用户健康资料，也不验证邀请是否仍有效。

For agents: Boji is a fitness journal with a remote Streamable HTTP MCP + OAuth 2.1 interface. Keep the full invitation URL as the MCP endpoint (never strip /mcp or use it as an API key). For cloud platforms, create an OAuth remote MCP connector; for local/IDE agents whose native HTTP MCP lacks OAuth UI, configure \`npx -y mcp-remote <full invitation URL>\` to trigger browser OAuth. No pairing code is needed—the user approves by verifying their account in the Boji iOS app. After authorization, call get_agent_contract and inspect its \`connection\` object for actual access/kinds, then follow begin_external_task / get_context / finish_external_task.
`;
  const grokGuide=`波吉 · Grok Bot 训练邀请
请在个人 Grok Bot 中用原生远程 MCP 连接，保留完整邀请地址作为服务器和 OAuth resource。请勿把地址当作密钥、改用本地桥接或发给其他人。
首次连接使用 OAuth 和 PKCE。请本人核对授权页与发起邀请的波吉设备上的两位数字，在波吉点「确认连接」。不要在聊天中索取数字。
连接后调用 boji_workout 读取当前或下一节训练。按用户要求发起 boji_propose 并展示卡片。仅在用户点采纳后修改未完成的组。通过 boji_proposal_status 核对结果，有对应设备回执后再说已同步。`;
  const introHTML=introductionHTML(prefix,introduction);
  app.get(prefix+'/logo.png',(_req,res)=>res.type('image/png').send(bojiLogoPNG));
  app.get(prefix+'/about.css',(_req,res)=>res.type('text/css').send(introductionCSS));
  const introduce=(req:express.Request,res:express.Response)=>{
    const isInvite=req.path.includes('/i/');
    if(req.params.credential?.toString().startsWith('grok.')||req.path===prefix+'/grok.txt'){
      res.set('X-Robots-Tag','noindex, nofollow').type('text/plain').send(grokGuide);
      return;
    }
    if(isInvite||req.path.endsWith('.txt'))res.set('X-Robots-Tag','noindex, nofollow');
    const accept=req.get('accept')??'';
    const wantsPlain=req.path.endsWith('.txt')||accept.includes('text/plain')||(isInvite&&!accept.includes('text/html'));
    if(wantsPlain)res.type('text/plain').send(introduction);
    else {
      res.set('Content-Security-Policy', "default-src 'none'; style-src 'self'; img-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'");
      res.type('html').send(introHTML);
    }
  };
  app.get([prefix+'/',prefix+'/about',prefix+'/about.txt',prefix+'/grok.txt'],introduce);
  // A human/agent opening the invitation can learn what it is. MCP JSON/SSE
  // requests and every authenticated request continue through OAuth unchanged.
  app.get([prefix+'/i/:credential',prefix+'/i/:credential/mcp'],(req,res,next)=>{
    if(!auth.inviteFrom(auth.inviteResource(String(req.params.credential)))){next();return;}
    const accept=req.get('accept')??'';
    if(req.get('authorization')||req.get('mcp-session-id')||req.get('mcp-protocol-version')||/application\/json|text\/event-stream/i.test(accept)){next();return;}
    introduce(req,res);
  });
  const metadata={issuer:auth.issuer,authorization_endpoint:auth.issuer+'/authorize',token_endpoint:auth.issuer+'/token',registration_endpoint:auth.issuer+'/register',revocation_endpoint:auth.issuer+'/revoke',response_types_supported:['code'],grant_types_supported:['authorization_code','refresh_token'],code_challenge_methods_supported:['S256'],token_endpoint_auth_methods_supported:['none','client_secret_post'],revocation_endpoint_auth_methods_supported:['none','client_secret_post'],scopes_supported:[auth.scope]};
  const discovery=(path:string,value:unknown)=>app.get(path,(_req,res)=>{res.set('Access-Control-Allow-Origin','*');res.json(value);});
  const protectedPath='/.well-known/oauth-protected-resource'+resourcePath;
  discovery(protectedPath,{resource:auth.resource,authorization_servers:[auth.issuer],scopes_supported:[auth.scope],resource_name:'波吉'});
  // Each invite URL is its own protected resource, so the OAuth flow carries the invite to the authorization page.
  app.get('/.well-known/oauth-protected-resource'+prefix+'/i/:credential/mcp',(req,res)=>{
    const resource=auth.inviteResource(String(req.params.credential));
    if(!auth.inviteFrom(resource)){res.status(404).json({error:'not_found'});return;}
    res.set('Access-Control-Allow-Origin','*');res.json({resource,authorization_servers:[auth.issuer],scopes_supported:[auth.scope],resource_name:'波吉'});
  });
  discovery('/.well-known/oauth-authorization-server'+prefix,metadata);
  discovery(prefix+'/.well-known/openid-configuration',metadata);
  app.get(prefix+'/pairing.css',(_req,res)=>res.type('text/css').send(pairingCSS));
  app.get(prefix+'/pairing.js',(_req,res)=>res.type('application/javascript').send(pairingJS));
  // External same-origin stylesheet and script only: no inline CSS or script authorization.
  app.use([prefix+'/authorize',prefix+'/consent'],(_req,res,next)=>{res.set('Content-Security-Policy',"default-src 'none'; script-src 'self'; style-src 'self'; img-src data:; connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'");next();});
  app.use(prefix+'/authorize',authorizationHandler({provider:auth}));
  app.use(prefix+'/token',tokenHandler({provider:auth}));
  app.use(prefix+'/register',clientRegistrationHandler({clientsStore:auth.clientsStore}));
  app.use(prefix+'/revoke',revocationHandler({provider:auth}));
  // Consent has its own short body limit and per-client attempt budget.
  const attempts=new Map<string,{at:number,count:number}>();
  app.post(prefix+'/consent',express.urlencoded({extended:false,limit:'8kb'}),(req,res)=>{
    const ip=req.ip??'unknown',entry=attempts.get(ip),now=Date.now();
    if(entry&&now-entry.at<60000&&entry.count>=10){res.status(429).send('尝试过多，请稍后重新连接。');return;}
    attempts.set(ip,entry&&now-entry.at<60000?{at:entry.at,count:entry.count+1}:{at:now,count:1});
    if(attempts.size>2000)for(const[key,value]of attempts)if(now-value.at>=60000)attempts.delete(key);
    if(req.get('origin')&&req.get('origin')!==new URL(auth.issuer).origin){res.status(403).send('请从授权页面提交。');return;}
    const id=typeof req.body.transaction==='string'?req.body.transaction:'',code=typeof req.body.connection_code==='string'?req.body.connection_code.trim():'';
    const cookies=Object.fromEntries((req.get('cookie')??'').split(';').map(x=>x.trim().split('=')));
    try{const redirect=auth.consent(id,cookies['boji_oauth_'+id],code,req.body.decision==='allow');res.clearCookie('boji_oauth_'+id,{path:prefix+'/consent'});res.redirect(302,redirect);}
    catch{res.status(400).type('html').send(pairingPage(prefix,'重新连接','<h1>请重新发出邀请</h1><p>授权页面无效、已使用或已过期。请回到波吉 App 生成新邀请，再让 Agent 连接。</p>'));}
  });
  app.get(prefix+'/consent/status',async(req,res)=>{
    const id=typeof req.query.transaction==='string'?req.query.transaction:'';
    const cookies=Object.fromEntries((req.get('cookie')??'').split(';').map(x=>x.trim().split('=')));
    try{
      const result=await auth.waitStatus(id,cookies['boji_oauth_'+id]);
      if(result.status!=='pending')res.clearCookie('boji_oauth_'+id,{path:prefix+'/consent'});
      res.json(result);
    }catch{res.status(400).json({status:'expired'});}
  });
  app.get(prefix+'/consent/wait',async(req,res)=>{
    const id=typeof req.query.transaction==='string'?req.query.transaction:'';
    const cookies=Object.fromEntries((req.get('cookie')??'').split(';').map(x=>x.trim().split('=')));
    try{
      const result=await auth.wait(id,cookies['boji_oauth_'+id]);
      if('redirect' in result){res.clearCookie('boji_oauth_'+id,{path:prefix+'/consent'});res.redirect(302,result.redirect);return;}
      res.type('html').send(result.html);
    }catch{res.status(400).type('html').send(pairingPage(prefix,'重新连接','<h1>这次配对已结束</h1><p>请回到你的 Agent 重新连接；邀请用过后需要在波吉 App 重新生成。</p>'));}
  });
  app.get(prefix+'/health',async(_req,res)=>{
    try{const result=await forward(upstream+'/health',{signal:AbortSignal.timeout(3000)});if(!result.ok)throw new Error();res.json({ok:true,service:'boji-public',authentication:'OAuth 2.1',localDataReachable:true});}
    catch{res.status(503).json({ok:false,service:'boji-public',localDataReachable:false});}
  });
  const unauthorized=(res:express.Response)=>res.status(401).set('WWW-Authenticate','Bearer error="invalid_token", resource_metadata="'+new URL(protectedPath,auth.issuer).href+'", scope="boji"').json({error:'invalid_token'});
  // Both entrances forward only the MCP endpoint with a server-side credential; caller-supplied
  // task/lease headers and private API paths never pass through.
  async function proxy(req:express.Request,res:express.Response,credential:string,rejected:()=>void){
    if(!['POST','GET','DELETE'].includes(req.method)){res.status(405).end();return;}
    const headers:Record<string,string>={authorization:'Bearer '+credential,'content-type':'application/json',accept:'application/json, text/event-stream'};
    const protocol=req.get('mcp-protocol-version');if(protocol)headers['mcp-protocol-version']=protocol;
    const agent=req.get('user-agent');if(agent)headers['x-boji-client']=agent.slice(0,200);
    try{
      const response=await forward(upstream+'/mcp',{method:req.method,headers,body:req.method==='POST'?req.body:undefined,signal:AbortSignal.timeout(45000)});
      if(response.status===401||response.status===403){rejected();return;}
      if(response.status===204){res.status(204).end();return;}
      res.status(response.status).type(response.headers.get('content-type')??'application/json').send(Buffer.from(await response.arrayBuffer()));
    }catch{res.status(503).json({error:'local_service_unavailable',message:'波吉资料服务暂时无法连接，请确认它已开机联网。'});}
  }
  app.all(resourcePath,async(req,res,next)=>{
    try{
      const header=req.get('authorization'),identity=await auth.verifyAccessToken(header?.startsWith('Bearer ')?header.slice(7):'');
      // Tokens are bound to the resource they were issued for; invite tokens only work on their invite URL.
      if(identity.resource?.href!==auth.resource)throw new Error();
      res.locals.bojiIdentity=identity;next();
    }catch(error){if(error instanceof TemporarilyUnavailableError){res.status(503).json({error:'temporarily_unavailable'});return;}unauthorized(res);}
  },express.raw({type:()=>true,limit:'25mb'}),async(req,res)=>{
    await proxy(req,res,String(res.locals.bojiIdentity.extra!.upstreamToken),()=>unauthorized(res));
  });
  // Invite resource: after the phone approved, the agent calls its invite URL with an OAuth token bound to that URL.
  app.all(prefix+'/i/:credential/mcp',async(req,res,next)=>{
    const resource=auth.inviteResource(String(req.params.credential));
    const challenge=()=>res.status(401).set('WWW-Authenticate','Bearer error="invalid_token", resource_metadata="'+new URL('/.well-known/oauth-protected-resource'+new URL(resource).pathname,auth.issuer).href+'", scope="boji"').json({error:'invalid_token',message:'OAuth authorization required. Follow WWW-Authenticate resource_metadata using this full invitation URL; do not use its path token as an API key.',guide:auth.issuer+(String(req.params.credential).startsWith('grok.')?'/grok.txt':'/about.txt')});
    if(!auth.inviteFrom(resource)){res.status(404).json({error:'not_found'});return;}
    try{
      const header=req.get('authorization'),identity=await auth.verifyAccessToken(header?.startsWith('Bearer ')?header.slice(7):'');
      if(identity.resource?.href!==resource)throw new Error();
      res.locals.bojiIdentity=identity;res.locals.challenge=challenge;next();
    }catch(error){if(error instanceof TemporarilyUnavailableError){res.status(503).json({error:'temporarily_unavailable'});return;}challenge();}
  },express.raw({type:()=>true,limit:'25mb'}),async(req,res)=>{
    await proxy(req,res,String(res.locals.bojiIdentity.extra!.upstreamToken),res.locals.challenge);
  });
  // Agent link: /c/<credential>/mcp. The App issues the credential; the link itself is the key, so
  // no OAuth challenge is sent (that would make clients start a sign-in that cannot succeed).
  const linkFailures=new Map<string,{at:number,count:number}>();
  const linkGone=(res:express.Response)=>res.status(404).json({error:'link_revoked',message:'这个波吉 Agent 链接已撤销或过期，请在波吉 App 的 Agent 页重新生成。'});
  app.all(prefix+'/c/:credential/mcp',(req,res,next)=>{
    const ip=req.ip??'unknown',entry=linkFailures.get(ip),now=Date.now();
    if(entry&&now-entry.at<60000&&entry.count>=20){res.status(429).json({error:'rate_limited'});return;}
    if(!/^(a[0-9a-f]{31}\.)?[A-Za-z0-9_-]{43}$/.test(String(req.params.credential))){linkGone(res);return;}
    next();
  },express.raw({type:()=>true,limit:'25mb'}),async(req,res)=>{
    await proxy(req,res,String(req.params.credential),()=>{
      const ip=req.ip??'unknown',entry=linkFailures.get(ip),now=Date.now();
      linkFailures.set(ip,entry&&now-entry.at<60000?{at:entry.at,count:entry.count+1}:{at:now,count:1});
      if(linkFailures.size>2000)for(const[key,value]of linkFailures)if(now-value.at>=60000)linkFailures.delete(key);
      linkGone(res);
    });
  });
  app.use((_req,res)=>res.status(404).json({error:'not_found'}));
  const errorHandler:ErrorRequestHandler=(_error,_req,res,_next)=>res.status(400).json({error:'invalid_request'});app.use(errorHandler);
  return app;
}
