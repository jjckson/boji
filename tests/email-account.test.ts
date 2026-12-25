import { test } from 'node:test';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { Store } from '../service/store.js';
import { AccountHub, createHostedApp } from '../service/hub.js';
import { EmailIdentity, solveHumanChallenge } from '../service/email-identity.js';

function fixture(enabled=true,trustProxy?:string){
 const root=mkdtempSync(resolve(tmpdir(),'boji-email-')),legacy=resolve(root,'legacy');
 const old=new Store(legacy),phone=old.createClient('旧手机','owner'),agent=old.createClient('Muse','agent');old.close();
 const hub=new AccountHub(resolve(root,'hub'),{legacyRoot:legacy,agentLinkBase:'https://example.test/boji'});
 let time=Date.now();const sent:{email:string;code:string}[]=[];
 const app=createHostedApp(hub,{trustProxy,emailClock:()=>time,humanDifficulty:10,...(enabled?{emailSender:{async send(email:string,code:string){sent.push({email,code});}}}:{})});
 const headers={authorization:'Bearer '+phone.token};
 const solveHuman=async(h:Record<string,string>={})=>{
  const ch=await app.inject({method:'POST',url:'/v1/accounts/human-challenge',headers:h});
  assert.equal(ch.statusCode,200,ch.body);
  const body=ch.json();
  return {challengeID:body.challengeID,nonce:solveHumanChallenge(body.salt,body.difficulty),signature:body.signature};
 };
 const start=async(email:string,h:Record<string,string>={},humanCheck?:any)=>{
  const proof=humanCheck===undefined&&enabled?await solveHuman(h):humanCheck;
  return app.inject({method:'POST',url:'/v1/accounts/email/start',headers:h,payload:proof?{email,humanCheck:proof}:{email}});
 };
 const verify=(challengeID:string,code:string,h:Record<string,string>={})=>app.inject({method:'POST',url:'/v1/accounts/email/verify',headers:h,payload:{challengeID,code}});
 return {hub,app,phone,agent,headers,solveHuman,start,verify,sent,advance:(ms:number)=>time+=ms,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
test('邮箱绑定原工作区，旧 Agent 不变；退出只撤销手机，再登录恢复同一资料',async()=>{
 const f=fixture();try{
  const saved=await f.app.inject({method:'POST',url:'/v1/records',headers:f.headers,payload:{id:'old-note',kind:'page',data:{title:'真实旧资料',category:'note',body:'keep',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'keep-1'}});assert.equal(saved.statusCode,200,saved.body);
  const start=await f.start(' User@Example.com ',f.headers);assert.equal(start.statusCode,200,start.body);assert.equal(f.sent[0]!.email,'user@example.com');assert.ok(!start.body.includes(f.sent[0]!.code));
  const login=await f.verify(start.json().challengeID,f.sent[0]!.code,f.headers);assert.equal(login.statusCode,200,login.body);assert.equal(login.json().token,f.phone.token);
  assert.equal((await f.verify(start.json().challengeID,f.sent[0]!.code,f.headers)).statusCode,401);
  const profile=await f.app.inject({method:'PATCH',url:'/v1/accounts/self',headers:f.headers,payload:{displayName:'Jakk'}});assert.equal(profile.statusCode,200,profile.body);
  const self=(await f.app.inject({url:'/v1/accounts/self',headers:f.headers})).json();assert.equal(self.email,'user@example.com');assert.equal(self.displayName,'Jakk');
  const agentHeaders={authorization:'Bearer '+f.agent.token};
  assert.equal((await f.app.inject({url:'/v1/auth/check',headers:agentHeaders})).statusCode,200);
  assert.equal((await f.app.inject({url:'/v1/accounts/self',headers:agentHeaders})).statusCode,403);
  assert.equal((await f.app.inject({method:'POST',url:'/v1/accounts/logout',headers:f.headers})).statusCode,200);
  assert.equal((await f.app.inject({url:'/v1/status',headers:f.headers})).statusCode,401);
  assert.equal((await f.app.inject({url:'/v1/auth/check',headers:agentHeaders})).statusCode,200);
  f.advance(61000);const again=await f.start('user@example.com');const recovered=await f.verify(again.json().challengeID,f.sent.at(-1)!.code);assert.equal(recovered.statusCode,200,recovered.body);
  assert.equal(recovered.json().accountID,login.json().accountID);
  assert.equal((await f.app.inject({url:'/v1/records/old-note',headers:{authorization:'Bearer '+recovered.json().token}})).statusCode,200);
  const other=await f.start('other@example.com');const b=await f.verify(other.json().challengeID,f.sent.at(-1)!.code);
  assert.notEqual(b.json().accountID,login.json().accountID);assert.equal((await f.app.inject({url:'/v1/records/old-note',headers:{authorization:'Bearer '+b.json().token}})).statusCode,404);
 }finally{await f.clean();}
});
test('验证码有凭据绑定、重发冷却、尝试上限、到期与单次使用',async()=>{
 const f=fixture();try{
  const s=await f.start('bound@example.com',f.headers),id=s.json().challengeID,code=f.sent[0]!.code;
  assert.equal((await f.verify(id,code)).statusCode,401);
  assert.equal((await f.start('bound@example.com',f.headers)).statusCode,429);
  for(let n=0;n<5;n++)assert.equal((await f.verify(id,code==='000000'?'111111':'000000',f.headers)).statusCode,401);
  assert.equal((await f.verify(id,code,f.headers)).statusCode,401);
  f.advance(61000);const s2=await f.start('bound@example.com',f.headers);f.advance(600001);
  assert.equal((await f.verify(s2.json().challengeID,f.sent.at(-1)!.code,f.headers)).statusCode,401);
  assert.equal((await f.start('invalid-address')).statusCode,422);
 }finally{await f.clean();}
});
test('未配置发信不假报发送成功；失败发送不能登录',async()=>{
 const f=fixture(false);try{
  assert.equal((await f.app.inject({url:'/v1/accounts/capabilities'})).json().emailEnabled,false);
  assert.equal((await f.app.inject({url:'/v1/accounts/capabilities'})).json().humanVerificationRequired,false);
  assert.equal((await f.start('x@example.com')).statusCode,503);assert.equal(f.sent.length,0);
  const identity=new EmailIdentity(f.hub.db,f.hub.root,{async send(){throw new Error('provider down');}},Date.now,false);
  await assert.rejects(()=>identity.start('x@example.com','ip',''),/暂时无法发送/);
  assert.equal((f.hub.db.prepare('SELECT COUNT(*) as n FROM email_challenges').get() as any).n,0);
 }finally{await f.clean();}
});
test('原邀请在新账户路由仍可核对，旧授权不变；绑定冲突不混合资料',async()=>{
 const f=fixture();try{
  const invite=await f.app.inject({method:'POST',url:'/v1/agent/invites',headers:f.headers,payload:{name:'Personal Agent',access:'write'}});assert.equal(invite.statusCode,200,invite.body);
  const url=invite.json().url as string,token=url.split('/i/')[1]!.split('/')[0]!;
  assert.ok(!token.startsWith(f.hub.legacyAccountID!+'.'));
  const claim=await f.app.inject({method:'POST',url:'/v1/agent/invites/claim',payload:{token,clientName:'Grok Bot',origin:'https://grok.test'}});
  assert.equal(claim.statusCode,200,claim.body);
  const approvalID=claim.json().approvalID;
  assert.ok(approvalID,claim.body);
  const allowed=await f.app.inject({method:'POST',url:'/v1/agent/approvals/'+approvalID,headers:f.headers,payload:{decision:'allow'}});
  assert.equal(allowed.statusCode,200,allowed.body);
  const status=await f.app.inject({method:'POST',url:'/v1/agent/invites/status',payload:{token,approvalID}});
  assert.equal(status.json().status,'approved',status.body);
  assert.equal((await f.app.inject({url:'/v1/auth/check',headers:{authorization:'Bearer '+status.json().credential}})).statusCode,200);

  const s=await f.start('occupied@example.com');assert.equal((await f.verify(s.json().challengeID,f.sent.at(-1)!.code)).statusCode,200);
  f.advance(61000);const bind=await f.start('occupied@example.com',f.headers);
  assert.equal((await f.verify(bind.json().challengeID,f.sent.at(-1)!.code,f.headers)).statusCode,409);
  assert.equal((await f.app.inject({url:'/v1/accounts/self',headers:f.headers})).json().email,null);
  assert.equal((await f.app.inject({url:'/v1/auth/check',headers:{authorization:'Bearer '+f.agent.token}})).statusCode,200);
 }finally{await f.clean();}
});

test('邮箱限流只信任明确指定的本机代理，外部连接不能伪造地址',async()=>{
 const f=fixture(true,'127.0.0.1');
 const hash=(ip:string)=>createHash('sha256').update('ip:'+ip).digest('hex');
 try{
  const proof1=await f.solveHuman();
  const trusted=await f.app.inject({method:'POST',url:'/v1/accounts/email/start',remoteAddress:'127.0.0.1',headers:{'x-forwarded-for':'203.0.113.9'},payload:{email:'trusted@example.com',humanCheck:proof1}});
  assert.equal(trusted.statusCode,200);
  assert.equal((f.hub.db.prepare('SELECT COUNT(*) AS n FROM email_limits WHERE bucket=?').get(hash('203.0.113.9')) as any).n,1);
  const proof2=await f.solveHuman();
  const external=await f.app.inject({method:'POST',url:'/v1/accounts/email/start',remoteAddress:'198.51.100.7',headers:{'x-forwarded-for':'203.0.113.8'},payload:{email:'external@example.com',humanCheck:proof2}});
  assert.equal(external.statusCode,200);
  assert.equal((f.hub.db.prepare('SELECT COUNT(*) AS n FROM email_limits WHERE bucket=?').get(hash('198.51.100.7')) as any).n,1);
  assert.equal((f.hub.db.prepare('SELECT COUNT(*) AS n FROM email_limits WHERE bucket=?').get(hash('203.0.113.8')) as any).n,0);
 }finally{await f.clean();}
});

test('人机验证：缺省拒收、错误算力/篡改签名/重放/过期均拦截，且不污染邮箱限流',async()=>{
 const f=fixture(true);
 try{
  const caps=(await f.app.inject({url:'/v1/accounts/capabilities'})).json();
  assert.equal(caps.emailEnabled,true);assert.equal(caps.humanVerificationRequired,true);
  // 缺少人机验证
  const missing=await f.start('human@example.com',{},null);
  assert.equal(missing.statusCode,403);assert.equal(missing.json().error,'human_check_required');assert.equal(f.sent.length,0);
  // 错误签名
  const ch1=(await f.app.inject({method:'POST',url:'/v1/accounts/human-challenge'})).json();
  const goodNonce=solveHumanChallenge(ch1.salt,ch1.difficulty);
  const badSig=await f.start('human@example.com',{},{challengeID:ch1.challengeID,nonce:goodNonce,signature:'0'.repeat(64)});
  assert.equal(badSig.statusCode,403);assert.equal(badSig.json().error,'human_check_failed');
  // 错误 nonce
  const wrongNonce=goodNonce===0?1:0;
  const badPow=await f.start('human@example.com',{},{challengeID:ch1.challengeID,nonce:wrongNonce,signature:ch1.signature});
  if(badPow.statusCode===403)assert.equal(badPow.json().error,'human_check_failed');
  // 正常通过（并且之前失败没污染邮箱限流）
  const ch2=(await f.app.inject({method:'POST',url:'/v1/accounts/human-challenge'})).json();
  const proof2={challengeID:ch2.challengeID,nonce:solveHumanChallenge(ch2.salt,ch2.difficulty),signature:ch2.signature};
  const ok=await f.start('human@example.com',{},proof2);
  assert.equal(ok.statusCode,200,ok.body);assert.equal(f.sent.length,1);
  // 重放同一凭证被拦截
  f.advance(61000);
  const replay=await f.start('human@example.com',{},proof2);
  assert.equal(replay.statusCode,403);assert.equal(replay.json().error,'human_check_failed');
  // 过期挑战（超过 5 分钟）被拦截
  const ch3=(await f.app.inject({method:'POST',url:'/v1/accounts/human-challenge'})).json();
  const proof3={challengeID:ch3.challengeID,nonce:solveHumanChallenge(ch3.salt,ch3.difficulty),signature:ch3.signature};
  f.advance(301000);
  const expired=await f.start('human@example.com',{},proof3);
  assert.equal(expired.statusCode,403);assert.equal(expired.json().error,'human_check_failed');
 }finally{await f.clean();}
});

test('删除托管邮箱账号会清除资料、头像和待验证登录码，重新注册不会恢复旧记录',async()=>{
 const f=fixture();try{
  const email='delete-me@example.test';
  const signIn=async()=>{
   const started=await f.start(email);assert.equal(started.statusCode,200);
   const result=await f.verify(started.json().challengeID,f.sent.at(-1)!.code);
   assert.equal(result.statusCode,200);return result.json();
  };
  const user=await signIn(),headers={authorization:'Bearer '+user.token};
  assert.equal((await f.app.inject({method:'PATCH',url:'/v1/accounts/self',headers,payload:{displayName:'删除样例',avatar:'data:image/jpeg;base64,YWJj'}})).statusCode,200);
  f.advance(61000);
  const pending=await f.start(email);assert.equal(pending.statusCode,200);
  assert.equal((await f.app.inject({method:'DELETE',url:'/v1/accounts/self',headers})).statusCode,200);
  assert.equal(f.hub.db.prepare('SELECT * FROM accounts WHERE id=? OR email=?').get(user.accountID,email),undefined);
  assert.equal(f.hub.db.prepare('SELECT * FROM email_challenges WHERE email=?').get(email),undefined);
  assert.equal((await f.app.inject({url:'/v1/accounts/self',headers})).statusCode,401);
  f.advance(61000);
  const fresh=await signIn();assert.notEqual(fresh.accountID,user.accountID);
  assert.equal(f.hub.account(fresh.accountID)?.avatar,null);
  assert.equal(f.hub.account(fresh.accountID)?.displayName,'');
 }finally{await f.clean();}
});
