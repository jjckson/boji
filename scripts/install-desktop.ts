import { readFileSync, mkdirSync, writeFileSync, existsSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { homedir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { saveCredential, readCredential } from '../worker/credentials.js';
import { dataRoot, runtimeRoot } from '../service/paths.js';
import { codexConnection, mergeCodexConnection, claudeConnection, mergeClaudeConnection } from './connector-config.js';

const provider=process.argv.find(arg=>arg.startsWith('--provider='))?.split('=')[1]??'codex';
const scope=process.argv.find(arg=>arg.startsWith('--scope='))?.split('=')[1]??'project';
if(!['codex','claude'].includes(provider)||!['project','user'].includes(scope))throw new Error('使用 --provider=codex|claude 和 --scope=project|user。');
const baseURL=(process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787').replace(/\/$/,'');
const entry=resolve(runtimeRoot,'application/dist/scripts/mcp-bridge.js'),service='com.boji.desktop.'+provider;
if(!existsSync(entry))throw new Error('先安装最新版波吉执行端，再配置外部入口。');
let paired=false;
try{
  const prior=readCredential(service);
  if(prior.baseURL===baseURL)paired=(await fetch(baseURL+'/v1/status',{headers:{Authorization:'Bearer '+prior.token},signal:AbortSignal.timeout(5000)})).ok;
}catch{}
if(!paired){
  const owner=JSON.parse(readFileSync(resolve(dataRoot,'owner.secret.json'),'utf8'));
  const response=await fetch(baseURL+'/v1/pairing',{method:'POST',headers:{Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({name:provider==='codex'?'桌面 Codex':'Claude',role:'agent'}),signal:AbortSignal.timeout(5000)});
  if(!response.ok)throw new Error('无法生成外部 Agent 配对。');
  const {code}=await response.json() as any;
  const pair=await fetch(baseURL+'/v1/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({code}),signal:AbortSignal.timeout(5000)});
  if(!pair.ok)throw new Error('外部 Agent 配对失败。');
  const client=await pair.json() as any;saveCredential({baseURL,id:client.id,token:client.token},undefined,service);
}
if(provider==='codex'){
  const config=scope==='user'?resolve(homedir(),'.codex/config.toml'):resolve('.codex/config.toml');
  mkdirSync(dirname(config),{recursive:true});
  const current=existsSync(config)?readFileSync(config,'utf8'):'';
  writeFileSync(config,mergeCodexConnection(current,codexConnection(process.execPath,entry,service)),{mode:0o600});
}else{
  const connection=claudeConnection(process.execPath,entry,service);
  if(scope==='user')execFileSync('claude',['mcp','add-json','--scope','user','boji',JSON.stringify(connection)],{stdio:'inherit'});
  else{
    const config=resolve('.mcp.json'),current=existsSync(config)?JSON.parse(readFileSync(config,'utf8')):{};
    writeFileSync(config,JSON.stringify(mergeClaudeConnection(current,connection),null,2)+'\n',{mode:0o600});
  }
  mkdirSync('connectors',{recursive:true});
  writeFileSync('connectors/claude-desktop.json',JSON.stringify({mcpServers:{boji:connection}},null,2)+'\n',{mode:0o600});
}
console.log(provider+' 的 '+scope+' 连接已配置。凭据在 Mac 钥匙串；新开会话后读取波吉工具。');
