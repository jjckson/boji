import { readFileSync, writeFileSync, chmodSync } from 'node:fs';
import { resolve } from 'node:path';
import { PublicAuth } from '../service/public-auth.js';
import { runtimeRoot, dataRoot } from '../service/paths.js';
const issuer=process.env.BOJI_PUBLIC_ISSUER??'https://getboji.com/boji';
const baseURL=process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787';
const name=process.argv[2]??'公网 ChatGPT / Claude';
const fileName=process.argv.find(arg=>arg.startsWith('--file='))?.slice(7)??'连接码.txt';
if(!/^[^/\\]{1,100}\.txt$/.test(fileName))throw new Error('连接码文件名必须是私人目录内的 .txt 文件。');
const owner=JSON.parse(readFileSync(resolve(dataRoot,'owner.secret.json'),'utf8'));
const create=await fetch(baseURL+'/v1/pairing',{method:'POST',headers:{authorization:'Bearer '+owner.token,'content-type':'application/json'},body:JSON.stringify({name,role:'agent'})});
if(!create.ok)throw new Error('无法创建独立 Agent 配对。');
const pairing=await create.json() as {code:string};
const paired=await fetch(baseURL+'/v1/pair',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({code:pairing.code})});
if(!paired.ok)throw new Error('配对失败。');
const credential=await paired.json() as {id:string,token:string,role:string};
const auth=new PublicAuth(resolve(runtimeRoot,'public-auth','oauth.sqlite'),issuer,issuer+'/mcp');
try{
  const connection=auth.issueConnectionCode(credential);
  const file=resolve(runtimeRoot,'public-auth',fileName);
  writeFileSync(file,'波吉公网 MCP：'+issuer+'/mcp\n一次性连接码：'+connection.code+'\n有效期至：'+connection.expiresAt+'\n每个客户端生成一个新码；请仅在波吉授权页面输入。\n',{mode:0o600});chmodSync(file,0o600);
  console.log(JSON.stringify({url:issuer+'/mcp',codeFile:file,expiresAt:connection.expiresAt}));
}finally{auth.close();}
