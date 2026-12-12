import { resolve } from 'node:path';
import { AccountHub, createHostedApp } from './hub.js';
import { AppleIdentityVerifier } from './apple-identity.js';
import { PublicAuth } from './public-auth.js';
import { publicGateway } from './public-gateway.js';
import { runtimeRoot } from './paths.js';

// Hosted entrypoint: the multi-account hub on BOJI_PORT and the OAuth MCP gateway on BOJI_PUBLIC_PORT,
// sharing one PublicAuth so App-issued connection codes work for the gateway.
const root=resolve(process.env.BOJI_HOSTED_ROOT??resolve(runtimeRoot,'hosted'));
const audiences=(process.env.BOJI_APPLE_AUDIENCE??'com.jakksey.boji.fitness').split(',').map(value=>value.trim()).filter(Boolean);
const issuer=process.env.BOJI_PUBLIC_ISSUER;
const port=Number(process.env.BOJI_PORT??8787),host=process.env.BOJI_HOST??'127.0.0.1',publicPort=Number(process.env.BOJI_PUBLIC_PORT??8788);
const auth=issuer?new PublicAuth(resolve(root,'public-auth','oauth.sqlite'),issuer,issuer+'/mcp'):undefined;
const hub=new AccountHub(root,{agentLinkBase:issuer});
const app=createHostedApp(hub,{verifier:new AppleIdentityVerifier(audiences),publicAuth:auth,mcpURL:issuer?issuer+'/mcp':undefined});
await app.listen({port,host});
console.log('波吉托管资料服务已启动：'+host+':'+port+'；账号目录：'+root);
const gateway=auth?publicGateway(auth,'http://'+(host==='0.0.0.0'?'127.0.0.1':host)+':'+port).listen(publicPort,'127.0.0.1',()=>console.log('波吉托管 Agent 网关已启动：'+issuer)):null;
if(!auth)console.log('未设置 BOJI_PUBLIC_ISSUER，Agent 网关未启动；App 内「连接 Agent」将提示不可用。');
for(const signal of ['SIGINT','SIGTERM'] as const)process.on(signal,()=>{gateway?.close();void app.close().then(()=>{auth?.close();process.exit(0);});});
