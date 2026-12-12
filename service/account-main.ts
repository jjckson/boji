import { resolve } from 'node:path';
import { AccountHub, createHostedApp } from './hub.js';
import { configuredEmailSender } from './email-identity.js';
import { dataRoot, runtimeRoot } from './paths.js';

// The legacy store remains in place; old phones, invitations and OAuth grants keep working.
const hub=new AccountHub(resolve(runtimeRoot,'accounts-hub'),{legacyRoot:dataRoot,maxOpen:20,agentLinkBase:process.env.BOJI_PUBLIC_ISSUER});
const app=createHostedApp(hub,{trustProxy:'127.0.0.1',emailSender:configuredEmailSender(),mcpURL:process.env.BOJI_PUBLIC_ISSUER?process.env.BOJI_PUBLIC_ISSUER+'/mcp':undefined});
await app.listen({port:Number(process.env.BOJI_PORT??8787),host:process.env.BOJI_HOST??'127.0.0.1'});
for(const signal of ['SIGINT','SIGTERM'] as const)process.on(signal,()=>{void app.close().then(()=>process.exit(0));});
