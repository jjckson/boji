import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { createServer } from 'node:http';
import { generateKeyPairSync, sign, randomBytes, createHash } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { AccountHub, createHostedApp } from '../service/hub.js';
import { AppleIdentityVerifier, type IdentityVerifier } from '../service/apple-identity.js';
import { PublicAuth } from '../service/public-auth.js';
import { publicGateway } from '../service/public-gateway.js';

const b64url=(value:Buffer|string)=>Buffer.from(value).toString('base64url');
function fakeVerifier():IdentityVerifier {
  // Tokens look like "fake:<subject>"; the real verifier is covered separately below.
  return {async verify(token){ if(!token.startsWith('fake:'))throw new Error('bad token'); return {sub:token.slice(5),emailVerified:true}; }};
}
function fixture(options:{publicAuth?:PublicAuth,mcpURL?:string}={}) {
  const root=mkdtempSync(resolve(tmpdir(),'boji-hub-test-')),hub=new AccountHub(root,{maxOpen:2}),app=createHostedApp(hub,{verifier:fakeVerifier(),...options});
  const login=async(subject:string,deviceName='测试手机')=>{
    const response=await app.inject({method:'POST',url:'/v1/accounts/apple',payload:{identityToken:'fake:'+subject,deviceName}});
    assert.equal(response.statusCode,200,response.body);
    return response.json() as {accountID:string,newAccount:boolean,id:string,token:string};
  };
  return {root,hub,app,login,clean:async()=>{await app.close();rmSync(root,{recursive:true,force:true});}};
}
test('Apple 登录建立账号，每个账号的资料互不可见，凭据带账号前缀',async()=>{
  const f=fixture();try{
    const a=await f.login('user-a'),b=await f.login('user-b');
    assert.equal(a.newAccount,true);assert.notEqual(a.accountID,b.accountID);assert.ok(a.token.startsWith(a.accountID+'.'));
    assert.ok(existsSync(resolve(f.root,'accounts',a.accountID,'workspace.sqlite')));
    const headersA={authorization:'Bearer '+a.token},headersB={authorization:'Bearer '+b.token};
    const saved=await f.app.inject({method:'POST',url:'/v1/records',headers:headersA,payload:{id:'note-a',kind:'page',data:{title:'A 的笔记',category:'note',body:'只属于 A',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'save-a'}});
    assert.equal(saved.statusCode,200,saved.body);assert.equal(saved.json().version,1);
    assert.equal((await f.app.inject({url:'/v1/records/note-a',headers:headersA})).statusCode,200);
    assert.equal((await f.app.inject({url:'/v1/records/note-a',headers:headersB})).statusCode,404);
    assert.equal((await f.app.inject({url:'/v1/records',headers:headersB})).json().records.length,0);
    // Same subject logs in again on a second device: same account, new device credential.
    const again=await f.login('user-a','第二台手机');
    assert.equal(again.accountID,a.accountID);assert.equal(again.newAccount,false);assert.notEqual(again.id,a.id);
    const self=await f.app.inject({url:'/v1/accounts/self',headers:{authorization:'Bearer '+again.token}});
    assert.equal(self.json().records,1);assert.equal(self.json().clients,2);
    // Wrong or missing credentials never reach an account.
    assert.equal((await f.app.inject({url:'/v1/records'})).statusCode,401);
    assert.equal((await f.app.inject({url:'/v1/records',headers:{authorization:'Bearer '+a.accountID+'.wrong'}})).statusCode,401);
    assert.equal((await f.app.inject({url:'/v1/records',headers:{authorization:'Bearer a0000000000000000000000000000000.x'}})).statusCode,401);
    assert.equal((await f.app.inject({url:'/v1/records',headers:{...headersA,origin:'https://evil.test'}})).statusCode,403);
    // Streaming and the MCP endpoint are forwarded to the account's app too.
    const status=await f.app.inject({url:'/v1/status',headers:headersA});assert.equal(status.json().agentPaused,false);
    const mcp=await f.app.inject({method:'POST',url:'/mcp',headers:{...headersA,'content-type':'application/json',accept:'application/json, text/event-stream'},payload:{jsonrpc:'2.0',id:1,method:'initialize',params:{protocolVersion:'2025-03-26',capabilities:{},clientInfo:{name:'t',version:'1'}}}});
    assert.equal(mcp.statusCode,200,mcp.body);assert.match(mcp.body,/boji-workspace/);
  }finally{await f.clean();}
});
test('额外设备用带前缀的配对码配对；删除账号后目录移除、凭据失效、重新登录为空账号',async()=>{
  const f=fixture();try{
    const a=await f.login('user-a');const headers={authorization:'Bearer '+a.token};
    const pairing=await f.app.inject({method:'POST',url:'/v1/pairing',headers,payload:{name:'iPad','role':'owner'}});
    assert.equal(pairing.statusCode,200,pairing.body);assert.ok(pairing.json().code.startsWith(a.accountID+'.'));
    const nonce=randomBytes(32).toString('base64url');
    const paired=await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:pairing.json().code,nonce,deviceKind:'phone'}});
    assert.equal(paired.statusCode,200,paired.body);assert.ok(paired.json().token.startsWith(a.accountID+'.'));
    const retry=await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:pairing.json().code,nonce,deviceKind:'phone'}});
    assert.deepEqual(retry.json(),paired.json());
    assert.equal((await f.app.inject({url:'/v1/records',headers:{authorization:'Bearer '+paired.json().token}})).statusCode,200);
    assert.equal((await f.app.inject({method:'POST',url:'/v1/pair',payload:{code:'nonsense'}})).statusCode,401);
    await f.app.inject({method:'POST',url:'/v1/records',headers,payload:{id:'note-a',kind:'page',data:{title:'笔记',category:'note',body:'',linkedRecordIDs:[],active:false},expectedVersion:0,requestID:'save-a'}});
    // 旧版 App 对空请求体也带 JSON 类型：返回 400（不是 500），账号保留；新版 App 不再这样发送。
    const legacyDelete=await f.app.inject({method:'DELETE',url:'/v1/accounts/self',headers:{authorization:'Bearer '+paired.json().token,'content-type':'application/json'}});
    assert.equal(legacyDelete.statusCode,400);
        assert.equal((await f.app.inject({method:'DELETE',url:'/v1/accounts/self',headers:{authorization:'Bearer '+paired.json().token}})).statusCode,200);
    assert.ok(!existsSync(resolve(f.root,'accounts',a.accountID)));
    assert.equal((await f.app.inject({url:'/v1/records',headers})).statusCode,401);
    const fresh=await f.login('user-a');
    assert.equal(fresh.accountID,a.accountID);assert.equal(fresh.newAccount,true);
    assert.equal((await f.app.inject({url:'/v1/records',headers:{authorization:'Bearer '+fresh.token}})).json().records.length,0);
  }finally{await f.clean();}
});
test('同时打开的账号超过上限时按最近使用关闭，重新访问自动重新打开',async()=>{
  const f=fixture();try{
    const tokens=[];for(const subject of ['account-one','account-two','account-three'])tokens.push((await f.login(subject)).token);
    for(const token of tokens)assert.equal((await f.app.inject({url:'/v1/status',headers:{authorization:'Bearer '+token}})).statusCode,200);
    assert.equal((f.hub as any).tenants.size,2);
    assert.equal((await f.app.inject({url:'/v1/status',headers:{authorization:'Bearer '+tokens[0]}})).statusCode,200);
  }finally{await f.clean();}
});
test('App 内生成的连接码可通过公网 OAuth 网关访问本账号的 MCP，且只看到本账号资料',async()=>{
  const root=mkdtempSync(resolve(tmpdir(),'boji-hub-public-')),server=createServer();
  await new Promise<void>(r=>server.listen(0,'127.0.0.1',r));
  const origin='http://127.0.0.1:'+(server.address() as any).port,issuer=origin+'/boji',resource=issuer+'/mcp';
  const auth=new PublicAuth(resolve(root,'oauth.sqlite'),issuer,resource);
  const hub=new AccountHub(resolve(root,'hub')),app=createHostedApp(hub,{verifier:fakeVerifier(),publicAuth:auth,mcpURL:resource});
  const address=await app.listen({host:'127.0.0.1',port:0});
  server.on('request',publicGateway(auth,address));
  try{
    const login=async(subject:string)=>(await app.inject({method:'POST',url:'/v1/accounts/apple',payload:{identityToken:'fake:'+subject}})).json() as {accountID:string,token:string};
    const a=await login('user-a'),b=await login('user-b');
    await app.inject({method:'POST',url:'/v1/records',headers:{authorization:'Bearer '+a.token},payload:{id:'note-a',kind:'page',data:{title:'A 的训练笔记',category:'note',body:'',linkedRecordIDs:[],active:true},expectedVersion:0,requestID:'save-a'}});
    await app.inject({method:'POST',url:'/v1/records',headers:{authorization:'Bearer '+b.token},payload:{id:'note-b',kind:'page',data:{title:'B 的训练笔记',category:'note',body:'',linkedRecordIDs:[],active:true},expectedVersion:0,requestID:'save-b'}});
    assert.equal((await app.inject({method:'POST',url:'/v1/accounts/agent-code',headers:{authorization:'Bearer '+b.token},payload:{name:'B 的 Claude'}})).statusCode,200);
    const issued=await app.inject({method:'POST',url:'/v1/accounts/agent-code',headers:{authorization:'Bearer '+a.token},payload:{name:'A 的 Claude'}});
    assert.equal(issued.statusCode,200,issued.body);assert.equal(issued.json().mcpURL,resource);
    // OAuth: register, authorize with the App-issued code, exchange, then call MCP through the gateway.
    const registration=await fetch(issuer+'/register',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({client_name:'测试客户端',redirect_uris:['http://127.0.0.1:9999/callback'],token_endpoint_auth_method:'none',grant_types:['authorization_code','refresh_token']})});
    const client=await registration.json() as any;
    const verifier=randomBytes(32).toString('base64url'),challenge=createHash('sha256').update(verifier).digest('base64url');
    const page=await fetch(issuer+'/authorize?'+new URLSearchParams({client_id:client.client_id,response_type:'code',code_challenge:challenge,code_challenge_method:'S256',redirect_uri:client.redirect_uris[0],resource,scope:'boji'}),{redirect:'manual'});
    const html=await page.text(),transaction=/name="transaction" value="([^"]+)"/.exec(html)![1]!,cookie=page.headers.get('set-cookie')!.split(';')[0]!;
    const consent=await fetch(origin+'/boji/consent',{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded',cookie,origin},body:new URLSearchParams({transaction,connection_code:issued.json().code,decision:'allow'}),redirect:'manual'});
    assert.equal(consent.status,302);
    const code=new URL(consent.headers.get('location')!).searchParams.get('code')!;
    const tokens=await (await fetch(issuer+'/token',{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded'},body:new URLSearchParams({grant_type:'authorization_code',code,code_verifier:verifier,client_id:client.client_id,redirect_uri:client.redirect_uris[0],resource})})).json() as any;
    assert.ok(tokens.access_token);
    const mcp=new Client({name:'hub-test',version:'1.0'});
    await mcp.connect(new StreamableHTTPClientTransport(new URL(resource),{requestInit:{headers:{authorization:'Bearer '+tokens.access_token}}}));
    try{
      const context=await mcp.callTool({name:'get_context',arguments:{}});
      const titles=JSON.stringify(context.structuredContent);
      assert.match(titles,/A 的训练笔记/);assert.doesNotMatch(titles,/B 的训练笔记/);
      // Writes still require an external task in the account; the agent identity is the one created in A.
      const begun=await mcp.callTool({name:'begin_external_task',arguments:{prompt:'读取笔记',provider:'claude',requestID:'begin-1'}});
      assert.equal(begun.isError,undefined);
      assert.equal(hub.tenant(a.accountID).store.listClients().some(c=>c.name==='A 的 Claude'),true);
      assert.equal(hub.tenant(b.accountID).store.listTasks().length,0);
    }finally{await mcp.close();}
  }finally{
    await new Promise<void>(r=>server.close(()=>r()));await app.close();auth.close();rmSync(root,{recursive:true,force:true});
  }
});
test('Apple 身份令牌按 JWKS 校验签名、签发者、受众、有效期与 nonce',async()=>{
  const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
  const jwk={...publicKey.export({format:'jwk'}),kid:'test-key',alg:'RS256',use:'sig'};
  let fetches=0;
  const verifier=new AppleIdentityVerifier(['com.example.app'],{fetch:(async()=>{fetches++;return new Response(JSON.stringify({keys:[jwk]}),{status:200,headers:{'content-type':'application/json'}});}) as typeof fetch});
  const mint=(claims:Record<string,unknown>,kid='test-key')=>{
    const header=b64url(JSON.stringify({alg:'RS256',kid})),payload=b64url(JSON.stringify({iss:'https://appleid.apple.com',aud:'com.example.app',exp:Math.floor(Date.now()/1000)+600,iat:Math.floor(Date.now()/1000),sub:'001234.abc',nonce:'n1',...claims}));
    return header+'.'+payload+'.'+b64url(sign('sha256',Buffer.from(header+'.'+payload),privateKey));
  };
  const identity=await verifier.verify(mint({email:'hidden@privaterelay.appleid.com',email_verified:'true'}),{nonce:'n1'});
  assert.equal(identity.sub,'001234.abc');assert.equal(identity.emailVerified,true);assert.equal(fetches,1);
  await verifier.verify(mint({}));assert.equal(fetches,1);
  for(const [claims,code] of [[{aud:'com.other.app'},'apple_token_invalid'],[{iss:'https://evil.test'},'apple_token_invalid'],[{exp:Math.floor(Date.now()/1000)-1},'apple_token_expired'],[{sub:''},'apple_token_invalid']] as const){
    await assert.rejects(verifier.verify(mint(claims)),(error:any)=>error.code===code);
  }
  await assert.rejects(verifier.verify(mint({}),{nonce:'other'}),(error:any)=>error.code==='apple_token_invalid');
  const tampered=mint({});await assert.rejects(verifier.verify(tampered.slice(0,-4)+'AAAA'),(error:any)=>error.code==='apple_token_invalid');
  await assert.rejects(verifier.verify(mint({},'unknown-key')),(error:any)=>error.code==='apple_token_invalid');assert.equal(fetches,2);
  await assert.rejects(verifier.verify('not-a-token'),(error:any)=>error.code==='apple_token_invalid');
});
