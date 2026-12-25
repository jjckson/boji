import { createHash, randomBytes, randomInt, randomUUID } from 'node:crypto';
import { z } from 'zod';
import { recordKindSchema, type Actor, type RecordKind } from './schema.js';
import { DomainError, Store } from './store.js';
import {agentProfileMap,agentProfileInput,updateAgentProfile} from './agent-profile.js';
export type PairingAccount={accountID:string,displayName:string,email:string|null,avatar:string|null};

// 两把锁接入 personal agent：
// 1. 邀请（OAuth）：App 生成一次性邀请链接 → Agent 打开授权页，显示波吉账户 → 登录的手机确认账户、来源与权限后批准 →
//    网关才拿到这个 Agent 的独立凭据并发放 OAuth 令牌。邀请批准一次就作废，泄露也只能让手机多弹一次请求。
// 2. 链接（只能填 URL 的 Agent）：凭据就在链接里，所以第一次使用、以及来源变了，都要先在手机上批准。
// 另外按天记录每个 Agent 调用了哪些工具，App 里可以看到「谁在读什么」。

const hash=(value:string)=>createHash('sha256').update(value).digest('hex');
const now=()=>new Date().toISOString();
const APPROVAL_MS=10*60000, INVITE_MS=24*3600000;
const prepared=new WeakSet<Store>();
function ensure(store:Store) {
  if(prepared.has(store))return;
  store.db.exec([
    'CREATE TABLE IF NOT EXISTS agent_invites (id TEXT PRIMARY KEY,token_hash TEXT NOT NULL UNIQUE,name TEXT NOT NULL,access TEXT NOT NULL,kinds TEXT,created_at TEXT NOT NULL,expires_at TEXT NOT NULL,used_at TEXT,revoked INTEGER NOT NULL DEFAULT 0,client_id TEXT)',
    'CREATE TABLE IF NOT EXISTS agent_approvals (id TEXT PRIMARY KEY,source TEXT NOT NULL,invite_id TEXT,link_client_id TEXT,client_name TEXT NOT NULL,origin TEXT,fingerprint TEXT,reason TEXT NOT NULL,code TEXT NOT NULL,status TEXT NOT NULL,created_at TEXT NOT NULL,expires_at TEXT NOT NULL,decided_at TEXT,credential TEXT,client_id TEXT)',
    'CREATE TABLE IF NOT EXISTS agent_access (client_id TEXT NOT NULL,day TEXT NOT NULL,tool TEXT NOT NULL,count INTEGER NOT NULL,last_at TEXT NOT NULL,PRIMARY KEY(client_id,day,tool))',
  ].join(';')+';');
  prepared.add(store);
}

export const kindsSchema=z.array(recordKindSchema).min(1).max(5).nullable().default(null)
  .transform(kinds=>kinds&&new Set(kinds).size===recordKindSchema.options.length?null:kinds&&[...new Set(kinds)]);
export const inviteInputSchema=z.object({name:z.string().trim().min(1).max(60).default('Personal Agent'),access:z.enum(['read','write']).default('write'),kinds:kindsSchema}).strict();

/** Two-digit code shown on both the authorization page and the phone; distinct among live requests. */
function pairCode(store:Store) {
  const live=new Set((store.db.prepare("SELECT code FROM agent_approvals WHERE status='pending' AND expires_at>?").all(now()) as any[]).map(row=>row.code));
  const available=Array.from({length:90},(_,i)=>String(i+10)).filter(code=>!live.has(code));
  if(!available.length)throw new DomainError(429,'too_many_requests','待核对的连接过多，请先处理已有请求。');
  return available[randomInt(available.length)];
}

// Client-supplied display name is a label, not verified identity. Keep explicit legacy labels.
function inviteName(name:string,clientName:string){return name==='Personal Agent'?(clientName.replace(/[\u0000-\u001f\u007f]/g,'').trim().slice(0,60)||'Personal Agent'):name;}

// MARK: 邀请（OAuth）

export function createInvite(store:Store,raw:unknown) {
  ensure(store);
  const input=inviteInputSchema.parse(raw??{});
  const live=(store.db.prepare('SELECT COUNT(*) AS n FROM agent_invites WHERE used_at IS NULL AND revoked=0 AND expires_at>?').get(now()) as any).n as number;
  if(live>=10)throw new DomainError(409,'too_many_invites','还有 10 个没用过的邀请，请先撤销不用的。');
  const id=randomUUID(),token=randomBytes(32).toString('base64url'),createdAt=now(),expiresAt=new Date(Date.now()+INVITE_MS).toISOString();
  store.db.prepare('INSERT INTO agent_invites(id,token_hash,name,access,kinds,created_at,expires_at) VALUES(?,?,?,?,?,?,?)')
    .run(id,hash(token),input.name,input.access,input.kinds?JSON.stringify(input.kinds):null,createdAt,expiresAt);
  return {token,invite:{id,name:input.name,access:input.access,kinds:input.kinds,createdAt,expiresAt}};
}

// Only the hosted OAuth gateway can redeem this type of invitation. Its public URL
// is never an Agent credential. Existing clients cannot opt themselves in.
export function createGrokInvite(store:Store,owner:Actor) {
  if(owner.role!=='owner')throw new DomainError(403,'forbidden','请先登录波吉。');
  ensure(store);
  return store.transaction(()=>{
    const {token,invite}=createInvite(store,{name:'Grok Bot · 聊天内采纳',access:'write',kinds:['workout']});
    const expiresAt=new Date(Date.now()+10*60000).toISOString();
    store.db.prepare('UPDATE agent_invites SET expires_at=? WHERE id=?').run(expiresAt,invite.id);
    store.db.prepare('INSERT INTO grok_grants(invite_id,owner_id) VALUES(?,?)').run(invite.id,owner.id);
    return {token,invite:{...invite,provider:'grok' as const,expiresAt}};
  });
}
function grokOwner(store:Store,inviteID:string) {
  return (store.db.prepare('SELECT owner_id FROM grok_grants WHERE invite_id=?').get(inviteID) as {owner_id:string}|undefined)?.owner_id;
}
export function isGrokClient(store:Store,actor:Actor) {
  if(actor.via!=='invite')return false;
  ensure(store);
  return !!store.db.prepare('SELECT 1 FROM grok_grants WHERE client_id=?').get(actor.id);
}
export function listInvites(store:Store) {
  ensure(store);
  return (store.db.prepare('SELECT id,name,access,kinds,created_at,expires_at,EXISTS(SELECT 1 FROM grok_grants WHERE invite_id=agent_invites.id) AS grok FROM agent_invites WHERE used_at IS NULL AND revoked=0 AND expires_at>? ORDER BY created_at DESC').all(now()) as any[])
    .map(row=>({id:row.id as string,name:row.name as string,...(row.grok?{provider:'grok' as const}:{}),access:row.access as 'read'|'write',kinds:row.kinds?JSON.parse(row.kinds) as RecordKind[]:null,createdAt:row.created_at as string,expiresAt:row.expires_at as string}));
}
export function revokeInvite(store:Store,id:string) {
  ensure(store);
  if(!store.db.prepare('UPDATE agent_invites SET revoked=1 WHERE id=? AND used_at IS NULL AND revoked=0').run(id).changes)throw new DomainError(404,'invite_not_found','这个邀请不存在、已使用或已撤销。');
  store.db.prepare("UPDATE agent_approvals SET status='denied',decided_at=? WHERE invite_id=? AND status='pending'").run(now(),id);
  store.notify('approvals');
}
function liveInvite(store:Store,token:string) {
  const row=store.db.prepare('SELECT * FROM agent_invites WHERE token_hash=?').get(hash(token)) as any;
  if(!row||row.revoked||row.expires_at<=now())throw new DomainError(404,'invite_invalid','这个邀请无效或已过期，请在波吉 App 的 Agent 页重新生成。');
  if(row.used_at)throw new DomainError(410,'invite_used','这个邀请已经用过了。要再连接一次，请在波吉 App 重新生成邀请。');
  return row;
}
/** Called by the gateway when an Agent opens the authorization page with this invite. */
export function claimInvite(store:Store,token:string,info:{clientName:string,origin:string|null},grok=false) {
  ensure(store);
  const invite=liveInvite(store,token);
  const clientName=info.clientName.slice(0,100);
  if(Boolean(grokOwner(store,invite.id))!==grok)throw new DomainError(404,'invite_invalid','请使用原邀请地址。');
  const current=now(),nextExpires=new Date(Math.min(Date.now()+APPROVAL_MS,Date.parse(invite.expires_at))).toISOString();
  // Deduplicate rapid retries from the same client/origin on the same invite (e.g. mcp-remote or IDE reloads).
  const existing=store.db.prepare(
    "SELECT id,code FROM agent_approvals WHERE invite_id=? AND status='pending' AND expires_at>? AND client_name=? AND COALESCE(origin,'')=COALESCE(?,'') ORDER BY created_at DESC LIMIT 1",
  ).get(invite.id,current,clientName,info.origin) as {id:string,code:string}|undefined;
  // Never share one approval across distinct OAuth transactions for a decision grant.
  if(existing&&!grok){
    store.db.prepare('UPDATE agent_approvals SET expires_at=? WHERE id=?').run(nextExpires,existing.id);
    return {approvalID:existing.id,code:existing.code,name:inviteName(invite.name,clientName),access:invite.access as string};
  }
  const pending=(store.db.prepare("SELECT COUNT(*) AS n FROM agent_approvals WHERE invite_id=? AND status='pending' AND expires_at>?").get(invite.id,current) as any).n as number;
  if(pending>=3)throw new DomainError(429,'too_many_requests','这个邀请已有 3 个待确认的连接请求，请先在手机上处理。');
  const id=randomUUID(),code=pairCode(store);
  store.db.prepare("INSERT INTO agent_approvals(id,source,invite_id,client_name,origin,reason,code,status,created_at,expires_at) VALUES(?,?,?,?,?,?,?,?,?,?)")
    .run(id,'invite',invite.id,clientName,info.origin,'new',code,'pending',current,nextExpires);
  store.notify('approvals');
  return {approvalID:id,code,name:inviteName(invite.name,clientName),access:invite.access as string};
}
/** Gateway polls this; the credential is handed out exactly once and then erased. */
export function inviteStatus(store:Store,token:string,approvalID:string,grok=false) {
  ensure(store);
  const row=store.db.prepare('SELECT a.* FROM agent_approvals a JOIN agent_invites i ON i.id=a.invite_id WHERE a.id=? AND i.token_hash=?').get(approvalID,hash(token)) as any;
  if(!row)throw new DomainError(404,'approval_not_found','连接请求不存在。');
  if(Boolean(grokOwner(store,row.invite_id))!==grok)throw new DomainError(404,'approval_not_found','连接请求不存在。');
  if(row.status==='pending'&&row.expires_at<=now())return {status:'expired' as const};
  if(row.status!=='approved')return {status:row.status as 'pending'|'denied'|'expired'};
  if(!row.credential)return {status:'expired' as const};
  store.db.prepare('UPDATE agent_approvals SET credential=NULL WHERE id=?').run(approvalID);
  return {status:'approved' as const,credential:row.credential as string};
}

// MARK: 链接首次使用 / 来源变化

/** Keeps the product token of a User-Agent ("openai-mcp/1.2 (…)" → "openai-mcp"); version bumps don't trigger re-approval. */
export function clientFingerprint(userAgent:string|undefined) {
  const product=(userAgent??'').trim().split(/[\s/]/)[0]?.toLowerCase().replace(/[^a-z0-9._-]/g,'').slice(0,60);
  return product||'unknown';
}
/** Returns null when the link may be used; otherwise the pending approval to show the Agent. */
export function linkGate(store:Store,actor:Actor,fingerprint:string):{code:string,name:string}|null {
  if(actor.via!=='link')return null;
  ensure(store);
  const client=store.db.prepare('SELECT approval,fingerprint FROM clients WHERE id=?').get(actor.id) as any;
  if(client.approval==='approved'&&(client.fingerprint===fingerprint||!client.fingerprint))return null;
  const reason=client.approval==='approved'?'source_changed':'first_use';
  if(reason==='source_changed')store.db.prepare("UPDATE clients SET approval='pending' WHERE id=?").run(actor.id);
  const open=store.db.prepare("SELECT code FROM agent_approvals WHERE link_client_id=? AND fingerprint=? AND status='pending' AND expires_at>?").get(actor.id,fingerprint,now()) as any;
  if(open)return {code:open.code,name:actor.name};
  const code=pairCode(store);
  store.db.prepare("INSERT INTO agent_approvals(id,source,link_client_id,client_name,fingerprint,reason,code,status,created_at,expires_at) VALUES(?,?,?,?,?,?,?,?,?,?)")
    .run(randomUUID(),'link',actor.id,fingerprint,fingerprint,reason,code,'pending',now(),new Date(Date.now()+APPROVAL_MS).toISOString());
  store.notify('approvals');
  return {code,name:actor.name};
}

// MARK: 手机批准

export function listApprovals(store:Store) {
  ensure(store);
  const profiles=agentProfileMap(store);
  return (store.db.prepare(`SELECT a.*,COALESCE(i.name,c.name) AS agent_name,COALESCE(i.access,c.access) AS access,COALESCE(i.kinds,c.kinds) AS kinds
    FROM agent_approvals a LEFT JOIN agent_invites i ON i.id=a.invite_id LEFT JOIN clients c ON c.id=a.link_client_id
    WHERE a.status='pending' AND a.expires_at>? ORDER BY a.created_at`).all(now()) as any[])
    .map(row=>({id:row.id as string,source:row.source as 'invite'|'link',reason:row.reason as 'new'|'first_use'|'source_changed',name:row.source==='invite'?inviteName(row.agent_name,row.client_name):(profiles.get(row.link_client_id)?.name??row.agent_name) as string,
      avatar:row.source==='link'?(profiles.get(row.link_client_id)?.avatar??null):null,
      client:row.client_name as string,origin:(row.origin??null) as string|null,code:row.code as string,access:(row.access==='write'?'write':'read') as 'read'|'write',
      ...(row.invite_id&&grokOwner(store,row.invite_id)?{provider:'grok' as const}:{}),
      kinds:row.kinds?JSON.parse(row.kinds) as RecordKind[]:null,createdAt:row.created_at as string,expiresAt:row.expires_at as string}));
}
export function decideApproval(store:Store,id:string,allow:boolean,profile?:unknown,owner?:Actor,confirmedCode?:string) {
  ensure(store);
  const customization=allow&&profile!==undefined?agentProfileInput.parse(profile):undefined;
  if(customization)agentProfileMap(store);
  return store.transaction(()=>{
    const row=store.db.prepare("SELECT * FROM agent_approvals WHERE id=? AND status='pending' AND expires_at>?").get(id,now()) as any;
    if(!row)throw new DomainError(404,'approval_not_found','这个连接请求已处理或已过期。');
    const decided=now();
    if(row.source==='invite') {
      const invite=store.db.prepare('SELECT * FROM agent_invites WHERE id=?').get(row.invite_id) as any;
      const issuer=grokOwner(store,invite.id);
      if(allow&&issuer&&(owner?.role!=='owner'||owner.id!==issuer))
        throw new DomainError(403,'original_device_required','请在发出邀请的波吉设备上确认。');
      if(allow&&issuer&&confirmedCode!==row.code)
        throw new DomainError(403,'grok_confirmation_required','请核对 Grok 授权页上的数字后再确认。');
      if(allow&&invite.expires_at<=decided)throw new DomainError(410,'invite_expired','邀请已到期，请重新连接。');
      if(!allow||invite.used_at||invite.revoked) {
        store.db.prepare("UPDATE agent_approvals SET status='denied',decided_at=? WHERE id=?").run(decided,id);
        store.notify('approvals');
        if(allow)throw new DomainError(410,'invite_used','这个邀请已经用过或已撤销。');
        return {status:'denied' as const};
      }
      const client=store.createClient(inviteName(invite.name,row.client_name),'agent',{access:invite.access,via:'invite',kinds:invite.kinds?JSON.parse(invite.kinds):null,approval:'approved',
        ...(issuer?{expiresAt:new Date(Date.now()+90*86400000).toISOString()}:{})});
      if(!issuer&&store.db.prepare('UPDATE reply_invites SET client_id=? WHERE invite_id=?').run(client.id,invite.id).changes)
        store.db.prepare('UPDATE clients SET expires_at=? WHERE id=?').run(new Date(Date.now()+90*86400000).toISOString(),client.id);
      if(issuer)store.db.prepare('UPDATE grok_grants SET client_id=? WHERE invite_id=?').run(client.id,invite.id);
      store.db.prepare('UPDATE agent_invites SET used_at=?,client_id=? WHERE id=?').run(decided,client.id,invite.id);
      store.db.prepare("UPDATE agent_approvals SET status='approved',decided_at=?,credential=?,client_id=? WHERE id=?").run(decided,client.token,client.id,id);
      // Other requests on the same invite can no longer succeed.
      store.db.prepare("UPDATE agent_approvals SET status='denied',decided_at=? WHERE invite_id=? AND id<>? AND status='pending'").run(decided,invite.id,id);
      if(customization)updateAgentProfile(store,client.id,customization);
      store.notify('approvals');
      return {status:'approved' as const,clientID:client.id};
    }
    if(allow) {
      store.db.prepare("UPDATE clients SET approval='approved',fingerprint=? WHERE id=?").run(row.fingerprint,row.link_client_id);
      store.db.prepare("UPDATE agent_approvals SET status='approved',decided_at=?,client_id=? WHERE id=?").run(decided,row.link_client_id,id);
      store.db.prepare("UPDATE agent_approvals SET status='denied',decided_at=? WHERE link_client_id=? AND id<>? AND status='pending'").run(decided,row.link_client_id,id);
    } else {
      // Someone you did not expect is using the link: the link stops working.
      store.db.prepare('UPDATE clients SET revoked=1 WHERE id=?').run(row.link_client_id);
      store.db.prepare("UPDATE agent_approvals SET status='denied',decided_at=? WHERE link_client_id=? AND status='pending'").run(decided,row.link_client_id);
    }
    if(allow&&customization)updateAgentProfile(store,row.link_client_id,customization);
    store.notify('approvals');
    return {status:allow?'approved' as const:'denied' as const,clientID:row.link_client_id as string};
  });
}

// MARK: 访问记录

export function recordAccess(store:Store,clientID:string,tool:string) {
  ensure(store);
  const at=now();
  store.db.prepare('INSERT INTO agent_access(client_id,day,tool,count,last_at) VALUES(?,?,?,1,?) ON CONFLICT(client_id,day,tool) DO UPDATE SET count=count+1,last_at=excluded.last_at').run(clientID,at.slice(0,10),tool,at);
}
export function accessLog(store:Store,clientID:string,days=7) {
  ensure(store);
  const since=new Date(Date.now()-(days-1)*86400000).toISOString().slice(0,10);
  const rows=store.db.prepare('SELECT day,tool,count,last_at FROM agent_access WHERE client_id=? AND day>=? ORDER BY day DESC,count DESC').all(clientID,since) as any[];
  return {days,entries:rows.map(row=>({day:row.day as string,tool:row.tool as string,count:Number(row.count),lastAt:row.last_at as string}))};
}
/** Seven-day call count per connection, for the list view. */
export function accessTotals(store:Store) {
  ensure(store);
  const since=new Date(Date.now()-6*86400000).toISOString().slice(0,10);
  return Object.fromEntries((store.db.prepare('SELECT client_id,SUM(count) AS n FROM agent_access WHERE day>=? GROUP BY client_id').all(since) as any[]).map(row=>[row.client_id,Number(row.n)]));
}
