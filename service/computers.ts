import { grokHandoff } from './agent-check.js';
import { createHash,createHmac,randomBytes,randomInt } from 'node:crypto';
import type { FastifyInstance,FastifyRequest } from 'fastify';
import { z } from 'zod';
import type { AccountHub } from './hub.js';
import type { Store } from './store.js';
import type { Actor } from './schema.js';
import { DomainError } from './domain-error.js';
import { answerSchema,computerLabels,computerProvider,computerScope,type ComputerProvider,type ComputerJob } from './computer-contract.js';

const digest=(s:string)=>createHash('sha256').update(s).digest('hex');
const randomKey=()=>randomBytes(32).toString('base64url');
const key=z.string().regex(/^[a-zA-Z0-9_-]{43}$/);
const providers=z.array(computerProvider).min(1).max(computerProvider.options.length).refine(v=>new Set(v).size===v.length);
const start=z.object({name:z.string().trim().min(1).max(48).regex(/^[^\p{C}]+$/u),providers}).strict();
const scan=z.object({code:key}).strict();
const approve=scan.extend({check:z.string().regex(/^\d{6}$/),providers,scope:z.literal(computerScope)});
const poll=scan.extend({deviceKey:key});
const sessionTTL=300000;
type Session=z.infer<typeof start>&{
  check:string;expires:number;proof:string;account?:string;approvedBy?:string;selected?:ComputerProvider[];
  origin?:{account:string;id:string;code:string};
  scanned?:boolean;clients?:{provider:ComputerProvider;id:string}[];
};
const describe=(s:Session)=>({name:s.name,providers:s.providers,check:s.check,scope:computerScope,expiresAt:new Date(s.expires).toISOString()});
const tokenFor=(deviceKey:string,id:string)=>createHmac('sha256',deviceKey).update('boji-computer/'+id).digest('base64url');
const unavailable=()=>new DomainError(410,'computer_expired','此二维码无效或已失效，请在电脑上重新生成。');
const unauthorized=()=>new DomainError(401,'computer_unauthorized','此电脑未配对或已撤销。');

const pulse=z.object({state:z.enum(['ready','signed_out','missing','unavailable'])}).strict();
const errors={ready:null,signed_out:'请在电脑上登录 Agent。',missing:'电脑上找不到对应的 CLI。',unavailable:'请检查电脑上的 Agent 版本和网络。'};
const lease=z.object({taskID:z.string().uuid(),leaseToken:z.string().uuid()}).strict();
const finish=lease.extend({requestID:z.string().uuid(),baseVersion:z.number().int().positive(),answer:answerSchema});
const failure=lease.extend({reason:z.enum(['timeout','invalid_output','agent_error','progress_changed'])});
const failureText={timeout:'电脑处理超时。',invalid_output:'未收到有效的训练建议。',agent_error:'电脑执行失败，请检查登录、额度和网络。',progress_changed:'进度有变化，请按最新训练重新提问。'};

function submit(store:Store,actor:Actor,input:z.infer<typeof finish>){
  const {taskID,leaseToken,answer,baseVersion,requestID}=input;
  const ctx={actor,taskID,leaseToken};
  return store.transaction(()=>store.idempotent('computer:'+actor.id+':'+requestID,input,()=>{
    const live=store.collaboration.brief(taskID,ctx);
    if(live.baseVersion!==baseVersion)throw new DomainError(409,'version_conflict','训练进度已变化。');
    let proposalID:string|undefined;
    if(answer.action!=='advice'&&answer.action!=='clarify'){
      if(live.mode!=='proposal')throw new DomainError(403,'advice_only','本轮只允许建议。');
      const adjustment=answer.action==='weight'&&!live.budget&&answer.weightKg>0&&answer.exerciseID
        ? {action:'weight' as const,exerciseID:answer.exerciseID,weightKg:answer.weightKg}
        : live.budget?.candidates.find(c=>c.strategy===answer.action)?.adjustment;
      if(!adjustment)throw new DomainError(409,'candidate_unavailable','请按最新进度重新选择。');
      const receipt=store.collaboration.respond({workoutID:live.workoutID,baseVersion,summary:answer.summary,
        requestID,data:{request:live.request,finish:false,adjustment}},ctx);
      proposalID=receipt.proposal.id;
    }
    const question=answer.action==='clarify';
    const result={schemaVersion:'1.0',summary:question?'':answer.summary,questions:question?[answer.summary]:[],
      referencedRecordIDs:[live.workoutID],evidence:[{recordID:live.workoutID,version:baseVersion}]};
    store.finish(taskID,leaseToken,actor,question?'needs_input':'succeeded',JSON.stringify(result),null);
    return {status:proposalID?'awaiting_approval':question?'needs_input':'completed',proposalID};
  }));
}

// Hosted-only. The device bearer is never a clients.token_hash, so it cannot be
// used on the legacy worker, MCP, sync, or general record endpoints.
export function registerComputers(app:FastifyInstance,hub:AccountHub,paths:Set<string>,
  owner:(request:FastifyRequest)=>{accountID:string;actor:Actor}){
  const prefix='/v1/computers/';
  const path=(name:string)=>{const url=prefix+name;paths.add(url);return url;};
  const pending=new Map<string,Session>();
  const requested=new Map<string,number>();
  const discover=(id:string)=>(requested.get(id)??0)>clock();
  const clock=hub.options.clock??Date.now;
  function active(origin:{account:string;id:string}){
    return !!hub.tenant(origin.account).store.db.prepare(`SELECT 1 FROM clients c JOIN workers w ON w.id=c.id
      WHERE c.id=? AND c.revoked=0 AND (c.expires_at IS NULL OR c.expires_at>?) AND w.last_seen>?`)
      .get(origin.id,new Date().toISOString(),Date.now()-30000);
  }
  function lookup(code:string,account?:string){
    const s=pending.get(digest(code));
    if(!s||s.expires<=clock()||s.origin&&((account!==undefined&&s.origin.account!==account)||!active(s.origin)))throw unavailable();
    return s;
  }
  app.addHook('onRequest',async(req,reply)=>{
    if(req.url.startsWith(prefix))reply.header('Cache-Control','no-store');
  });
  function invite(input:z.infer<typeof start>,anchor?:{account:string;id:string}){
    const at=clock();
    for(const [k,s] of pending)if(s.expires<=at)pending.delete(k);
    if(pending.size>=2000)throw new DomainError(429,'pairing_busy','稍后再试。');
    const code=randomKey(),deviceKey=randomKey();
    const s:Session={...input,origin:anchor?{...anchor,code}:undefined,expires:at+sessionTTL,check:String(randomInt(100000,1000000)),proof:digest(deviceKey)};
    pending.set(digest(code),s);
    return {...describe(s),code,deviceKey,url:'boji://computer?code='+code};
  }
  app.post(path('start'),async req=>{
    hub.consumeRequest('computer-start:'+req.ip);
    return invite(start.parse(req.body));
  });
  // Existing device proves possession. Only the original owner account can
  // see and approve additions. The device key never goes to the phone.
  app.post(path('offer'),async req=>{
    const {accountID,actor,provider}=authenticate(req);
    const input=z.object({providers}).strict().parse(req.body);
    const origin={account:accountID,id:actor.id};
    if(!active(origin)||input.providers.includes(provider))throw unavailable();
    for(const [key,s] of pending){
      if(s.origin?.id!==actor.id||s.origin.account!==accountID||s.expires<=clock()||s.clients)continue;
      if(s.account)throw unavailable();
      pending.delete(key);
    }
    const suffix=' · '+computerLabels[provider];
    const name=actor.name.endsWith(suffix)?actor.name.slice(0,-suffix.length):actor.name;
    return invite({...input,name},origin);
  });
  app.get(path('offers'),async req=>{
    const {accountID}=owner(req);
    const at=clock();
    for(const [key,end] of requested)if(end<=at)requested.delete(key);
    if(!discover(accountID)){
      requested.set(accountID,at+30000);
      hub.tenant(accountID).store.updates.emit('computerDiscovery');
    }
    return [...pending.values()].flatMap(s=>s.origin?.account===accountID&&!s.account&&s.expires>clock()&&active(s.origin)
      ?[{code:s.origin.code,name:s.name,providers:s.providers}]:[]);
  });
  app.post(path('preview'),async req=>{
    const {accountID}=owner(req);
    const s=lookup(scan.parse(req.body).code,accountID);
    if(s.account)throw unavailable();
    s.scanned=true;
    return describe(s);
  });
  app.post(path('approve'),async req=>{
    const {accountID,actor}=owner(req),a=approve.parse(req.body),s=lookup(a.code,accountID);
    if(s.check!==a.check||a.providers.some(p=>!s.providers.includes(p)))throw unavailable();
    if(s.account&&(s.account!==accountID||s.approvedBy!==actor.id||s.selected?.join()!==a.providers.join()))throw unavailable();
    s.account=accountID;s.approvedBy=actor.id;s.selected=a.providers;
    return {approved:true};
  });
  app.post(path('status'),async req=>{
    const {accountID,actor}=owner(req),s=lookup(scan.parse(req.body).code,accountID);
    if(s.account!==accountID||s.approvedBy!==actor.id)throw unavailable();
    const store=hub.tenant(accountID).store;
    const devices=(s.clients??[]).map(({provider,id})=>{
      const row=store.db.prepare(`SELECT w.last_seen,w.auth_ready FROM clients c LEFT JOIN workers w ON w.id=c.id
        WHERE c.id=? AND c.revoked=0`).get(id);
      if(!row)throw unavailable();
      return {provider,online:Number(row.last_seen)>Date.now()-30000,ready:!!row.auth_ready&&!store.paused};
    });
    return {devices};
  });
  app.post(path('poll'),async req=>{
    hub.consumeRequest('computer-poll:'+req.ip);
    const {code,deviceKey}=poll.parse(req.body),s=lookup(code);
    if(s.proof!==digest(deviceKey))throw unavailable();
    if(!s.account||!s.selected)return {status:'pending',scanned:!!s.scanned};
    const account=s.account,store=hub.tenant(account).store;
    if(!s.approvedBy||!store.db.prepare("SELECT 1 FROM clients WHERE id=? AND role='owner' AND revoked=0 AND (expires_at IS NULL OR expires_at>?)")
      .get(s.approvedBy,new Date().toISOString()))throw unavailable();
    if(!s.clients){
      store.assertResourceQuota();
      s.clients=store.transaction(()=>s.selected!.map(provider=>{
        // No usable legacy credential leaves this process.
        const {id}=store.createClient(s.name+' · '+computerLabels[provider],'worker',{kinds:['workout']});
        store.db.prepare('INSERT INTO computer_agents(client_id,provider,credential_hash) VALUES(?,?,?)')
          .run(id,provider,digest(tokenFor(deviceKey,id)));
        store.notify('clients');
        return {id,provider};
      }));
    }
    const devices=s.clients.map(({provider,id})=>{
      if(!store.db.prepare('SELECT 1 FROM clients WHERE id=? AND revoked=0').get(id))throw unavailable();
      return {provider,id,token:account+'.'+tokenFor(deviceKey,id)};
    });
    return {status:'paired',devices};
  });
  function authenticate(req:FastifyRequest){
    const header=req.headers.authorization;
    if(!header?.startsWith('Bearer '))throw unauthorized();
    const {tenant:{store},accountID,secret}=hub.credential(header.slice(7));
    const row=store.db.prepare(`SELECT c.id,c.name,a.provider FROM computer_agents a JOIN clients c ON c.id=a.client_id
      WHERE a.credential_hash=? AND c.revoked=0 AND c.role='worker' AND (c.expires_at IS NULL OR c.expires_at>?)`)
      .get(digest(secret),new Date().toISOString());
    if(!row)throw unauthorized();
    hub.consumeRequest(accountID);
    const actor:Actor={id:String(row.id),name:String(row.name),role:'worker',kinds:['workout']};
    return {accountID,store,actor,provider:computerProvider.parse(row.provider)};
  }
  app.get(path('grok-handoff'),async req=>{
    const {store,actor}=authenticate(req);
    return grokHandoff(store,actor);
  });
  app.post(path('grok-handoff'),{bodyLimit:8192},async req=>{
    const {store,actor}=authenticate(req);
    return grokHandoff(store,actor,req.body);
  });
  app.post(path('heartbeat'),async req=>{
    const {store,actor,provider,accountID}=authenticate(req),{state}=pulse.parse(req.body);
    store.heartbeat(actor,state==='ready',errors[state]);
    return {id:actor.id,provider,paused:store.paused,discover:discover(accountID)};
  });
  app.get(path('updates'),async(req,reply)=>{
    const {store,actor,accountID}=authenticate(req);
    reply.hijack();
    reply.raw.writeHead(200,{'Content-Type':'text/event-stream','Cache-Control':'no-store','X-Accel-Buffering':'no'});
    let previous='';
    const send=()=>{
      try{
        if(!store.db.prepare('SELECT 1 FROM clients WHERE id=? AND revoked=0').get(actor.id))return reply.raw.end();
        const cursor=store.db.prepare('SELECT coalesce(max(cursor),0) n FROM collaboration_requests WHERE assigned=?').get(actor.id)!.n;
        const next=JSON.stringify({tasksCursor:0,collaborationCursor:cursor,agentPaused:store.paused,discover:discover(accountID)});
        if(next!==previous)reply.raw.write('data: '+next+'\n\n');
        previous=next;
      }catch{reply.raw.end();}
    };
    const timer=setTimeout(()=>reply.raw.end(),25000);
    reply.raw.on('close',()=>{clearTimeout(timer);store.updates.off('update',send);store.updates.off('computerDiscovery',send);});
    store.updates.on('update',send);store.updates.on('computerDiscovery',send);send();
  });
  app.post(path('claim'),async req=>{
    const {store,actor,provider}=authenticate(req);
    const online=store.db.prepare('SELECT 1 FROM workers WHERE id=? AND auth_ready=1 AND last_seen>?').get(actor.id,Date.now()-30000);
    if(!online)return {job:null};
    store.assertResourceQuota();
    store.collaboration.sweep();
    return store.transaction(()=>{
      const task=store.claim(actor,provider);
      if(!task)return {job:null};
      const snapshot=store.collaboration.brief(task.id,{actor,taskID:task.id,leaseToken:task.leaseToken!});
      const job:ComputerJob={taskID:task.id,leaseToken:task.leaseToken!,provider,snapshot};
      return {job};
    });
  });
  app.post(path('lease'),async req=>{
    const {store,actor}=authenticate(req),a=lease.parse(req.body);
    store.keepLease(a.taskID,a.leaseToken,actor);
    store.heartbeat(actor,true);
    return {ok:true};
  });
  app.post(path('finish'),async req=>{
    const {store,actor}=authenticate(req);
    return submit(store,actor,finish.parse(req.body));
  });
  app.post(path('fail'),async req=>{
    const {store,actor}=authenticate(req),a=failure.parse(req.body);
    store.finish(a.taskID,a.leaseToken,actor,'failed',null,failureText[a.reason]);
    return {ok:true};
  });
}
