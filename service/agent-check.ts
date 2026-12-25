import {randomBytes,randomUUID} from 'node:crypto';
import type {FastifyInstance,FastifyRequest} from 'fastify';
import {z} from 'zod';
import type {AgentHooks} from './agent-feed.js';
import {type Actor,idSchema} from './schema.js';
import {DomainError, type Store} from './store.js';

// Only the push receiver gets the random delivery ID before it replies.
// An ordinary poll, a successful HTTP POST, or another agent's reply is insufficient.
export function ensureAgentChecks(store:Store){
  store.db.exec(`CREATE TABLE IF NOT EXISTS agent_delivery_checks (
    request_id TEXT PRIMARY KEY, actor_id TEXT NOT NULL, hook_id TEXT NOT NULL,
    challenge TEXT NOT NULL, created_at TEXT NOT NULL, sent_at TEXT
  );
  CREATE INDEX IF NOT EXISTS delivery_checks_actor ON agent_delivery_checks(actor_id,created_at)`);
}

export function checkDeliveryID(store:Store,hookID:string,id:string,revision:number){
  if(revision!==1)return;
  const row=store.db.prepare('SELECT challenge,sent_at FROM agent_delivery_checks WHERE request_id=? AND hook_id=?').get(id,hookID);
  if(!row)return;
  if(!row.sent_at)store.db.prepare('UPDATE agent_delivery_checks SET sent_at=? WHERE request_id=?').run(new Date().toISOString(),id);
  return String(row.challenge);
}

const recipients=(store:Store)=>z.array(z.object({
  id:idSchema,role:z.string(),hookID:idSchema.nullable()
})).parse(store.collaboration.recipients());
const runs=z.array(z.object({
  actorID:idSchema,taskID:idSchema,revision:z.number(),claimed:z.string(),finished:z.string().nullable()
}));
const base={actorID:idSchema,requestID:idSchema};
const input=z.union([
  z.object({...base,hookID:idSchema}).strict(),
  z.object({...base,grok:z.object({
    url:z.string().trim().max(2000),authorization:z.string().trim().max(2000)
  }).strict()}).strict()
]);
const prefix='/v1/collaboration/checks';
const lifetime=3*60_000;
const prompt='自动接手验证。无需读取训练资料。请直接调用 finish_external_task，result.summary 只写 PONG、一个空格和本次 Webhook 的 deliveryID 原文。不要使用事项编号，不要添加其他文字，其他数组留空。';

function parseGrok(fields:{url:string;authorization:string}){
  let u:URL;
  try{u=new URL(fields.url);}catch{throw new DomainError(422,'invalid_grok_url','请粘贴 Grok Bot 的完整推送地址。');}
  if(u.origin!=='https://api2.cursor.sh'||u.username||u.password||u.hash||u.pathname==='/'||/[\s\\]/.test(fields.url))
    throw new DomainError(422,'invalid_grok_url','仅支持 Grok Bot 的 HTTPS 推送地址。');
  const key=fields.authorization.replace(/^(?:Authorization:[ \t]*)?Bearer[ \t]+/i,'');
  if(!/^[\x21-\x7e]{8,2000}$/.test(key)||key.includes(':'))
    throw new DomainError(422,'invalid_grok_header','请粘贴完整授权标头或密钥。');
  return {url:u.href,secret:key};
}

function startCheck(store:Store,hooks:AgentHooks,owner:Actor,body:unknown){
  const data=input.parse(body);
  const actorID=data.actorID;
  return store.transaction(()=>store.idempotent(owner.id+':delivery-check:'+data.requestID,data,()=>{
    const recipient=recipients(store).find(r=>r.id===actorID&&r.role==='agent');
    if(!recipient)throw new DomainError(409,'recipient_invalid','请先确认 Agent 连接。');
    if(store.paused)throw new DomainError(423,'agent_paused','协作已暂停。');
    store.collaboration.sweep();
    const recent=store.db.prepare(`SELECT 1 FROM agent_delivery_checks d JOIN collaboration_requests r ON r.id=d.request_id
      WHERE d.actor_id=? AND (d.created_at>=? OR r.status IN ('queued','running')) LIMIT 1`)
      .get(actorID,new Date(Date.now()-30000).toISOString());
    if(recent)throw new DomainError(429,'check_pending','已有验证在进行或刚刚结束，请稍后再试。');
    let hookID:string;
    if('grok' in data){
      if(recipient.hookID)throw new DomainError(409,'already_bound','该连接已有通知地址，请验证已有绑定。');
      if(store.db.prepare("SELECT 1 FROM collaboration_requests WHERE assigned=? AND status='queued' LIMIT 1").get(actorID))
        throw new DomainError(409,'pending_requests','请先处理待领取事项，再开通自动接手。');
      const fields=parseGrok(data.grok);
      if(hooks.list().some(h=>h.url===fields.url))throw new DomainError(409,'duplicate_hook','此地址已配置，请检查现有通知。');
      hookID=hooks.add({...fields,name:'Grok Bot',kinds:['collaboration']}).id;
      store.collaboration.bind({actorID,hookID});
    }else{
      hookID=data.hookID;
      if(recipient.hookID!==hookID||!hooks.list().some(h=>h.id===hookID))
        throw new DomainError(409,'binding_changed','请先核对当前通知绑定。');
    }
    const grok=!!store.db.prepare("SELECT 1 FROM reply_invites WHERE client_id=? AND provider='grok'").get(actorID);
    const request=store.collaboration.create({assignedActorID:actorID,requestID:randomUUID(),mode:'advice',
      source:'agent',prompt:grok?'验证自动接手。请用 boji_reply 回复 PONG、一个空格和本次 Webhook 正文的 deliveryID 原文，不要添加其他文字。':prompt,
      expiresAt:new Date(Date.now()+lifetime).toISOString()},owner,grok);
    store.db.prepare(`INSERT INTO agent_delivery_checks(request_id,actor_id,hook_id,challenge,created_at) VALUES(?,?,?,?,?)`)
      .run(request.id,actorID,hookID,'bj_'+randomBytes(12).toString('hex'),request.createdAt);
    if(grok){
      if('grok' in data)store.db.prepare('INSERT INTO grok_pending_hooks(hook_id,request_id) VALUES(?,?)').run(hookID,request.id);
      else store.db.prepare('UPDATE grok_pending_hooks SET request_id=? WHERE hook_id=?').run(request.id,hookID);
    }
    return {id:request.id,actorID,hookID,createdAt:request.createdAt,expiresAt:request.expiresAt};
  }));
}

function status(store:Store,id:string,owner:Actor){
  const check=store.db.prepare('SELECT * FROM agent_delivery_checks WHERE request_id=?').get(id);
  if(!check)throw new DomainError(404,'check_missing','未找到自动接手验证。');
  const request=store.collaboration.detail(id,owner);
  const run=runs.parse(request.runs).find(r=>r.actorID===check.actor_id&&r.revision===1);
  const reply=request.messages.find(m=>m.kind==='completed'&&m.author===check.actor_id&&m.taskID===run?.taskID);
  const bound=recipients(store).some(r=>r.id===check.actor_id&&r.hookID===check.hook_id);
  const valid=!!(check.sent_at&&run?.claimed&&run.finished&&reply?.body==='PONG '+check.challenge
    &&String(run.claimed)>=String(check.sent_at)&&String(run.finished)<=String(request.expiresAt));
  const state=!bound||request.assignedActorID!==check.actor_id?'binding_changed':store.paused?'paused':
    request.status==='completed'?(request.revision===2&&valid?'verified':'mismatch'):
    ['cancelled','expired','failed'].includes(request.status)?request.status:
    request.revision!==1?'superseded':request.status==='running'?'claimed':request.status==='queued'?
      (check.sent_at?'dispatched':'queued'):'mismatch';
  return {id,actorID:check.actor_id,hookID:check.hook_id,state,verified:state==='verified',
    createdAt:check.created_at,expiresAt:request.expiresAt,sentAt:check.sent_at,claimedAt:run?.claimed??null,finishedAt:run?.finished??null};
}

// A paired computer cannot call owner APIs. The phone grants just one setup
// attempt on one Grok reply connection. No device can choose the recipient.
type Grant={id:string;owner:Actor;actorID:string;hooks:AgentHooks;expires:number;checkID?:string};
const grants=new WeakMap<Store,Map<string,Grant>>();
const missing=()=>new DomainError(409,'handoff_missing','请在手机上重新确认本次连接。');
function available(store:Store,grant:Grant){
  return !store.paused&&grant.expires>Date.now()&&store.db.prepare(`SELECT 1 FROM clients
      WHERE id=? AND role='owner' AND revoked=0 AND (expires_at IS NULL OR expires_at>?)`)
    .get(grant.owner.id,new Date().toISOString());
}
export function grokHandoff(store:Store,device:Actor,body?:unknown){
  const grant=grants.get(store)?.get(device.id);
  if(!grant||!available(store,grant))throw missing();
  if(body!==undefined){
    const paste=z.object({id:idSchema,url:z.string().max(2000),authorization:z.string().max(2000)}).strict().parse(body);
    if(paste.id!==grant.id)throw missing();
    if(!grant.checkID){
      if(!/^https:\/\/api2\.cursor\.sh\/[A-Za-z0-9/_-]+$/.test(paste.url)||
         !/^(?:Authorization:[ \t]*)?Bearer[ \t]+[!-9;-~]{8,}$/i.test(paste.authorization))
        throw new DomainError(422,'invalid_handoff','请重新核对 Grokbot 任务和授权标头。');
      store.assertResourceQuota();
      grant.checkID=startCheck(store,grant.hooks,grant.owner,{actorID:grant.actorID,requestID:grant.id,
        grok:{url:paste.url,authorization:paste.authorization}}).id;
      grant.expires=Date.now()+lifetime+30000;
    }
  }
  if(!grant.checkID)return {id:grant.id,state:'ready',routine:'波吉 '+grant.id.slice(0,8)};
  const result=status(store,grant.checkID,grant.owner);
  return {id:grant.id,state:result.state};
}

export function registerAgentChecks(app:FastifyInstance,store:Store,hooks:AgentHooks|null,owner:(r:FastifyRequest)=>Actor){
  function authorize(req:FastifyRequest){
    const user=owner(req);
    if(!hooks)throw new DomainError(503,'webhooks_unavailable','未开启实时推送。');
    return {user,hooks};
  }
  const devices=new Map<string,Grant>();
  grants.set(store,devices);
  app.post(prefix+'/grok-handoff',async(req,reply)=>{
    reply.header('cache-control','no-store');
    const {user,hooks}=authorize(req);
    const {computerID,actorID}=z.object({computerID:idSchema,actorID:idSchema}).strict().parse(req.body);
    const recipient=recipients(store).find(r=>r.id===actorID&&r.role==='agent');
    if(!recipient||store.paused||!store.collaboration.computer(computerID)||
      store.collaboration.recipient(computerID).role!=='worker'||
      !store.db.prepare("SELECT 1 FROM reply_invites WHERE client_id=? AND provider='grok'").get(actorID))throw missing();
    // A new explicit phone approval can replace a failed staging hook only.
    // Never remove a live hook, even if a new setup was started concurrently.
    if(recipient.hookID){
      store.collaboration.sweep();
      const failed=store.db.prepare(`SELECT 1 FROM grok_pending_hooks p
        JOIN collaboration_requests r ON r.id=p.request_id
        WHERE p.hook_id=? AND r.assigned=? AND r.status IN ('expired','cancelled','failed','completed')`)
        .get(recipient.hookID,actorID);
      if(!failed)throw missing();
      store.transaction(()=>hooks.remove(recipient.hookID!));
    }
    for(const [key,g] of devices)if(!available(store,g)||g.actorID===actorID)devices.delete(key);
    const grant={id:randomUUID(),owner:user,actorID,hooks,expires:Date.now()+300000};
    devices.set(computerID,grant);
    return {id:grant.id,expiresAt:new Date(grant.expires).toISOString()};
  });
  app.post(prefix,{bodyLimit:8192},async(req,reply)=>{
    reply.header('cache-control','no-store');
    const auth=authorize(req);
    return startCheck(store,auth.hooks,auth.user,req.body);
  });
  app.get(prefix+'/:id',async(req,reply)=>{
    reply.header('cache-control','no-store');
    const auth=authorize(req);
    return status(store,z.object({id:idSchema}).parse(req.params).id,auth.user);
  });
}
