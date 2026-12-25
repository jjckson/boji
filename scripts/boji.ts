import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { parseArgs } from 'node:util';
import { readCredential } from '../worker/credentials.js';
import { validTimeZone } from '../service/analytics.js';

const help = `boji <command> [--demo | --provider codex|claude] [--json] [--time-zone Asia/Taipei]
  status                     连接范围与能力
  context                    目标、最近完成、进行中、单次安排、提案决定
  workout today|next|review  今日训练、下一条单次安排、同计划日复盘
  exercise history <动作>    标准名、别名或动作 ID，最近 10 次
  nutrition today            今日已吃小计，未知营养与估算单列
  proposal list              仅当前 Agent 的待确认提案
  changes --since <cursor>   增量索引，hasMore 时继续使用返回的 cursor
  inbox [list] [--status queued] [--limit 30] [--before cursor]
  inbox show|claim <事项编号>  领取可用 --request-id <重试编号>
  inbox brief <事项编号>       领取后读取当前训练和限时方案
  inbox respond <事项编号> --stdin  提交精简调整并交回，等待用户确认
  inbox progress|reply|ask|propose <事项编号> --stdin
默认 JSON。仅 inbox 可领取、回复或提交待确认的提案。--demo 使用独立合成资料。个人资料需显式选择已配对的桌面连接。`;

import {Failure,inbox} from './inbox.js';
function parse(argv: string[]) {
  let input;
  try {
    input = parseArgs({args:argv,allowPositionals:true,options:{
      demo:{type:'boolean'}, json:{type:'boolean'}, help:{type:'boolean', short:'h'},
      'request-id':{type:'string'},status:{type:'string'},before:{type:'string'},limit:{type:'string'},stdin:{type:'boolean'},
      provider:{type:'string'}, since:{type:'string'}, 'time-zone':{type:'string'},
    }});
  } catch { throw new Failure('invalid_arguments'); }
  const {values:v,positionals:args} = input;
  if (v.help || !argv.length) return;
  if (v.demo ? v.provider!==undefined : !['codex','claude'].includes(v.provider ?? '')) throw new Failure('choose_demo_or_provider');
  const timeZone=v['time-zone'] ?? Intl.DateTimeFormat().resolvedOptions().timeZone;
  if (!validTimeZone(timeZone)) throw new Failure('invalid_time_zone');
  const cmd=args.join(' ');
  if (cmd!=='changes' && v.since!==undefined) throw new Failure('unexpected_cursor');
  const views:Record<string,string>={'context':'training','workout today':'today','workout next':'next',
    'workout review':'review','nutrition today':'nutrition','proposal list':'pending'};
  function operation() {
    if (args[0]==='inbox')return {name:'inbox',args:{}};
    if(v['request-id']||v.status||v.stdin||v.limit||v.before)throw new Failure('invalid_arguments');
    if (cmd==='status') return {name:'get_agent_contract',args:{}};
    if (Object.hasOwn(views,cmd)) return {name:'get_context',args:{view:views[cmd],timeZone}};
    if (cmd==='changes') {
      const cursor=Number(v.since);
      if (!/^\d+$/.test(v.since ?? '') || !Number.isSafeInteger(cursor)) throw new Failure('invalid_cursor');
      return {name:'get_changes_since',args:{cursor,includeData:false}};
    }
    if (args.length===3 && args[0]==='exercise' && args[1]==='history' && args[2].trim()) {
      return {name:'get_exercise_history',args:{name:args[2].trim(),limit:10,timeZone}};
    }
    throw new Failure('unknown_command');
  }
  return {...operation(),argsList:args,options:v,demo:!!v.demo,provider:v.provider};
}

async function run(argv:string[]) {
  const request=parse(argv);
  if (!request) { console.log(help); return; }
  let client:Client|undefined;
  let cleanup:(()=>Promise<void>)|undefined;
  try {
    if(request.demo) {
      const {createDemoServer}=await import('../service/demo-server.js');
      const {connectMCP}=await import('../service/local-mcp-client.js');
      const demo=createDemoServer();
      cleanup=demo.close;
      client=await connectMCP(demo.app,{},'boji-cli-demo');
    } else {
      // No owner, worker or command-line tokens. Use only the selected desktop Agent.
      const credentials=readCredential('com.boji.desktop.'+request.provider,'');
      client=new Client({name:'boji-cli',version:'0.1.0'});
      const url=new URL(credentials.baseURL.replace(/\/$/,'')+'/mcp');
      await client.connect(new StreamableHTTPClientTransport(url,{
        requestInit:{headers:{authorization:'Bearer '+credentials.token},redirect:'error'},
      }));
    }
    const call=async(name:string,args:Record<string,unknown>)=>{
    const result=await client!.callTool({name,arguments:args});
    if(result.isError || !result.structuredContent) {
      let code='mcp_error';
      const first=Array.isArray(result.content)?result.content[0]:null;
      try {
        const value=JSON.parse(first?.text).error;
        if(typeof value==='string' && /^[a-z_]{1,60}$/.test(value)) code=value;
      } catch {}
      throw new Failure(code);
    }
    return result.structuredContent as Record<string,unknown>;
    };
    if(request.name==='inbox'){
      if(!request.demo && !(await client.listTools()).tools.some(t=>t.name==='list_requests'))throw new Failure('server_needs_collaboration');
      console.log(JSON.stringify(await inbox(request.argsList,request.options,call)));
      return;
    }
    const data=await call(request.name,request.args);
    if(request.name==='get_context' && !data.snapshot)throw new Failure('server_needs_context_views');
    const output=request.name==='get_agent_contract' ?
      {schemaVersion:data.schemaVersion,connection:data.connection,liveReads:data.liveReads,
        views:(data.workflow as {views?:unknown})?.views,
        liveWorkout:(data.workflow as {liveWorkout?:unknown})?.liveWorkout} : data;
    console.log(JSON.stringify({demo:request.demo,...output}));
  } finally {
    try { await client?.close(); } finally { await cleanup?.(); }
  }
}
run(process.argv.slice(2)).catch(error=>{
  console.error(JSON.stringify({error:error instanceof Failure ? error.message : 'connection_failed',help:'boji --help'}));
  process.exitCode=error instanceof Failure ? 2 : 1;
});
