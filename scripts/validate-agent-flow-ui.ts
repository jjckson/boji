import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync, cpSync, statSync, createWriteStream } from 'node:fs';
import { resolve } from 'node:path';
import Fastify from 'fastify';
import {AccountHub,createHostedApp} from '../service/hub.js';
import { claimInvite, decideApproval, recordAccess } from '../service/agent-access.js';

await acquireIOS();

const out=resolve('validation/agent-flow-'+Date.now());mkdirSync(out,{recursive:true});
const hub=new AccountHub(resolve(out,'hub'),{agentLinkBase:'https://agent-test.invalid/boji'});
const account=hub.createInvitedAccount('测试账户');
hub.db.prepare('UPDATE accounts SET email=?,display_name=? WHERE id=?').run('pairing@example.test','配对验收',account.accountID);
const tenant=hub.tenant(account.accountID),store=tenant.store,app=createHostedApp(hub,{});
const owner=store.createClient('测试手机','owner'),agent=store.createClient('Muse','agent');
const task=store.beginExternal({provider:'other',prompt:'合成统计验收',contextIDs:[],requestID:randomUUID()},agent);
for(let i=0;i<45;i++)store.saveRecord({id:'keep-note',kind:'page',expectedVersion:i,requestID:randomUUID(),data:{title:'测试笔记',category:'note',body:String(i),linkedRecordIDs:[],active:false}},{actor:agent,taskID:task.id});
recordAccess(store,agent.id,'get_context');recordAccess(store,agent.id,'save_page');
const pair=store.createPairing('测试手机','owner');let latestURL='';
tenant.app.addHook('onSend',async(req,_reply,payload)=>{if(req.method==='POST'&&req.url==='/v1/agent/invites')latestURL=JSON.parse(String(payload)).url;return payload;});
const control=Fastify(),secret=randomUUID();
control.get('/claim',async(req,reply)=>{
 if(req.headers['x-validation-token']!==secret)return reply.code(403).send({});
 const token=latestURL.split('/i/')[1]!.split('/')[0]!.split('.').at(-1)!;
 const claim=claimInvite(store,token,{clientName:'Grok Bot',origin:'https://agent-test.invalid'});
 if((req.query as any).short==='1')store.db.prepare('UPDATE agent_approvals SET expires_at=? WHERE id=?').run(new Date(Date.now()+20000).toISOString(),claim.approvalID);
 return {id:claim.approvalID,code:claim.code};
});
const source=resolve('/private/tmp/boji-agent-account-ui-source');
for(const part of ['Boji','BojiUITests','BojiWatch','BojiWidgets','Shared','Boji.xcodeproj'])cpSync(resolve('ios',part),resolve(source,part),{recursive:true,filter:(src,dest)=>statSync(src).isDirectory()||!existsSync(dest)||!readFileSync(src).equals(readFileSync(dest))});
cpSync(resolve('shared'),resolve(source,'shared'),{recursive:true});
const project=resolve(source,'Boji.xcodeproj/project.pbxproj');
writeFileSync(project,readFileSync(project,'utf8').replaceAll('../../shared/','../shared/'));
const config=resolve(source,'BojiUITests/ValidationConnection.json');
let sim:string|undefined,runner:ReturnType<typeof spawn>|undefined;
const run=(args:string[])=>execFileSync('xcrun',args,{encoding:'utf8'}).trim();
try{
 await app.listen({host:'127.0.0.1',port:0});await control.listen({host:'127.0.0.1',port:0});
 const port=(app.server.address() as any).port,controlPort=(control.server.address() as any).port;
 writeFileSync(config,JSON.stringify({baseURL:'http://localhost:'+port,code:account.accountID+'.'+pair.code,validationURL:'http://localhost:'+controlPort+'/claim',triggerToken:secret,agentID:agent.id}));
 sim=run(['simctl','create','Boji Agent Flow UI '+randomUUID().slice(0,8),'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro','com.apple.CoreSimulator.SimRuntime.iOS-27-0']);
 readySimulator(sim);
 const log=createWriteStream(resolve(out,'uitest.log'));
 runner=spawn('xcodebuild',[...simulatorFlags, '-project',resolve(source,'Boji.xcodeproj'),'-scheme','Boji','-destination','platform=iOS Simulator,id='+sim,'-derivedDataPath','/private/tmp/boji-agent-flow-build','-resultBundlePath',resolve(out,'AgentFlow.xcresult'),'-collect-test-diagnostics','never','-only-testing:BojiUITests/BojiUITests/testAgentPairingReturnAndOverview','CODE_SIGN_IDENTITY=-','test'],{stdio:['ignore','pipe','pipe']});
 runner.stdout!.pipe(log);runner.stderr!.pipe(log);
 const result=await new Promise<number|null>((done,reject)=>{runner!.once('error',reject);runner!.once('exit',done);});
 assert.equal(result,0,'Native UI test failed: '+out);
 assert.equal(store.getRecord('keep-note').version,45);assert.equal(store.authenticate(agent.token).id,agent.id);
 const decisions=store.db.prepare('SELECT id,status,expires_at,client_id FROM agent_approvals ORDER BY created_at').all() as any[];
 assert.deepEqual(decisions.map(x=>x.status),['approved','denied','pending']);
 assert.equal((store.db.prepare('SELECT display_name FROM agent_profiles WHERE client_id=?').get(decisions[0].client_id) as any).display_name,'我的饮食助手');
 assert.ok(Date.parse(decisions[2].expires_at)<Date.now());assert.equal(decisions[2].client_id,null);
 assert.throws(()=>decideApproval(store,decisions[2].id,true),(error:any)=>error.code==='approval_not_found');
 run(['xcresulttool','export','attachments','--path',resolve(out,'AgentFlow.xcresult'),'--output-path',resolve(out,'screenshots')]);
 writeFileSync(resolve(out,'receipt.json'),JSON.stringify({passed:true,realPhone:false,oldRecordPreserved:true,agentPreserved:true},null,2));
 console.log(out);
}finally{
 runner?.kill('SIGTERM');await control.close();await app.close();
 // Source and test credentials are isolated from the shared checkout.
 if(sim){try{run(['simctl','shutdown',sim]);}catch{}run(['simctl','delete',sim]);}
 writeFileSync(resolve(out,'cleanup.json'),JSON.stringify({simulatorDeleted:!!sim,browsersCreated:0}));
}
