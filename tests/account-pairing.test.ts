import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {AccountHub,createHostedApp} from '../service/hub.js';
import {pairingAccountCard} from '../service/public-pairing.js';

test('配对账户来自邀请所属租户，不能跨账户确认；自定义资料和授权一起保存',async()=>{
 const root=mkdtempSync(join(tmpdir(),'boji-account-pair-')),hub=new AccountHub(root,{agentLinkBase:'https://example.test/boji'}),app=createHostedApp(hub,{});
 try{
  const a=hub.createInvitedAccount('A'),b=hub.createInvitedAccount('B');
  const avatar='data:image/jpeg;base64,/9j/2Q==';
  hub.db.prepare('UPDATE accounts SET email=?,display_name=?,avatar=? WHERE id=?').run('a@example.test','账户 A',avatar,a.accountID);
  hub.db.prepare('UPDATE accounts SET email=? WHERE id=?').run('b@example.test',b.accountID);
  const store=hub.tenant(a.accountID).store,owner=store.createClient('A phone','owner'),other=hub.tenant(b.accountID).store.createClient('B phone','owner'),old=store.createClient('已有连接','agent');
  const api=(token:string,method:any,url:string,payload?:any)=>app.inject({method,url,headers:{authorization:'Bearer '+token},payload});
  const at=a.accountID+'.'+owner.token,bt=b.accountID+'.'+other.token;
  const created=await api(at,'POST','/v1/agent/invites',{}),token=created.json().url.split('/i/')[1].split('/')[0];
  const invalid=await app.inject({method:'POST',url:'/v1/agent/invites/claim',payload:{token:a.accountID+'.'+'x'.repeat(43),clientName:'Muse'}});
  assert.equal(invalid.statusCode,404);assert.ok(!invalid.body.includes('a@example.test'));
  const claimed=await app.inject({method:'POST',url:'/v1/agent/invites/claim',payload:{token,clientName:'Muse',origin:'https://muse.example'}});
  assert.equal(claimed.statusCode,200,claimed.body);const claim=claimed.json();
  assert.deepEqual(claim.account,{accountID:a.accountID,displayName:'账户 A',email:'a@example.test',avatar});
  const list=(await api(at,'GET','/v1/agent/approvals')).json().approvals;
  assert.equal(list[0].account.email,'a@example.test');assert.equal((await api(bt,'GET','/v1/agent/approvals')).json().approvals.length,0);
  const path='/v1/agent/approvals/'+claim.approvalID;
  assert.equal((await api(bt,'POST',path,{decision:'allow',profile:{name:'冒充',avatar:null}})).statusCode,404);
  assert.equal((await api(a.accountID+'.'+old.token,'POST',path,{decision:'allow'})).statusCode,403);
  for(const profile of [{name:'',avatar:null},{name:'Muse',avatar:'https://tracking.test/avatar'},{name:'Muse',avatar:null,access:'write'}])assert.equal((await api(at,'POST',path,{decision:'allow',profile})).statusCode,422);
  const status=()=>app.inject({method:'POST',url:'/v1/agent/invites/status',payload:{token,approvalID:claim.approvalID}});
  assert.deepEqual((await status()).json(),{status:'pending'});
  const approved=await api(at,'POST',path,{decision:'allow',profile:{name:'  我的助手  ',avatar}});
  assert.equal(approved.statusCode,200,approved.body);const id=approved.json().clientID;
  const profile=(await api(at,'GET','/v1/agent/profiles/'+id)).json();assert.equal(profile.name,'我的助手');assert.equal(profile.originalName,'Muse');assert.equal(profile.avatar,avatar);
  const links=(await api(at,'GET','/v1/agent/links')).json().links;assert.equal(links.find((l:any)=>l.id===id).name,'我的助手');
  assert.equal((await status()).json().status,'approved');assert.equal((await status()).json().credential,undefined);
  assert.equal((await api(at,'POST',path,{decision:'allow',profile:{name:'重复覆盖',avatar:null}})).statusCode,404);
  assert.equal(store.authenticate(old.token).id,old.id);
  assert.equal((await api(at,'GET','/v1/agent/profiles/'+id)).json().name,'我的助手');
 }finally{await app.close();rmSync(root,{recursive:true,force:true});}
});

test('账户卡只接受内嵌头像、转义显示内容，没有数字核对界面',()=>{
 const html=pairingAccountCard({accountID:'x',displayName:'<script>alert(1)</script>',email:'long@example.test',avatar:'https://tracker.test/x'});
 assert.ok(!html.includes('<script>'));assert.ok(!html.includes('tracker.test'));assert.match(html,/long@example.test/);assert.doesNotMatch(html,/配对码|class="code"/);
 assert.match(pairingAccountCard(null),/请在波吉 App 中确认账户/);
});
