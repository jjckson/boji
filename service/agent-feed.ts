import { z } from 'zod';
import { randomUUID } from 'node:crypto';
import { request as httpsRequest } from 'node:https';
import { BlockList, isIP } from 'node:net';
import { lookup as dnsLookup, type LookupAddress } from 'node:dns';
import { recordKindSchema } from './schema.js';
import { DomainError, Store } from './store.js';
import { reviewPreference } from './review-policy.js';
import { units } from './agent-data.js';
import { checkDeliveryID, ensureAgentChecks } from './agent-check.js';

// 常驻 personal agent（Grok Bot、Muse、dots、Claude Duet）会定时回来读资料。
// 这里提供两样东西：按修改序号的增量读取，以及用户自己的记录有新进展时主动通知 agent 的 webhook。

function recordTitle(kind:string,data:any):string|null {
  if(kind==='profile')return '目标与偏好';
  if(kind==='body')return '体重记录';
  return typeof data?.title==='string'?data.title:null;
}

export const changesSinceSchema=z.object({
  cursor:z.number().int().min(0),
  kinds:z.array(recordKindSchema).min(1).max(10).optional(),
  userOnly:z.boolean().default(false),
  limit:z.number().int().min(1).max(200).default(50),
  includeData:z.boolean().default(true),
}).strict();

/** 读取 cursor 之后的修改。同一条资料在本页多次修改时只返回一次当前版本。 */
export function changesSince(store:Store,raw:z.input<typeof changesSinceSchema>) {
  const input=changesSinceSchema.parse(raw),latest=store.changeCursor;
  if(input.cursor>latest)throw new DomainError(422,'cursor_ahead','cursor 大于资料服务当前的修改序号，可能来自另一份资料服务。请重新调用 get_context 取得 cursor。',{latestCursor:latest});
  const kinds=input.kinds??null;
  const rows=store.db.prepare(`SELECT c.seq,c.record_id,c.actor_name,c.actor_role,c.created_at,c.reason,r.kind FROM changes c JOIN records r ON r.id=c.record_id
    WHERE c.seq>? AND (? IS NULL OR r.kind IN (SELECT value FROM json_each(?))) AND (?=0 OR c.actor_role='owner') ORDER BY c.seq ASC LIMIT ?`)
    .all(input.cursor,kinds?JSON.stringify(kinds):null,kinds?JSON.stringify(kinds):null,input.userOnly?1:0,input.limit+1) as any[];
  const hasMore=rows.length>input.limit,page=rows.slice(0,input.limit);
  const nextCursor=hasMore?page[page.length-1].seq:latest;
  const grouped=new Map<string,{count:number,last:any,actors:Map<string,string>}>();
  for(const row of page) {
    const entry=grouped.get(row.record_id)??{count:0,last:row,actors:new Map()};
    entry.count++;entry.last=row;entry.actors.set(row.actor_name,row.actor_role);
    grouped.delete(row.record_id);grouped.set(row.record_id,entry);
  }
  const records=[...grouped.entries()].map(([id,entry])=>{
    const record=store.getRecord(id);
    return {
      recordID:record.id,kind:record.kind,version:record.version,archived:record.archived,updatedAt:record.updatedAt,
      title:recordTitle(record.kind,record.data),
      change:{count:entry.count,lastSequence:entry.last.seq,lastAt:entry.last.created_at,lastReason:entry.last.reason,
        by:[...entry.actors.entries()].map(([name,role])=>({name,role}))},
      ...(input.includeData?{data:record.data}:{}),
    };
  });
  return {
    schemaVersion:'1.0',readAt:new Date().toISOString(),units,fromCursor:input.cursor,cursor:nextCursor,latestCursor:latest,hasMore,records,
    meaning:'records 是 fromCursor 之后有过修改的资料的当前版本，按最后一次修改排序。下次把 cursor 传回来继续读取；hasMore=true 时立即继续。by.role=owner 是用户自己在手机上的修改，agent/worker 是 Agent 写入。手机上尚未同步的草稿不在其中。',
  };
}

// ---------- webhook ----------

const hookKinds=['workout','meal','body','page','profile','followup','collaboration'] as const;
export const webhookInputSchema=z.object({
  name:z.string().trim().min(1).max(60),
  url:z.string().trim().max(2000),
  secret:z.string().trim().min(1).max(2000).optional(),
  kinds:z.array(z.enum(hookKinds)).min(1).max(5).default(['workout','meal','body']),
  instruction:z.string().trim().max(1000).optional(),
}).strict();
const MAX_WEBHOOKS=5,MAX_ITEMS=20,FRESH_MS=48*3600000;

const blocked=new BlockList();
for(const [net,prefix] of [['0.0.0.0',8],['10.0.0.0',8],['100.64.0.0',10],['127.0.0.0',8],['169.254.0.0',16],['172.16.0.0',12],['192.0.0.0',24],['192.168.0.0',16],['198.18.0.0',15],['224.0.0.0',3]] as const)blocked.addSubnet(net,prefix,'ipv4');
for(const [net,prefix] of [['::',128],['::1',128],['fc00::',7],['fe80::',10],['ff00::',8],['64:ff9b::',96]] as const)blocked.addSubnet(net,prefix,'ipv6');
export function isPrivateAddress(address:string) {
  const mapped=/^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(address);
  if(mapped)return blocked.check(mapped[1],'ipv4');
  const family=isIP(address);
  return family===0||blocked.check(address,family===4?'ipv4':'ipv6');
}
export function validateWebhookURL(raw:string) {
  let url:URL;
  try{url=new URL(raw);}catch{throw new DomainError(422,'webhook_url_invalid','请填写完整的 https 地址。');}
  if(url.protocol!=='https:')throw new DomainError(422,'webhook_url_insecure','只接受 https 地址。');
  if(url.username||url.password)throw new DomainError(422,'webhook_url_credentials','地址里不能带用户名或密码；密钥请填在单独的密钥栏。');
  const host=url.hostname.replace(/^\[|\]$/g,'');
  if(host==='localhost'||host.endsWith('.localhost')||host.endsWith('.local')||(isIP(host)&&isPrivateAddress(host)))
    throw new DomainError(422,'webhook_url_private','不能推送到本机或内网地址。');
  return url;
}

export interface WebhookDelivery { url:string; headers:Record<string,string>; body:string }
export type WebhookSender=(delivery:WebhookDelivery)=>Promise<{status:number}>;

/** 只连接公网地址：DNS 解析结果在连接时再检查一次，避免解析到内网。不跟随跳转。 */
export const httpsSender:WebhookSender=(delivery)=>postWebhook(delivery,false);
export const postWebhook=(delivery:WebhookDelivery,readChallenge:boolean):Promise<{status:number;body?:string}>=>new Promise((resolvePromise,reject)=>{
  const url=new URL(delivery.url);
  const lookup=(hostname:string,options:any,callback:any)=>dnsLookup(hostname,{...options,all:true},(error,addresses)=>{
    if(error)return callback(error);
    const list=(addresses as unknown as LookupAddress[]).filter(item=>!isPrivateAddress(item.address));
    if(!list.length)return callback(new Error('webhook_private_address'));
    if(options?.all)return callback(null,list);
    callback(null,list[0].address,list[0].family);
  });
  const req=httpsRequest(url,{method:'POST',headers:{...delivery.headers,'content-length':String(Buffer.byteLength(delivery.body))},lookup,timeout:10000},res=>{
    let body='';
    res.on('error',reject);
    if(readChallenge)res.setEncoding('utf8').on('data',part=>{body+=part;if(body.length>4096)res.destroy(new Error('oversize'));});
    else res.resume();
    res.on('end',()=>resolvePromise({status:res.statusCode??0,...(readChallenge?{body}:{})}));
  });
  req.on('timeout',()=>req.destroy(new Error('webhook_timeout')));
  req.on('error',reject);
  req.end(delivery.body);
});

export interface AgentHookOptions { quietMs?:number; retryMs?:number[]; send?:WebhookSender; now?:()=>number }

interface HookRow { id:string;name:string;url:string;secret:string|null;kinds:string;instruction:string|null;created_at:string;last_cursor:number;last_attempt_at:string|null;last_delivered_at:string|null;last_status:string|null;last_error:string|null;attempts:number }

export class AgentHooks {
  private timer:NodeJS.Timeout|null=null;
  private running=false;
  private stopped=false;
  private readonly quietMs:number;
  private readonly retryMs:number[];
  private readonly send:WebhookSender;
  private readonly now:()=>number;
  private readonly onUpdate=()=>{
    const inbox=this.store.db.prepare("SELECT 1 FROM collaboration_requests r JOIN collaboration_delivery d ON d.actor_id=r.assigned WHERE d.hook_id IS NOT NULL AND r.status='queued' AND r.notified=0 AND attempts<=? LIMIT 1").get(this.retryMs.length);
    if(inbox)this.scheduleDispatch(0);
    this.schedule(this.quietMs);
  };
  constructor(private store:Store,options:AgentHookOptions={}) {
    ensureAgentChecks(store);
    this.quietMs=options.quietMs??60000;this.retryMs=options.retryMs??[15000,60000,300000];
    this.send=options.send??httpsSender;this.now=options.now??Date.now;
    store.db.exec('CREATE TABLE IF NOT EXISTS agent_webhooks (id TEXT PRIMARY KEY,name TEXT NOT NULL,url TEXT NOT NULL,secret TEXT,kinds TEXT NOT NULL,instruction TEXT,created_at TEXT NOT NULL,last_cursor INTEGER NOT NULL,last_attempt_at TEXT,last_delivered_at TEXT,last_status TEXT,last_error TEXT,attempts INTEGER NOT NULL DEFAULT 0)');
  }
  start() { this.store.updates.on('update',this.onUpdate); this.schedule(this.quietMs); this.scheduleDispatch(0); return this; }
  stop() { this.stopped=true; if(this.dispatchTimer)clearTimeout(this.dispatchTimer); this.dispatchDue=Infinity; this.store.updates.off('update',this.onUpdate); if(this.timer)clearTimeout(this.timer); this.timer=null; }
  private schedule(delay:number) {
    if(this.stopped)return;
    if(this.timer)clearTimeout(this.timer);
    this.timer=setTimeout(()=>{this.timer=null;void this.flush();},delay);
    this.timer.unref?.();
  }
  // Keep collaboration wake-ups independent of the record debounce and its retries.
  private dispatchTimer?:NodeJS.Timeout;
  private dispatchDue=Infinity;
  private dispatching=false;
  private dispatchAgain=false;
  private scheduleDispatch(delay:number){
    if(this.stopped)return;
    if(this.dispatching){this.dispatchAgain=true;return;}
    const due=Date.now()+delay;
    if(this.dispatchDue<=due)return;
    if(this.dispatchTimer)clearTimeout(this.dispatchTimer);
    this.dispatchDue=due;
    this.dispatchTimer=setTimeout(()=>{
      this.dispatchDue=Infinity;
      void this.dispatch();
    },delay);
    this.dispatchTimer.unref();
  }
  private async dispatch(){
    if(this.stopped||this.store.paused)return;
    this.dispatching=true;
    let next=Infinity;
    try{
      for(const row of this.rows()){
        if(this.stopped||this.store.paused)return;
        for(const item of this.store.collaboration.notifications(row.id,this.retryMs.length)){
          if(this.stopped||this.store.paused)return;
          const retryAt=Number(item.retryAt);
          if(retryAt>Date.now()){next=Math.min(next,retryAt);continue;}
          const current=this.store.db.prepare(`SELECT (EXISTS(SELECT 1 FROM reply_invites WHERE client_id=r.assigned)
            OR EXISTS(SELECT 1 FROM grok_grants WHERE client_id=r.assigned)) specialized FROM collaboration_requests r
            JOIN clients c ON r.assigned=c.id JOIN collaboration_delivery d ON d.actor_id=r.assigned
            WHERE r.id=? AND r.revision=? AND r.status='queued' AND c.revoked=0 AND d.hook_id=?
            AND (c.expires_at IS NULL OR c.expires_at>?) AND (r.expires IS NULL OR r.expires>?)`)
            .get(item.id,item.revision,row.id,new Date().toISOString(),new Date().toISOString());
          if(!current)continue;
          const sentAt=new Date(this.now()).toISOString(),attempt=Number(item.attempts)+1;
          this.store.db.prepare(`INSERT OR REPLACE INTO collaboration_dispatch
            (request_id,revision,attempt,queued,sent) VALUES (?,?,?,?,?)`)
            .run(item.id,item.revision,attempt,item.queued,sentAt);
          const result=await this.deliver(row,{event:'boji.request.queued',deliveryID:checkDeliveryID(this.store,row.id,String(item.id),Number(item.revision))??item.id+'-'+item.revision,
            requestID:item.id,revision:item.revision,sentAt,
            message:current.specialized?'调用 boji_pickup 传 requestID 和 revision，再用返回的 taskID 和 baseVersion 调用 boji_reply。仅在波吉待用户确认，空或失效时停止。':'先调用 claim_request，id=requestID，expectedRevision=revision，requestID=deliveryID。成功后按 request.mode 处理 request.question，练中求助先用 task.id 调用 get_context(view="live")。训练提案优先用 propose_workout_change 精简提交，data.finish=true 成功即已交回。其他结果用 task.id 调用 finish_external_task。已领取或版本不匹配则停止。'});
          if(this.stopped)return;
          const retry=!result.ok&&attempt<=this.retryMs.length?Date.now()+this.retryMs[attempt-1]:null;
          this.store.db.prepare(`UPDATE collaboration_dispatch SET responded=?,http_status=?,retry_at=?
            WHERE request_id=? AND revision=? AND attempt=?`)
            .run(new Date(this.now()).toISOString(),result.status,retry,item.id,item.revision,attempt);
          this.store.db.prepare('UPDATE collaboration_requests SET notified=?,attempts=? WHERE id=? AND revision=?')
            .run(Number(result.ok),attempt,item.id,item.revision);
          if(retry!==null)next=Math.min(next,retry);
        }
      }
    }finally{
      this.dispatching=false;
      if(this.dispatchAgain){this.dispatchAgain=false;this.scheduleDispatch(0);}
      else if(Number.isFinite(next))this.scheduleDispatch(Math.max(0,next-Date.now()));
    }
  }
  private rows() { return this.store.db.prepare('SELECT * FROM agent_webhooks ORDER BY created_at').all() as unknown as HookRow[]; }
  private row(id:string) {
    const row=this.store.db.prepare('SELECT * FROM agent_webhooks WHERE id=?').get(id) as unknown as HookRow|undefined;
    if(!row)throw new DomainError(404,'webhook_not_found','这个推送不存在。');
    return row;
  }
  private publicRow(row:HookRow) {
    const url=new URL(row.url);
    return {id:row.id,name:row.name,host:url.host,url:row.url,kinds:JSON.parse(row.kinds),instruction:row.instruction,secretSet:!!row.secret,
      createdAt:row.created_at,lastAttemptAt:row.last_attempt_at,lastDeliveredAt:row.last_delivered_at,lastStatus:row.last_status,lastError:row.last_error};
  }
  list() { return this.rows().map(row=>this.publicRow(row)); }
  add(raw:unknown) {
    const input=webhookInputSchema.parse(raw),url=validateWebhookURL(input.url);
    if(input.kinds.includes('followup')&&reviewPreference(this.store).policy)throw new DomainError(409,'review_duplicate','请先关闭已配置的自动复盘。');
    if(input.kinds.includes('collaboration')&&input.kinds.length!==1)throw new DomainError(422,'hook_scope','协作专用推送不能同时订阅记录。');
    if(this.rows().length>=MAX_WEBHOOKS)throw new DomainError(409,'webhook_limit',`最多添加 ${MAX_WEBHOOKS} 个推送。`);
    const id=randomUUID(),createdAt=new Date(this.now()).toISOString();
    // 从当前序号开始，只通知以后的新记录，不把历史一次推出去。
    this.store.db.prepare('INSERT INTO agent_webhooks(id,name,url,secret,kinds,instruction,created_at,last_cursor) VALUES(?,?,?,?,?,?,?,?)')
      .run(id,input.name,url.toString(),input.secret??null,JSON.stringify([...new Set(input.kinds)]),input.instruction||null,createdAt,this.store.changeCursor);
    return this.publicRow(this.row(id));
  }
  setFollowup(id:string,enabled:boolean) {
    const kinds=new Set<string>(JSON.parse(this.row(id).kinds));
    if(enabled&&reviewPreference(this.store).policy)throw new DomainError(409,'review_duplicate','请先关闭已配置的自动复盘。');
    if(enabled&&kinds.has('collaboration'))throw new DomainError(422,'hook_scope','请为训练简报单独配置推送。');
    if(enabled)kinds.add('followup');else kinds.delete('followup');
    this.store.db.prepare('UPDATE agent_webhooks SET kinds=? WHERE id=?').run(JSON.stringify([...kinds]),id);
    this.schedule(this.quietMs);
    return this.publicRow(this.row(id));
  }
  remove(id:string) {
    this.row(id);
    this.store.db.prepare('DELETE FROM grok_pending_hooks WHERE hook_id=?').run(id);
    this.store.db.prepare('UPDATE collaboration_delivery SET hook_id=NULL WHERE hook_id=?').run(id);
    this.store.db.prepare('DELETE FROM agent_webhooks WHERE id=?').run(id);
  }
  async test(id:string) {
    const row=this.row(id);
    const payload={event:'boji.test',webhookID:row.id,deliveryID:randomUUID(),sentAt:new Date(this.now()).toISOString(),
      message:'这是波吉的测试推送，用来确认连接正常，不需要做任何事。',instruction:row.instruction,items:[],fromCursor:row.last_cursor,cursor:row.last_cursor};
    const outcome=await this.deliver(row,payload);
    this.record(row.id,outcome,null);
    return outcome;
  }

  /** 选出值得叫醒 agent 的修改：用户自己在手机上新完成的训练、吃过的饭、新记的体重。 */
  pendingItems(row:HookRow) {
    const kinds=JSON.parse(row.kinds) as string[],now=this.now();
    const changes=this.store.db.prepare(`SELECT c.seq,c.record_id,c.before_json,c.after_json,c.reason FROM changes c
      WHERE c.seq>? AND c.actor_role='owner' AND c.reason='save' ORDER BY c.seq ASC`).all(row.last_cursor) as any[];
    const items=new Map<string,any>();
    let scanned=row.last_cursor;
    for(const change of changes) {
      scanned=change.seq;
      const after=JSON.parse(change.after_json),before=change.before_json?JSON.parse(change.before_json):null;
      if(!(kinds.includes(after.kind)||(after.kind==='workout'&&kinds.includes('followup')))||after.archived)continue;
      const data=after.data??{},prior=before?.data??{};
      const when=Date.parse(data.endedAt??data.occurredAt??after.updatedAt);
      const fresh=Number.isFinite(when)&&when>=now-FRESH_MS&&when<=now+FRESH_MS;
      let summary:string|null=null;
      if(after.kind==='workout'){
        const closed=(w:any)=>w.status==='completed'&&(!w.startedAt||!!w.endedAt);
        if(!closed(data)||closed(prior)||!fresh)continue;
        if(kinds.includes('followup')&&this.store.db.prepare('SELECT 1 FROM automatic_reviews WHERE workout_id=?').get(after.id))continue;
        const sets=(data.exercises??[]).flatMap((exercise:any)=>exercise.sets??[]).filter((set:any)=>!set.skipped);
        const completedCount=sets.filter((set:any)=>set.completed).length;
        if(completedCount===0)continue;
        summary=`完成训练 · ${(data.exercises??[]).length} 个动作 · ${completedCount} 组`;
      } else if(after.kind==='meal'){
        if(data.status!=='eaten'||prior.status==='eaten'||!fresh)continue;
        summary='记录了一餐';
      } else if(after.kind==='body'){
        if(before||!fresh)continue;
        summary='记录了体重';
      } else {
        summary=after.kind==='profile'?'更新了目标与偏好':'更新了计划或笔记';
      }
      items.delete(after.id);
      items.set(after.id,{recordID:after.id,kind:after.kind,version:after.version,title:recordTitle(after.kind,data),
        occurredAt:data.occurredAt??null,summary});
    }
    return {items:[...items.values()],scanned};
  }
  private payload(row:HookRow,items:any[],cursor:number) {
    const followup=JSON.parse(row.kinds).includes('followup');
    const shown=items.slice(-MAX_ITEMS).map(item=>{
      if(!followup||item.kind!=='workout')return item;
      this.store.db.prepare('INSERT OR IGNORE INTO routine_followups(event_id,hook_id,record_id) VALUES(?,?,?)').run(randomUUID(),row.id,item.recordID);
      const event=this.store.db.prepare('SELECT event_id FROM routine_followups WHERE hook_id=? AND record_id=?').get(row.id,item.recordID)!;
      return {...item,routineEventID:event.event_id};
    });
    const lines=shown.map(item=>`- ${item.summary}${item.title?`「${item.title}」`:''}（记录 ${item.recordID}，版本 ${item.version}）`);
    const message=['波吉里有新的记录：',...lines,
      `请用波吉 MCP 调用 get_changes_since，传 cursor=${row.last_cursor}，读取完整内容和最新版本；不要只凭这条通知下结论。`,
      ...(followup?[
        '对带 routineEventID 的训练分别调用 begin_external_task，传 routineEventID，使用该事件编号作为 requestID，若有 Routine 运行编号传 externalSessionID。alreadyHandled 时停止。',
        '写给 App「训练评价」的 summary 请以【私人力量教练】口吻直接对“你”做练后复盘与下次指导（约 200–320 字，精炼有力）：',
        '1) 开头 1–2 句先定调并肯定亮点（如主项重量/次数突破、工作组力竭稳定在 7–9 增肌甜区、完成度或节奏掌控）；',
        '2) 结合历史同动作记录和力竭指数（RPE），点出 1–2 个最关键的动作发力质量或疲劳节奏观察；',
        '3) 给出 1–3 条下次训练可直接执行的实操指令（具体到动作、建议重量/次数或热身/休息节奏），末尾附一行「【练前备忘】...」（≤50 字）；',
        '4) 严禁把 summary 写成逐组流水账、记录编号/版本号（vN）、字段名（startedAt/durationMinutes/Asia/Shanghai）或“空组/漏记质检清单”，不要通篇只挑毛病描述问题；',
        '5) 仅在缺失信息明显影响下次配重判断时，才在 questions 提 1 个自然简短的教练提问并设 needs_input；数据已足够指导时直接完成总结，不要为问而问。',
      ]:[]),
      ...(row.instruction?['用户希望你：'+row.instruction]:[])].join('\n');
    return {event:'boji.records.updated',webhookID:row.id,deliveryID:randomUUID(),sentAt:new Date(this.now()).toISOString(),
      fromCursor:row.last_cursor,cursor,items:shown,more:items.length>shown.length,instruction:row.instruction,message};
  }
  private async deliver(row:HookRow,payload:any):Promise<{ok:boolean,status:number|null,error:string|null}> {
    const headers:Record<string,string>={'content-type':'application/json; charset=utf-8','user-agent':'Boji-Webhook/1','x-boji-event':payload.event,'x-boji-delivery':payload.deliveryID};
    if(row.secret)headers.authorization='Bearer '+row.secret;
    try {
      const {status}=await this.send({url:row.url,headers,body:JSON.stringify(payload)});
      return status>=200&&status<300?{ok:true,status,error:null}:{ok:false,status,error:'http_'+status};
    } catch(error) { return {ok:false,status:null,error:String((error as Error).message??error).slice(0,200)}; }
  }
  private record(id:string,outcome:{ok:boolean,status:number|null,error:string|null},cursor:number|null,attempts=0) {
    const at=new Date(this.now()).toISOString();
    this.store.db.prepare(`UPDATE agent_webhooks SET last_attempt_at=?,last_status=?,last_error=?,attempts=?,
      last_delivered_at=CASE WHEN ? THEN ? ELSE last_delivered_at END,last_cursor=COALESCE(?,last_cursor) WHERE id=?`)
      .run(at,outcome.ok?'delivered':'failed',outcome.error,attempts,outcome.ok?1:0,at,cursor,id);
  }
  /** 一次检查所有推送。暂停 Agent 时不发送，序号照常前进，恢复后不会补发。 */
  async flush() {
    if(this.running||this.stopped){if(!this.stopped)this.schedule(this.quietMs);return;}
    this.running=true;
    let retry:number|null=null;
    try {
      for(const row of this.rows()) {
        if(this.stopped)break;
        if(!this.store.paused&&JSON.parse(row.kinds).includes('followup')){
          const answers=this.store.db.prepare('SELECT task_id,answer_event FROM routine_followups WHERE hook_id=? AND answer_event IS NOT NULL AND delivered=0 AND resumed=0 AND attempts<=?').all(row.id,this.retryMs.length);
          for(const answer of answers){
            const event={event:'boji.workout.answered',deliveryID:answer.answer_event,routineEventID:answer.answer_event,taskID:answer.task_id,
              message:'用户已回答你的训练提问。用 begin_external_task 传本次 routineEventID，并用该编号作 requestID；若有运行编号传 externalSessionID。alreadyHandled 时停止。读取原问题、回答与训练记录后，以私人力量教练口吻给出简短鼓励与下次可直接执行的调整建议（不要报流水账或技术字段，可附一行【练前备忘】），使用同一 task.id 调用 finish_external_task 保存最终指导结论。'};
            const outcome=await this.deliver(row,event);
            this.store.db.prepare('UPDATE routine_followups SET delivered=?,attempts=attempts+1 WHERE answer_event=?').run(outcome.ok?1:0,answer.answer_event);
            this.record(row.id,outcome,null,row.attempts);
            if(!outcome.ok)retry=Math.min(retry??Infinity,this.retryMs[0]??15000);
          }
        }
        const {items,scanned}=this.pendingItems(row);
        if(!items.length||this.store.updateState().agentPaused){
          if(scanned!==row.last_cursor)this.store.db.prepare('UPDATE agent_webhooks SET last_cursor=?,attempts=0 WHERE id=?').run(scanned,row.id);
          continue;
        }
        const outcome=await this.deliver(row,this.payload(row,items,scanned));
        if(outcome.ok||row.attempts>=this.retryMs.length){
          // 成功，或重试用尽：记录结果并前进，避免一条坏地址一直卡住后面的通知。
          this.record(row.id,outcome,scanned,0);
        } else {
          this.record(row.id,outcome,null,row.attempts+1);
          const wait=this.retryMs[row.attempts];
          retry=retry===null?wait:Math.min(retry,wait);
        }
      }
    } finally { this.running=false; }
    if(retry!==null)this.schedule(retry);
  }
}
