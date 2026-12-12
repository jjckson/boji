import { existsSync, unlinkSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
const suffixes=process.argv.includes('--public-only')?['public-gateway','public-tunnel']:['service','worker','public-gateway','public-tunnel'];
for(const suffix of suffixes){
  const label='com.jakksey.boji.'+suffix,path=resolve(process.env.HOME??'','Library/LaunchAgents',label+'.plist');
  try{execFileSync('/bin/launchctl',['bootout','gui/'+process.getuid!()+'/'+label],{stdio:'ignore'});}catch{}
  if(existsSync(path))unlinkSync(path);
}
console.log('已停止自动启动。个人资料与连接凭据保留。');
