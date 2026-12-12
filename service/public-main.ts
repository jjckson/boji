import { resolve } from 'node:path';
import express from 'express';
import { PublicAuth } from './public-auth.js';
import { publicGateway } from './public-gateway.js';
import { runtimeRoot } from './paths.js';
const issuer=process.env.BOJI_PUBLIC_ISSUER;
if(!issuer)throw new Error('缺少 BOJI_PUBLIC_ISSUER。');
// Keep an old OAuth origin alive during a domain migration. Tokens remain bound
// to their original resource; an unknown Host never selects another gateway.
const issuers=[...new Set([issuer,...(process.env.BOJI_PUBLIC_ADDITIONAL_ISSUERS??'').split(',').map(value=>value.trim()).filter(Boolean)])];
const auths=issuers.map(value=>new PublicAuth(resolve(runtimeRoot,'public-auth','oauth.sqlite'),value,value+'/mcp'));
const gateways=new Map<string,ReturnType<typeof publicGateway>>();
for(const auth of auths){
  const host=new URL(auth.issuer).host;
  if(gateways.has(host))throw new Error('同一主机不能配置多个公网授权入口。');
  gateways.set(host,publicGateway(auth,process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787'));
}
const app=express();
app.use((req,res,next)=>{
  const gateway=gateways.get(req.get('host')??'');
  if(!gateway){res.status(421).json({error:'invalid_host'});return;}
  gateway(req,res,next);
});
const server=app.listen(Number(process.env.BOJI_PUBLIC_PORT??8788),'127.0.0.1',()=>console.log('波吉公网授权服务已启动。'));
for(const signal of ['SIGTERM','SIGINT'])process.on(signal,()=>server.close(()=>{for(const auth of auths)auth.close();process.exit(0);}));
