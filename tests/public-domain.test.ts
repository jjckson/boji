import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { createServer } from 'node:net';
import { request as httpRequest } from 'node:http';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { PublicAuth } from '../service/public-auth.js';

test('域名迁移分别发布新旧 OAuth 元数据，拒绝未知 Host 和跨域复用旧凭据', async () => {
  const root=mkdtempSync(resolve(tmpdir(),'boji-domain-'));
  const oldIssuer='https://legacy.example/boji',newIssuer='https://new.example/boji';
  const auth=new PublicAuth(resolve(root,'public-auth/oauth.sqlite'),oldIssuer,oldIssuer+'/mcp');
  const expires=Date.now()+60000,token='isolated-domain-migration-test-token';
  auth.put('grant','test-grant',{clientID:'test-client',upstreamID:'test-agent',upstreamToken:'isolated',expires,revoked:false,resource:oldIssuer+'/mcp'},expires);
  auth.put('access',createHash('sha256').update(token).digest('hex'),{clientID:'test-client',grantID:'test-grant'},expires);
  auth.close();
  const socket=createServer();await new Promise<void>(r=>socket.listen(0,'127.0.0.1',r));
  const port=(socket.address() as {port:number}).port;
  await new Promise<void>(r=>socket.close(()=>r()));
  const child=spawn(process.execPath,['--import','tsx',resolve('service/public-main.ts')],{
    env:{...process.env,BOJI_RUNTIME_DIR:root,BOJI_PUBLIC_ISSUER:newIssuer,BOJI_PUBLIC_ADDITIONAL_ISSUERS:oldIssuer,BOJI_PUBLIC_PORT:String(port),BOJI_SERVICE_URL:'http://127.0.0.1:9'},stdio:['ignore','pipe','pipe'],
  });
  let errors='';child.stderr.on('data',chunk=>{errors+=String(chunk);});
  try {
    await new Promise<void>((ready,reject)=>{
      const timer=setTimeout(()=>reject(new Error('Gateway did not start: '+errors)),10000);
      child.stdout.on('data',()=>{clearTimeout(timer);ready();});
      child.once('exit',code=>{clearTimeout(timer);reject(new Error('Gateway exited '+code+': '+errors));});
    });
    const request=(host:string,path:string,headers:Record<string,string>={})=>new Promise<Response>((done,reject)=>{
      const req=httpRequest({hostname:'127.0.0.1',port,path,headers:{host,...headers}},response=>{
        const chunks:Buffer[]=[];response.on('data',chunk=>chunks.push(Buffer.from(chunk)));
        response.on('end',()=>done(new Response(Buffer.concat(chunks),{status:response.statusCode!})));
      });req.on('error',reject);req.end();
    });
    for(const issuer of [newIssuer,oldIssuer]){
      const host=new URL(issuer).host;
      const metadata=await request(host,'/.well-known/oauth-authorization-server/boji');
      assert.equal(metadata.status,200);assert.equal((await metadata.json() as any).issuer,issuer);
      const resource=await request(host,'/.well-known/oauth-protected-resource/boji/mcp');
      assert.equal((await resource.json() as any).resource,issuer+'/mcp');
    }
    assert.equal((await request('unknown.example','/boji/health')).status,421);
    assert.equal((await request('new.example','/boji/mcp',{authorization:'Bearer '+token})).status,401);
  } finally {
    if(child.exitCode===null){child.kill('SIGTERM');await new Promise<void>(r=>child.once('exit',()=>r()));}
    rmSync(root,{recursive:true,force:true});
  }
});
