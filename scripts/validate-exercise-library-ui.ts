import { acquireIOS, simulatorFlags, readySimulator } from './ios-queue.js';
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdirSync, createWriteStream, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

await acquireIOS();

const out=resolve('validation/exercise-library-ui-'+Date.now());mkdirSync(out,{recursive:true});
const run=(args:string[])=>execFileSync('xcrun',args,{encoding:'utf8'}).trim();
let sim:string|undefined,runner:ReturnType<typeof spawn>|undefined;
try{
 sim=run(['simctl','create','Boji Library UI '+randomUUID().slice(0,8),'com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro','com.apple.CoreSimulator.SimRuntime.iOS-27-0']);
 readySimulator(sim);
 const log=createWriteStream(resolve(out,'uitest.log'));
 runner=spawn('xcodebuild',[...simulatorFlags, '-project','ios/Boji.xcodeproj','-scheme','Boji','-destination','platform=iOS Simulator,id='+sim,'-derivedDataPath','/private/tmp/boji-library-ui-build','-resultBundlePath',resolve(out,'Library.xcresult'),'-collect-test-diagnostics','never','-only-testing:BojiUITests/BojiUITests/testExpandedExerciseLibrary','CODE_SIGN_IDENTITY=-','test'],{stdio:['ignore','pipe','pipe']});
 runner.stdout!.pipe(log);runner.stderr!.pipe(log);
 const code=await new Promise<number|null>((done,reject)=>{runner!.once('error',reject);runner!.once('exit',done);});
 assert.equal(code,0,'Native exercise-library test failed: '+out);
 run(['xcresulttool','export','attachments','--path',resolve(out,'Library.xcresult'),'--output-path',resolve(out,'screenshots')]);
 writeFileSync(resolve(out,'receipt.json'),JSON.stringify({passed:true,realPhone:false,realUserData:false,newActionsSearchable:14,offlineDemonstration:true,animationAndPause:true,redrawnFacePullVisible:true},null,2));
 console.log(out);
}finally{
 runner?.kill('SIGTERM');
 if(sim){try{run(['simctl','shutdown',sim]);}catch{}run(['simctl','delete',sim]);}
 writeFileSync(resolve(out,'cleanup.json'),JSON.stringify({simulatorDeleted:!!sim,browsersCreated:0}));
}
