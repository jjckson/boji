import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { dataRoot, runtimeRoot } from './paths.js';
import { Store } from './store.js';
import { createApp } from './app.js';

const root=dataRoot;
const store=new Store(root);
// The public gateway root comes from the environment or from the file install:public writes,
// read on each request so installing the gateway later needs no service restart.
const publicBase=()=>{
  if(process.env.BOJI_PUBLIC_ISSUER)return process.env.BOJI_PUBLIC_ISSUER;
  try{return readFileSync(resolve(runtimeRoot,'public-issuer'),'utf8').trim()||null;}catch{return null;}
};
const app=createApp(store,{agentLinks:{publicBase}});
const port=Number(process.env.BOJI_PORT??8787),host=process.env.BOJI_HOST??'127.0.0.1';
await app.listen({port,host});
console.log('波吉资料服务已启动：'+host+':'+port+'；资料目录：'+root);
for(const signal of ['SIGINT','SIGTERM'] as const) process.on(signal,()=>{void app.close().then(()=>process.exit(0));});
