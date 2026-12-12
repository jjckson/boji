import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, statSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomBytes } from 'node:crypto';
import { DatabaseSync } from 'node:sqlite';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { AccountHub, createHostedApp } from '../service/hub.js';
import type { IdentityVerifier } from '../service/apple-identity.js';

const verifier:IdentityVerifier={async verify(token){return {sub:token.slice(5),emailVerified:true};}};
function fixture(){
  const root=mkdtempSync(resolve(tmpdir(),'boji-invite-')),hub=new AccountHub(root),app=createHostedApp(hub,{verifier});
  const pair=(code:string,nonce:string)=>app.inject({method:'POST',url:'/v1/pair',payload:{code,nonce,deviceKind:'phone'}});
  return {root,hub,app,pair,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
const nonce=()=>randomBytes(32).toString('base64url');

test('邀请账号经 /v1/pair 扫码配对，可同步、生成 Agent 连接码、删除；与 Apple 账号互不可见',async()=>{
  const f=fixture();try{
    const account=f.hub.createInvitedAccount('  测试用户 A  ');
    assert.match(account.accountID,/^a[0-9a-f]{31}$/);assert.equal(account.label,'测试用户 A');
    const pairing=f.hub.tenant(account.accountID).store.createPairing('我的 iPhone','owner');
    const code=account.accountID+'.'+pairing.code,first=nonce();
    assert.ok(code.length<=200);
    const paired=await f.pair(code,first);
    assert.equal(paired.statusCode,200,paired.body);
    const token=paired.json().token as string;assert.ok(token.startsWith(account.accountID+'.'));
    // A lost response can be retried with the same nonce; a different nonce cannot redeem the code again.
    assert.deepEqual((await f.pair(code,first)).json(),paired.json());
    assert.equal((await f.pair(code,nonce())).statusCode,401);
    const headers={authorization:'Bearer '+token};
    const saved=await f.app.inject({method:'POST',url:'/v1/records',headers,payload:{id:'note',kind:'page',data:{title:'邀请账号笔记',category:'note',body:'',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'save-note'}});
    assert.equal(saved.statusCode,200,saved.body);
    const self=await f.app.inject({url:'/v1/accounts/self',headers});
    assert.equal(self.json().label,'测试用户 A');assert.equal(self.json().records,1);assert.equal(self.json().clients,1);
    // Without a configured gateway the code endpoint explains itself instead of failing silently.
    assert.equal((await f.app.inject({method:'POST',url:'/v1/accounts/agent-code',headers,payload:{name:'Claude'}})).json().error,'public_gateway_unavailable');
    // An Apple account on the same hub sees none of it, and its label is null.
    const apple=(await f.app.inject({method:'POST',url:'/v1/accounts/apple',payload:{identityToken:'fake:apple-user'}})).json();
    assert.equal((await f.app.inject({url:'/v1/records/note',headers:{authorization:'Bearer '+apple.token}})).statusCode,404);
    assert.equal((await f.app.inject({url:'/v1/accounts/self',headers:{authorization:'Bearer '+apple.token}})).json().label,null);
    assert.equal((await f.app.inject({method:'DELETE',url:'/v1/accounts/self',headers})).statusCode,200);
    assert.ok(!existsSync(resolve(f.root,'accounts',account.accountID)));
    assert.equal((await f.app.inject({url:'/v1/records',headers})).statusCode,401);
    assert.throws(()=>f.hub.createInvitedAccount('   '),/备注名/);
  }finally{await f.clean();}
});
test('邀请码过期后拒绝；两个邀请账号各自独立',async()=>{
  const f=fixture();try{
    const a=f.hub.createInvitedAccount('A'),b=f.hub.createInvitedAccount('A');
    assert.notEqual(a.accountID,b.accountID);
    const store=f.hub.tenant(a.accountID).store,pairing=store.createPairing('我的 iPhone','owner');
    store.db.prepare('UPDATE pairing SET expires=?').run(Date.now()-1);
    assert.equal((await f.pair(a.accountID+'.'+pairing.code,nonce())).statusCode,401);
    // A code issued for account A cannot be redeemed against account B.
    const other=f.hub.tenant(b.accountID).store.createPairing('我的 iPhone','owner');
    assert.equal((await f.pair(a.accountID+'.'+other.code,nonce())).statusCode,401);
  }finally{await f.clean();}
});
test('没有 label 列的旧账号库可直接升级',async()=>{
  const root=mkdtempSync(resolve(tmpdir(),'boji-invite-migrate-'));
  try{
    const db=new DatabaseSync(resolve(root,'accounts.sqlite'));
    db.exec('CREATE TABLE accounts (id TEXT PRIMARY KEY,subject_hash TEXT NOT NULL UNIQUE,created_at TEXT NOT NULL,last_login_at TEXT NOT NULL,deleted_at TEXT)');
    db.prepare('INSERT INTO accounts VALUES(?,?,?,?,NULL)').run('a'+'0'.repeat(31),'hash','2026-01-01T00:00:00.000Z','2026-01-01T00:00:00.000Z');db.close();
    const hub=new AccountHub(root);
    try{
      assert.equal(hub.account('a'+'0'.repeat(31))!.label,null);
      assert.equal(hub.account(hub.createInvitedAccount('升级后').accountID)!.label,'升级后');
    }finally{await hub.close();}
  }finally{rmSync(root,{recursive:true,force:true});}
});
test('邀请脚本输出不含配对码与邀请链接，二维码 0600 且拒绝覆盖；地址无效时不建账号',async()=>{
  const root=mkdtempSync(resolve(tmpdir(),'boji-invite-cli-')),file=resolve(root,'invite.png');
  const run=(args:string[])=>promisify(execFile)(process.execPath,['--import','tsx',resolve('scripts/hosted-invite.ts'),...args],{env:{...process.env,BOJI_HOSTED_ROOT:resolve(root,'hub')}});
  try{
    await assert.rejects(run(['测试用户','http://example.com',file]));
    assert.ok(!existsSync(resolve(root,'hub','accounts.sqlite'))||new AccountHubCount(resolve(root,'hub')).count()===0);
    const result=await run(['测试用户','https://boji.example.com',file]);
    const output=JSON.parse(result.stdout);
    assert.equal(output.label,'测试用户');assert.equal(output.baseURL,'https://boji.example.com');assert.equal(output.qrFile,file);
    assert.doesNotMatch(result.stdout,/boji:\/\//);assert.doesNotMatch(result.stdout,new RegExp(output.accountID+'\\.'));
    assert.equal(statSync(file).mode&0o777,0o600);
    assert.deepEqual(readFileSync(file).subarray(0,8),Buffer.from([137,80,78,71,13,10,26,10]));
    const original=readFileSync(file);
    await assert.rejects(run(['另一位','https://boji.example.com',file]));
    assert.deepEqual(readFileSync(file),original);
    assert.equal(new AccountHubCount(resolve(root,'hub')).count(),1);
    // The created account really exists and holds exactly one live owner pairing code.
    const hub=new AccountHub(resolve(root,'hub'));
    try{
      assert.equal(hub.account(output.accountID)!.label,'测试用户');
      const live=hub.tenant(output.accountID).store.db.prepare('SELECT COUNT(*) AS n FROM pairing WHERE role=? AND expires>?').get('owner',Date.now()) as any;
      assert.equal(live.n,1);
    }finally{await hub.close();}
  }finally{rmSync(root,{recursive:true,force:true});}
});
class AccountHubCount {
  constructor(private root:string){}
  count(){const db=new DatabaseSync(resolve(this.root,'accounts.sqlite'));try{return (db.prepare('SELECT COUNT(*) AS n FROM accounts').get() as any).n as number;}finally{db.close();}}
}
