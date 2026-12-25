import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomBytes,randomUUID as uuid} from 'node:crypto';
import {mkdtempSync,rmSync} from 'node:fs';
import {createServer} from 'node:http';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {AccountHub,createHostedApp} from '../service/hub.js';
import {PublicAuth,grokCallback} from '../service/public-auth.js';
import {publicGateway} from '../service/public-gateway.js';
import {reviewStore} from '../service/chatgpt/review.js';
import {workoutSchema} from '../service/schema.js';

async function setup(t:test.TestContext){
  const root=mkdtempSync(join(tmpdir(),'boji-grok-')),http=createServer();
  await new Promise<void>(r=>http.listen(0,'127.0.0.1',r));
  const base='http://127.0.0.1:'+(http.address() as {port:number}).port+'/boji';
  const auth=new PublicAuth(join(root,'gateway.sqlite'),base,base+'/mcp');
  const hub=new AccountHub(root,{agentLinkBase:base});
  const {accountID}=hub.createInvitedAccount('Boji test');
  reviewStore(hub.directory(accountID)).close();
  const app=createHostedApp(hub,{publicAuth:auth,mcpURL:auth.resource});
  const upstream=await app.listen({host:'127.0.0.1',port:0});
  http.on('request',publicGateway(auth,upstream));
  t.after(async()=>{
    http.closeAllConnections();http.close();await app.close();auth.close();
    rmSync(root,{recursive:true,force:true});
  });
  const store=hub.tenant(accountID).store;
  const owner=store.createClient('Boji iOS','owner'),other=store.createClient('Other','owner');
  const actor=store.createClient('Grok Bot','agent');
  const api=async(path:string,body?:object,who=owner,method=body?'POST':'GET')=>{
    const res=await app.inject({method:method as 'POST'|'GET'|'DELETE',url:'/v1/agent/'+path,payload:body,
      headers:{authorization:'Bearer '+accountID+'.'+who.token}});
    return {code:res.statusCode,body:res.json()};
  };
  const form=async(path:string,body:Record<string,string>)=>fetch(base+path,{method:'POST',
    headers:{'content-type':'application/x-www-form-urlencoded'},body:new URLSearchParams(body),redirect:'manual'});
  const client=await (await fetch(base+'/register',{method:'POST',headers:{'content-type':'application/json'},
    body:JSON.stringify({client_name:'Untrusted client name',redirect_uris:[grokCallback,'http://localhost:8787/callback'],
      token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token']})})).json() as {client_id:string};
  const invite=async()=> (await api('grok/invites',{allowProposalDecisions:true})).body.url as string;
  const authorize=async(resource:string,redirect_uri=grokCallback)=>{
    const verifier=randomBytes(32).toString('base64url');
    const q=new URLSearchParams({...{client_id:client.client_id},response_type:'code',code_challenge_method:'S256',
      code_challenge:createHash('sha256').update(verifier).digest('base64url'),resource,scope:'boji',state:'test',redirect_uri});
    const r=await fetch(base+'/authorize?'+q,{redirect:'manual'});
    const html=await r.text(),cookie=r.headers.get('set-cookie')?.split(';')[0]??'';
    const tx=/name="transaction" value="([^"]+)"/.exec(html)?.[1]??'';
    const code=/class="code">(\d+)</.exec(html)?.[1]??'';
    const wait=(c=cookie)=>fetch(base+'/consent/status?transaction='+tx,{headers:{cookie:c}});
    return {html,code,wait,verifier};
  };
  async function connect(provider?:"grok"|"dot"){
    const resource=provider?(await api('reply-invites',{provider})).body.url:await invite(),w=await authorize(resource);
    if(!provider)assert.match(w.code,/^\d{2}$/);
    const approval=(await api('approvals')).body.approvals.find((a:any)=>provider||a.code===w.code);
    if(!provider)assert.equal(approval.provider,'grok');
    assert.equal((await api('approvals/'+approval.id,{decision:'allow',confirmedCode:approval.code})).code,200);
    const ready=await (await w.wait()).json() as any;
    assert.equal(ready.status,'approved');
    const redirect=new URL(ready.redirect);assert.equal(redirect.origin+redirect.pathname,grokCallback);
    const body={client_id:client.client_id,grant_type:'authorization_code',code:redirect.searchParams.get('code')!,
      redirect_uri:grokCallback,code_verifier:w.verifier,resource};
    const res=await form('/token',body);
    assert.equal(res.status,200);const tokens=await res.json() as any;
    const rpc=async(method:string,params:object,token=tokens.access_token,protocol?:string)=>{
      const res=await fetch(resource,{method:'POST',headers:{...(protocol?{'mcp-protocol-version':protocol}:{}),authorization:'Bearer '+token,accept:'application/json, text/event-stream','content-type':'application/json'},
        body:JSON.stringify({jsonrpc:'2.0',id:uuid(),method,params})});
      return {status:res.status,...await res.json() as any};
    };
    const call=async(name:string,args:object={})=>(await rpc('tools/call',{name,arguments:args})).result;
    return {resource,tokens,rpc,call,body};
  }
  return {store,owner,other,actor,api,connect,form,invite,authorize,accountID,hub,app};
}
const trim=(w:any)=>({workoutID:w.workoutID,baseVersion:w.version,summary:'省略最后一个动作',requestID:uuid(),
  adjustment:{action:'trim',omit:[{exerciseID:w.exercises.at(-1).exerciseID,setIDs:w.exercises.at(-1).editableSetIDs}]}});
const decide=(r:any,decision='accept')=>({proposalID:r.structuredContent.proposalID,decision,proof:r._meta.proof});

test('Grok grant requires original device, explicit consent, pinned callback, separate claims and one-time invite',async t=>{
 const f=await setup(t);
 assert.equal((await f.api('grok/invites',{allowProposalDecisions:true},f.actor)).code,403);
 assert.equal((await f.api('grok/invites',{})).code,422);
 const url=await f.invite();
 assert.equal((await f.api('links')).body.invites[0].provider,'grok');
 const token=url.split('/').at(-2)!.slice(5);
 const intro=await (await fetch(url)).text();
 assert.match(intro,/boji_workout/);assert.doesNotMatch(intro,/get_agent_contract|mcp-remote/);
 assert.ok(!intro.includes(token));
 const challenge=await fetch(url,{headers:{accept:'application/json'}});
 assert.equal(challenge.status,401);
 const guide=(await challenge.json() as {guide:string}).guide;
 assert.equal(await (await fetch(guide)).text(),intro);
 assert.equal((await f.api('invites/claim',{token,clientName:'Grok Bot',origin:new URL(grokCallback).origin})).code,404);
 assert.equal((await f.authorize(url,'http://localhost:8787/callback')).code,'');
 assert.equal((await f.api('approvals')).body.approvals.length,0);
 const w=await f.authorize(url),other=await f.authorize(url);
 assert.notEqual(w.code,other.code);assert.doesNotMatch(w.html,/Untrusted client name/);
 assert.equal((await w.wait('')).status,400);
 const a=(await f.api('approvals')).body.approvals.find((x:any)=>x.code===w.code);
 assert.equal((await f.api('approvals/'+a.id,{decision:'allow',confirmedCode:a.code},f.other)).code,403);
 assert.equal((await f.api('approvals/'+a.id,{decision:'allow'})).code,403);
 assert.equal((await f.api('approvals/'+a.id,{decision:'allow',confirmedCode:other.code})).code,403);
 assert.equal((await f.api('approvals/'+a.id,{decision:'allow',confirmedCode:a.code})).code,200);
 assert.equal((await f.api('invites/status',{token,approvalID:a.id})).code,404);
 assert.equal((await (await other.wait()).json() as any).status,'denied');
 assert.equal((await (await w.wait()).json() as any).status,'approved');
 assert.equal((await w.wait()).status,400);
 assert.equal((await f.authorize(url)).code,'');
});

test('Grok OAuth → MCP → separate app click → exact version receipt, refresh, disconnect',async t=>{
 const f=await setup(t),c=await f.connect();
 assert.equal((await f.form('/token',c.body)).status,400);
 const tools=(await c.rpc('tools/list',{})).result.tools;
 assert.ok(!tools.some((x:any)=>/save_|archive|approve|list_records/.test(x.name)));
 assert.deepEqual(tools.find((x:any)=>x.name==='boji_decide')._meta.ui.visibility,['app']);
 const poll=tools.find((x:any)=>x.name==='boji_card_receipt');
 assert.deepEqual(poll._meta.ui.visibility,['app']);assert.equal(poll.annotations.readOnlyHint,true);
 const ui=tools.find((x:any)=>x.name==='boji_propose')._meta.ui.resourceUri;
 const html=(await c.rpc('resources/read',{uri:ui})).result.contents[0].text;
 assert.match(html,/采纳本次调整/);assert.doesNotMatch(html,/PRIVATE_FIXTURE_NOTE/);
 assert.equal(f.store.collaboration.recipient(f.store.listAgentLinks()[0].id).role,'agent');
 assert.equal((await f.api('links')).body.links[0].provider,'grok');
 const w=(await c.call('boji_workout')).structuredContent;
 assert.equal(w.workoutID,'review-live');assert.doesNotMatch(JSON.stringify(w),/PRIVATE_FIXTURE_NOTE|review-last/);
 const args=trim(w),p=await c.call('boji_propose',args);
 assert.equal(p.structuredContent.state,'pending');
 assert.equal(p.structuredContent.completed,2);assert.equal(f.store.getRecord(w.workoutID).version,w.version);
 assert.ok(!JSON.stringify([p.content,p.structuredContent]).includes(p._meta.proof));
 const retry=await c.call('boji_propose',args);
 assert.equal(p.structuredContent.proposalID,retry.structuredContent.proposalID);
 assert.equal((await c.call('boji_decide',decide(p))).isError,true);
 const other=await f.connect();
 assert.equal((await other.call('boji_decide',decide(retry))).isError,true);
 const old=workoutSchema.parse(f.store.getRecord(w.workoutID).data);
 const result=await c.call('boji_decide',decide(retry));
 assert.equal(result.structuredContent.state,'accepted');
 assert.ok((await c.call('boji_decide',decide(retry))).isError);
 const updated=f.store.getRecord(w.workoutID);
 assert.equal(updated.version,w.version+1);
 assert.deepEqual(workoutSchema.parse(updated.data).exercises,old.exercises.slice(0,2));
 const id={proposalID:p.structuredContent.proposalID};
 f.store.registerPhone(f.other);
 f.store.acknowledgePhone([{recordID:updated.id,version:updated.version}],f.other);
 assert.notEqual((await c.call('boji_card_receipt',id)).structuredContent.delivery,'phone_saved');
 f.store.registerPhone(f.owner);
 assert.equal((await c.call('boji_proposal_status',id)).structuredContent.delivery,'awaiting_receipt');
 f.store.acknowledgePhone([{recordID:updated.id,version:updated.version}],f.owner);
 assert.equal((await c.call('boji_proposal_status',id)).structuredContent.delivery,'phone_saved');
 const refreshed=await f.form('/token',{client_id:c.body.client_id,grant_type:'refresh_token',refresh_token:c.tokens.refresh_token,resource:c.resource});
 assert.equal(refreshed.status,200);
 const fresh=(await refreshed.json() as any).access_token;
 assert.equal((await c.rpc('tools/list',{},fresh)).status,200);
 const unified=f.store.collaboration.list(f.owner,{status:'all'}).requests;
 assert.equal(unified.length,1);
 assert.equal(unified[0].status,'completed');
 assert.equal(f.store.listWorkoutProposals(f.owner,{status:'all'}).length,0);
 const link=unified[0].assignedActorID;
 await f.api('links/'+link,undefined,f.owner,'DELETE');
 assert.equal((await c.rpc('tools/list',{},fresh)).status,401);
});

test('Grok time budget is recomputed, a declined change leaves all records alone',async t=>{
 const f=await setup(t),c=await f.connect();
 const budget={leaveAt:new Date(Date.now()+20*60000).toISOString(),setSeconds:90,restSeconds:180,switchSeconds:240};
 const w=(await c.call('boji_workout',{budget})).structuredContent;
 assert.ok(w.budget.candidates.length>0);
 const original=f.store.getRecord(w.workoutID);
 const candidate=w.budget.candidates[0];
 const p=await c.call('boji_propose',{...trim(w),adjustment:candidate.adjustment,budget});
 assert.equal(p.structuredContent.after,candidate.remainingSets);
 assert.equal((await c.call('boji_decide',decide(p,'reject'))).structuredContent.state,'rejected');
 assert.ok((await c.call('boji_decide',decide(p))).isError);
 assert.deepEqual(f.store.getRecord(w.workoutID),original);
 const expired={...budget,leaveAt:new Date(Date.now()-5000).toISOString()};
 assert.ok((await c.call('boji_propose',{...trim(w),adjustment:candidate.adjustment,budget:expired})).isError);
});

test('Grok weight and swap protect actuals, then sign-out invalidates the next card',async t=>{
 const f=await setup(t),c=await f.connect();
 let w=(await c.call('boji_workout')).structuredContent;
 const actual=workoutSchema.parse(f.store.getRecord(w.workoutID).data).exercises[0].sets.slice(0,2);
 const exerciseID=w.exercises[0].exerciseID;
 const weight=await c.call('boji_propose',{...trim(w),summary:'调整目标',adjustment:{action:'weight',exerciseID,weightKg:35}});
 assert.equal(weight.structuredContent.rows[0].newKg,35);
 assert.equal((await c.call('boji_decide',decide(weight))).structuredContent.state,'accepted');
 const updated=workoutSchema.parse(f.store.getRecord(w.workoutID).data).exercises[0];
 assert.deepEqual(updated.sets.slice(0,2),actual);
 assert.ok(updated.sets.slice(2).every(s=>s.useTargetValues));
 w=(await c.call('boji_workout')).structuredContent;
 const catalogID=w.exercises[0].alternatives[0].catalogID;
 const swap=await c.call('boji_propose',{...trim(w),summary:'替换后续动作',adjustment:{action:'swap',exerciseID,catalogID}});
 assert.equal((await c.call('boji_decide',decide(swap))).structuredContent.state,'accepted');
 const changed=workoutSchema.parse(f.store.getRecord(w.workoutID).data);
 assert.deepEqual(changed.exercises[0].sets,actual);
 assert.equal(changed.exercises[1].catalogID,catalogID);
 w=(await c.call('boji_workout')).structuredContent;
 const p=await c.call('boji_propose',trim(w));
 f.store.revokeClient(f.owner.id,f.other);
 assert.ok((await c.call('boji_decide',decide(p))).isError);
 assert.ok((await c.call('boji_workout')).isError);
 assert.deepEqual(workoutSchema.parse(f.store.getRecord(w.workoutID).data),changed);
});

test('Grok only opens the current workout or the next plan and rechecks that scope on acceptance',async t=>{
 const f=await setup(t),c=await f.connect();
 const current=f.store.getRecord('review-live'),data=workoutSchema.parse(current.data);
 const planned={...data,startedAt:undefined,status:'planned',exercises:data.exercises.slice(1)};
 f.store.saveRecord({kind:'workout',id:'next',data:planned,requestID:uuid(),expectedVersion:0},{actor:f.owner});
 assert.equal((await c.call('boji_workout')).structuredContent.workoutID,current.id);
 f.store.saveRecord({kind:'workout',id:current.id,data:{...data,status:'completed',endedAt:new Date().toISOString()},requestID:uuid(),expectedVersion:current.version},{actor:f.owner});
 const next=(await c.call('boji_workout')).structuredContent;
 assert.equal(next.workoutID,'next');
 const p=await c.call('boji_propose',trim(next));
 assert.equal(p.structuredContent.state,'pending');
 f.store.saveRecord({kind:'workout',id:'another',data,requestID:uuid(),expectedVersion:0},{actor:f.owner});
 assert.ok((await c.call('boji_decide',decide(p))).isError);
 assert.equal(f.store.getRecord('next').version,next.version);
 assert.equal((await c.call('boji_workout')).structuredContent.workoutID,'another');
});

test('Grok protects completed sets and rejects stale, expired and superseded decisions',async t=>{
 const f=await setup(t),c=await f.connect();
 const w=(await c.call('boji_workout')).structuredContent;
 const bad=trim(w);bad.adjustment.omit=[{exerciseID:'ex-0',setIDs:['s-0-0']}];
 assert.ok((await c.call('boji_propose',bad)).isError);
 assert.equal(f.store.listWorkoutProposals(f.owner,{}).length,0);
 const p=await c.call('boji_propose',trim(w));
 f.store.db.exec('UPDATE grok_proposals SET expires=0');
 assert.ok((await c.call('boji_decide',decide(p))).isError);
 const ticket=await c.call('boji_show_proposal',{proposalID:p.structuredContent.proposalID});
 const newer=await c.call('boji_propose',trim(w));
 assert.ok((await c.call('boji_decide',decide(ticket))).isError);
 f.store.setSetting('agentPaused','true');assert.ok((await c.call('boji_decide',decide(newer))).isError);
 f.store.setSetting('agentPaused','false');
 const r=f.store.getRecord(w.workoutID),data=workoutSchema.parse(r.data);
 data.exercises[0].sets[2].completed=true;
 f.store.saveRecord({id:r.id,kind:'workout',expectedVersion:r.version,requestID:uuid(),data},{actor:f.owner});
 assert.ok((await c.call('boji_decide',decide(newer))).isError);
 assert.deepEqual(f.store.getRecord(r.id).data,data);
 const rejection=await c.call('boji_decide',decide(newer,'reject'));
 assert.ok(rejection.isError);
 assert.equal((await c.call('boji_proposal_status',{proposalID:newer.structuredContent.proposalID})).structuredContent.state,'superseded');
 assert.equal(f.store.db.prepare("SELECT count(*) n FROM collaboration_requests WHERE status='queued'").get()?.n,0);
});

for(const provider of ['grok','dot'] as const)test(provider+' assigned App question → pickup → reply → owner acceptance',async t=>{
  const f=await setup(t),c=await f.connect(provider);
  const tools=(await c.rpc('tools/list',{})).result.tools;
  assert.deepEqual(tools.map((tool:any)=>tool.name),['boji_pickup','boji_reply']);
  if(provider==='dot')assert.equal((await c.rpc('events/list',{})).result.events[0].name,'boji.request.queued');
  const assignedActorID=f.store.listAgentLinks()[0].id,workoutID='review-live';
  const original=f.store.getRecord(workoutID);
  const data=workoutSchema.parse(original.data);
  data.planID='private-program';data.planDayID='pull';data.planVersion=1;
  f.store.saveRecord({id:workoutID,kind:'workout',requestID:uuid(),expectedVersion:original.version,data},{actor:f.owner});
  const request=f.store.collaboration.create({assignedActorID,prompt:'剩下的组稍微轻一些',mode:'proposal',source:'exercise',
    context:{workoutID,exerciseID:'ex-0'},requestID:uuid()},f.owner);
  const pickup=await c.call('boji_pickup',{requestID:request.id,revision:1});
  assert.ok(pickup.structuredContent,JSON.stringify(pickup.content));
  assert.doesNotMatch(JSON.stringify(pickup.structuredContent),/private-program/);
  const {taskID,baseVersion,exerciseID}=pickup.structuredContent;
  assert.ok(taskID);
  assert.equal((await c.call('boji_pickup')).structuredContent.taskID,taskID);
  const params={taskID,baseVersion,summary:'下一组 32 公斤',adjustment:{action:'weight',exerciseID,weightKg:32}};
  assert.ok((await c.call('boji_reply',{...params,baseVersion:baseVersion+1})).isError);
  const res=await c.call('boji_reply',params);
  assert.ok(res.structuredContent,JSON.stringify(res.content));
  assert.equal(res.structuredContent.state,'awaiting_approval');
  assert.deepEqual((await c.call('boji_reply',params)).structuredContent,res.structuredContent);
  assert.equal(f.store.getRecord(workoutID).version,baseVersion);
  const response=await f.app.inject({method:'POST',url:'/v1/workout-proposals/'+res.structuredContent.proposalID+'/resolve',
    headers:{authorization:'Bearer '+f.accountID+'.'+f.owner.token},payload:{decision:'accept',expectedVersion:baseVersion,requestID:uuid()}});
  assert.equal(response.statusCode,200,response.body.slice(0,110));
  assert.equal(f.store.getRecord(workoutID).version,baseVersion+1);
  assert.equal(workoutSchema.parse(f.store.getRecord(workoutID).data).planID,'private-program');
  assert.equal(f.store.collaboration.detail(request.id,f.owner).status,'completed');
});

test('Dot subscription verifies the challenge, dispatches only assigned identifiers and stops after unsubscribe',async t=>{
 const f=await setup(t),c=await f.connect('dot');
 const init=await c.rpc('initialize',{protocolVersion:'2025-06-18',capabilities:{},clientInfo:{name:'Dot',version:'1'}});
 assert.ok(init.result.capabilities.events);
 const discovery=await c.rpc('server/discover',{})
 const version=discovery.result.supportedVersions[0];
 const list=await c.rpc('tools/list',{},undefined,version);
 assert.equal(list.status,200,JSON.stringify(list.error));
 assert.deepEqual(list.result.tools.map((tool:any)=>tool.name),['boji_pickup','boji_reply']);
 const empty=await c.rpc('tools/call',{name:'boji_pickup',arguments:{}},undefined,version);
 assert.equal(empty.result.structuredContent.state,'empty');
 const {DotEvents}=await import('../service/dot-events.js');
 const dir=mkdtempSync(join(tmpdir(),'boji-dot-'));
 const store=reviewStore(dir);
 const actor=store.createClient('Dot','agent',{via:'invite',approval:'approved',kinds:['workout']});
 const actorID=actor.id;
 store.db.prepare("INSERT INTO reply_invites VALUES('isolated','dot',?)").run(actorID);
 const sent:any[]=[];
 const dot=new DotEvents(store,async(delivery,verify)=>{
   const data=JSON.parse(delivery.body);
   if(verify)return {status:200,body:JSON.stringify({challenge:data.challenge})};
   sent.push(data);return {status:202};
 });
 try{
   const delivery={url:'https://events.openai.com/test',mode:'webhook',secret:'whsec_'+randomBytes(32).toString('base64')};
   const msg={method:'events/subscribe',id:1,params:{name:'boji.request.queued',delivery}};
   const a=store.authenticate(actor.token);
   assert.ok('error' in await dot.rpc(a,{...msg,params:{...msg.params,delivery:{...delivery,url:'https://openai.com.invalid/'}}}));
   const sub=await dot.rpc(a,msg) as any;
   assert.ok(sub.result?.id);
   const q=store.collaboration.create({assignedActorID:actorID,prompt:'test',mode:'proposal',context:{workoutID:'review-live'},requestID:uuid()},f.owner);
   await new Promise(r=>setTimeout(r,40));
   assert.deepEqual(sent.map(e=>e.data),[{requestID:q.id,revision:1}]);
   await dot.rpc(a,{method:'events/unsubscribe',params:{id:sub.result.id}});
   assert.equal(store.db.prepare('SELECT COUNT(*) n FROM dot_subscriptions').get()?.n,0);
 }finally{dot.stop();store.close();rmSync(dir,{recursive:true,force:true});}
});

test('Dot and Grok cannot pick up or finish each other’s App tasks, reopen a cancellation, or save advice as a change',async t=>{
 const f=await setup(t),g=await f.connect('grok'),assignedActorID=f.store.listAgentLinks()[0].id,d=await f.connect('dot');
 const workoutID='review-live',v=f.store.getRecord(workoutID).version;
 const ask=()=>f.store.collaboration.create({assignedActorID,requestID:uuid(),mode:'advice',prompt:'请给一点建议',context:{workoutID}},f.owner);
 const r=ask();
 assert.ok((await d.call('boji_pickup',{requestID:r.id})).isError);
 assert.equal((await d.call('boji_pickup')).structuredContent.state,'empty');
 const {taskID,baseVersion}=(await g.call('boji_pickup')).structuredContent;
 const reply={taskID,baseVersion,summary:'保持节奏'};
 assert.ok((await d.call('boji_reply',reply)).isError);
 assert.ok((await g.call('boji_reply',{...reply,adjustment:{action:'weight',exerciseID:'ex-0',weightKg:20}})).isError);
 f.store.collaboration.change(r.id,'cancel',{requestID:uuid(),expectedRevision:f.store.collaboration.detail(r.id,f.owner).revision},f.owner);
 assert.ok((await g.call('boji_reply',reply)).isError);
 ask();
 const next=(await g.call('boji_pickup')).structuredContent;
 assert.equal((await g.call('boji_reply',{...reply,taskID:next.taskID})).structuredContent.state,'completed');
 assert.equal(f.store.getRecord(workoutID).version,v);
});

test('Grokbot 单贴 · 新 OAuth、配对电脑、定向通知、MCP 回执和首个训练问题',async t=>{
  // Replace only outbound delivery. Real local gateway, OAuth and MCP tools.
  const {AgentHooks}=await import('../service/agent-feed.js');
  const {computerScope}=await import('../service/computer-contract.js');
  const deliveries:{requestID:string;revision:number;deliveryID:string}[]=[];
  t.mock.method(AgentHooks.prototype as unknown as {deliver:Function},'deliver',async (_hook:unknown,body:typeof deliveries[number])=>{
    deliveries.push(body);return {status:200,error:null,ok:true};
  });
  const f=await setup(t),client=await f.connect('grok');
  const actorID=f.store.listAgentLinks()[0].id;
  const phone=f.accountID+'.'+f.owner.token;
  async function api(path:string,body?:object,token=phone){
    const r=await f.app.inject({method:body?'POST':'GET',url:'/v1/'+path,
      headers:token?{authorization:'Bearer '+token}:{},payload:body});
    assert.equal(r.statusCode,200);return r.json();
  }
  const providers=['codex'];
  const {code,check,deviceKey}=await api('computers/start',{name:'Home',providers},'');
  await api('computers/approve',{code,check,providers,scope:computerScope});
  const [device]=(await api('computers/poll',{code,deviceKey},'')).devices;
  const path='computers/grok-handoff';
  const {id}=await api('collaboration/checks/grok-handoff',{computerID:device.id,actorID});
  const mac=()=>api(path,undefined,device.token);
  assert.equal((await mac()).id,id);
  const original=f.store.getRecord('review-live');
  const wait=async(index:number)=>{
    for(let n=0;n<100&&!deliveries[index];n++)await new Promise(r=>setTimeout(r,10));
    assert.ok(deliveries[index]);return deliveries[index];
  };
  const start=performance.now();
  await api(path,{id,url:'https://api2.cursor.sh/mock',authorization:'Authorization: Bearer mock-only-token'},device.token);
  const bound=async()=>(await api('collaboration/capabilities')).recipients.find((r:any)=>r.id===actorID).hookID;
  const event=await wait(0);
  assert.equal(await bound(),null);
  assert.equal((await mac()).state,'dispatched');
  const read=async(e:typeof event)=>(await client.call('boji_pickup',{requestID:e.requestID,revision:e.revision})).structuredContent;
  const ping=await read(event);
  assert.deepEqual(Object.keys(ping).sort(),['baseVersion','question','state','taskID']);
  assert.equal((await mac()).state,'claimed');
  const reply=await client.call('boji_reply',{taskID:ping.taskID,baseVersion:ping.baseVersion,summary:'PONG '+event.deliveryID});
  assert.equal(reply.structuredContent.state,'completed');
  assert.equal((await mac()).state,'verified');
  assert.ok(await bound());
  t.diagnostic('local mock only, paste to verified '+Math.round(performance.now()-start)+' ms');
  const request=await api('collaboration/requests',{assignedActorID:actorID,prompt:'还剩 20 分钟',mode:'advice',
    source:'exercise',context:{workoutID:'review-live',exerciseID:'ex-0'},requestID:uuid()});
  const next=await wait(1);
  assert.equal(next.requestID,request.id);
  const task=await read(next);
  assert.equal(task.workoutID,'review-live');
  const answer=await client.call('boji_reply',{taskID:task.taskID,baseVersion:task.baseVersion,summary:'测试建议'});
  assert.equal(answer.structuredContent.state,'completed');
  const result=await api('collaboration/requests/'+request.id);
  assert.equal(result.messages.at(-1).body,'测试建议');
  assert.equal(result.messages.at(-1).author,actorID);
  assert.deepEqual(f.store.getRecord('review-live'),original);
  assert.equal(deliveries.length,2);
});
