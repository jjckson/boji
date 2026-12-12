import { cpSync, mkdirSync, writeFileSync, readFileSync, existsSync, chmodSync, renameSync, rmSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { execFileSync } from 'node:child_process';
import { setTimeout as wait } from 'node:timers/promises';
import { runtimeRoot } from '../service/paths.js';
const project=resolve('.'),application=resolve(runtimeRoot,'public-gateway'),logs=resolve(runtimeRoot,'logs');
const issuer=process.env.BOJI_PUBLIC_ISSUER??'https://getboji.com/boji';
const additionalIssuers=process.env.BOJI_PUBLIC_ADDITIONAL_ISSUERS??'';
const host=process.env.BOJI_PUBLIC_SSH_HOST;
if(!host)throw new Error('请先设置环境变量 BOJI_PUBLIC_SSH_HOST（公网服务器主机名或 IP）。');
const sshKey=resolve(process.env.BOJI_PUBLIC_SSH_KEY??resolve(process.env.HOME!,'.ssh/boji_tunnel_ed25519'));
const knownHosts=resolve(process.env.BOJI_PUBLIC_KNOWN_HOSTS??resolve(process.env.HOME!,'.ssh/boji_public_known_hosts'));
for(const path of [sshKey,knownHosts])if(!existsSync(path))throw new Error('缺少已核验的 SSH 文件：'+path);
mkdirSync(application,{recursive:true,mode:0o700});mkdirSync(logs,{recursive:true,mode:0o700});
cpSync(resolve(project,'dist'),resolve(application,'dist'),{recursive:true});
cpSync(resolve(project,'package.json'),resolve(application,'package.json'));
const lock=readFileSync(resolve(project,'pnpm-lock.yaml'),'utf8'),stamp=resolve(application,'dependency-lock.txt');
if(!existsSync(stamp)||readFileSync(stamp,'utf8')!==lock){
  // Copy into a fresh directory: copying over an existing dependency tree can
  // fail on package links. Keep the old tree available for deployment rollback.
  const suffix=String(Date.now()),next=resolve(application,'.dependencies-next-'+suffix),previous=resolve(application,'.dependencies-previous-'+suffix),target=resolve(application,'node_modules');
  cpSync(resolve(project,'node_modules'),next,{recursive:true,verbatimSymlinks:true});
  const hadPrevious=existsSync(target);
  if(hadPrevious)renameSync(target,previous);
  try{renameSync(next,target);writeFileSync(stamp,lock,{mode:0o600});}
  catch(error){if(existsSync(target))rmSync(target,{recursive:true});if(hadPrevious)renameSync(previous,target);throw error;}
}
const launchRoot=resolve(process.env.HOME!,'Library/LaunchAgents');mkdirSync(launchRoot,{recursive:true});
const xml=(s:string)=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
async function launch(name:string,args:string[],env:Record<string,string>){
  const label='com.jakksey.boji.'+name,path=resolve(launchRoot,label+'.plist');
  for(const file of [resolve(logs,name+'.log'),resolve(logs,name+'.error.log')]){if(!existsSync(file))writeFileSync(file,'',{mode:0o600});chmodSync(file,0o600);}
  const entries=Object.entries(env).map(([k,v])=>'<key>'+xml(k)+'</key><string>'+xml(v)+'</string>').join('');
  writeFileSync(path,'<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Label</key><string>'+label+'</string><key>ProgramArguments</key><array>'+args.map(v=>'<string>'+xml(v)+'</string>').join('')+'</array><key>WorkingDirectory</key><string>'+xml(application)+'</string><key>EnvironmentVariables</key><dict>'+entries+'</dict><key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>10</integer><key>StandardOutPath</key><string>'+xml(resolve(logs,name+'.log'))+'</string><key>StandardErrorPath</key><string>'+xml(resolve(logs,name+'.error.log'))+'</string></dict></plist>',{mode:0o600});
  try{execFileSync('/bin/launchctl',['bootout','gui/'+process.getuid!()+'/'+label],{stdio:'ignore'});}catch{}
  for(let i=0;i<10;i++){try{execFileSync('/bin/launchctl',['bootstrap','gui/'+process.getuid!(),path],{stdio:'pipe'});return;}catch(e){if(i===9)throw e;await wait(500);}}
}
await launch('public-gateway',[process.execPath,resolve(application,'dist/service/public-main.js')],{PATH:dirname(process.execPath)+':/usr/bin:/bin',BOJI_PUBLIC_ISSUER:issuer,BOJI_PUBLIC_ADDITIONAL_ISSUERS:additionalIssuers,BOJI_RUNTIME_DIR:runtimeRoot,BOJI_SERVICE_URL:'http://127.0.0.1:8787',BOJI_PUBLIC_PORT:'8788'});
await launch('public-tunnel',['/usr/bin/ssh','-N','-T','-i',sshKey,'-o','IdentitiesOnly=yes','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o','UserKnownHostsFile='+knownHosts,'-o','ExitOnForwardFailure=yes','-o','ServerAliveInterval=10','-o','ServerAliveCountMax=3','-o','ConnectTimeout=10','-R','127.0.0.1:18788:127.0.0.1:8788','boji-tunnel@'+host],{});
// The local data service reads this to build Agent links (App → Agent → 生成链接).
writeFileSync(resolve(runtimeRoot,'public-issuer'),issuer+'\n',{mode:0o600});
console.log('波吉公网入口和独立隧道已设置为登录 Mac 后自动运行。');
