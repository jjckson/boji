import { mkdirSync, readFileSync, writeFileSync, existsSync, chmodSync, cpSync, renameSync, rmSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { execFileSync } from 'node:child_process';
import { setTimeout as wait } from 'node:timers/promises';
import { saveCredential, readCredential } from '../worker/credentials.js';
import { runtimeRoot } from '../service/paths.js';

const project=resolve('.'),root=runtimeRoot,application=resolve(root,'application');
const launchRoot=resolve(process.env.HOME??'','Library/LaunchAgents');
const logs=resolve(root,'logs');mkdirSync(logs,{recursive:true,mode:0o700});mkdirSync(launchRoot,{recursive:true});
const uid=String(process.getuid!()),node=process.execPath;
const serviceOnly=process.argv.includes('--service-only');
const local=process.argv.includes('--local')||serviceOnly;
const baseURL=process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787';
mkdirSync(application,{recursive:true,mode:0o700});
cpSync(resolve(project,'dist'),resolve(application,'dist'),{recursive:true});
cpSync(resolve(project,'package.json'),resolve(application,'package.json'));
const lock=readFileSync(resolve(project,'pnpm-lock.yaml'),'utf8'),stamp=resolve(application,'dependency-lock.txt');
if(!existsSync(stamp)||readFileSync(stamp,'utf8')!==lock){
  // Previous installers may have used links for scoped packages. Build a fresh
  // tree before switching, rather than copying a directory over a live symlink.
  const suffix=String(Date.now()),next=resolve(application,'.dependencies-next-'+suffix),previous=resolve(application,'.dependencies-previous-'+suffix),target=resolve(application,'node_modules');
  cpSync(resolve(project,'node_modules'),next,{recursive:true,verbatimSymlinks:true});
  const hadPrevious=existsSync(target);
  if(hadPrevious)renameSync(target,previous);
  try{renameSync(next,target);writeFileSync(stamp,lock,{mode:0o600});}
  catch(error){if(existsSync(target))rmSync(target,{recursive:true});if(hadPrevious)renameSync(previous,target);throw error;}
  // Keep the old tree for rollback until the installation has been verified.
  console.log('执行依赖已替换；原依赖保留于 '+previous);
}
function xml(text:string){return text.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');}
async function install(suffix:string,entry:string,env:Record<string,string>){
  const label='com.jakksey.boji.'+suffix,path=resolve(launchRoot,label+'.plist');
  if(existsSync(path)&&!readFileSync(path,'utf8').includes(xml(project)))throw new Error('已有另一份波吉执行端配置，请先核对原项目位置。');
  const out=resolve(logs,suffix+'.log'),err=resolve(logs,suffix+'.error.log');
  for(const log of [out,err]){if(!existsSync(log))writeFileSync(log,'',{mode:0o600});chmodSync(log,0o600);}
  const args=[node,resolve(application,entry)].map(value=>'<string>'+xml(value)+'</string>').join('');
  const environment=Object.entries({PATH:dirname(node)+':/usr/bin:/bin:/usr/sbin:/sbin',BOJI_SOURCE_PROJECT:project,...env}).map(([key,value])=>'<key>'+xml(key)+'</key><string>'+xml(value)+'</string>').join('');
  const plist='<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Label</key><string>'+label+'</string><key>ProgramArguments</key><array>'+args+'</array><key>WorkingDirectory</key><string>'+xml(application)+'</string><key>EnvironmentVariables</key><dict>'+environment+'</dict><key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>10</integer><key>StandardOutPath</key><string>'+xml(out)+'</string><key>StandardErrorPath</key><string>'+xml(err)+'</string></dict></plist>';
  writeFileSync(path,plist,{mode:0o600});
  try{execFileSync('/bin/launchctl',['bootout','gui/'+uid+'/'+label],{stdio:'ignore'});}catch{}
  for(let attempt=0;attempt<20;attempt++){
    try{execFileSync('/bin/launchctl',['bootstrap','gui/'+uid,path],{stdio:'pipe'});return;}
    catch(error){if(attempt===19)throw error;await wait(500);}
  }
}
if(local){
  await install('service','dist/service/main.js',{BOJI_DATA_DIR:resolve(root,'data'),BOJI_HOST:'::',BOJI_PORT:'8787'});
  let ready=false;
  for(let i=0;i<30;i++){try{const response=await fetch(baseURL+'/health',{signal:AbortSignal.timeout(1000)});if(response.ok){ready=true;break;}}catch{}await wait(500);}
  if(!ready)throw new Error('本地资料服务没有启动，请检查 runtime/logs。');
}
if(serviceOnly){console.log('私人资料服务已安装，登录 Mac 后自动启动。请为自己的 Agent 单独配置 MCP。');process.exit(0);}
let owner:any;
try{owner=JSON.parse(readFileSync(resolve(process.env.BOJI_DATA_DIR??resolve(root,'data'),'owner.secret.json'),'utf8'));}catch{}
let paired=false;
try{
  const existing=readCredential();
  if(existing.baseURL===baseURL){
    const check=await fetch(baseURL+'/v1/status',{headers:{Authorization:'Bearer '+existing.token},signal:AbortSignal.timeout(3000)});
    paired=check.ok;
  }
}catch{}
if(owner&&!paired){
  const headers={Authorization:'Bearer '+owner.token,'Content-Type':'application/json'};
  const response=await fetch(baseURL+'/v1/pairing',{method:'POST',headers,body:JSON.stringify({name:'个人 Mac 执行端',role:'worker'})});
  if(!response.ok)throw new Error('无法为 Mac 执行端生成配对。');
  const {code}=await response.json() as any;
  const pair=await fetch(baseURL+'/v1/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({code})});
  if(!pair.ok)throw new Error('Mac 执行端配对失败。');
  const credentials=await pair.json() as any;saveCredential({baseURL,id:credentials.id,token:credentials.token});
}
await install('worker','dist/worker/main.js',{BOJI_AGENT_DIR:resolve(root,'agent-workspace')});
console.log(local?'本地资料服务与 Mac 执行端已安装，登录 Mac 后自动启动。':'Mac 执行端已安装，登录 Mac 后自动启动。');
