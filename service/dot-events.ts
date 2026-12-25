import {createHmac,createHash,timingSafeEqual,randomUUID} from 'node:crypto';
import {z} from 'zod';
import {postWebhook,type WebhookDelivery} from './agent-feed.js';
import type {Store} from './store.js';
import type {Actor} from './schema.js';
import {replyProvider} from './reply-channel.js';

const name='boji.request.queued';
const event={name,description:'A new workout question from the owner assigned to this connection. Call boji_pickup and boji_reply.',
  delivery:['webhook'],inputSchema:{type:'object',properties:{},additionalProperties:false},
  payloadSchema:{type:'object',required:['requestID','revision'],additionalProperties:false,
    properties:{requestID:{type:'string'},revision:{type:'integer'}}}};
const destination=z.object({mode:z.literal('webhook'),url:z.string().url().max(2048)});
const identity=z.object({name:z.literal(name),arguments:z.object({}).strict().optional(),delivery:destination});
const subscription=identity.extend({
  ttlMs:z.number().int().positive().nullish(),
  delivery:destination.extend({secret:z.string().regex(/^whsec_[a-zA-Z0-9+/]{32,86}={0,2}$/)})
});
const DAY=86400000;
const legacyStop=z.object({id:z.string().regex(/^[0-9a-f]{64}$/),_meta:z.unknown().optional()}).strict();
type Sub={id:string;actor_id:string;url:string;secret:string;expires:number};
type Sender=(delivery:WebhookDelivery,read:boolean)=>Promise<{status:number,body?:string}>;
const digest=(s:string)=>createHash('sha256').update(s).digest('hex');
const subscriptionID=(actor:string,url:string)=>digest(actor+'|'+name+'|'+url);
function packet(sub:Sub,payload:{eventId?:string;[key:string]:unknown},previous?:string){
  const id=payload.eventId??randomUUID(),ts=String(Math.floor(Date.now()/1000)),body=JSON.stringify(payload);
  const signature=(previous?[sub.secret,previous]:[sub.secret]).map(secret=>
    'v1,'+createHmac('sha256',Buffer.from(secret.slice(6),'base64')).update(id+'.'+ts+'.'+body).digest('base64')).join(' ');
  return {url:sub.url,body,headers:{'content-type':'application/json','webhook-id':id,
    'webhook-timestamp':ts,'webhook-signature':signature,'X-MCP-Subscription-Id':sub.id}};
}
export class DotEvents {
  private stopped=false;
  private timer?:NodeJS.Timeout;
  private busy=false;
  private again=false;
  private verifying=new Map<string,{id:string;cancelled:boolean}>();
  private rotation=new Map<string,{secret:string;until:number}>();
  constructor(private store:Store,private send:Sender=postWebhook){
    store.updates.on('update',this.wake);this.wake();
  }
  stop(){this.stopped=true;clearTimeout(this.timer);this.rotation.clear();this.store.updates.off('update',this.wake);}
  private wake=()=>{
    if(this.stopped)return;
    if(this.busy){this.again=true;return;}
    if(this.timer)clearTimeout(this.timer);
    this.timer=setTimeout(()=>void this.dispatch(),0);this.timer.unref();
  };
  private valid(actor:Actor){
    if(this.stopped||this.store.paused||replyProvider(this.store,actor)!=='dot')throw Error();
    this.store.collaboration.recipient(actor.id);
  }
  async rpc(actor:Actor,msg:any){
    const ok=(result:unknown)=>({jsonrpc:'2.0',id:msg.id,result});
    const fail=(code=-32602)=>({jsonrpc:'2.0',id:msg.id,error:{code,message:'Event subscription unavailable',
      ...(code===-32015?{data:{reason:'challenge_failed'}}:{})}});
    try{
      if(replyProvider(this.store,actor)!=='dot')return fail(-32601);
      if(msg.method==='server/discover')return ok({resultType:'complete',supportedVersions:['2026-07-28'],capabilities:{tools:{},events:{}}});
      if(msg.method==='events/list')return ok({events:[event]});
      const db=this.store.db;
      if(msg.method==='events/unsubscribe'){
        // ChatGPT identifies the subscription by event, arguments and delivery URL.
        // Only the empty arguments object is supported for this event.
        const legacy=legacyStop.safeParse(msg.params);
        const id=legacy.success?legacy.data.id:subscriptionID(actor.id,identity.parse(msg.params).delivery.url);
        const pending=this.verifying.get(actor.id);
        if(pending?.id===id)pending.cancelled=true;
        this.rotation.delete(id);
        db.prepare('DELETE FROM dot_subscriptions WHERE actor_id=? AND id=?').run(actor.id,id);
        return ok({});
      }
      if(msg.method!=='events/subscribe')return fail(-32601);
      this.valid(actor);
      const {delivery:{url,secret},ttlMs}=subscription.parse(msg.params);
      const u=new URL(url),key=Buffer.from(secret.slice(6),'base64');
      if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||!/(^|\.)(openai\.com|chatgpt\.com)$/.test(u.hostname)
        ||key.length<24||key.length>64||this.verifying.has(actor.id))return fail();
      const id=subscriptionID(actor.id,url),expires=Date.now()+Math.min(DAY,ttlMs??DAY);
      const existing=db.prepare('SELECT * FROM dot_subscriptions WHERE actor_id=?').get(actor.id) as Sub|undefined;
      if(existing&&existing.expires>Date.now()&&existing.id!==id)return fail();
      if(!existing||existing.expires<=Date.now()||existing.secret!==secret){
        const pending={id,cancelled:false};
        this.verifying.set(actor.id,pending);
        try{
          const challenge=randomUUID();
          const r=await this.send(packet({id,url,actor_id:actor.id,secret,expires},{type:'verification',challenge}),true);
          const echo=JSON.parse(r.body??'{}').challenge;
          if(pending.cancelled||!(r.status>=200&&r.status<300)||typeof echo!=='string'||Buffer.byteLength(echo)!==challenge.length||
            !timingSafeEqual(Buffer.from(echo),Buffer.from(challenge)))return fail(-32015);
        }catch{return fail(-32015);}finally{this.verifying.delete(actor.id);}
      }
      this.valid(actor);
      if(expires<=Date.now())return fail();
      if(!existing||existing.expires<=Date.now()||existing.id!==id)this.rotation.delete(id);
      else if(existing.secret!==secret)
        this.rotation.set(id,{secret:existing.secret,until:Math.min(expires,existing.expires,Date.now()+300000)});
      db.prepare('INSERT OR REPLACE INTO dot_subscriptions(actor_id,id,url,secret,expires) VALUES (?,?,?,?,?)')
        .run(actor.id,id,url,secret,expires);
      this.wake();
      return ok({id,refreshBefore:new Date(expires).toISOString(),cursor:null,truncated:false});
    }catch{return fail();}
  }
  private async dispatch(){
    if(this.busy||this.stopped||this.store.paused)return;
    this.busy=true;
    for(const [id,old] of this.rotation)if(old.until<=Date.now())this.rotation.delete(id);
    let next=Infinity;
    try{
      const db=this.store.db;
      const item=db.prepare(`SELECT s.*,r.id requestID,r.revision,r.updated,coalesce(d.attempts,0) attempts,coalesce(d.next,0) retry
       FROM dot_subscriptions s JOIN clients c ON c.id=s.actor_id
       JOIN collaboration_requests r ON r.assigned=s.actor_id
       LEFT JOIN dot_dispatch d ON d.request_id=r.id AND d.revision=r.revision AND d.sid=s.id
       WHERE c.revoked=0 AND c.approval='approved' AND (c.expires_at IS NULL OR c.expires_at>?)
        AND r.status='queued' AND (r.expires IS NULL OR r.expires>?) AND s.expires>?
        AND coalesce(d.delivered,0)=0 AND coalesce(d.attempts,0)<4
       ORDER BY retry,r.cursor LIMIT 1`).get(new Date().toISOString(),new Date().toISOString(),Date.now()) as
       (Sub&{requestID:string;revision:number;updated:string;attempts:number;retry:number})|undefined;
      if(!item)return;
      if(item.retry>Date.now()){next=item.retry-Date.now();return;}
      const {id,requestID,revision}=item,attempt=item.attempts+1;
      const eventId=digest(id+':'+requestID+':'+revision);
      const sent=new Date().toISOString();
      db.prepare('INSERT OR REPLACE INTO dot_dispatch VALUES(?,?,?,?,?,0)').run(requestID,revision,id,attempt,Date.now()+[5000,15000,45000,90000][attempt-1]);
      db.prepare('INSERT OR REPLACE INTO collaboration_dispatch(request_id,revision,attempt,queued,sent) VALUES(?,?,?,?,?)').run(requestID,revision,attempt,item.updated,sent);
      const r=await this.send(packet(item,{eventId,name,timestamp:item.updated,data:{requestID,revision},cursor:null},this.rotation.get(id)?.secret),false).catch(()=>({status:0}));
      if(this.stopped)return;
      const accepted=r.status>=200&&r.status<300;
      db.prepare('UPDATE collaboration_dispatch SET http_status=?,responded=? WHERE request_id=? AND revision=? AND attempt=?')
        .run(r.status,new Date().toISOString(),requestID,revision,attempt);
      if(accepted)db.prepare('UPDATE dot_dispatch SET delivered=1 WHERE request_id=? AND revision=? AND sid=?').run(requestID,revision,id);
      if(r.status===410)db.prepare('DELETE FROM dot_subscriptions WHERE id=? AND expires=? AND secret=?').run(id,item.expires,item.secret);
      next=0;
    }catch{next=15000;}
    finally{
      this.busy=false;
      if(this.again)next=0;
      this.again=false;
      if(!this.stopped&&isFinite(next)){
        this.timer=setTimeout(()=>void this.dispatch(),next);this.timer.unref();
      }
    }
  }
}
