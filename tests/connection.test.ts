import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { randomBytes } from 'node:crypto';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { connectMCP } from './mcp-client.js';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const page={title:'合成连接验收',category:'note',body:'不是个人真实资料',linkedRecordIDs:[],active:false};
function fixture() {
  const root=mkdtempSync(resolve(tmpdir(),'boji-connection-')),store=new Store(root),app=createApp(store);
  const owner=store.createClient('管理端','owner'),headers={authorization:'Bearer '+owner.token};
  return {root,store,app,owner,headers,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
test('二维码 CLI 通过原 owner 接口生成私有 PNG，输出不含邀请秘密',async()=>{
  const f=fixture();let invitation:{url:string,invitation:{code:string}}|undefined;
  try {
    f.app.addHook('onSend',async(request,_reply,payload)=>{
      if(request.url==='/v1/pairing/invitation')invitation=JSON.parse(payload as string);
      return payload;
    });
    const address=await f.app.listen({host:'127.0.0.1',port:0}),file=resolve(f.root,'pairing.png');
    const result=await promisify(execFile)(process.execPath,['--import','tsx',resolve('scripts/pair-qr.ts'),'https://phone.boji.test',file],{env:{...process.env,BOJI_DATA_DIR:f.root,BOJI_SERVICE_URL:address}});
    assert.equal(JSON.parse(result.stdout).baseURL,'https://phone.boji.test');assert.ok(invitation);
    assert.ok(!result.stdout.includes(invitation.invitation.code));assert.ok(!result.stdout.includes(f.owner.token));
    assert.equal(statSync(file).mode&0o777,0o600);
    assert.deepEqual(readFileSync(file).subarray(0,8),Buffer.from([137,80,78,71,13,10,26,10]));
    const original=readFileSync(file);
    await assert.rejects(promisify(execFile)(process.execPath,['--import','tsx',resolve('scripts/pair-qr.ts'),'https://phone.boji.test',file],{env:{...process.env,BOJI_DATA_DIR:f.root,BOJI_SERVICE_URL:address}}));
    assert.deepEqual(readFileSync(file),original);
  } finally {await f.clean();}
});
test('扫码邀请仅包含临时代码，拒绝不安全地址，保留手动配对',async()=>{
  const f=fixture();try {
    for(const baseURL of ['http://example.com','https://a.test/path','https://user:pass@a.test','https://a.test?x=1','bad']) {
      assert.equal((await f.app.inject({method:'POST',url:'/v1/pairing/invitation',headers:f.headers,payload:{baseURL,serviceName:'测试'}})).statusCode,422);
    }
    assert.equal((await f.app.inject({method:'POST',url:'/v1/pairing/invitation',payload:{baseURL:'https://boji.test',serviceName:'测试'}})).statusCode,401);
    const response=await f.app.inject({method:'POST',url:'/v1/pairing/invitation',headers:f.headers,payload:{baseURL:'https://boji.test/',serviceName:'测试'}});
    assert.equal(response.statusCode,200);
    const value=response.json(),encoded=new URL(value.url).searchParams.get('invite')!;
    assert.deepEqual(JSON.parse(Buffer.from(encoded,'base64url').toString()),value.invitation);
    assert.equal(value.invitation.baseURL,'https://boji.test');assert.equal(value.invitation.version,1);
    assert.equal(value.invitation.token,undefined);assert.ok(!response.body.includes(f.owner.token));
    const paired=await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:value.invitation.code}});
    assert.equal(paired.statusCode,200);assert.equal((await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:value.invitation.code}})).statusCode,401);
  } finally {await f.clean();}
});
test('丢失配对响应可用相同 nonce 恢复，跨重启稳定，其他 nonce 和旧客户端不能抢兑',async()=>{
  const f=fixture();let reopened:Store|undefined;try {
    const invitation=f.store.createPairing('iPhone','owner'),nonce=randomBytes(32).toString('base64url');
    const first=(await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:invitation.code,nonce,deviceKind:'phone'}})).json();
    const retry=(await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:invitation.code,nonce,deviceKind:'phone'}})).json();
    assert.deepEqual(retry,first);
    assert.equal(f.store.listClients().filter(c=>c.name==='iPhone').length,1);
    for(const other of [{},{nonce:randomBytes(32).toString('base64url')},{nonce:'short'}]) {
      const response=await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:invitation.code,...other}});
      assert.ok([401,422].includes(response.statusCode));
    }
    reopened=new Store(f.root);assert.deepEqual(reopened.pair(invitation.code,nonce),first);
    assert.equal(reopened.authenticate(first.token).id,first.id);
    // No reusable token or raw invitation/nonce is persisted in SQLite or its WAL.
    for(const filename of ['workspace.sqlite','workspace.sqlite-wal']) {
      const db=readFileSync(resolve(f.root,filename));assert.ok(!db.includes(first.token));assert.ok(!db.includes(invitation.code));assert.ok(!db.includes(nonce));
    }
    reopened.revokeClient(first.id,f.owner);
    assert.throws(()=>reopened!.pair(invitation.code,nonce),(e:any)=>e.code==='pairing_expired');
  } finally {reopened?.close();await f.clean();}
});
test('配对重试仍遵守原到期时间及角色权限，格式错误不消耗邀请',async()=>{
  const f=fixture();try {
    const pairing=f.store.createPairing('phone','owner'),nonce=randomBytes(32).toString('base64url');
    assert.equal((await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:pairing.code,nonce:'short'}})).statusCode,422);
    const phone=f.store.pair(pairing.code,nonce,'phone');assert.ok(phone.token);
    f.store.db.prepare('UPDATE pairing_redemptions SET expires=0').run();
    assert.throws(()=>f.store.pair(pairing.code,nonce),(e:any)=>e.code==='pairing_expired');
    const agentCode=f.store.createPairing('agent','agent').code;
    assert.equal((await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:agentCode,nonce,deviceKind:'phone'}})).statusCode,403);
    assert.equal(f.store.pair(agentCode,nonce).role,'agent');
    assert.throws(()=>f.store.pair(agentCode,nonce,'phone'),(e:any)=>e.code==='phone_role');
    const expired=f.store.createPairing('expired','owner');f.store.db.prepare('UPDATE pairing SET expires=0').run();
    assert.throws(()=>f.store.pair(expired.code,nonce),(e:any)=>e.code==='pairing_expired');
  } finally {await f.clean();}
});
test('后台保存与手机回执分离，去重保留原时间，多设备和旧版本状态独立',async()=>{
  const f=fixture();try {
    const a=f.store.createClient('手机A','owner'),b=f.store.createClient('手机B','owner');
    f.store.registerPhone(a);f.store.registerPhone(b);
    assert.equal(f.store.listClients().find(c=>c.id===a.id)!.deviceKind,'phone');
    assert.equal(f.store.listClients().find(c=>c.id===f.owner.id)!.receiptSupported,false);
    f.store.saveRecord({id:'note',kind:'page',data:page,expectedVersion:0,requestID:'one'},{actor:f.owner});
    const read=()=>f.store.phoneDelivery('note',1);
    assert.ok(read().devices.every(d=>d.state==='awaiting_receipt'));
    f.store.acknowledgePhone([{recordID:'note',version:1}],a);
    const original=read().devices.find(d=>d.deviceID===a.id)!;assert.equal(original.state,'phone_saved');assert.ok(original.savedAt);
    f.store.acknowledgePhone([{recordID:'note',version:1}],a);
    assert.deepEqual(read().devices.find(d=>d.deviceID===a.id),original);
    f.store.saveRecord({id:'note',kind:'page',data:{...page,title:'v2'},expectedVersion:1,requestID:'two'},{actor:f.owner});
    assert.equal(f.store.phoneDelivery('note',2,a.id).devices[0].state,'awaiting_receipt');
    f.store.acknowledgePhone([{recordID:'note',version:2}],b);
    assert.equal(read().devices.find(d=>d.deviceID===b.id)!.state,'phone_saved_newer_version');
    assert.equal(f.store.phoneDelivery('note',1,f.owner.id).devices[0].state,'unsupported');
    const archived=f.store.archiveRecord('note',2,'archive',{actor:f.owner});
    f.store.acknowledgePhone([{recordID:archived.id,version:archived.version}],a);
    assert.equal(f.store.phoneDelivery('note',3,a.id).devices[0].state,'phone_saved');
    assert.throws(()=>f.store.phoneDelivery('note',100),(e:any)=>e.code==='receipt_version');
  } finally {await f.clean();}
});
test('回执批量原子校验、鉴权、角色隔离、撤销和重启后查询',async()=>{
  const f=fixture();let reopened:Store|undefined;try {
    f.store.saveRecord({id:'note',kind:'page',data:page,expectedVersion:0,requestID:'one'},{actor:f.owner});
    const phone=f.store.createClient('手机','owner'),headers={authorization:'Bearer '+phone.token};
    const post=(payload:unknown,h=headers)=>f.app.inject({method:'POST',url:'/v1/sync/receipts',headers:h,payload:payload as any});
    const valid={receipts:[{recordID:'note',version:1}]};
    assert.equal((await post(valid,{} as any)).statusCode,401);
    assert.equal((await post(valid)).statusCode,403);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/devices/self',headers})).json().newlyRegistered,true);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/devices/self',headers})).json().newlyRegistered,false);
    assert.equal((await post({receipts:[...valid.receipts,{recordID:'note',version:999}]})).statusCode,422);
    assert.equal(f.store.phoneDelivery('note',1,phone.id).devices[0].state,'awaiting_receipt');
    assert.equal((await post({receipts:Array(101).fill(valid.receipts[0])})).statusCode,422);
    const agent=f.store.createClient('agent','agent');
    assert.equal((await post(valid,{authorization:'Bearer '+agent.token})).statusCode,403);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/devices/self',headers:{authorization:'Bearer '+agent.token}})).statusCode,403);
    assert.equal((await post(valid)).statusCode,200);
    reopened=new Store(f.root);assert.equal(reopened.phoneDelivery('note',1,phone.id).devices[0].state,'phone_saved');
    f.store.revokeClient(phone.id,f.owner);assert.equal((await post(valid)).statusCode,401);
    assert.equal(f.store.phoneDelivery('note',1,phone.id).devices[0].revoked,true);
  } finally {reopened?.close();await f.clean();}
});
test('MCP 新增只读回执工具，保留原工具，返回结构化状态',async()=>{
  const f=fixture();const agent=f.store.createClient('合成Agent','agent');let client;
  try {
    f.store.saveRecord({id:'note',kind:'page',data:page,expectedVersion:0,requestID:'one'},{actor:f.owner});
    client=await connectMCP(f.app,{authorization:'Bearer '+agent.token});
    const tools=(await client.listTools()).tools;
    assert.equal(tools.find(t=>t.name==='get_phone_delivery')?.annotations?.readOnlyHint,true);
    for(const name of ['get_context','save_page','begin_external_task','finish_external_task'])assert.ok(tools.find(t=>t.name===name));
    let result=await client.callTool({name:'get_phone_delivery',arguments:{recordID:'note',version:1}});
    assert.ok(!result.isError);assert.deepEqual((result.structuredContent as any).devices,[]);
    f.store.registerPhone(f.owner);f.store.acknowledgePhone([{recordID:'note',version:1}],f.owner);
    result=await client.callTool({name:'get_phone_delivery',arguments:{recordID:'note',version:1,deviceID:f.owner.id}});
    assert.equal((result.structuredContent as any).devices[0].state,'phone_saved');
  } finally {await client?.close();await f.clean();}
});
