import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync, unlinkSync, createWriteStream } from 'node:fs';
import { resolve } from 'node:path';
import Fastify from 'fastify';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { claimInvite, decideApproval, recordAccess } from '../service/agent-access.js';

await acquireIOS();

const out=resolve('validation/diet-flow-'+Date.now());mkdirSync(out,{recursive:true});
const store=new Store(resolve(out,'data'));
const app=createApp(store,{hooks:false,agentLinks:{publicBase:()=> 'https://agent-test.invalid/boji'}});
const owner=store.createClient('测试手机','owner'),agent=store.createClient('Muse','agent');
const task=store.beginExternal({provider:'other',prompt:'合成统计验收',contextIDs:[],requestID:randomUUID()},agent);
for(let i=0;i<45;i++)store.saveRecord({id:'keep-note',kind:'page',expectedVersion:i,requestID:randomUUID(),data:{title:'测试笔记',category:'note',body:String(i),linkedRecordIDs:[],active:false}},{actor:agent,taskID:task.id});
recordAccess(store,agent.id,'get_context');recordAccess(store,agent.id,'save_page');
store.addAttachment('photo-fixture','image/jpeg',Buffer.from('/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAQKADAAQAAAABAAAAQAAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAQABAAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAgICAgICAwICAwUDAwMFBgUFBQUGCAYGBgYGCAoICAgICAgKCgoKCgoKCgwMDAwMDA4ODg4ODw8PDw8PDw8PD//bAEMBAgICBAQEBwQEBxALCQsQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEP/dAAQABP/aAAwDAQACEQMRAD8A/Xyiiivzc+wCiiigAooooAKKKKAP/9D9fKKKK/Nz7AKKKKACiiigAooooA//0f18ooor83PsAooooAKKKKACiiigD//S/Xyiiivzc+wCiiigAooooAKKKKAP/9k=','base64'));
store.saveRecord({id:'photo-meal',kind:'meal',expectedVersion:0,requestID:randomUUID(),data:{title:'照片待确认餐食',occurredAt:new Date().toISOString(),status:'candidate',notes:'合成照片，仅验证交互，不做营养识别',foods:[],attachmentIDs:['photo-fixture']}},{actor:owner});
const pair=store.createPairing('测试手机','owner');let latestURL='';
app.addHook('onSend',async(req,_reply,payload)=>{if(req.method==='POST'&&req.url==='/v1/agent/invites')latestURL=JSON.parse(String(payload)).url;return payload;});
const control=Fastify(),secret=randomUUID();
control.get('/claim',async(req,reply)=>{
 if(req.headers['x-validation-token']!==secret)return reply.code(403).send({});
 const token=latestURL.split('/i/')[1]!.split('/')[0]!;
 const claim=claimInvite(store,token,{clientName:'Grok Bot',origin:'https://agent-test.invalid'});
 if((req.query as any).short==='1')store.db.prepare('UPDATE agent_approvals SET expires_at=? WHERE id=?').run(new Date(Date.now()+20000).toISOString(),claim.approvalID);
 return {id:claim.approvalID,code:claim.code};
});
const config=resolve('ios/BojiUITests/ValidationConnection.json'),previous=existsSync(config)?readFileSync(config):null;
let sim:string|undefined,runner:ReturnType<typeof spawn>|undefined;
const run=(args:string[])=>execFileSync('xcrun',args,{encoding:'utf8'}).trim();
try{
 await app.listen({host:'127.0.0.1',port:0});await control.listen({host:'127.0.0.1',port:0});
 const port=(app.server.address() as any).port,controlPort=(control.server.address() as any).port;
 writeFileSync(config,JSON.stringify({baseURL:'http://localhost:'+port,code:pair.code,validationURL:'http://localhost:'+controlPort+'/claim',triggerToken:secret,agentID:agent.id}));
 sim=run(['simctl','create','Boji Diet Flow UI '+randomUUID().slice(0,8),'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro','com.apple.CoreSimulator.SimRuntime.iOS-27-0']);
 readySimulator(sim);
 const log=createWriteStream(resolve(out,'uitest.log'));
 runner=spawn('xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+sim,'-derivedDataPath','/private/tmp/boji-diet-flow-build','-resultBundlePath',resolve(out,'DietFlow.xcresult'),'-collect-test-diagnostics','never','-only-testing:BojiUITests/BojiUITests/testNutritionPlanAndDailyExecution','CODE_SIGN_IDENTITY=-','test'],{stdio:['ignore','pipe','pipe']});
 runner.stdout!.pipe(log);runner.stderr!.pipe(log);
 const result=await new Promise<number|null>((done,reject)=>{runner!.once('error',reject);runner!.once('exit',done);});
 assert.equal(result,0,'Native UI test failed: '+out);
 assert.equal(store.getRecord('keep-note').version,45);assert.equal(store.authenticate(agent.token).id,agent.id);
 const rows=store.db.prepare("SELECT id,data FROM records WHERE kind='meal'").all() as any[];
 assert.equal(rows.length,2);
 const scheduled=JSON.parse(rows.find(r=>r.id!=='photo-meal').data);assert.equal(scheduled.status,'eaten');assert.equal(scheduled.foods[0].caloriesKcal.value,200);
 assert.equal(JSON.parse(rows.find(r=>r.id==='photo-meal').data).status,'candidate');
 const plan=store.db.prepare("SELECT data FROM records WHERE kind='page' AND id<>'keep-note'").get() as any;assert.equal(JSON.parse(plan.data).nutritionPlan.meals.length,1);
 run(['xcresulttool','export','attachments','--path',resolve(out,'DietFlow.xcresult'),'--output-path',resolve(out,'screenshots')]);
 writeFileSync(resolve(out,'receipt.json'),JSON.stringify({passed:true,realPhone:false,oldRecordPreserved:true,agentPreserved:true},null,2));
 console.log(out);
}finally{
 runner?.kill('SIGTERM');await control.close();await app.close();
 if(previous)writeFileSync(config,previous);else if(existsSync(config))unlinkSync(config);
 if(sim){try{run(['simctl','shutdown',sim]);}catch{}run(['simctl','delete',sim]);}
 writeFileSync(resolve(out,'cleanup.json'),JSON.stringify({simulatorDeleted:!!sim,browsersCreated:0}));
}
