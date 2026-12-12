import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { saveCredential } from '../worker/credentials.js';
import { dataRoot } from '../service/paths.js';

const baseURL=process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787';
const owner=JSON.parse(readFileSync(resolve(dataRoot,'owner.secret.json'),'utf8'));
const role=process.argv[2]??'owner';
if(!['owner','worker','agent'].includes(role))throw new Error('请选择 owner、worker 或 agent。');
const response=await fetch(baseURL+'/v1/pairing',{method:'POST',headers:{Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({name:role==='worker'?'我的 Mac':role==='agent'?'桌面 Codex':'我的 iPhone',role})});
if(!response.ok)throw new Error('生成配对码失败。');
const pairing=await response.json() as any;
if(role==='worker'){
  const response=await fetch(baseURL+'/v1/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({code:pairing.code})});
  if(!response.ok)throw new Error('执行端配对失败。');
  const client=await response.json() as any;
  saveCredential({baseURL,token:client.token,id:client.id},process.env.BOJI_WORKER_CONFIG);
  console.log('Mac 执行端已配对，凭据已安全保存。');
}else{
  console.log(JSON.stringify({baseURL,code:pairing.code,expiresAt:pairing.expiresAt,role},null,2));
}
