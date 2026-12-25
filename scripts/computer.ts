import { execFileSync } from 'node:child_process';
import { readFileSync,writeFileSync,existsSync,renameSync } from 'node:fs';
import { hostname } from 'node:os';
import QRCode from 'qrcode';
import { computerProvider,computerLabels,type ComputerDevice } from '../service/computer-contract.js';
import { agentState,locate } from '../worker/computer-agent.js';
import { configSchema,listenComputer,pairComputer,type ComputerConfig } from '../worker/computer.js';

const service='com.boji.computer.v1',file=process.env.BOJI_COMPUTER_CONFIG;
const stop=new AbortController();
for(const s of ['SIGINT','SIGTERM'] as const)process.on(s,()=>stop.abort());
function load(){
  const contents=file?readFileSync(file,'utf8'):Buffer.from(execFileSync('/usr/bin/security',
    ['find-generic-password','-s',service,'-a','boji','-w'],{encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim(),'base64').toString();
  return configSchema.parse(JSON.parse(contents));
}
function save(config:ComputerConfig,previous?:ComputerConfig){
  if(previous&&JSON.stringify(load())!==JSON.stringify(previous))throw new Error('connection changed');
  const contents=JSON.stringify(config);
  if(file){
    const path=previous?file+'.'+process.pid+'.tmp':file;
    writeFileSync(path,contents,{mode:0o600,flag:'wx'});
    if(previous)renameSync(path,file);
  }
  else{
    const encoded=Buffer.from(contents).toString('base64');
    execFileSync('/usr/bin/security',['-i'],{input:'add-generic-password '+(previous?'-U ':'')+'-s '+service+' -a boji -w '+encoded+'\n',stdio:['pipe','ignore','ignore']});
    if(JSON.stringify(load())!==contents)throw new Error('save failed');
  }
}
function emit(event:object){process.stdout.write(JSON.stringify(event)+'\n');}
async function detect(devices:ComputerDevice[]=[]){
  const candidates=computerProvider.options.filter(p=>!devices.some(d=>d.provider===p)&&locate(p));
  const states=await Promise.all(candidates.map(p=>agentState(p)));
  return candidates.filter((_,i)=>states[i]==='ready');
}

async function serve(config:ComputerConfig,ui=false){
  const online=new Set<string>(),listeners=new Set<Promise<void>>();
  let checking=false,nextCheck=0;
  function discover(){
    if(checking||Date.now()<nextCheck||stop.signal.aborted)return;
    const anchor=config.devices.find(d=>online.has(d.id));
    if(!anchor)return;
    checking=true;
    void addAgents(anchor).finally(()=>{checking=false;nextCheck=Date.now()+15000;});
  }
  async function addAgents(anchor:ComputerDevice){
    try{
      const candidates=await detect(config.devices);
      if(!candidates.length)return;
      const added=await pairComputer(config.url,'',candidates,stop.signal,async()=>{},undefined,anchor);
      const next=configSchema.parse({url:config.url,devices:[...config.devices,...added.devices]});
      save(next,config);
      config=next;
      if(ui)emit({type:'paired',providers:config.devices.map(d=>d.provider)});
      added.devices.forEach(start);
    }catch{
      // An old server, expired offer or lost connection must not stop a paired Agent.
      if(!stop.signal.aborted)console.error('本轮未添加新 Agent，保留已有连接。');
    }
  }
  function start(device:ComputerDevice){
    const listener=listenComputer(config.url,device,stop.signal,undefined,state=>{
      if(['offline','revoked','paused'].includes(state))online.delete(device.id);
      else online.add(device.id);
      if(ui)emit({type:'state',provider:device.provider,state});
    },discover).finally(()=>{listeners.delete(listener);online.delete(device.id);});
    listeners.add(listener);
  }
  config.devices.forEach(start);
  while(listeners.size)await Promise.race(listeners);
}
async function desktop(){
  process.stdin.resume();
  process.stdin.on('end',()=>stop.abort());
  process.stdout.on('error',()=>stop.abort());
  let config:ComputerConfig|undefined;
  if(file?existsSync(file):true){
    try{config=load();}catch(e){
      if(file||(e as {status?:number}).status!==44)throw e;
    }
  }
  if(!config){
    if(process.argv.includes('--background')){emit({type:'unpaired'});return;}
    const selected=await detect();
    if(!selected.length)throw new Error('login');
    const name=hostname().replace(/\.local$/,'').slice(0,48)||'Mac';
    config=await pairComputer(process.env.BOJI_SERVICE_URL??'https://getboji.com/phone',name,selected,stop.signal,async invite=>{
      emit({type:'invite',name,providers:selected,...invite});
    },()=>emit({type:'scanned'}));
    save(config);
  }
  emit({type:'paired',providers:config.devices.map(d=>d.provider)});
  await serve(config,true);
}
async function main(){
  const cmd=process.argv[2]??'run';
  if(cmd==='desktop'){
    try{await desktop();}
    catch(e){
      if(!stop.signal.aborted)emit({type:'error',state:e instanceof Error&&e.message==='login'?'login':'retry'});
    }finally{process.stdin.pause();stop.abort();}
    return;
  }
  if(cmd==='doctor'){
    for(const provider of computerProvider.options)console.log(computerLabels[provider],await agentState(provider));
    return;
  }
  let config:ComputerConfig;
  if(cmd==='pair'){
    if(file?existsSync(file):(()=>{try{load();return true;}catch{return false;}})()){
      console.error('已有电脑凭据，请先核对原连接。');process.exitCode=1;return;
    }
    const selected=await detect();
    if(!selected.length){console.error('请先安装并登录支持的 Agent 命令行工具。');process.exitCode=1;return;}
    config=await pairComputer(process.env.BOJI_SERVICE_URL??'https://getboji.com/phone',
      hostname().replace(/\.local$/,'').slice(0,48)||'Mac',selected,stop.signal,async invite=>{
        console.log(await QRCode.toString(invite.url,{type:'terminal',small:true}));
        console.log('在波吉扫码后核对 '+invite.check+'，五分钟有效。');
      });
    save(config);
    console.log('配对已保存。');
  }else if(cmd==='run')config=load();
  else{console.error('用法：pnpm computer doctor | pair | run');process.exitCode=1;return;}
  await serve(config);
}
main().catch(()=>{if(!stop.signal.aborted){console.error('无法启动电脑连接，请检查账号、配对有效期和钥匙串。');process.exitCode=1;}stop.abort();});
