import { spawn } from 'node:child_process';
import type { ComputerProvider } from '../service/computer-contract.js';

// Only these local commands are supported. Nothing in a phone request or QR
// code can supply an executable, arguments, a working directory or an MCP server.
export const acpTools = {
  cursor:     { bins:['cursor-agent','agent'], args:['acp'] },
  grok_build: { bins:['grok'], args:['agent','stdio'] },
  copilot:    { bins:['copilot'], args:['--acp','--no-auto-update','--no-custom-instructions'] },
  kimi:       { bins:['kimi'], args:['acp'] },
  opencode:   { bins:['opencode'], args:['acp'] },
  dsh:        { bins:['dsh'], args:['--profile','acp'] },
  gemini:     { bins:['gemini'], args:['--acp'] },
  amp:        { bins:['amp-acp'], args:[] },
  droid:      { bins:['droid'], args:['exec','--output-format','acp-daemon'] },
  qwen:       { bins:['qwen'], args:['--acp'] }
} as const;
export type AcpProvider = keyof typeof acpTools;
export function usesAcp(p:ComputerProvider):p is AcpProvider { return Object.hasOwn(acpTools,p); }

// A JSON-lines session is owned by a single probe or a single workout turn.
// Terminate the whole subprocess group on abort, malformed output or completion.
type Packet=Record<string,any>;
export function conversation(file:string,args:readonly string[],cwd:string,env:NodeJS.ProcessEnv,
  signal:AbortSignal,protocol:(send:(m:Packet)=>void,done:(s:string)=>void,fail:(s:string)=>void)=>(m:Packet)=>void){
  signal.throwIfAborted();
  return new Promise<string>((resolve,reject)=>{
    const child=spawn(file,args,{cwd,env,stdio:'pipe',detached:true});
    let pending='',bytes=0,ended=false;
    const kill=(sig:NodeJS.Signals)=>{if(child.pid)try{process.kill(-child.pid,sig);}catch{/* exited */}};
    function settle(value:string,error=false){
      if(ended)return;
      ended=true;
      signal.removeEventListener('abort',abort);
      child.stdin.end();kill('SIGTERM');
      const timer=setTimeout(()=>kill('SIGKILL'),1200);
      timer.unref();
      child.once('close',()=>clearTimeout(timer));
      if(error)reject(new Error(value));else resolve(value);
    }
    const fail=(s='agent_error')=>settle(s,true);
    const abort=()=>fail('aborted');
    signal.addEventListener('abort',abort,{once:true});
    child.once('error',()=>fail());
    child.once('close',()=>fail());
    child.stdin.on('error',()=>fail());
    child.stderr.resume();
    const receive=protocol(m=>{if(!ended)child.stdin.write(JSON.stringify(m)+'\n');},s=>settle(s),fail);
    child.stdout.setEncoding('utf8').on('data',(chunk:string)=>{
      if(ended)return;
      bytes+=Buffer.byteLength(chunk);
      if(bytes>4_000_000)return fail('invalid_output');
      const lines=(pending+chunk).split('\n');
      pending=lines.pop()!;
      for(const line of lines){
        if(ended)return;
        if(!line.trim())continue;
        try{receive(JSON.parse(line));}catch{return fail('invalid_output');}
      }
    });
  });
}

export async function acpTurn(provider:AcpProvider,file:string,cwd:string,env:NodeJS.ProcessEnv,
  signal:AbortSignal,prompt?:string){
  if(provider==='droid')Object.assign(env,{DROID_DISABLE_AUTO_UPDATE:'true',FACTORY_DROID_AUTO_UPDATE_ENABLED:'false'});
  if(provider==='opencode'){
    env.OPENCODE_DISABLE_AUTOUPDATE='1';
    env.OPENCODE_DISABLE_CLAUDE_CODE='1';
    env.OPENCODE_CONFIG_CONTENT=JSON.stringify({permission:{'*':'deny'},plugin:[],share:'disabled'});
  }
  return conversation(file,acpTools[provider].args,cwd,env,signal,(send,done,fail)=>{
    let step=0,sessionId='',output='';
    const call=(method:string,params:object)=>send({jsonrpc:'2.0',id:++step,method,params});
    call('initialize',{protocolVersion:1,clientInfo:{name:'boji',version:'1'},clientCapabilities:{fs:{readTextFile:false,writeTextFile:false},terminal:false}});
    return m=>{
      if(m.jsonrpc!=='2.0')return fail('invalid_output');
      if(m.method){
        if(m.id!==undefined){
          // Never provide a file, shell, token or interactive approval.
          if(m.method==='session/request_permission'){
            send({jsonrpc:'2.0',id:m.id,result:{outcome:{outcome:'cancelled'}}});
          }else send({jsonrpc:'2.0',id:m.id,error:{code:-32601,message:'Unsupported client capability'}});
          return;
        }
        if(m.method!=='session/update'||!sessionId||m.params?.sessionId!==sessionId)return;
        const u=m.params.update;
        if(u?.sessionUpdate==='tool_call')return fail('tool_blocked');
        if(u?.sessionUpdate==='agent_message_chunk'&&u.content?.type==='text'&&typeof u.content.text==='string'){
          output+=u.content.text;
          if(output.length>12000)fail('invalid_output');
        }
        return;
      }
      if(m.id!==step)return fail('invalid_output');
      if(m.error)return fail(m.error.code===-32000||/unauthenticated|authentication required|not logged in|sign in required/i.test(m.error.message)?'signed_out':'agent_error');
      const result=m.result;
      if(step===1){
        if(result?.protocolVersion!==1)return fail('agent_error');
        // The generic name "agent" also belongs to unrelated applications.
        if(provider==='cursor'&&file.endsWith('/agent')&&!/cursor/i.test(result.agentInfo?.name??''))return fail('agent_error');
        call('session/new',{cwd,mcpServers:[]});
      }else if(step===2){
        if(typeof result?.sessionId!=='string'||!result.sessionId)return fail('agent_error');
        sessionId=result.sessionId;
        if(!prompt)return done('ready');
        call('session/prompt',{sessionId,prompt:[{type:'text',text:prompt}]});
      }else if(step===3){
        if(result?.stopReason!=='end_turn'||!output.trim())return fail('invalid_output');
        done(output);
      }
    };
  });
}

const piArgs=['--mode','rpc','--no-session','--no-tools','--no-extensions','--no-mcp','--no-skills','--no-prompt-templates','--no-context-files'];
export function piTurn(file:string,cwd:string,env:NodeJS.ProcessEnv,signal:AbortSignal,prompt?:string){
  return conversation(file,piArgs,cwd,env,signal,(send,done,fail)=>{
    let sent=false,output='';
    send({id:'state',type:'get_state'});
    return m=>{
      if(m.type==='response'&&m.success!==true)return fail('agent_error');
      if(m.type==='response'&&m.id==='state'&&!sent){
        if(!m.data?.model?.id)return fail('signed_out');
        if(!prompt)return done('ready');
        sent=true;
        send({id:'turn',type:'prompt',message:prompt});
        return;
      }
      if(!sent)return;
      if(m.type==='tool_execution_start'||m.type==='extension_ui_request')return fail('tool_blocked');
      if(m.type==='message_end'&&m.message?.role==='assistant'){
        if(m.message.stopReason!=='stop')return fail('agent_error');
        output=m.message.content.filter((v:Packet)=>v.type==='text').map((v:Packet)=>v.text).join('');
      }
      if(m.type==='agent_end')output?done(output):fail('invalid_output');
    };
  });
}
