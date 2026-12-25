import { randomUUID } from 'node:crypto';
import { setTimeout as sleep } from 'node:timers/promises';
import { z } from 'zod';
import { computerProvider,computerDevice,type ComputerDevice,type ComputerProvider,type ComputerJob } from '../service/computer-contract.js';
import { agentState,runAgent } from './computer-agent.js';
import { runPickup } from './pickup.js';

export const configSchema=z.object({url:z.string().url(),devices:z.array(computerDevice).min(1).max(computerProvider.options.length)}).strict();
export type ComputerConfig=z.infer<typeof configSchema>;
export function baseURL(value:string){
  const url=new URL(value);
  const local=['127.0.0.1','localhost','[::1]'].includes(url.hostname);
  if(url.username||url.password||url.hash||url.search||!(url.protocol==='https:'||local&&url.protocol==='http:'))
    throw new Error('仅允许 HTTPS 或本机测试服务。');
  return url.toString().replace(/\/$/,'');
}

class RequestError extends Error{
  constructor(readonly status:number){super('HTTP '+status);}
}
async function post(url:string,path:string,body:object,signal:AbortSignal,token?:string){
  const response=await fetch(url+'/v1/computers/'+path,{method:'POST',redirect:'error',
    signal:AbortSignal.any([signal,AbortSignal.timeout(10000)]),
    headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
  if(!response.ok){await response.body?.cancel();throw new RequestError(response.status);}
  return response.json() as Promise<any>;
}
export async function pairComputer(url:string,name:string,providers:ComputerProvider[],signal:AbortSignal,
  show:(invite:{url:string;check:string;expiresAt:string})=>Promise<void>, scanned?:()=>void,anchor?:ComputerDevice){
  url=baseURL(url);
  const {code,deviceKey,check,expiresAt}=anchor?await post(url,'offer',{providers},signal,anchor.token)
    :await post(url,'start',{name,providers},signal);
  await show({url:'boji://computer?code='+encodeURIComponent(code),check,expiresAt});
  const end=Date.now()+300000;
  while(Date.now()<end){
    await sleep(anchor?4000:2000,undefined,{signal});
    try{
      const result=await post(url,'poll',{code,deviceKey},signal);
      if(result.scanned&&scanned){scanned();scanned=undefined;}
      if(result.status==='paired'){
        const config=configSchema.parse({url,devices:result.devices});
        if(config.devices.some(d=>!providers.includes(d.provider)))throw new Error('unexpected provider');
        return config;
      }
    }catch(e){
      if(signal.aborted||e instanceof RequestError&&e.status<500&&e.status!==429||e instanceof z.ZodError)throw e;
    }
  }
  throw new Error('配对超时');
}

export async function listenComputer(endpoint:string,device:ComputerDevice,parent:AbortSignal,
  adapters={state:agentState,run:runAgent},report?:(state:string)=>void,discover?:()=>void){
  const url=baseURL(endpoint),stop=new AbortController();
  const signal=AbortSignal.any([parent,stop.signal]);
  const call=async(path:string,body:object,s=signal)=>{
    try{return await post(url,path,body,s,device.token);}
    catch(e){if(e instanceof RequestError&&e.status===401)stop.abort();throw e;}
  };
  let nextCheck=0,ready=false;
  async function handle(job:ComputerJob){
    const {taskID,leaseToken,snapshot}=job,lease={taskID,leaseToken};
    const cancelled=new AbortController();
    const deadline=AbortSignal.timeout(120000);
    const active=AbortSignal.any([signal,cancelled.signal,deadline]);
    let last=Date.now(),renewing=false;
    const timer=setInterval(async()=>{
      if(active.aborted||renewing)return;
      renewing=true;
      try{await call('lease',lease,active);last=Date.now();}
      catch(e){
        if(Date.now()-last>30000||e instanceof RequestError&&[401,403,409].includes(e.status))cancelled.abort();
      }finally{renewing=false;}
    },5000);
    try{
      if(job.provider!==device.provider)throw new Error('agent_error');
      const answer=await adapters.run(job,active);
      active.throwIfAborted();
      const body={...lease,requestID:randomUUID(),baseVersion:snapshot.baseVersion,answer};
      // Replay only the delivery, never a model call on a lost HTTP response.
      for(let n=0;;n++){
        try{await call('finish',body,active);break;}
        catch(e){
          if(n>=2||e instanceof RequestError&&e.status<500&&e.status!==429)throw e;
          await sleep(500*(n+1),undefined,{signal:active});
        }
      }
    }catch(e){
      if(!signal.aborted&&!cancelled.signal.aborted){
        const reason=deadline.aborted?'timeout':e instanceof RequestError&&e.status===409?'progress_changed':
          e instanceof Error&&e.message==='invalid_output'?'invalid_output':'agent_error';
        await call('fail',{...lease,reason}).catch(()=>{});
      }
    }finally{clearInterval(timer);cancelled.abort();nextCheck=0;}
  }
  await runPickup({url,token:device.token,signal,discover,updatesPath:'/v1/computers/updates',
    onError:()=>{report?.('offline');nextCheck=0;if(!signal.aborted)console.error(device.provider+' 暂时无法连接服务，稍后重试。');},
    check:async()=>{
      if(Date.now()>=nextCheck){
        ready=false;
        const state=await adapters.state(device.provider);
        const identity=await call('heartbeat',{state});
        if(identity.id!==device.id||identity.provider!==device.provider){stop.abort();return false;}
        report?.(identity.paused?'paused':state);
        if(identity.discover)discover?.();
        ready=state==='ready'&&!identity.paused;
        nextCheck=Date.now()+9000;
      }
      if(!ready||signal.aborted)return false;
      const {job}=await call('claim',{});
      if(!job)return false;
      report?.('busy');
      await handle(job);
      return true;
    }
  });
  if(stop.signal.aborted)report?.("revoked");
  if(stop.signal.aborted)console.error(device.provider+' 配对失效，已停止接手。');
}
