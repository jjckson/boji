import type {PairingAccount} from './agent-access.js';
import { escapeHTML as escape, pairingAccountCard, pairingPage as page } from './public-pairing.js';
import { DatabaseSync } from 'node:sqlite';
import { chmodSync, mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import type { Response } from 'express';
import type { OAuthServerProvider, AuthorizationParams } from '@modelcontextprotocol/sdk/server/auth/provider.js';
import type { OAuthClientInformationFull, OAuthTokens, OAuthTokenRevocationRequest } from '@modelcontextprotocol/sdk/shared/auth.js';
import type { AuthInfo } from '@modelcontextprotocol/sdk/server/auth/types.js';
import { TemporarilyUnavailableError, InvalidGrantError, InvalidScopeError, InvalidTargetError, InvalidTokenError, InvalidClientMetadataError } from '@modelcontextprotocol/sdk/server/auth/errors.js';

const opaque=()=>randomBytes(32).toString('base64url');
const hash=(value:string)=>createHash('sha256').update(value).digest('hex');
type Grant={clientID:string,upstreamToken:string,upstreamID:string,expires:number,revoked:boolean,resource?:string};
type InviteClaim={token:string,approvalID:string,code:string,name:string,access:string,account?:PairingAccount|null};
type Pending={clientID:string,params:AuthorizationParams,nonceHash:string,resource?:string,invite?:InviteClaim};
type Code={clientID:string,grantID:string,challenge:string,redirectUri:string,resource?:string};
/** How the gateway reaches the data service for invite approvals (see service/agent-access.ts). */
export interface InviteBackend {
  claim(token:string,info:{clientName:string,origin:string|null}):Promise<{approvalID:string,code:string,name:string,access:string,account?:PairingAccount|null}>;
  status(token:string,approvalID:string):Promise<{status:'pending'|'approved'|'denied'|'expired',credential?:string}>;
}
const inviteCredential=/^((?:grok\.)?a[0-9a-f]{31}\.)?[A-Za-z0-9_-]{43}$/;
// The hosted Grok Bot OAuth flow also registers a desktop loopback URI. Never
// grant in-chat decisions to that URI or select a provider by its display name.
export const grokCallback='https://www.cursor.com/agents/mcp/oauth/callback';

type Token={clientID:string,grantID:string,used?:boolean};

// OAuth identities remain separate from the private Agent credential. Only the local
// administrator can issue a connection code; no public endpoint holds an owner token.
export class PublicAuth implements OAuthServerProvider {
  readonly db:DatabaseSync;
  readonly scope='boji';
  readonly prefix:string;
  invites?:InviteBackend;
  grokInvites?:InviteBackend;
  credentialActive?:(credential:string)=>Promise<boolean>;
  constructor(readonly file:string,readonly issuer:string,readonly resource:string) {
    const url=new URL(issuer);
    if(url.search||url.hash||!['https:','http:'].includes(url.protocol)||(url.protocol!=='https:'&&!['127.0.0.1','localhost'].includes(url.hostname)))throw new Error('公网地址必须使用 HTTPS。');
    this.prefix=url.pathname.replace(/\/$/,'');
    if(new URL(resource).href!==issuer.replace(/\/$/,'')+'/mcp')throw new Error('MCP 地址必须与授权入口对应。');
    mkdirSync(dirname(file),{recursive:true,mode:0o700});
    this.db=new DatabaseSync(file);chmodSync(file,0o600);
    this.db.exec('PRAGMA journal_mode=WAL; PRAGMA busy_timeout=5000; CREATE TABLE IF NOT EXISTS auth_entries (kind TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, expires INTEGER NOT NULL, PRIMARY KEY(kind,key));');
  }
  close(){this.db.close();}
  put(kind:string,key:string,value:unknown,expires:number){this.db.prepare('INSERT OR REPLACE INTO auth_entries VALUES (?,?,?,?)').run(kind,key,JSON.stringify(value),expires);}
  get<T>(kind:string,key:string):T|undefined{
    const row=this.db.prepare('SELECT value FROM auth_entries WHERE kind=? AND key=? AND expires>?').get(kind,key,Date.now()) as {value:string}|undefined;
    return row?JSON.parse(row.value):undefined;
  }
  remove(kind:string,key:string){this.db.prepare('DELETE FROM auth_entries WHERE kind=? AND key=?').run(kind,key);}
  clean(){this.db.prepare('DELETE FROM auth_entries WHERE expires<=?').run(Date.now());}
  atomic<T>(fn:()=>T):T{this.db.exec('BEGIN IMMEDIATE');try{const result=fn();this.db.exec('COMMIT');return result;}catch(e){this.db.exec('ROLLBACK');throw e;}}
  readonly clientsStore={
    getClient:async(id:string)=>this.get<OAuthClientInformationFull>('client',id),
    registerClient:async(client:Omit<OAuthClientInformationFull,'client_id'|'client_id_issued_at'>)=>{
      if(!client.redirect_uris.length||client.redirect_uris.length>8||client.redirect_uris.some(uri=>{
        const u=new URL(uri);return Boolean(u.hash||u.username||u.password)||!(u.protocol==='https:'||(u.protocol==='http:'&&['localhost','127.0.0.1','[::1]'].includes(u.hostname)));
      }))throw new InvalidClientMetadataError('回调地址必须为 HTTPS 或本机回调。');
      if((client.grant_types??['authorization_code','refresh_token']).some(x=>!['authorization_code','refresh_token'].includes(x))||
        (client.response_types??['code']).some(x=>x!=='code')||!['none','client_secret_post'].includes(client.token_endpoint_auth_method??'client_secret_post'))throw new InvalidClientMetadataError('不支持的授权方式。');
      const full={...client,client_id:randomUUID(),client_id_issued_at:Math.floor(Date.now()/1000)};
      this.clean();
      this.put('client',full.client_id,full,Date.now()+365*86400000);return full;
    },
  };
  /** Invite URLs look like <issuer>/i/<invite>/mcp; returns the invite credential or null. */
  inviteFrom(resource?:URL|string){
    const href=typeof resource==='string'?resource:resource?.href,base=this.issuer.replace(/\/$/,'')+'/i/';
    if(!href?.startsWith(base)||!href.endsWith('/mcp'))return null;
    const token=href.slice(base.length,-4);return inviteCredential.test(token)?token:null;
  }
  inviteResource(token:string){return this.issuer.replace(/\/$/,'')+'/i/'+token+'/mcp';}
  /** Accepts the fixed MCP resource or an invite resource; returns the invite credential for the latter. */
  checkResource(resource?:URL):string|null{
    if(resource?.href===this.resource)return null;
    const invite=this.inviteFrom(resource);
    if(!invite)throw new InvalidTargetError('resource 必须为波吉 MCP 地址。');
    return invite;
  }
  checkScopes(scopes?:string[]){if(scopes?.some(x=>x!==this.scope))throw new InvalidScopeError('仅支持 boji 权限。');}
  issueConnectionCode(credential:{id:string,token:string,role:string},ttlMs=600000){
    if(credential.role!=='agent')throw new Error('公网只能使用 Agent 权限。');
    const code=randomBytes(12).toString('base64url'),expires=Date.now()+ttlMs;
    this.clean();this.put('connection',hash(code),credential,expires);
    return {code,expiresAt:new Date(expires).toISOString()};
  }
  async authorize(client:OAuthClientInformationFull,params:AuthorizationParams,res:Response){
    const inviteToken=this.checkResource(params.resource);this.checkScopes(params.scopes);
    if(!/^[A-Za-z0-9_-]{43}$/.test(params.codeChallenge))throw new InvalidGrantError('PKCE S256 challenge 无效。');
    let invite:InviteClaim|undefined;
    if(inviteToken) {
      // Invite flow: ask the data service to open an approval on the phone; no code is typed here.
      const grok=inviteToken.startsWith('grok.');
      if(grok&&(params.redirectUri!==grokCallback||!params.state||!client.redirect_uris.includes(grokCallback)))
        throw new InvalidTargetError('请从 Grok Bot 的云端连接器打开此邀请。');
      const backend=grok?this.grokInvites:this.invites;
      if(!backend){res.status(503).type('html').send(page(this.prefix,'连接波吉','<h1>暂时无法连接</h1><p>这个入口没有接到波吉资料服务。</p>'));return;}
      try{invite={token:inviteToken,...await backend.claim(inviteToken,{clientName:grok?'Grok Bot':client.client_name??'外部 Agent',origin:new URL(params.redirectUri).origin})};}
      catch(error){res.status(400).type('html').send(page(this.prefix,'连接波吉','<h1>无法连接</h1><p>'+escape((error as Error).message||'这个邀请无效或已过期。')+'</p>'));return;}
    }
    const id=opaque(),nonce=opaque();this.clean();
    this.put('pending',id,{clientID:client.client_id,params:{...params,resource:undefined},nonceHash:hash(nonce),resource:params.resource!.href,invite},Date.now()+600000);
    res.cookie('boji_oauth_'+id,nonce,{httpOnly:true,secure:new URL(this.issuer).protocol==='https:',sameSite:'lax',path:this.prefix+'/consent',maxAge:600000});
    res.type('html').send(invite?this.waitingPage(id,client.client_name??'外部 Agent',params.redirectUri,invite):this.consentPage(id,client));
  }
  private formatOrigin(redirectUri:string){
    const u=new URL(redirectUri);
    if(['127.0.0.1','localhost','[::1]'].includes(u.hostname))return `本机桌面客户端 (${u.origin})`;
    return u.origin;
  }
  waitingPage(id:string,clientName:string,redirectUri:string,invite:InviteClaim){
    const waitUrl=this.prefix+'/consent/wait?transaction='+encodeURIComponent(id);
    const statusUrl=this.prefix+'/consent/status?transaction='+encodeURIComponent(id);
    if(invite.token.startsWith('grok.')){
      const html=`<div class="eyebrow">BOJI · 首次授权</div><h1>连接 Grok Bot</h1>
        <p class="lead">在发出邀请的波吉设备上核对账号和下方数字。数字不同，请拒绝连接。</p>
        <div class="code">${escape(invite.code)}</div>
        <div class="permission"><b>仅开放当前一节训练</b><p>Grok Bot 可以查看进行中或下一节待练的安排并给出提案。你在聊天卡片点采纳后，波吉才会修改未完成的组。可随时在波吉断开。</p></div>
        <p class="return">确认后自动返回 Grok Bot。仅在你的个人账号中使用。</p>
        <form method="post" action="${escape(this.prefix+'/consent')}"><input type="hidden" name="transaction" value="${escape(id)}"><button name="decision" value="deny">取消连接</button></form>`;
      return page(this.prefix,'连接 Grok Bot',html,waitUrl,statusUrl);
    }
    return page(this.prefix,'确认账户连接',`<div class="eyebrow">CONNECT · 账户授权</div><h1>在手机上确认，<br>即可完成连接。</h1><p class="lead"><strong>${escape(clientName)}</strong> 请求接入你的波吉资料，无需输入配对码。</p><ol class="progress" aria-label="连接进度"><li class="done"><b>01 · 已发起</b><span>授权请求已就绪</span></li><li class="active" data-step="2"><b>02 · 手机确认</b><span>在 App 核对账户与权限</span></li><li data-step="3"><b>03 · 完成</b><span>自动返回你的 Agent</span></li></ol>${pairingAccountCard(invite.account)}<ol class="steps"><li>打开波吉 App 的 Personal Agent</li><li>确认账户与权限，点「确认连接」</li></ol><div class="permission"><b>${invite.access==='write'?'读取和写入':'仅允许读取'}</b><p>${invite.access==='write'?'按你的要求读取和保存获准资料，每次修改均可撤销。':'仅读取获准资料，不修改任何记录。'}可随时在波吉 App 撤销。</p></div><p class="return">连接来源：${escape(this.formatOrigin(redirectUri))}<br>批准后本页会自动完成并返回；Agent 名字与头像可在 App 中修改。</p><form method="post" action="${escape(this.prefix+'/consent')}"><input type="hidden" name="transaction" value="${escape(id)}"><button name="decision" value="deny" formnovalidate>取消连接</button></form>`,waitUrl,statusUrl);
  }
  /** Polled by pairing.js via fetch without page flicker; issues the OAuth code once approved. */
  async waitStatus(id:string,nonce:string|undefined):Promise<{status:'pending'}|{status:'approved'|'denied',redirect:string}>{
    const pending=this.get<Pending>('pending',id);
    if(!pending||!nonce||hash(nonce)!==pending.nonceHash||!pending.invite||!this.invites)throw new InvalidGrantError('授权页面已失效，请重新连接。');
    const redirect=new URL(pending.params.redirectUri);
    if(pending.params.state)redirect.searchParams.set('state',pending.params.state);
    const backend=pending.invite.token.startsWith('grok.')?this.grokInvites:this.invites;
    if(!backend)throw new InvalidGrantError('连接服务不可用。');
    const status=await backend.status(pending.invite.token,pending.invite.approvalID);
    if(status.status==='pending')return {status:'pending'};
    this.remove('pending',id);
    if(status.status!=='approved'||!status.credential){redirect.searchParams.set('error','access_denied');return {status:'denied',redirect:redirect.href};}
    const grantID=randomUUID(),expires=Date.now()+90*86400000,code=opaque();
    this.put('grant',grantID,{clientID:pending.clientID,upstreamID:pending.invite.approvalID,upstreamToken:status.credential,expires,revoked:false,resource:pending.resource},expires);
    this.put('code',hash(code),{clientID:pending.clientID,grantID,challenge:pending.params.codeChallenge,redirectUri:pending.params.redirectUri,resource:pending.resource},Date.now()+120000);
    redirect.searchParams.set('code',code);return {status:'approved',redirect:redirect.href};
  }
  /** Polled by the waiting page fallback (noscript / direct): keeps waiting, or finishes the authorization once the phone decided. */
  async wait(id:string,nonce:string|undefined):Promise<{html:string}|{redirect:string}>{
    const pending=this.get<Pending>('pending',id);
    if(!pending||!nonce||hash(nonce)!==pending.nonceHash||!pending.invite||!this.invites)throw new InvalidGrantError('授权页面已失效，请重新连接。');
    const result=await this.waitStatus(id,nonce);
    if(result.status==='pending'){const client=await this.clientsStore.getClient(pending.clientID);return {html:this.waitingPage(id,client?.client_name??'外部 Agent',pending.params.redirectUri,pending.invite)};}
    return {redirect:result.redirect};
  }
  consentPage(id:string,client:OAuthClientInformationFull){
    return page(this.prefix,'连接波吉','<div class="eyebrow">CONNECT · PERSONAL AGENT</div><h1>从你的波吉账户<br>发起连接。</h1><p class="lead">正在连接 <strong>'+escape(client.client_name??'外部 Agent')+'</strong>。这个通用入口还未关联波吉账户。</p><ol class="steps"><li>登录波吉 App，打开 Personal Agent</li><li>生成邀请，添加到你的 Agent</li><li>回波吉确认账户与权限</li></ol><form method="post" action="'+escape(this.prefix+'/consent')+'"><input type="hidden" name="transaction" value="'+escape(id)+'"><button name="decision" value="deny" formnovalidate>返回 Agent</button></form>');
  }
  consent(id:string,nonce:string|undefined,connectionCode:string,allow:boolean):string{
    return this.atomic(()=>{
      const pending=this.get<Pending>('pending',id);
      if(!pending||!nonce||hash(nonce)!==pending.nonceHash)throw new InvalidGrantError('授权页面已失效，请重新连接。');
      const redirect=new URL(pending.params.redirectUri);
      if(pending.params.state)redirect.searchParams.set('state',pending.params.state);
      if(!allow){this.remove('pending',id);redirect.searchParams.set('error','access_denied');return redirect.href;}
      if(pending.invite)throw new InvalidGrantError('请在波吉 App 里确认这次连接。');
      const credential=this.get<{id:string,token:string,role:string}>('connection',hash(connectionCode));
      if(!credential||credential.role!=='agent')throw new InvalidGrantError('连接码无效或已过期，请在 Mac 上生成新码。');
      this.remove('connection',hash(connectionCode));this.remove('pending',id);
      const grantID=randomUUID(),expires=Date.now()+30*86400000,code=opaque();
      this.put('grant',grantID,{clientID:pending.clientID,upstreamID:credential.id,upstreamToken:credential.token,expires,revoked:false,resource:this.resource},expires);
      this.put('code',hash(code),{clientID:pending.clientID,grantID,challenge:pending.params.codeChallenge,redirectUri:pending.params.redirectUri,resource:this.resource},Date.now()+120000);
      redirect.searchParams.set('code',code);return redirect.href;
    });
  }
  private validCode(client:OAuthClientInformationFull,code:string){
    const value=this.get<Code>('code',hash(code));
    if(!value||value.clientID!==client.client_id)throw new InvalidGrantError('授权码无效或已过期。');return value;
  }
  async challengeForAuthorizationCode(client:OAuthClientInformationFull,code:string){return this.validCode(client,code).challenge;}
  private grant(id:string){const grant=this.get<Grant>('grant',id);if(!grant||grant.revoked)throw new InvalidGrantError('连接已失效。');return grant;}
  private async liveGrant(id:string){
    const grant=this.grant(id);
    if(this.credentialActive && !await this.credentialActive(grant.upstreamToken)){
      this.put('grant',id,{...grant,revoked:true},grant.expires);
      throw new InvalidGrantError('波吉 App 已撤销此连接。请断开平台中的旧波吉连接，再用 App 的新邀请重新授权。');
    }
    return grant;
  }
  private tokens(clientID:string,grantID:string):OAuthTokens{
    const grant=this.grant(grantID),access=opaque(),refresh=opaque(),expiresIn=Math.min(3600,Math.floor((grant.expires-Date.now())/1000));
    this.put('access',hash(access),{clientID,grantID},Date.now()+expiresIn*1000);
    this.put('refresh',hash(refresh),{clientID,grantID,used:false},grant.expires);
    return {access_token:access,token_type:'Bearer',expires_in:expiresIn,refresh_token:refresh,scope:this.scope};
  }
  async exchangeAuthorizationCode(client:OAuthClientInformationFull,code:string,_verifier?:string,redirectUri?:string,resource?:URL){
    this.checkResource(resource);
    await this.liveGrant(this.validCode(client,code).grantID);
    return this.atomic(()=>{const value=this.validCode(client,code);if(redirectUri!==value.redirectUri)throw new InvalidGrantError('回调地址不匹配。');
      if(resource!.href!==(value.resource??this.resource))throw new InvalidTargetError('resource 与授权时不一致。');this.remove('code',hash(code));return this.tokens(client.client_id,value.grantID);});
  }
  async exchangeRefreshToken(client:OAuthClientInformationFull,refreshToken:string,scopes?:string[],resource?:URL){
    this.checkResource(resource);this.checkScopes(scopes);
    // Commit reuse revocation even when the refresh request is rejected.
    const key=hash(refreshToken),value=this.get<Token>('refresh',key);
    if(!value||value.clientID!==client.client_id)throw new InvalidGrantError('刷新凭据无效。');
    const owner=this.get<Grant>('grant',value.grantID);
    if(owner&&resource!.href!==(owner.resource??this.resource))throw new InvalidTargetError('resource 与授权时不一致。');
    if(value.used){const grant=this.get<Grant>('grant',value.grantID);if(grant)this.put('grant',value.grantID,{...grant,revoked:true},grant.expires);throw new InvalidGrantError('刷新凭据已使用，连接已撤销。');}
    await this.liveGrant(value.grantID);
    return this.atomic(()=>{const current=this.get<Token>('refresh',key);if(current?.used)throw new InvalidGrantError('刷新凭据已使用。');const grant=this.grant(value.grantID);this.put('refresh',key,{...value,used:true},grant.expires);return this.tokens(client.client_id,value.grantID);});
  }
  async verifyAccessToken(token:string):Promise<AuthInfo>{
    const value=this.get<Token>('access',hash(token));
    if(!value)throw new InvalidTokenError('访问凭据无效或已过期。');
    let grant:Grant;try{this.checkResource(new URL(this.grant(value.grantID).resource??this.resource));grant=await this.liveGrant(value.grantID);}catch(error){if(error instanceof TemporarilyUnavailableError)throw error;throw new InvalidTokenError('连接已撤销，请使用新邀请重新授权。');}
    return {token,clientId:value.clientID,scopes:[this.scope],resource:new URL(grant.resource??this.resource),extra:{upstreamToken:grant.upstreamToken,upstreamID:grant.upstreamID}};
  }
  async revokeToken(client:OAuthClientInformationFull,request:OAuthTokenRevocationRequest){
    const value=this.get<Token>('refresh',hash(request.token))??this.get<Token>('access',hash(request.token));
    if(value?.clientID===client.client_id){const grant=this.get<Grant>('grant',value.grantID);if(grant)this.put('grant',value.grantID,{...grant,revoked:true},grant.expires);}
  }
}
