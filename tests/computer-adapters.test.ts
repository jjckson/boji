import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {agentState,runAgent} from '../worker/computer-agent.js';
import {acpTools,type AcpProvider} from '../worker/computer-acp.js';
import {computerProvider,type ComputerJob} from '../service/computer-contract.js';

const answer={action:'advice',summary:'合成回答',weightKg:0,exerciseID:''};
const job:ComputerJob={provider:'pi',taskID:'demo',leaseToken:'secretLease',snapshot:{
  workoutID:'w',baseVersion:1,expiresAt:null,prompt:'synthetic question',request:'hiddenRequest'
}};

test('新增平台按协议分发，拒绝工具、隔离错误会话及不合法输出',async t=>{
  const root=mkdtempSync(join(tmpdir(),'boji-adapters-'));
  t.after(()=>rmSync(root,{recursive:true,force:true}));
  function script(name:string,body:string){
    const file=join(root,name);
    writeFileSync(file,'#!/usr/bin/env node\n'+
      'const args=process.argv.slice(2),send=x=>console.log(JSON.stringify(x)),answer='+JSON.stringify(answer)+';\n'+
      'const valid=s=>s.includes("synthetic question")&&!s.includes("hiddenRequest")&&!s.includes("secretLease")&&!args.join(" ").includes("synthetic question");\n'+body,{mode:0o700});
    return file;
  }
  const acp=`
    require('node:readline').createInterface({input:process.stdin}).on('line',l=>{
      const {id,method,params}=JSON.parse(l);
      const reply=result=>send({jsonrpc:'2.0',id,result});
      const update=(sessionId,update)=>send({jsonrpc:'2.0',method:'session/update',params:{sessionId,update}});
      if(method==='initialize'&&!params.clientCapabilities.terminal)reply({protocolVersion:1,agentInfo:{name:'test'}});
      else if(method==='session/new'&&!params.mcpServers.length)reply({sessionId:'right'});
      else if(method==='session/prompt'&&valid(params.prompt[0].text)){
        update('other',{sessionUpdate:'agent_message_chunk',content:{type:'text',text:'wrong'}});
        if(mode==='tool')update('right',{sessionUpdate:'tool_call'});
        update('right',{sessionUpdate:'agent_message_chunk',content:{type:'text',text:mode==='bad'?'bad':JSON.stringify(answer)}});
        reply({stopReason:'end_turn'});
      }else process.exit(2);
    });`;
  for(const id of Object.keys(acpTools) as AcpProvider[]){
    const cli=script(id,'const mode="ok";if(JSON.stringify(args)!=='+JSON.stringify(JSON.stringify(acpTools[id].args))+')process.exit(1);'+acp);
    assert.equal(await agentState(id,cli),'ready');
    assert.deepEqual(await runAgent({...job,provider:id},AbortSignal.timeout(4000),cli),answer);
  }
  for(const mode of ['bad','tool']){
    const file=script(mode,'const mode="'+mode+'";'+acp);
    await assert.rejects(runAgent({...job,provider:'cursor'},AbortSignal.timeout(4000),file),mode==='bad'?/invalid_output/:/tool_blocked/);
  }
  assert.equal(await agentState('cursor',script('agent','const mode="ok";'+acp)),'unavailable');
  const pi=script('pi',`
    if(!args.includes('--no-tools'))process.exit(3);
    require('node:readline').createInterface({input:process.stdin}).on('line',l=>{
      const m=JSON.parse(l);
      if(m.type==='get_state')send({type:'response',id:m.id,success:true,data:{model:{id:'test'}}});
      else if(valid(m.message)){
        send({type:'message_end',message:{role:'assistant',stopReason:'stop',content:[{type:'text',text:JSON.stringify(answer)}]}});
        send({type:'agent_end'});
      }
    });`);
  assert.deepEqual(await runAgent(job,AbortSignal.timeout(4000),pi),answer);
  const ccr=script('ccr',`
    if(args[0]==='--help')console.log('<profile-name-or-id>');
    else if(args.slice(0,4).join(' ')==='test cli -- -p'&&valid(require('node:fs').readFileSync(0,'utf8')))send({structured_output:answer});
    else process.exit(1);`);
  const key='BOJI_CCR_CLAUDE_PROFILE',old=process.env[key];
  try{
    delete process.env[key];assert.equal(await agentState('ccr',ccr),'unavailable');
    process.env[key]='test';
    assert.equal(await agentState('ccr',ccr),'ready');
    assert.deepEqual(await runAgent({...job,provider:'ccr'},AbortSignal.timeout(4000),ccr),answer);
  }finally{if(old===undefined)delete process.env[key];else process.env[key]=old;}
  assert.equal(computerProvider.options.length,Object.keys(acpTools).length+5);
});
