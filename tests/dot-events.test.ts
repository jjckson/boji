import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {randomBytes,randomUUID,createHmac} from 'node:crypto';
import {setTimeout as delay} from 'node:timers/promises';
import {DotEvents} from '../service/dot-events.js';
import {reviewStore} from '../service/chatgpt/review.js';
import type {WebhookDelivery} from '../service/agent-feed.js';

const key=()=> 'whsec_'+randomBytes(32).toString('base64');
const url='https://events.openai.com/synthetic';
const args=(dest=url)=>({name:'boji.request.queued',arguments:{},delivery:{mode:'webhook',url:dest}});
function setup(t:test.TestContext){
  const dir=mkdtempSync(join(tmpdir(),'boji-dot-stop-')),store=reviewStore(dir);
  const client=(name:string)=>{
    const c=store.createClient(name,'agent',{via:'invite',approval:'approved',kinds:['workout']});
    store.db.prepare("INSERT INTO reply_invites VALUES(?,'dot',?)").run(randomUUID(),c.id);
    return store.authenticate(c.token);
  };
  const a=client('Dot'),b=client('Other Dot'),owner=store.createClient('iOS','owner');
  const sent:WebhookDelivery[]=[];
  let recheck:()=>Promise<void>=async()=>{};
  const dot=new DotEvents(store,async(packet,verify)=>{
    if(verify){await recheck();return {status:200,body:packet.body};}
    sent.push(packet);return {status:200};
  });
  const call=async(method:string,params:unknown,actor=a)=>dot.rpc(actor,{id:1,method:'events/'+method,params}) as Promise<any>;
  const start=(secret=key(),dest=url,ttlMs?:number)=>call('subscribe',{...args(dest),delivery:{...args(dest).delivery,secret},ttlMs});
  const ask=()=>store.collaboration.create({requestID:randomUUID(),assignedActorID:a.id,mode:'proposal',
    source:'workout_editor',prompt:'太重了',context:{workoutID:'review-live'}},owner);
  const active=()=>store.db.prepare('SELECT id FROM dot_subscriptions WHERE actor_id=? AND expires>?').get(a.id,Date.now())?.id??null;
  t.after(()=>{dot.stop();store.close();rmSync(dir,{recursive:true,force:true});});
  return {start,ask,call,a,b,active,store,sent,check:(fn:()=>Promise<void>)=>{recheck=fn;}};
}
test('Dot URL unsubscribe is isolated, idempotent and permits a new callback without another login',async t=>{
  const f=setup(t),id=(await f.start()).result.id;
  await f.call('unsubscribe',args(),f.b);
  await f.call('unsubscribe',args(url+'2'));
  assert.ok((await f.call('unsubscribe',{...args(),arguments:{workout:'other'}})).error);
  assert.equal(f.active(),id);
  assert.ok((await f.start(key(),url+'2')).error);
  for(let i=0;i<2;i++)assert.deepEqual((await f.call('unsubscribe',args())).result,{});
  assert.equal(f.active(),null);
  const replacement=await f.start(key(),url+'2');
  assert.ok(replacement.result.id!==id);
  await f.call('unsubscribe',args());
  assert.equal(f.active(),replacement.result.id);
});
test('Dot renews the same subscription, rotates signatures, delivers consecutive questions once and respects expiry',async t=>{
  const f=setup(t),first=key(),second=key();
  const t0=Date.now(),s=await f.start(first,url,60000);
  assert.ok(Date.parse(s.result.refreshBefore)>=t0+60000&&Date.parse(s.result.refreshBefore)<=Date.now()+60000);
  const next=await f.start(second,url,180000);
  assert.equal(next.result.id,s.result.id);
  assert.ok(Date.parse(next.result.refreshBefore)>Date.parse(s.result.refreshBefore));
  const ids=[f.ask().id,f.ask().id];
  for(let i=0;i<50&&f.sent.length<2;i++)await delay(10);
  assert.deepEqual(f.sent.map(d=>JSON.parse(d.body).data.requestID),ids);
  for(const {headers:h,body} of f.sent){
    const signed=[second,first].map(k=>'v1,'+createHmac('sha256',Buffer.from(k.slice(6),'base64'))
      .update(h['webhook-id']+'.'+h['webhook-timestamp']+'.'+body).digest('base64'));
    assert.equal(h['webhook-signature'],signed.join(' '));
  }
  f.store.db.prepare('UPDATE dot_subscriptions SET expires=? WHERE actor_id=?').run(Date.now()-100,f.a.id);
  assert.equal(f.active(),null);
  f.ask();await delay(50);assert.equal(f.sent.length,2);
});
test('Dot cannot restore a subscription cancelled during verification',async t=>{
  const f=setup(t);
  f.check(async()=>{await f.call('unsubscribe',args());});
  assert.ok((await f.start()).error);
  assert.equal(f.active(),null);
});
