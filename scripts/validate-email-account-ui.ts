import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync, unlinkSync, createWriteStream } from 'node:fs';
import { resolve } from 'node:path';
import Fastify from 'fastify';
import { AccountHub, createHostedApp } from '../service/hub.js';

await acquireIOS();

const out=resolve('validation/email-account-'+Date.now());mkdirSync(out,{recursive:true});
const hub=new AccountHub(resolve(out,'hub'));
let code='',verifyRequests=0,emailsSent=0;const app=createHostedApp(hub,{emailSender:{async send(_email,value){code=value;emailsSent++;}}});
app.addHook('onRequest',async request=>{if(request.url==='/v1/accounts/email/verify')verifyRequests++;});
const account=hub.createInvitedAccount('测试账户'),tenant=hub.tenant(account.accountID);
const actor=tenant.store.createClient('测试种子','owner');
tenant.store.saveRecord({id:'keep-note',kind:'page',expectedVersion:0,requestID:randomUUID(),data:{title:'必须保留的资料',category:'note',body:'synthetic',linkedRecordIDs:[],active:false}},{actor});
const agent=tenant.store.createClient('Muse 测试','agent'),pair=tenant.store.createPairing('测试手机','owner');
const control=Fastify(),secret=randomUUID();control.get('/code',async(req,reply)=>req.headers['x-validation-token']===secret?{code,verifyRequests,emailsSent}:reply.code(403).send({}));
const config=resolve('ios/BojiUITests/ValidationEmailAccount.json'),previous=existsSync(config)?readFileSync(config):null;
let sim:string|undefined,runner:ReturnType<typeof spawn>|undefined;
const run=(args:string[])=>execFileSync('xcrun',args,{encoding:'utf8'}).trim();
try{
 await app.listen({host:'127.0.0.1',port:0});await control.listen({host:'127.0.0.1',port:0});
 const port=(app.server.address() as any).port,controlPort=(control.server.address() as any).port;
 writeFileSync(config,JSON.stringify({baseURL:'http://localhost:'+port,code:account.accountID+'.'+pair.code,validationURL:'http://localhost:'+controlPort+'/code',triggerToken:secret}));
 sim=run(['simctl','create','Boji Email UI '+randomUUID().slice(0,8),'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro','com.apple.CoreSimulator.SimRuntime.iOS-27-0']);
 readySimulator(sim);
 const log=createWriteStream(resolve(out,'uitest.log'));
 runner=spawn('xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+sim,'-derivedDataPath','/private/tmp/boji-account-ui-build','-resultBundlePath',resolve(out,'Account.xcresult'),'-collect-test-diagnostics','never','-only-testing:BojiUITests/BojiUITests/testEmailAccountBinding','CODE_SIGN_IDENTITY=-','test'],{stdio:['ignore','pipe','pipe']});
 runner.stdout!.pipe(log);runner.stderr!.pipe(log);
 const result=await new Promise<number|null>((done,reject)=>{runner!.once('error',reject);runner!.once('exit',done);});
 assert.equal(result,0,'Native UI test failed: '+out);
 assert.equal(verifyRequests,2,'Five digits must not submit; wrong and corrected six-digit entries submit once each');assert.equal(emailsSent,1);
 assert.equal(hub.account(account.accountID)!.email,'ui@example.test');assert.equal(hub.account(account.accountID)!.displayName,'账户验收');
 assert.equal(tenant.store.getRecord('keep-note').version,1);assert.equal(tenant.store.authenticate(agent.token).id,agent.id);
 run(['xcresulttool','export','attachments','--path',resolve(out,'Account.xcresult'),'--output-path',resolve(out,'screenshots')]);
 writeFileSync(resolve(out,'receipt.json'),JSON.stringify({passed:true,realEmail:false,realPhone:false,oldRecordPreserved:true,agentPreserved:true,separateEmailAndCodePages:true,fiveDigitsDoNotSubmit:true,sixDigitsAutoSubmit:true,wrongCodeCanBeCorrected:true,verifyRequests,emailsSent,agentRequiresLogin:true,logoutAndRestartRemainGated:true},null,2));
 console.log(out);
}finally{
 runner?.kill('SIGTERM');await control.close();await app.close();
 if(previous)writeFileSync(config,previous);else if(existsSync(config))unlinkSync(config);
 if(sim){try{run(['simctl','shutdown',sim]);}catch{}run(['simctl','delete',sim]);}
 writeFileSync(resolve(out,'cleanup.json'),JSON.stringify({simulatorDeleted:!!sim,browsersCreated:0}));
}
