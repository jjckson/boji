import { resolve } from 'node:path';
import { AccountHub, createHostedApp } from './hub.js';
import { configuredEmailSender } from './email-identity.js';
import { dataRoot, runtimeRoot } from './paths.js';
import {startChatGPT} from './chatgpt/launch.js';

// The legacy store remains in place; old phones, invitations and OAuth grants keep working.
const hub=new AccountHub(resolve(runtimeRoot,'accounts-hub'),{legacyRoot:dataRoot,maxOpen:20,agentLinkBase:process.env.BOJI_PUBLIC_ISSUER});
const emailSender=configuredEmailSender();
const app=createHostedApp(hub,{trustProxy:'127.0.0.1',emailSender,mcpURL:process.env.BOJI_PUBLIC_ISSUER?process.env.BOJI_PUBLIC_ISSUER+'/mcp':undefined});
const stopPlugin=startChatGPT(hub,emailSender);
await app.listen({port:Number(process.env.BOJI_PORT??8787),host:process.env.BOJI_HOST??'127.0.0.1'});
for(const signal of ['SIGINT','SIGTERM'] as const)process.once(signal,async()=>{await stopPlugin?.();await app.close();process.exit(0);});
