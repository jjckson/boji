import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import Fastify from 'fastify';
import { Store } from '../service/store.js';
import { createApp } from '../service/app.js';
import { invitationURL } from '../service/connection-schema.js';
import { connectMCP } from '../tests/mcp-client.js';
import QRCode from 'qrcode';

await acquireIOS();

const deviceID=process.env.BOJI_PLAN_SIMULATOR_ID;
assert.ok(deviceID,'Set BOJI_PLAN_SIMULATOR_ID to a dedicated Boji Plan UI Validation simulator.');
const inventory=JSON.parse(execFileSync('/usr/bin/xcrun',['simctl','list','devices','--json'],{encoding:'utf8'}));
const device=(Object.values(inventory.devices).flat() as any[]).find(d=>d.udid===deviceID);
assert.ok(device?.name.startsWith('Boji Plan UI Validation'),'Never reset an ordinary simulator.');
const wasBooted=device.state==='Booted',root=resolve('validation/connection-'+Date.now());mkdirSync(root,{recursive:true,mode:0o700});
const resource=resolve('ios/BojiUITests/ValidationConnection.json'),previous=existsSync(resource)?readFileSync(resource):undefined;
const store=new Store(resolve(root,'data')),app=createApp(store),control=Fastify({logger:false});
const owner=store.createClient('合成资料管理','owner'),agent=store.createClient('合成 MCP','agent');
let client:Awaited<ReturnType<typeof connectMCP>>|undefined;
const call=async(name:string,args:Record<string,unknown>)=>{
  const result=await client!.callTool({name,arguments:args});assert.ok(!result.isError,JSON.stringify(result));return result.structuredContent as any;
};
let dropped=false,receiptsOnline=false,refusedReceipts=0,retryVerified=false,pendingVerified=false,savedVerified=false,agentVerified=false;
let writesOnline=true,conflictVerified=false,resolvedVerified=false;
let runner:ReturnType<typeof spawn>|undefined;
const token=randomUUID();
control.addHook('onRequest',async(request,reply)=>{if(request.headers['x-validation-token']!==token)return reply.code(403).send({error:'validation_only'});});
app.addHook('onSend',async(request,reply,payload)=>{
  if(request.url==='/v1/pair'&&!dropped&&reply.statusCode===200) {
    dropped=true;reply.code(503);return JSON.stringify({error:'synthetic_lost_pair_response',message:'隔离验收：首次配对响应丢失，请重试'});
  }
  return payload;
});
app.addHook('onRequest',async(request,reply)=>{
  if(request.url==='/v1/records'&&request.method==='POST'&&!writesOnline)return reply.code(503).send({error:'synthetic_offline',message:'隔离验收：手机修改暂未上传'});
  if(request.url==='/v1/sync/receipts'&&!receiptsOnline) {refusedReceipts++;return reply.code(503).send({error:'synthetic_receipt_outage',message:'隔离验收：回执服务中断'});}
});
control.post('/retry',async()=>{
  assert.ok(dropped);assert.equal(store.listClients().filter(c=>c.name==='扫码测试手机').length,1);retryVerified=true;return {ok:true};
});
control.post('/pending',async()=>{
  assert.ok(refusedReceipts>=2);assert.equal(store.phoneDelivery('profile',1).devices[0].state,'awaiting_receipt');pendingVerified=true;return {ok:true};
});
control.post('/resume',async()=>{receiptsOnline=true;return {ok:true};});
control.post('/saved',async()=>{
  const delivery=await call('get_phone_delivery',{recordID:'profile',version:1});assert.equal(delivery.devices[0].state,'phone_saved');savedVerified=true;return {ok:true};
});
control.post('/agent',async()=>{
  const task=(await call('begin_external_task',{provider:'codex',prompt:'隔离扫码回执验收，只改合成 profile',requestID:randomUUID(),contextIDs:['profile']})).task;
  const profile=await call('get_record',{id:'profile'});
  await call('save_profile',{taskID:task.id,id:'profile',expectedVersion:profile.version,requestID:randomUUID(),data:{...profile.data,goal:'MCP 版本 2 已回到手机'}});
  await call('finish_external_task',{taskID:task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'隔离写回完成',questions:[],referencedRecordIDs:['profile'],evidence:[{recordID:'profile',version:2}]}});
  return {ok:true};
});
control.post('/verified',async()=>{
  for(let attempt=0;attempt<30;attempt++) {
    const delivery=await call('get_phone_delivery',{recordID:'profile',version:2});
    if(delivery.devices[0].state==='phone_saved') {agentVerified=true;return {ok:true};}
    await new Promise(done=>setTimeout(done,200));
  }
  throw new Error('MCP write has no phone persistence receipt');
});
control.post('/hold-writes',async()=>{writesOnline=false;return {ok:true};});
control.post('/conflict',async()=>{
  const task=(await call('begin_external_task',{provider:'codex',prompt:'隔离冲突回执验收',requestID:randomUUID(),contextIDs:['profile']})).task;
  const profile=await call('get_record',{id:'profile'});writesOnline=true;
  await call('save_profile',{taskID:task.id,id:'profile',expectedVersion:profile.version,requestID:randomUUID(),data:{...profile.data,goal:'MCP 冲突版本 3'}});
  await call('finish_external_task',{taskID:task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:'隔离冲突写入',questions:[],referencedRecordIDs:['profile'],evidence:[{recordID:'profile',version:3}]}});
  return {ok:true};
});
control.post('/conflict-unacknowledged',async()=>{
  const delivery=await call('get_phone_delivery',{recordID:'profile',version:3});
  assert.equal(delivery.devices[0].state,'awaiting_receipt');assert.equal(delivery.devices[0].latestSavedVersion,2);conflictVerified=true;return {ok:true};
});
control.post('/resolved',async()=>{
  for(let attempt=0;attempt<30;attempt++) {
    const delivery=await call('get_phone_delivery',{recordID:'profile',version:3});
    if(delivery.devices[0].state==='phone_saved') {resolvedVerified=true;return {ok:true};}
    await new Promise(done=>setTimeout(done,200));
  }
  throw new Error('Conflict resolution has no persistence receipt');
});
try {
  store.saveRecord({id:'profile',kind:'profile',data:{goal:'扫码初始目标',trainingPreferences:'',dietPreferences:'',notes:''},expectedVersion:0,requestID:'seed'},{actor:owner});
  const baseURL='http://localhost:8894',pairing=store.createPairing('扫码测试手机','owner');
  const url=invitationURL({version:1,baseURL,serviceName:'隔离扫码验收',...pairing});
  await QRCode.toFile(resolve(root,'invitation.png'),url,{width:720});
  execFileSync('/usr/bin/swift',[resolve('scripts/verify-pairing-qr.swift'),resolve(root,'invitation.png')],{env:{...process.env,BOJI_QR_EXPECTED_SHA256:createHash('sha256').update(url).digest('hex')},stdio:'pipe'});
  await app.listen({host:'127.0.0.1',port:8894});await control.listen({host:'127.0.0.1',port:8895});
  client=await connectMCP(app,{authorization:'Bearer '+agent.token},'connection-validation');
  writeFileSync(resource,JSON.stringify({invitationURL:url,validationURL:'http://localhost:8895',triggerToken:token}),{mode:0o600});
  readySimulator(deviceID);
  try {execFileSync('/usr/bin/xcrun',['simctl','uninstall',deviceID,'com.jakksey.boji.fitness'],{stdio:'pipe'});} catch(error:any) {if(!String(error.stderr).includes('not installed'))throw error;}
  runner=spawn('/usr/bin/xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+deviceID,
    '-derivedDataPath','/private/tmp/boji-connection-build','-resultBundlePath',resolve(root,'Connection.xcresult'),'-only-testing:BojiUITests/BojiUITests/testQRPairRetryAndPhoneReceipt','-only-testing:BojiUITests/BojiUITests/testInvalidPairingInvitations','CODE_SIGN_IDENTITY=-','test'],{stdio:['ignore','pipe','pipe']});
  let log='';for(const stream of [runner.stdout,runner.stderr])stream?.on('data',bytes=>{log+=bytes;writeFileSync(resolve(root,'uitest.log'),log,{mode:0o600});});
  const exit=await new Promise((done,reject)=>{runner!.on('exit',done);runner!.on('error',reject);});
  assert.equal(exit,0,'Native connection validation failed: '+root);
  assert.ok(retryVerified&&pendingVerified&&savedVerified&&agentVerified&&conflictVerified&&resolvedVerified);
  writeFileSync(resolve(root,'receipt.json'),JSON.stringify({status:'passed',isolated:true,physical:false,deviceID,verifiedAt:new Date().toISOString(),qrImageDecodedByApple:true,qrPayloadConfirmation:true,invalidInvitationsRejected:true,physicalCameraScanned:false,pairResponseLost:true,onlyOneClient:true,retryVerified,pendingAcrossAppRestart:pendingVerified,receiptViaMCP:savedVerified,mcpWriteAutomaticallyPersisted:agentVerified,conflictVersionNotAcknowledged:conflictVerified,receiptAfterConflictResolution:resolvedVerified},null,2));
  execFileSync('/usr/bin/xcrun',['xcresulttool','export','attachments','--path',resolve(root,'Connection.xcresult'),'--output-path',resolve(root,'screenshots'),'--filter','*.png'],{stdio:'pipe'});
  console.log('扫码确认、安全重试和手机保存回执验收通过：'+root);
} finally {
  runner?.kill('SIGTERM');await client?.close();await control.close();await app.close();
  if(previous)writeFileSync(resource,previous,{mode:0o600});else if(existsSync(resource))unlinkSync(resource);
  if(!wasBooted)try {execFileSync('/usr/bin/xcrun',['simctl','shutdown',deviceID]);}catch {}
}
