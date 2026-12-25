import Fastify, { type FastifyInstance, type FastifyRequest } from 'fastify';
import { DatabaseSync } from 'node:sqlite';
import { createHash, randomUUID } from 'node:crypto';
import { mkdirSync, rmSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { z } from 'zod';
import { registerComputers } from './computers.js';
import { reviewAccess } from './review-access.js';
import { Store, DomainError } from './store.js';
import { createApp, inviteClaimSchema, inviteStatusSchema } from './app.js';
import { claimInvite, createGrokInvite, inviteStatus } from './agent-access.js';
import type { IdentityVerifier } from './apple-identity.js';
import type { PublicAuth } from './public-auth.js';
import type { Actor } from './schema.js';
import { EmailIdentity, type EmailSender } from './email-identity.js';

// Hosted mode: one directory (SQLite + attachments) per account, routed by a credential prefix.
// The single-user Store and createApp keep their exact behaviour; the hub only decides which one answers.
//
// Credential format: "<accountID>.<secret>". The hub strips the prefix and hands "<secret>" to that
// account's Store, which still validates it against its own `clients` table and roles.

const hash=(value:string)=>createHash('sha256').update(value).digest('hex');
const now=()=>new Date().toISOString();
const accountIDPattern=/^a[0-9a-f]{31}$/;
const splitCredential=(token:string|undefined)=>{
  const index=token?.indexOf('.')??-1;
  if(!token||index<=0)return null;
  const accountID=token.slice(0,index),secret=token.slice(index+1);
  return accountIDPattern.test(accountID)&&secret.length>0?{accountID,secret}:null;
};
interface Tenant { accountID:string; store:Store; app:FastifyInstance; ready:Promise<void>; lastUsed:number }

export interface HostedLimits { records:number; attachmentBytes:number; requestsPerMinute:number }
const limitsSchema=z.object({
  records:z.coerce.number().int().min(0).max(Number.MAX_SAFE_INTEGER),
  attachmentBytes:z.coerce.number().int().min(0).max(Number.MAX_SAFE_INTEGER),
  requestsPerMinute:z.coerce.number().int().min(1).max(Number.MAX_SAFE_INTEGER),
});

export class AccountHub {
  readonly root:string;
  readonly db:DatabaseSync;
  readonly limits:HostedLimits;
  readonly legacyAccountID:string|null;
  private tenants=new Map<string,Tenant>();
  private requests=new Map<string,number[]>();
  private lastSweep=0;
  constructor(root:string,readonly options:{maxOpen?:number;limits?:Partial<HostedLimits>;clock?:()=>number;agentLinkBase?:string;legacyRoot?:string}={}) {
    const parsed=limitsSchema.safeParse({
      records:options.limits?.records??process.env.BOJI_QUOTA_RECORDS??20000,
      attachmentBytes:options.limits?.attachmentBytes??process.env.BOJI_QUOTA_ATTACHMENT_BYTES??1024*1024*1024,
      requestsPerMinute:options.limits?.requestsPerMinute??process.env.BOJI_REQUESTS_PER_MINUTE??600,
    });
    if(!parsed.success)throw new Error('托管配额配置无效：记录数与附件字节数须为非负安全整数，每分钟请求数须为正安全整数。');
    this.limits=parsed.data;
    this.root=resolve(root);
    mkdirSync(resolve(this.root,'accounts'),{recursive:true,mode:0o700});
    this.db=new DatabaseSync(resolve(this.root,'accounts.sqlite'),{timeout:5000});
    this.db.exec('PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS accounts (id TEXT PRIMARY KEY,subject_hash TEXT NOT NULL UNIQUE,created_at TEXT NOT NULL,last_login_at TEXT NOT NULL,deleted_at TEXT)');
    // Additive migration: older hubs have no label column.
    const columns=this.db.prepare('PRAGMA table_info(accounts)').all() as {name:string}[];
    if(!columns.some(column=>column.name==='label'))this.db.exec('ALTER TABLE accounts ADD COLUMN label TEXT');
    for(const column of ['email','display_name','avatar'])if(!columns.some(item=>item.name===column))this.db.exec(`ALTER TABLE accounts ADD COLUMN ${column} TEXT`);
    this.db.exec('CREATE UNIQUE INDEX IF NOT EXISTS account_email_unique ON accounts(email) WHERE email IS NOT NULL');
    // Adopt the existing workspace in place. Never recreate its clients, tokens or record IDs.
    this.legacyAccountID=options.legacyRoot?this.accountIDFor('legacy:'+resolve(options.legacyRoot)):null;
    if(this.legacyAccountID)this.db.prepare('INSERT OR IGNORE INTO accounts(id,subject_hash,created_at,last_login_at,label) VALUES(?,?,?,?,?)')
      .run(this.legacyAccountID,hash('legacy:'+resolve(options.legacyRoot!)),now(),now(),'我的波吉');
  }
  /** Creates an account without Apple sign-in, for invitations issued on the server itself (scripts/hosted-invite.ts). */
  createInvitedAccount(label:string){
    const clean=label.trim().slice(0,100);
    if(!clean)throw new DomainError(422,'label_required','请填写邀请账号的备注名。');
    const subject='invite:'+randomUUID(),id=this.accountIDFor(subject),timestamp=now();
    this.db.prepare('INSERT INTO accounts(id,subject_hash,created_at,last_login_at,label) VALUES(?,?,?,?,?)').run(id,hash(subject),timestamp,timestamp,clean);
    return {accountID:id,label:clean,createdAt:timestamp};
  }
  accountIDFor(subject:string){return 'a'+hash('apple:'+subject).slice(0,31);}
  /** Returns the account for an Apple subject, creating it on first login. */
  upsertAccount(subject:string){
    const id=this.accountIDFor(subject),subjectHash=hash(subject),timestamp=now();
    const existing=this.db.prepare('SELECT * FROM accounts WHERE id=?').get(id) as any;
    if(existing&&existing.deleted_at){
      if(existsSync(this.directory(id)))throw new DomainError(409,'deletion_pending','旧资料尚未清除，请联系支持。');
      this.db.prepare('UPDATE accounts SET deleted_at=NULL,email=NULL,avatar=NULL,display_name=NULL,label=NULL,created_at=?,last_login_at=? WHERE id=?').run(timestamp,timestamp,id);
      return {id,newAccount:true};
    }
    if(existing){this.db.prepare('UPDATE accounts SET last_login_at=? WHERE id=?').run(timestamp,id);return {id,newAccount:false};}
    this.db.prepare('INSERT INTO accounts(id,subject_hash,created_at,last_login_at) VALUES(?,?,?,?)').run(id,subjectHash,timestamp,timestamp);
    return {id,newAccount:true};
  }
  account(id:string){
    const row=this.db.prepare('SELECT * FROM accounts WHERE id=? AND deleted_at IS NULL').get(id) as any;
    return row?{id:row.id as string,createdAt:row.created_at as string,lastLoginAt:row.last_login_at as string,label:(row.label??null) as string|null,
      email:(row.email??null) as string|null,displayName:(row.display_name??'') as string,avatar:(row.avatar??null) as string|null}:null;
  }
  pairingAccount(id:string){const a=this.account(id);return a?{accountID:a.id,displayName:a.displayName,email:a.email,avatar:a.avatar}:null;}
  directory(id:string){return id===this.legacyAccountID?resolve(this.options.legacyRoot!):resolve(this.root,'accounts',id);}
  credential(token:string|undefined){
    const parsed=splitCredential(token);
    if(parsed)return {...parsed,tenant:this.tenant(parsed.accountID)};
    if(token&&this.legacyAccountID)return {accountID:this.legacyAccountID,secret:token,tenant:this.tenant(this.legacyAccountID)};
    throw new DomainError(401,'unauthorized','请先登录波吉账号。');
  }
  tenant(id:string):Tenant{
    if(!accountIDPattern.test(id)||!this.account(id))throw new DomainError(401,'unauthorized','账号不存在或凭据无效。');
    const existing=this.tenants.get(id);
    if(existing){existing.lastUsed=Date.now();return existing;}
    const store=new Store(this.directory(id),{resourceLimits:this.limits}),base=this.options.agentLinkBase??null;
    const app=createApp(store,{hosted:true,pairingAccount:()=>this.pairingAccount(id),agentLinks:{publicBase:()=>base,tokenPrefix:id===this.legacyAccountID?'':id+'.'}});
    const tenant:Tenant={accountID:id,store,app,ready:Promise.resolve(app.ready()).then(()=>{}),lastUsed:Date.now()};
    this.tenants.set(id,tenant);
    this.evict();
    return tenant;
  }
  consumeRequest(id:string) {
    const at=(this.options.clock??Date.now)(),cutoff=at-60000;
    // Keep account buckets across tenant eviction, but discard inactive buckets without a timer.
    if(at-this.lastSweep>=60000) {
      for(const [account,times] of this.requests)if((times.at(-1)??0)<=cutoff)this.requests.delete(account);
      this.lastSweep=at;
    }
    const times=(this.requests.get(id)??[]).filter(time=>time>cutoff);
    this.requests.set(id,times);
    if(times.length>=this.limits.requestsPerMinute) {
      const retryAfter=Math.max(1,Math.ceil((times[0]!+60000-at)/1000));
      throw new DomainError(429,'rate_limited',`请求过于频繁：最近一分钟已使用 ${times.length} 次，上限 ${this.limits.requestsPerMinute} 次，请在 ${retryAfter} 秒后重试。`,{usage:times.length,limit:this.limits.requestsPerMinute,retryAfter});
    }
    times.push(at);
  }
  private evict(){
    const max=this.options.maxOpen??200;
    if(this.tenants.size<=max)return;
    const victims=[...this.tenants.values()].sort((a,b)=>a.lastUsed-b.lastUsed).slice(0,this.tenants.size-max);
    for(const victim of victims){this.tenants.delete(victim.accountID);void victim.app.close();}
  }
  async deleteAccount(id:string){
    if(id===this.legacyAccountID)throw new DomainError(409,'legacy_account_preserved','此账号包含迁移前的资料与连接，暂不支持直接删除。');
    const tenant=this.tenants.get(id);
    // Remove outstanding login codes and account metadata before closing the workspace.
    // Keep a disabled row only while storage removal is pending.
    this.db.exec('BEGIN IMMEDIATE');
    try{
      if(this.db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='email_challenges'").get()){
        this.db.prepare('DELETE FROM email_challenges WHERE email=(SELECT email FROM accounts WHERE id=?) OR binding LIKE ?').run(id,id+':%');
      }
      this.db.prepare('UPDATE accounts SET deleted_at=?,email=NULL,display_name=NULL,avatar=NULL,label=NULL WHERE id=?').run(now(),id);
      this.db.exec('COMMIT');
    }catch(error){this.db.exec('ROLLBACK');throw error;}
    if(tenant){this.tenants.delete(id);await tenant.app.close();}
    if(existsSync(this.directory(id)))rmSync(this.directory(id),{recursive:true,force:true});
    this.db.prepare('DELETE FROM accounts WHERE id=? AND deleted_at IS NOT NULL').run(id);
    this.requests.delete(id);
  }
  async close(){
    const open=[...this.tenants.values()];this.tenants.clear();
    this.requests.clear();
    await Promise.all(open.map(tenant=>tenant.app.close()));
    this.db.close();
  }
}

export interface HostedOptions {
  /** Only explicitly trusted local reverse proxies may supply a client address. */
  trustProxy?: string;
  verifier?:IdentityVerifier;
  emailSender?:EmailSender;
  emailClock?:()=>number;
  requireHumanVerification?:boolean;
  humanDifficulty?:number;
  /** Issues one-time OAuth connection codes for the public MCP gateway; omit when no gateway runs. */
  publicAuth?:PublicAuth;
  mcpURL?:string;
}
const appleLoginSchema=z.object({identityToken:z.string().min(10).max(8192),nonce:z.string().max(256).optional(),deviceName:z.string().min(1).max(100).default('我的 iPhone')}).strict();
const agentCodeSchema=z.object({name:z.string().min(1).max(100).default('外部 Agent')}).strict();

export function createHostedApp(hub:AccountHub,options:HostedOptions) {
  const requireHuman=options.requireHumanVerification??true;
  const review=reviewAccess(hub.db,hub.root,options.emailClock);
  const emailIdentity=new EmailIdentity(hub.db,hub.root,options.emailSender,options.emailClock,requireHuman,options.humanDifficulty??14,review);
  const app=Fastify({logger:false,bodyLimit:25*1024*1024,requestTimeout:30000,trustProxy:options.trustProxy??false});
  app.setErrorHandler((error,_request,reply)=>{
    if(error instanceof DomainError){
      if(error.code==='rate_limited')reply.header('Retry-After',(error.details as {retryAfter:number}).retryAfter);
      return reply.code(error.status).send({error:error.code,message:error.message,details:error.details});
    }
    if(error instanceof z.ZodError)return reply.code(422).send({error:'validation',message:'资料格式不完整或数值无效。',details:error.issues});
    if((error as any).statusCode===413)return reply.code(413).send({error:'payload_too_large',message:'内容过大。'});
    if((error as any).statusCode>=400&&(error as any).statusCode<500)return reply.code((error as any).statusCode).send({error:'bad_request',message:'请求格式不正确。'});
    return reply.code(500).send({error:'internal',message:'服务暂时无法处理，请稍后重试。'});
  });
  const hubPaths=new Set(['/health','/v1/accounts/apple','/v1/accounts/self','/v1/accounts/agent-code','/v1/accounts/email/start','/v1/accounts/email/verify','/v1/accounts/human-challenge','/v1/accounts/capabilities','/v1/accounts/logout','/v1/pair','/v1/pairing','/v1/agent/invites/claim','/v1/agent/invites/status']);
  hubPaths.add('/v1/agent/grok/invites');
  if(review){hubPaths.add(review.route);review.register(app)}
  // Everything that is not a hub route belongs to exactly one account and is answered by that account's app.
  app.addHook('onRequest',async(request,reply)=>{
    if(request.url.startsWith('/v1/accounts/'))reply.header('Cache-Control','no-store');
    if(request.headers.origin&&!(review&&request.url===review.route&&request.headers.origin===review.origin))return reply.code(403).send({error:'origin_not_allowed',message:'请通过已配对的 App 或 Agent 访问。'});
    const path=request.url.split('?')[0]!;
    if(hubPaths.has(path))return;
    const header=request.headers.authorization;
    const credential=hub.credential(header?.startsWith('Bearer ')?header.slice(7):undefined);
    let tenant:Tenant;
    try{tenant=hub.tenant(credential.accountID);}catch(error){const e=error as DomainError;return reply.code(e.status??401).send({error:e.code??'unauthorized',message:e.message});}
    await tenant.ready;
    tenant.store.authenticate(credential.secret);
    hub.consumeRequest(credential.accountID);
    request.raw.headers.authorization='Bearer '+credential.secret;
    reply.hijack();
    tenant.app.routing(request.raw,reply.raw);
  });
  function owner(request:FastifyRequest):{tenant:Tenant,actor:Actor,accountID:string} {
    const header=request.headers.authorization,credential=hub.credential(header?.startsWith('Bearer ')?header.slice(7):undefined);
    const tenant=hub.tenant(credential.accountID),actor=tenant.store.authenticate(credential.secret);
    if(actor.role!=='owner')throw new DomainError(403,'forbidden','只有手机账号可以管理账号。');
    hub.consumeRequest(credential.accountID);
    return {tenant,actor,accountID:credential.accountID};
  }
  registerComputers(app,hub,hubPaths,owner);
  app.get('/health',async()=>({ok:true,service:'boji-hosted',version:'0.1.0'}));
  app.post('/v1/agent/grok/invites',async(request,reply)=>{
    reply.header('Cache-Control','no-store');
    const {tenant,accountID,actor}=owner(request);
    if(!options.publicAuth?.grokInvites)throw new DomainError(503,'grok_unavailable','暂时无法连接 Grok Bot。');
    z.object({allowProposalDecisions:z.literal(true)}).strict().parse(request.body);
    tenant.store.assertResourceQuota();
    const {token,invite}=createGrokInvite(tenant.store,actor);
    return {invite,url:options.publicAuth.inviteResource('grok.'+accountID+'.'+token)};
  });
  app.get('/v1/accounts/capabilities',async()=>({emailEnabled:!!options.emailSender,humanVerificationRequired:!!options.emailSender&&requireHuman}));
  app.post('/v1/accounts/human-challenge',async(request)=>{
    if(!options.emailSender)throw new DomainError(503,'email_unavailable','邮箱登录尚未开放，现有资料与 Agent 连接不受影响。');
    return emailIdentity.issueHumanChallenge(request.ip);
  });
  const currentOwner=(request:FastifyRequest)=>{
    const header=request.headers.authorization;
    return header&&header!=='Bearer'&&header!=='Bearer '?owner(request):null;
  };
  const humanCheckSchema=z.object({
    challengeID:z.string().min(16).max(128),
    nonce:z.number().int().min(0).max(10_000_000),
    signature:z.string().regex(/^[0-9a-f]{64}$/),
  }).strict();
  app.post('/v1/accounts/email/start',async(request)=>{
    const {email,humanCheck}=z.object({email:z.string().trim().toLowerCase().email().max(254),humanCheck:humanCheckSchema.optional()}).strict().parse(request.body);
    const current=currentOwner(request);
    if(current&&hub.account(current.accountID)!.email&&hub.account(current.accountID)!.email!==email)
      throw new DomainError(409,'different_account','请先退出当前账户，再登录其他邮箱。');
    return emailIdentity.start(email,request.ip,current?current.accountID+':'+current.actor.id:'',humanCheck);
  });
  app.post('/v1/accounts/email/verify',async(request)=>{
    const input=z.object({challengeID:z.string().min(40).max(100),code:z.string().regex(/^\d{6}$/),deviceName:z.string().trim().min(1).max(100).default('我的 iPhone')}).strict().parse(request.body);
    const current=currentOwner(request);
    const email=emailIdentity.verify(input.challengeID,input.code,current?current.accountID+':'+current.actor.id:'');
    const existing=hub.db.prepare('SELECT id,deleted_at FROM accounts WHERE email=?').get(email) as {id:string;deleted_at:string|null}|undefined;
    if(existing?.deleted_at)throw new DomainError(409,'account_deleted','此账户已删除，请联系支持。');
    if(current&&existing&&current.accountID!==existing.id)throw new DomainError(409,'account_conflict','此邮箱已绑定其他资料库；当前资料与连接保持不变。');
    const accountID=current?.accountID??existing?.id??hub.createInvitedAccount('我的波吉').accountID;
    hub.db.prepare('UPDATE accounts SET email=?,last_login_at=? WHERE id=?').run(email,now(),accountID);
    const tenant=hub.tenant(accountID);
    const client=current?{id:current.actor.id,token:request.headers.authorization!.slice(7)}:tenant.store.createClient(input.deviceName,'owner');
    if(!current)tenant.store.registerPhone({id:client.id,name:input.deviceName,role:'owner'});
    return {accountID,email,newAccount:!existing,id:client.id,token:current?client.token:accountID+'.'+client.token};
  });
  app.post('/v1/accounts/logout',async(request)=>{
    const {tenant,actor,accountID}=owner(request);
    if(!hub.account(accountID)!.email)throw new DomainError(409,'email_required','请先绑定邮箱，确保退出后能找回资料。');
    tenant.store.db.prepare('UPDATE clients SET revoked=1 WHERE id=?').run(actor.id);
    return {ok:true};
  });
  app.post('/v1/accounts/apple',async(request)=>{
    if(!options.verifier)throw new DomainError(503,'apple_unavailable','Apple 登录暂未开放。');
    const input=appleLoginSchema.parse(request.body);
    const identity=await options.verifier.verify(input.identityToken,{nonce:input.nonce});
    hub.consumeRequest(hub.accountIDFor(identity.sub));
    const account=hub.upsertAccount(identity.sub);
    const tenant=hub.tenant(account.id);
    tenant.store.assertResourceQuota();
    const client=tenant.store.createClient(input.deviceName,'owner');
    tenant.store.registerPhone({id:client.id,name:client.name,role:client.role});
    return {accountID:account.id,newAccount:account.newAccount,id:client.id,name:client.name,role:client.role,token:account.id+'.'+client.token};
  });
  app.get('/v1/accounts/self',async(request)=>{
    const {accountID,tenant}=owner(request);
    const account=hub.account(accountID)!;
    const usage={...tenant.store.resourceUsage(),limits:hub.limits};
    return {accountID,label:account.label,email:account.email,displayName:account.displayName,avatar:account.avatar,createdAt:account.createdAt,lastLoginAt:account.lastLoginAt,records:usage.records,usage,clients:tenant.store.listClients().filter(client=>!client.revoked&&client.deviceKind==='phone').length,mcpURL:options.mcpURL??null};
  });
  app.patch('/v1/accounts/self',async(request)=>{
    const {accountID}=owner(request);
    const input=z.object({displayName:z.string().trim().min(1).max(60),avatar:z.string().max(100000).regex(/^data:image\/jpeg;base64,[A-Za-z0-9+/]+=*$/).nullable().default(null)}).strict().parse(request.body);
    hub.db.prepare('UPDATE accounts SET display_name=?,avatar=? WHERE id=?').run(input.displayName,input.avatar,accountID);
    return {ok:true};
  });
  app.delete('/v1/accounts/self',async(request,reply)=>{
    const {accountID}=owner(request);
    await hub.deleteAccount(accountID);
    return reply.code(200).send({deleted:true,accountID});
  });
  app.post('/v1/accounts/agent-code',async(request)=>{
    const {tenant,accountID}=owner(request);
    tenant.store.assertResourceQuota();
    const input=agentCodeSchema.parse(request.body);
    if(!options.publicAuth||!options.mcpURL)throw new DomainError(503,'public_gateway_unavailable','这个服务没有开放 Agent 网关。');
    const agent=tenant.store.createClient(input.name,'agent');
    const connection=options.publicAuth.issueConnectionCode({id:agent.id,token:accountID+'.'+agent.token,role:'agent'});
    return {clientID:agent.id,name:agent.name,code:connection.code,expiresAt:connection.expiresAt,mcpURL:options.mcpURL};
  });
  // Pairing codes for additional devices carry the account prefix so /v1/pair can route without a credential.
  app.post('/v1/pairing',async(request)=>{
    const {tenant,accountID}=owner(request);
    tenant.store.assertResourceQuota();
    const {name,role}=z.object({name:z.string().min(1).max(100),role:z.enum(['owner','worker','agent'])}).parse(request.body);
    const pairing=tenant.store.createPairing(name,role);
    return {...pairing,code:accountID+'.'+pairing.code};
  });
  app.post('/v1/pair',async(request)=>{
    const body=z.object({code:z.string().min(1).max(300)}).passthrough().parse(request.body);
    const credential=splitCredential(body.code)??(hub.legacyAccountID?{accountID:hub.legacyAccountID,secret:body.code}:null);
    if(!credential)throw new DomainError(401,'pairing_expired','配对码无效或已过期。');
    const tenant=hub.tenant(credential.accountID);
    hub.consumeRequest(credential.accountID);
    tenant.store.assertResourceQuota();
    const result=tenant.store.pair(credential.secret,typeof body.nonce==='string'?body.nonce:undefined,body.deviceKind==='phone'?'phone':undefined);
    return {...result,token:credential.accountID+'.'+result.token};
  });
  // Invite tokens carry the account prefix like pairing codes, so the gateway can reach the right account without a credential.
  const inviteTenant=(token:string)=>{
    const credential=splitCredential(token)??(hub.legacyAccountID?{accountID:hub.legacyAccountID,secret:token}:null);
    if(!credential)throw new DomainError(404,'invite_invalid','这个邀请无效或已过期，请在波吉 App 的 Agent 页重新生成。');
    hub.consumeRequest(credential.accountID);
    return {tenant:hub.tenant(credential.accountID),secret:credential.secret,accountID:credential.accountID};
  };
  // Only this in-process path may exchange a Grok invitation. Neither the generic
  // REST endpoints nor the MCP client can fetch the underlying Agent credential.
  if(options.publicAuth)options.publicAuth.grokInvites={
    async claim(token,info){
      const {tenant,secret}=inviteTenant(token.slice('grok.'.length));
      await tenant.ready;
      return claimInvite(tenant.store,secret,info,true);
    },
    async status(token,id){
      const {tenant,secret,accountID}=inviteTenant(token.slice('grok.'.length));
      await tenant.ready;
      const state=inviteStatus(tenant.store,secret,id,true);
      return state.status==='approved'?{...state,credential:accountID+'.'+state.credential}:state;
    },
  };
  app.post('/v1/agent/invites/claim',async(request)=>{
    const input=inviteClaimSchema.parse(request.body),{tenant,secret,accountID}=inviteTenant(input.token);
    await tenant.ready;return {...claimInvite(tenant.store,secret,input),account:hub.pairingAccount(accountID)};
  });
  app.post('/v1/agent/invites/status',async(request)=>{
    const input=inviteStatusSchema.parse(request.body),{tenant,secret,accountID}=inviteTenant(input.token);
    await tenant.ready;const status=inviteStatus(tenant.store,secret,input.approvalID);
    return status.status==='approved'?{...status,credential:accountID+'.'+status.credential}:status;
  });
  app.addHook('onClose',async()=>hub.close());
  return app;
}
