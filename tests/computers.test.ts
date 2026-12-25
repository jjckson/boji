import { AgentHooks } from '../service/agent-feed.js';
import { test,type TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID as uid } from 'node:crypto';
import { mkdtempSync,rmSync,writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { setTimeout as sleep } from 'node:timers/promises';
import { AccountHub,createHostedApp } from '../service/hub.js';
import { computerScope,type ComputerProvider,type ComputerDevice } from '../service/computer-contract.js';
import { listenComputer,pairComputer } from '../worker/computer.js';
import { agentState,runAgent } from '../worker/computer-agent.js';

const c='/v1/computers/',inbox='/v1/collaboration/requests';
const providers:ComputerProvider[]=['codex','antigravity','claude'];
const weight={action:'weight',summary:'降低余下空白组的目标',weightKg:55,exerciseID:'lat'};
const advice={action:'advice',summary:'已给出建议',weightKg:0,exerciseID:''};
function training(){
  return {title:'合成训练',status:'in_progress',occurredAt:new Date().toISOString(),notes:'hidden note',
    exercises:['lat','row','curl'].map((id,i)=>({
      id,name:id,kind:'strength',targets:{reps:10,weightKg:60},
      sets:Array.from({length:4},(_,j)=>({id:'s'+j,...(i===0&&j===0?{completed:true,reps:10,weightKg:60,notes:'hidden note'}:{completed:false})}))
    }))};
}
async function fixture(t:TestContext){
  let now=Date.now();
  const root=mkdtempSync(join(tmpdir(),'boji-computers-'));
  const hub=new AccountHub(root,{clock:()=>now});
  const app=createHostedApp(hub,{verifier:{async verify(token){return {sub:token,emailVerified:true};}}});
  t.after(async()=>{app.server.closeAllConnections();await app.close();rmSync(root,{recursive:true,force:true});});
  let phone='';
  async function api(url:string,payload?:object,token=phone,status=200){
    const r=await app.inject({method:payload?'POST':'GET',url,payload,headers:token?{authorization:'Bearer '+token}:{}});
    assert.equal(r.statusCode,status,url+' '+r.statusCode+' '+(r.statusCode>=400?r.body:''));
    return r.json();
  }
  const login=async()=>api('/v1/accounts/apple',{identityToken:uid()},'');
  const owner=await login();phone=owner.token;
  const other=(await login()).token;
  const start=()=>api(c+'start',{name:'Home',providers},'');
  const approve=(invite:any,who=phone,selected=providers,status=200)=>api(c+'approve',
    {code:invite.code,check:invite.check,providers:selected,scope:computerScope},who,status);
  const poll=(invite:any,status=200)=>api(c+'poll',{code:invite.code,deviceKey:invite.deviceKey},'',status);
  const pair=async()=>{
    const s=await start();await approve(s);
    return (await poll(s)).devices as ComputerDevice[];
  };
  const ready=(w:ComputerDevice)=>api(c+'heartbeat',{state:'ready'},w.token);
  const save=(data:object,expectedVersion=0)=>api('/v1/records',{id:'w',requestID:uid(),data,expectedVersion,kind:'workout'});
  await save(training());
  const question=(w:ComputerDevice,mode='proposal')=>({requestID:uid(),assignedActorID:w.id,source:'workout_editor',
    mode,context:{workoutID:'w',recordVersion:1,exerciseID:'lat',setID:'s1'},prompt:'帮我降低重量'});
  const claim=async(w:ComputerDevice)=>(await api(c+'claim',{},w.token)).job;
  const finish=(job:any,answer=weight)=>({taskID:job.taskID,leaseToken:job.leaseToken,requestID:uid(),baseVersion:1,answer});
  return {api,phone,other,start,approve,poll,pair,ready,save,question,claim,finish,app,root,
    store:hub.tenant(owner.accountID).store,advance:()=>{now+=301000;}};
}

test('扫码只传公开编号，需同一账号确认、原电脑兑换，支持按 Agent 授权和安全重试',async t=>{
  const {api,start,approve,poll,advance,other}=await fixture(t);
  const s=await start();
  assert.equal(s.url,'boji://computer?code='+s.code);
  assert.equal((await poll(s)).status,'pending');
  await api(c+'preview',{code:s.code},'',401);
  const preview=await api(c+'preview',{code:s.code});
  assert.equal((await poll(s)).scanned,true);
  assert.deepEqual(preview.providers,providers);assert.equal(preview.deviceKey,undefined);
  await approve({...s,check:'000000'},undefined,providers,410);
  await approve(s,undefined,['codex']);await approve(s,undefined,['codex']);
  await approve(s,other,['codex'],410);
  await poll({...s,deviceKey:'x'.repeat(43)},410);
  const res=await poll(s);assert.deepEqual(await poll(s),res);assert.equal(res.devices.length,1);
  assert.equal((await api('/v1/collaboration/capabilities')).recipients[0].computerProvider,'codex');
  assert.equal((await api('/v1/collaboration/capabilities',undefined,other)).recipients.length,0);
  const status=()=>api(c+'status',{code:s.code});
  await api(c+'status',{code:s.code},other,410);
  assert.deepEqual(await status(),{devices:[{provider:'codex',online:false,ready:false}]});
  await api(c+'heartbeat',{state:'signed_out'},res.devices[0].token);
  assert.deepEqual(await status(),{devices:[{provider:'codex',online:true,ready:false}]});
  await api(c+'heartbeat',{state:'ready'},res.devices[0].token);
  assert.deepEqual(await status(),{devices:[{provider:'codex',online:true,ready:true}]});
  const unused=await start();advance();await poll(s,410);await approve(unused,undefined,providers,410);
});

test('新设备不读全库、不接通用任务或他人问题、不可修改或代为采纳，撤权立即生效',async t=>{
  const {api,pair,ready,claim,finish,question}=await fixture(t);
  const [w,other]=await pair();await ready(w);await ready(other);
  for(const path of ['/v1/records/w','/v1/records','/v1/sync','/v1/status','/v1/updates'])
    await api(path,undefined,w.token,401);
  for(const path of ['/mcp','/v1/worker/claim','/v1/pairing','/v1/workout-proposals/x/resolve'])
    await api(path,{},w.token,401);
  await api('/v1/tasks',{requestID:uid(),contextIDs:['w'],prompt:'普通任务'});
  assert.equal(await claim(w),null);
  await api(inbox,{...question(w),context:{workoutID:'w',recordIDs:['other']}},undefined,403);
  const row=await api(inbox,question(w));
  assert.equal(await claim(other),null);
  const jobs=(await Promise.all([claim(w),claim(w),claim(w)])).filter(Boolean);
  assert.equal(jobs.length,1);
  const job=jobs[0];assert.equal(job.provider,'codex');assert.ok(!JSON.stringify(job).includes('hidden note'));
  await api(c+'finish',finish(job),other.token,409);
  await api('/v1/clients/'+w.id+'/revoke',{});
  await api(c+'finish',finish(job),w.token,401);
  assert.equal((await api(inbox+'/'+row.id)).status,'cancelled');
  assert.ok(!(await api('/v1/status')).workers.some((r:any)=>r.id===w.id));
  assert.equal((await api('/v1/records/w')).version,1);
});

for(const provider of providers)test(provider+' 只回传候选，原子交回、重复投递、用户确认和版本保护',async t=>{
  const {api,pair,ready,claim,finish,question}=await fixture(t);
  const w=(await pair()).find(x=>x.provider===provider)!;
  const q=question(w),input={...q,context:{...q.context,timeBudget:{leaveAt:new Date(Date.now()+1200000).toISOString()}}};
  const row=await api(inbox,input);assert.equal((await api(inbox,input)).id,row.id);
  assert.equal(await claim(w),null);await ready(w);
  const job=await claim(w);assert.equal(job.provider,provider);
  await api(c+'lease',{taskID:job.taskID,leaseToken:job.leaseToken},w.token);
  await api(c+'finish',finish(job),w.token,409);
  const a=finish(job,{...advice,action:job.snapshot.budget.candidates[0].strategy});
  const result=await api(c+'finish',a,w.token);assert.deepEqual(await api(c+'finish',a,w.token),result);
  assert.equal(result.status,'awaiting_approval');
  assert.equal((await api(inbox+'/'+row.id)).proposal.id,result.proposalID);
  assert.equal((await api('/v1/records/w')).version,1);
  const decision={decision:'accept',requestID:uid(),expectedVersion:1};
  const path='/v1/workout-proposals/'+result.proposalID+'/resolve';
  const applied=await api(path,decision);await api(path,decision);
  assert.equal(applied.record.version,2);
  assert.deepEqual(applied.record.data.exercises[0].sets[0],training().exercises[0].sets[0]);
  assert.equal((await api('/v1/records/w')).version,2);
});

test('只建议、训练进度变化、过期租约、结束后迟到回复均不能写入',async t=>{
  const {api,pair,ready,claim,finish,question,store,save}=await fixture(t);
  const [w]=await pair();await ready(w);
  await api(inbox,question(w,'advice'));const job=await claim(w);
  await api(c+'finish',finish(job),w.token,403);
  assert.equal((await api(c+'finish',finish(job,advice),w.token)).status,'completed');
  await api(inbox,question(w));const old=await claim(w);
  const changed=training();changed.exercises[0].sets[1].completed=true;
  await save(changed,1);await api(c+'finish',finish(old),w.token,409);
  store.db.prepare('UPDATE tasks SET lease_expires=0 WHERE id=?').run(old.taskID);
  await api(c+'finish',{...finish(old),baseVersion:2},w.token,409);
  assert.equal(await claim(w),null);
  const row=await api(inbox,question(w,'advice'));const late=await claim(w);
  await save({...changed,status:'completed'},2);
  assert.equal((await api(inbox+'/'+row.id)).status,'expired');
  await api(c+'finish',{...finish(late),baseVersion:2},w.token,409);
  assert.equal((await api('/v1/records/w')).version,3);
});

test('手写时限沿用发送时间，不扩大建议权限，断线重试后旧轮次不能回传',async t=>{
  const {api,pair,ready,claim,finish,question,store}=await fixture(t);
  const [w]=await pair();await ready(w);
  const q=question(w),sentAt=new Date(Date.now()-120000).toISOString();
  const r=await api(inbox,{...q,prompt:'只剩20分钟，帮我调整',context:{...q.context,sentAt}});
  const job=await claim(w);
  assert.equal(Date.parse(job.snapshot.budget.leaveAt),Date.parse(sentAt)+1200000);
  assert.ok(job.snapshot.budget.candidates.length>0);
  store.db.prepare('UPDATE tasks SET lease_expires=0 WHERE id=?').run(job.taskID);
  const path=inbox+'/'+r.id,failed=await api(path);
  assert.equal(failed.status,'failed');
  const retry={requestID:uid(),expectedRevision:failed.revision};
  await api(path+'/retry',retry);await api(path+'/retry',retry);
  const current=await claim(w);assert.notEqual(current.taskID,job.taskID);
  assert.equal(current.snapshot.question,'只剩20分钟，帮我调整');
  await api(c+'finish',finish(job,advice),w.token,409);
  await api(c+'finish',finish(current,advice),w.token);
  assert.equal(await claim(w),null);
  await api(inbox,{...question(w,'advice'),prompt:'只剩 20 分钟，帮我调整'});
  const read=await claim(w);
  assert.equal(read.snapshot.mode,'advice');
  await api(c+'finish',finish(read),w.token,403);
});

test('追问只传当前轮讨论，转交到另一 Agent 后不带走原对话',async t=>{
  const {api,pair,ready,claim,finish,question}=await fixture(t);
  const [w,other]=await pair();await ready(w);await ready(other);
  const r=await api(inbox,{...question(w),prompt:'只告诉第一台电脑'});
  const path=inbox+'/'+r.id;
  const first=await claim(w);
  await api(c+'finish',finish(first,{...advice,action:'clarify',summary:'换哪一组？'}),w.token);
  const next=await api(path);
  assert.equal(next.status,'needs_input');
  await api(path+'/messages',{requestID:uid(),expectedRevision:next.revision,prompt:'后两组'});
  const follow=await claim(w);
  assert.deepEqual(follow.snapshot.discussion.map((m:any)=>m.text),['只告诉第一台电脑','换哪一组？','后两组']);
  await api(path+'/transfer',{requestID:uid(),expectedRevision:(await api(path)).revision,prompt:'帮我看看',assignedActorID:other.id});
  await api(c+'finish',finish(follow),w.token,409);
  const after=await claim(other);
  assert.equal(after.snapshot.question,'帮我看看');
  assert.ok(!JSON.stringify(after).includes('第一台电脑'));
});

test('电脑登录失效不接手，恢复后跳过失效的动作，继续接下一条',async t=>{
  const {api,pair,ready,claim,question,save}=await fixture(t);
  const [w]=await pair();
  const r=await api(inbox,question(w));
  await api(c+'heartbeat',{state:'signed_out'},w.token);
  assert.equal(await claim(w),null);
  const changed=training();changed.exercises.shift();await save(changed,1);
  await ready(w);
  assert.equal(await claim(w),null);
  assert.equal((await api(inbox+'/'+r.id)).status,'expired');
  await api(inbox,{...question(w),context:{workoutID:'w',exerciseID:'row',recordVersion:2}});
  assert.equal((await claim(w)).snapshot.exerciseID,'row');
});
test('回环扫码与实际 SSE 接手，三个 CLI 的标准输入和输出均通过独立进程模拟',async t=>{
  const {app,api,approve,question,root}=await fixture(t);
  const url=await app.listen({host:'127.0.0.1',port:0});
  const stop=new AbortController();
  const config=await pairComputer(url,'mac',providers,stop.signal,async invite=>{
    const code=new URL(invite.url).searchParams.get('code');
    await approve({...invite,code});
  });
  const cli=join(root,'fake-cli');
  writeFileSync(cli,`#!/usr/bin/env node
    const fs=require('node:fs'),args=process.argv.slice(2);
    if(args[0]==='auth'){console.log(JSON.stringify({loggedIn:true}));process.exit(0);}
    if(args[0]==='login'){console.log('Logged in using ChatGPT');process.exit(0);}
    const input=fs.readFileSync(0,'utf8');
    if(!input.includes('帮我降低重量')||input.includes('hidden note')||process.env.BOJI_MCP_TOKEN||args.join(' ').includes('帮我降低重量'))process.exit(1);
    const answer=JSON.stringify(${JSON.stringify(weight)});
    if(args[0]==='exec'){
      if(!args.includes('--ephemeral')||!args.includes('read-only'))process.exit(2);
      fs.writeFileSync(args[args.indexOf('--output-last-message')+1],answer);
    }else if(args[0]==='-p'){
      if(!args.includes('--no-session-persistence')||!args.includes('--strict-mcp-config')||args[args.indexOf('--tools')+1]!=='')process.exit(4);
      console.log(JSON.stringify({structured_output:JSON.parse(answer)}));
    }else{
      if(JSON.parse(input).event!=='user'||!args.includes('--sandbox')||!args.includes('--disable-slash-commands'))process.exit(3);
      console.log(JSON.stringify({event:'result',result:{status:'SUCCESS',response:answer}}));
    }
  `,{mode:0o700});
  const loops=config.devices.map(d=>listenComputer(url,d,stop.signal,{
    state:provider=>agentState(provider,cli),run:(job,signal)=>runAgent(job,signal,cli)
  }));
  try{
    for(const d of config.devices){
      const r=await api(inbox,question(d));
      for(let i=0;i<100;i++){
        const row=await api(inbox+'/'+r.id);
        if(row.status==='awaiting_approval')break;
        await sleep(50);
      }
      const row=await api(inbox+'/'+r.id);assert.equal(row.status,'awaiting_approval');
      assert.equal(row.runs.length,1);assert.equal(row.runs[0].actorID,d.id);
      await api('/v1/workout-proposals/'+row.proposal.id+'/resolve',{decision:'reject',requestID:uid(),expectedVersion:1});
    }
  }finally{stop.abort();await Promise.all(loops);}
});


test('已配对 Mac 追加 Agent 免扫码，限原账号、在线电脑与明确勾选，撤权立即停止兑换',async t=>{
  const {api,pair,ready,approve,poll,other,question,claim}=await fixture(t);
  const [mac]=await pair();
  const offer=(status=200)=>api(c+'offer',{providers:['pi','cursor']},mac.token,status);
  await offer(410);
  await ready(mac);
  const s=await offer();
  assert.deepEqual(await api(c+'offers'),[{code:s.code,name:'Home',providers:['pi','cursor']}]);
  assert.deepEqual(await api(c+'offers',undefined,other),[]);
  await api(c+'preview',{code:s.code},other,410);
  await approve(s,other,['pi'],410);
  await approve(s,undefined,['kimi'],410);
  assert.equal((await poll(s)).status,'pending');
  await approve(s,undefined,['pi']);
  assert.deepEqual(await api(c+'offers'),[]);
  const devices=(await poll(s)).devices;
  assert.deepEqual(devices.map((d:ComputerDevice)=>d.provider),['pi']);
  assert.deepEqual((await poll(s)).devices,devices);
  const [pi]=devices;
  await ready(pi);await ready(mac);
  await api(inbox,question(pi));
  assert.equal(await claim(mac),null);
  assert.equal((await claim(pi)).provider,'pi');
  const next=await api(c+'offer',{providers:['cursor']},mac.token);
  await approve(next,undefined,['cursor']);
  await api('/v1/clients/'+mac.id+'/revoke',{});
  await poll(next,410);
  await offer(401);
});

test('只有经 Grok 授权的旧 Cursor 别名显示为 Grokbot，真实 Cursor 仍保留',async t=>{
  const {store,api}=await fixture(t);
  const legacy=store.createClient('Cursor','agent',{via:'invite'});
  const real=store.createClient('Cursor','agent',{via:'invite'});
  store.db.prepare('INSERT INTO grok_grants(invite_id,owner_id,client_id) VALUES(?,?,?)').run(uid(),uid(),legacy.id);
  for(const list of [store.listAgentLinks(),store.listClients(),(await api('/v1/collaboration/capabilities')).recipients]){
    assert.equal(list.find((item:any)=>item.id===legacy.id)?.name,'Grokbot');
    assert.equal(list.find((item:any)=>item.id===real.id)?.name,'Cursor');
  }
});

test('手机只授权所选的 Mac 和新 Grokbot 一次，未验证的 Webhook 不投递训练',async t=>{
  t.mock.method(AgentHooks.prototype,'start',function(this:AgentHooks){return this;});
  const {api,store,pair,phone,other}=await fixture(t);
  const [mac,another]=await pair();
  const path=c+'grok-handoff',allow='/v1/collaboration/checks/grok-handoff';
  const agent=store.createClient('Grok','agent',{via:'invite',kinds:['workout'],approval:'approved'});
  const actorID=agent.id,grant={computerID:mac.id,actorID};
  await api(path,undefined,mac.token,409);
  await api(allow,grant,phone,409);
  store.db.prepare("INSERT INTO reply_invites(invite_id,provider,client_id) VALUES(?,'grok',?)").run(uid(),actorID);
  await api(allow,grant,other,409);
  const old=await api(allow,grant);
  const current=await api(allow,grant);
  await api(path,undefined,another.token,409);
  const ready=await api(path,undefined,mac.token);
  assert.equal(ready.id,current.id);
  assert.equal(ready.state,'ready');
  const fields={id:old.id,url:'https://api2.cursor.sh/test',authorization:'Bearer synthetic_only'};
  await api(path,fields,mac.token,409);
  fields.id=current.id;
  await api(path,{...fields,actorID},mac.token,422);
  await api(path,{...fields,url:'https://example.com/test'},mac.token,422);
  await api(path,fields,another.token,409);
  // Inspect the queue synchronously. Never send a test credential on the network.
  const posted=await api(path,fields,mac.token);
  assert.deepEqual(posted,{state:'queued',id:current.id});
  assert.deepEqual(await api(path,fields,mac.token),posted);
  const hook=store.db.prepare('SELECT id FROM agent_webhooks').all();
  assert.equal(hook.length,1);
  const question=await api(inbox,{assignedActorID:actorID,prompt:'还剩 20 分钟',requestID:uid(),context:{workoutID:'w'}});
  const pending=store.collaboration.notifications(String(hook[0].id),0);
  assert.equal(pending.length,1);assert.notEqual(pending[0].id,question.id);
  await api('/v1/agent/webhooks',undefined,mac.token,401);
  await api(allow,grant,phone,409);
  store.db.prepare("UPDATE collaboration_requests SET expires='2020-01-01T00:00:00Z' WHERE id=?").run(pending[0].id);
  assert.equal((await api(path,undefined,mac.token)).state,'expired');
  const retry=await api(allow,grant);
  assert.notEqual(retry.id,current.id);
  assert.equal(store.db.prepare('SELECT COUNT(*) n FROM agent_webhooks').get()!.n,0);
  await api(path,fields,mac.token,409);
  store.db.prepare('UPDATE clients SET revoked=1 WHERE id=?').run(mac.id);
  await api(path,undefined,mac.token,401);
});
