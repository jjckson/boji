import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { AccountHub, createHostedApp, type HostedLimits } from '../service/hub.js';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';

const page={title:'配额测试',category:'note',body:'',linkedRecordIDs:[],active:false};
const png=Buffer.from([137,80,78,71,13,10,26,10,1]);
const record=(id:string,expectedVersion=0,requestID=id)=>({id,kind:'page',data:page,expectedVersion,requestID});
function fixture(limits:Partial<HostedLimits>={},clock?:()=>number,maxOpen=200) {
  const root=mkdtempSync(resolve(tmpdir(),'boji-quotas-'));
  const hub=new AccountHub(root,{limits,clock,maxOpen});
  const app=createHostedApp(hub,{verifier:{async verify(token){return {sub:token,emailVerified:true};}}});
  function account(seedRecords=0,seedBytes=0) {
    const {accountID}=hub.createInvitedAccount('隔离测试');
    // Seed an older account before the hosted quota policy opens it. Never touch real owner files.
    const store=new Store(hub.directory(accountID));
    try {
      const owner=store.createClient('手机','owner'),agent=store.createClient('Agent','agent');
      for(let i=0;i<seedRecords;i++)store.saveRecord(record('seed-'+i) as any,{actor:owner});
      if(seedBytes)store.addAttachment('seed-image','image/png',Buffer.concat([png,Buffer.alloc(seedBytes-png.length)]));
      return {id:accountID,headers:{authorization:'Bearer '+accountID+'.'+owner.token},agentHeaders:{authorization:'Bearer '+accountID+'.'+agent.token},owner};
    }finally{store.close();}
  }
  const self=async(headers:Record<string,string>)=>{
    const response=await app.inject({url:'/v1/accounts/self',headers});
    assert.equal(response.statusCode,200,response.body);return response.json();
  };
  const save=(headers:Record<string,string>,id:string,expectedVersion=0,requestID=id)=>app.inject({method:'POST',url:'/v1/records',headers,payload:record(id,expectedVersion,requestID)});
  const upload=(headers:Record<string,string>,id:string,bytes=png)=>app.inject({method:'PUT',url:'/v1/attachments/'+id,headers:{...headers,'content-type':'image/png'},payload:bytes});
  const mcp=(headers:Record<string,string>,name:string,args:Record<string,unknown>={})=>app.inject({method:'POST',url:'/mcp',headers:{...headers,accept:'application/json, text/event-stream'},payload:{jsonrpc:'2.0',id:1,method:'tools/call',params:{name,arguments:args}}});
  return {root,hub,app,account,self,save,upload,mcp,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}

test('记录配额含归档，达到上限仍可更新和幂等重试；拒绝新增且 usage 与 SQL 一致',async()=>{
  const f=fixture({records:2});try {
    const a=f.account(),b=f.account();
    assert.equal((await f.save(a.headers,'one')).statusCode,200);
    const second=await f.save(a.headers,'two');assert.equal(second.statusCode,200);
    assert.deepEqual((await f.save(a.headers,'two')).json(),second.json());
    assert.equal((await f.save(a.headers,'one',1,'update-one')).statusCode,200);
    const archived=await f.app.inject({method:'POST',url:'/v1/records/one/archive',headers:a.headers,payload:{expectedVersion:2,requestID:'archive-one'}});
    assert.equal(archived.statusCode,200,archived.body);
    const blocked=await f.save(a.headers,'three');
    assert.equal(blocked.statusCode,409);assert.equal(blocked.json().error,'quota_records');
    assert.deepEqual(blocked.json().details,{usage:2,limit:2,additional:1});assert.match(blocked.json().message,/当前 2 条，上限 2 条/);
    const usage=(await f.self(a.headers)).usage;
    assert.deepEqual(usage,{records:2,attachmentBytes:0,limits:f.hub.limits});
    assert.equal((await f.self(a.headers)).records,2);
    const store=f.hub.tenant(a.id).store;
    assert.equal((store.db.prepare('SELECT COUNT(*) AS n FROM records').get() as any).n,usage.records);
    assert.equal((await f.app.inject({url:'/v1/records?archived=true',headers:a.headers})).json().records.length,2);
    assert.equal((await f.save(b.headers,'three')).statusCode,200);
    assert.equal((await f.self(b.headers)).usage.records,1);
  }finally{await f.clean();}
});

test('附件配额按实际字节计数，重传不重复计费，拒绝前不落盘且独立账号不受影响',async()=>{
  const f=fixture({attachmentBytes:png.length*2});try {
    const a=f.account(),b=f.account();
    assert.equal((await f.upload(a.headers,'photo-1')).statusCode,200);
    assert.equal((await f.self(a.headers)).usage.attachmentBytes,png.length);
    assert.equal((await f.upload(a.headers,'photo-1')).statusCode,200);
    assert.equal((await f.upload(a.headers,'photo-2')).statusCode,200);
    const conflict=await f.upload(a.headers,'photo-1',Buffer.concat([png,Buffer.from([2])]));
    assert.equal(conflict.statusCode,409);assert.equal(conflict.json().error,'attachment_conflict');
    const denied=await f.upload(a.headers,'photo-3');
    assert.equal(denied.statusCode,413);assert.equal(denied.json().error,'quota_storage');
    assert.deepEqual(denied.json().details,{usage:18,limit:18,additional:9});assert.match(denied.json().message,/当前 18 字节，上限 18 字节/);
    assert.equal(existsSync(resolve(f.hub.directory(a.id),'attachments','photo-3')),false);
    assert.deepEqual((await f.app.inject({url:'/v1/attachments/photo-1',headers:a.headers})).rawPayload,png);
    const usage=(await f.self(a.headers)).usage;
    assert.equal(usage.attachmentBytes,18);
    assert.equal((f.hub.tenant(a.id).store.db.prepare('SELECT SUM(bytes) AS n FROM attachments').get() as any).n,usage.attachmentBytes);
    assert.equal((await f.upload(b.headers,'photo-3')).statusCode,200);
    // The existing single-image body limit is still 25 MiB even with a larger storage quota.
    const large=await f.upload(b.headers,'too-large',Buffer.concat([png,Buffer.alloc(25*1024*1024)]));
    assert.equal(large.statusCode,413);assert.equal(large.json().error,'payload_too_large');
  }finally{await f.clean();}
});

test('已有账号超过记录或存储上限时 REST/MCP 只读仍可用，所有业务写入被拒且可删除账号',async()=>{
  for(const resource of ['records','attachmentBytes'] as const) {
    const f=fixture({[resource]:1});try {
      const a=f.account(2,png.length),expected=resource==='records'?'quota_records':'quota_storage',status=resource==='records'?409:413;
      for(const url of ['/v1/records','/v1/sync','/v1/export','/v1/status','/v1/accounts/self'])assert.equal((await f.app.inject({url,headers:a.headers})).statusCode,200,url);
      assert.equal((await f.app.inject({url:'/v1/attachments/seed-image',headers:a.headers})).statusCode,200);
      assert.deepEqual((await f.self(a.headers)).usage,{records:2,attachmentBytes:png.length,limits:f.hub.limits});
      const read=await f.mcp(a.agentHeaders,'get_record',{id:'seed-0'});assert.equal(read.statusCode,200,read.body);assert.equal(read.json().result.structuredContent.id,'seed-0');
      const tools=await f.app.inject({method:'POST',url:'/mcp',headers:{...a.agentHeaders,accept:'application/json, text/event-stream'},payload:{jsonrpc:'2.0',id:2,method:'tools/list'}});
      assert.equal(tools.statusCode,200,tools.body);assert.ok(tools.json().result.tools.length>0);
      for(const response of [
        await f.save(a.headers,'seed-0',1,'update'),await f.upload(a.headers,'new-image'),
        await f.app.inject({method:'POST',url:'/v1/tasks',headers:a.headers,payload:{prompt:'任务',requestID:'task'}}),
        await f.app.inject({method:'POST',url:'/v1/pairing',headers:a.headers,payload:{name:'设备',role:'owner'}}),
        await f.app.inject({method:'POST',url:'/v1/accounts/agent-code',headers:a.headers,payload:{name:'Agent'}}),
      ]){assert.equal(response.statusCode,status,response.body);assert.equal(response.json().error,expected);}
      for(const [name,args] of [
        ['begin_external_task',{prompt:'只读任务',provider:'codex',requestID:'begin'}],
        ['save_page',{...record('mcp-write')}],
        ['archive_record',{id:'seed-0',expectedVersion:1,requestID:'archive'}],
      ] as const) {
        const response=await f.mcp(a.agentHeaders,name,args);
        assert.equal(response.statusCode,200,response.body);assert.equal(response.json().result.isError,true);
        assert.equal(JSON.parse(response.json().result.content[0].text).error,expected);
      }
      assert.equal(f.hub.tenant(a.id).store.getRecord('seed-0').version,1);
      assert.equal(f.hub.tenant(a.id).store.listTasks().length,0);
      assert.equal((await f.app.inject({method:'DELETE',url:'/v1/accounts/self',headers:a.headers})).statusCode,200);
    }finally{await f.clean();}
  }
});

test('MCP 新增记录也受配额约束；导入逐条写入不会穿透缓存',async()=>{
  const f=fixture({records:1});try {
    const a=f.account();
    const begun=await f.mcp(a.agentHeaders,'begin_external_task',{prompt:'保存笔记',provider:'codex',requestID:'begin'});
    assert.equal(begun.statusCode,200,begun.body);const taskID=begun.json().result.structuredContent.task.id;
    const first=await f.mcp(a.agentHeaders,'save_page',{...record('mcp-1'),taskID});
    assert.equal(first.json().result.structuredContent.id,'mcp-1',first.body);
    const denied=await f.mcp(a.agentHeaders,'save_page',{...record('mcp-2'),taskID});
    assert.equal(denied.json().result.isError,true,denied.body);assert.equal(JSON.parse(denied.json().result.content[0].text).error,'quota_records');
    const b=f.account();
    const csv='Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n2026-10-20 10:00:00,第一天,Bench Press,1,20,10\n2026-10-21 10:00:00,第二天,Bench Press,1,20,10\n';
    const imported=await f.app.inject({method:'POST',url:'/v1/import',headers:b.headers,payload:{source:'strong',csv}});
    assert.equal(imported.statusCode,409,imported.body);assert.equal(imported.json().error,'quota_records');
    assert.equal((await f.self(b.headers)).usage.records,1);
  }finally{await f.clean();}
});

test('限流使用滑动窗口，REST、MCP、管理端点和不同设备共享额度，拒绝不延长窗口',async()=>{
  let time=100000;
  const f=fixture({requestsPerMinute:3},()=>time,1);try {
    const a=f.account(),b=f.account();
    const second=f.hub.tenant(a.id).store.createClient('第二台手机','owner');
    const secondHeaders={authorization:'Bearer '+a.id+'.'+second.token};
    assert.equal((await f.app.inject({url:'/v1/records',headers:a.headers})).statusCode,200);
    time+=30000;
    assert.equal((await f.mcp(a.agentHeaders,'get_context')).statusCode,200);
    time+=10000;
    assert.equal((await f.app.inject({url:'/v1/accounts/self',headers:secondHeaders})).statusCode,200);
    // Opening B evicts A's tenant app. Reopening A must retain its account bucket.
    assert.equal((await f.app.inject({url:'/v1/records',headers:b.headers})).statusCode,200);
    const denied=await f.mcp(a.agentHeaders,'get_context');
    assert.equal(denied.statusCode,429,denied.body);assert.equal(denied.json().error,'rate_limited');assert.equal(denied.headers['retry-after'],'20');
    assert.deepEqual(denied.json().details,{usage:3,limit:3,retryAfter:20});assert.match(denied.json().message,/已使用 3 次，上限 3 次/);
    time+=19001;
    assert.equal((await f.app.inject({url:'/v1/records',headers:a.headers})).headers['retry-after'],'1');
    time+=999;
    assert.equal((await f.app.inject({url:'/v1/records',headers:a.headers})).statusCode,200);
    const stillFull=await f.app.inject({url:'/v1/accounts/self',headers:a.headers});
    assert.equal(stillFull.statusCode,429);assert.equal(stillFull.headers['retry-after'],'30');
    // Wrong credentials cannot spend a victim account's remaining request quota.
    assert.equal((await f.app.inject({url:'/v1/records',headers:{authorization:'Bearer '+b.id+'.wrong'}})).statusCode,401);
    assert.equal((await f.app.inject({url:'/v1/records',headers:b.headers})).statusCode,200);
  }finally{await f.clean();}
});

test('Apple 登录和邀请配对计入同一账号限流',async()=>{
  const f=fixture({requestsPerMinute:1});try {
    const login=await f.app.inject({method:'POST',url:'/v1/accounts/apple',payload:{identityToken:'login-quota-test'}});
    assert.equal(login.statusCode,200,login.body);
    const limited=await f.app.inject({url:'/v1/accounts/self',headers:{authorization:'Bearer '+login.json().token}});
    assert.equal(limited.statusCode,429);assert.ok(Number(limited.headers['retry-after'])>0);
    const a=f.account(),pairing=f.hub.tenant(a.id).store.createPairing('新手机','owner');
    const request={method:'POST' as const,url:'/v1/pair',payload:{code:a.id+'.'+pairing.code,nonce:'n'.repeat(32),deviceKind:'phone'}};
    assert.equal((await f.app.inject(request)).statusCode,200);
    assert.equal((await f.app.inject(request)).statusCode,429);
  }finally{await f.clean();}
});

test('用量缓存跟随事务回滚与其他连接提交；本机 createApp 不读取托管配额环境变量',async()=>{
  const f=fixture({records:2});try {
    const a=f.account(),store=f.hub.tenant(a.id).store;
    assert.equal((await f.self(a.headers)).usage.records,0);
    // A database constraint failure occurs after the record insert and cache increment.
    assert.throws(()=>store.saveRecord(record('rollback') as any,{actor:{...a.owner,name:null as any}}),/NOT NULL/);
    assert.equal((await f.self(a.headers)).usage.records,0);
    assert.equal((await f.save(a.headers,'persisted')).statusCode,200);
    const db=new DatabaseSync(resolve(f.hub.directory(a.id),'workspace.sqlite'));
    try {db.prepare("INSERT INTO records SELECT 'external',kind,data,version,archived,created_at,updated_at FROM records WHERE id='persisted'").run();}finally{db.close();}
    assert.equal((await f.self(a.headers)).usage.records,2);
    assert.equal((await f.save(a.headers,'over')).json().error,'quota_records');
  }finally{await f.clean();}
  const root=mkdtempSync(resolve(tmpdir(),'boji-local-quota-'));
  const previous={records:process.env.BOJI_QUOTA_RECORDS,storage:process.env.BOJI_QUOTA_ATTACHMENT_BYTES,rate:process.env.BOJI_REQUESTS_PER_MINUTE};
  process.env.BOJI_QUOTA_RECORDS='0';process.env.BOJI_QUOTA_ATTACHMENT_BYTES='0';process.env.BOJI_REQUESTS_PER_MINUTE='1';
  const store=new Store(root),app=createApp(store),owner=store.createClient('本机','owner'),headers={authorization:'Bearer '+owner.token};
  try {
    for(let i=0;i<4;i++)assert.equal((await app.inject({method:'POST',url:'/v1/records',headers,payload:record('local-'+i)})).statusCode,200);
    assert.equal((await app.inject({method:'PUT',url:'/v1/attachments/local-photo',headers:{...headers,'content-type':'image/png'},payload:png})).statusCode,200);
    assert.equal((await app.inject({url:'/v1/records',headers})).json().records.length,4);
  }finally{
    await app.close();rmSync(root,{recursive:true,force:true});
    for(const [key,value] of Object.entries({BOJI_QUOTA_RECORDS:previous.records,BOJI_QUOTA_ATTACHMENT_BYTES:previous.storage,BOJI_REQUESTS_PER_MINUTE:previous.rate}))if(value===undefined)delete process.env[key];else process.env[key]=value;
  }
});

test('连续读写沿用 SQL 聚合缓存，写入增量立即反映用量，不逐请求扫描附件表',async(t)=>{
  const f=fixture();try {
    const a=f.account(),store=f.hub.tenant(a.id).store,prepare=store.db.prepare.bind(store.db);
    let aggregates=0;
    t.mock.method(store.db,'prepare',(sql:string)=>{
      if(sql==='SELECT COUNT(*) AS n FROM records'||sql==='SELECT COALESCE(SUM(bytes),0) AS n FROM attachments')aggregates++;
      return prepare(sql);
    });
    for(let i=0;i<5;i++)assert.equal((await f.self(a.headers)).usage.records,0);
    assert.equal(aggregates,2);
    for(let i=0;i<3;i++) {
      assert.equal((await f.save(a.headers,'cached-'+i)).statusCode,200);
      assert.equal((await f.upload(a.headers,'cached-photo-'+i)).statusCode,200);
      const usage=(await f.self(a.headers)).usage;
      assert.equal(usage.records,i+1);assert.equal(usage.attachmentBytes,(i+1)*png.length);
    }
    assert.equal(aggregates,2);
  }finally{await f.clean();}
});

test('托管配额默认值、环境变量覆盖与显式测试参数；无效配置启动即拒绝',async()=>{
  const keys=['BOJI_QUOTA_RECORDS','BOJI_QUOTA_ATTACHMENT_BYTES','BOJI_REQUESTS_PER_MINUTE'] as const;
  const previous=keys.map(key=>process.env[key]),root=mkdtempSync(resolve(tmpdir(),'boji-quota-config-'));
  try {
    for(const key of keys)delete process.env[key];
    let hub=new AccountHub(root);
    assert.deepEqual(hub.limits,{records:20000,attachmentBytes:1024**3,requestsPerMinute:600});await hub.close();
    process.env.BOJI_QUOTA_RECORDS='5';process.env.BOJI_QUOTA_ATTACHMENT_BYTES='99';process.env.BOJI_REQUESTS_PER_MINUTE='7';
    hub=new AccountHub(root);assert.deepEqual(hub.limits,{records:5,attachmentBytes:99,requestsPerMinute:7});await hub.close();
    hub=new AccountHub(root,{limits:{records:2}});assert.equal(hub.limits.records,2);assert.equal(hub.limits.attachmentBytes,99);await hub.close();
    for(const value of ['-1','1.5','NaN','Infinity','9007199254740992']){process.env.BOJI_QUOTA_RECORDS=value;assert.throws(()=>new AccountHub(root),/配额配置无效/);}
  }finally{
    keys.forEach((key,i)=>{if(previous[i]===undefined)delete process.env[key];else process.env[key]=previous[i];});rmSync(root,{recursive:true,force:true});
  }
});
