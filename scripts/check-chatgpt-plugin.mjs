import assert from 'node:assert/strict';
import {execFileSync,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';

const root=fileURLToPath(new URL('../',import.meta.url));
const pkg=resolve(root,'output/boji-plugin-review',process.argv.includes('--release')?'Boji.zip':'Boji-draft.zip');
const entries=execFileSync('unzip',['-Z1',pkg],{encoding:'utf8'}).trim().split('\n');
assert.deepEqual(entries.sort(),['.codex-plugin/plugin.json','.mcp.json','assets/logo.png','skills/setup/SKILL.md']);
const read=key=>execFileSync('unzip',['-p',pkg,key]);
const m=JSON.parse(read('.codex-plugin/plugin.json')),ext=m.extensions['com.openai'];
const logo=read('assets/logo.png'),w=logo.readUInt32BE(16);
assert.ok(w>=48&&w<=4096&&w===logo.readUInt32BE(20)&&logo.length<=5*1024*1024);
assert.equal(m.name,'boji');assert.equal(m.mcpServers,'./.mcp.json');assert.equal(m.skills,'./skills/');
assert.equal(ext.onboardingSkill,'./skills/setup/SKILL.md');
assert.match(read('skills/setup/SKILL.md').toString(),/list_workouts/);
const all=entries.filter(k=>!k.endsWith('.png')).map(k=>read(k).toString()).join('\n');
assert.doesNotMatch(all,/review-[0-9a-f]{12}|client_secret|Bearer [A-Za-z0-9_-]{10,}|PRIVATE_FIXTURE_NOTE|BEGIN PRIVATE KEY|127\.0\.0\.1|trycloudflare|\/boji\/[ic]\//i);
const expected=['list_workouts','get_workout_progress','get_exercise_alternatives','propose_workout_change'];
const {positive,negative}=ext.review.test_cases;
assert.equal(positive.length,5);assert.equal(negative.length,3);
for(const c of [...positive,...negative])assert.ok(c.description&&c.prompt&&c.expected_behavior);
assert.deepEqual([...new Set(positive.flatMap(c=>c.tools_triggered.split(/, */)))].sort(),expected.sort());
const servers=JSON.parse(read('.mcp.json')).mcpServers;
assert.deepEqual(Object.keys(servers),['boji']);
const {url,extensions}=servers.boji;
const issuer='https://getboji.com/boji/chatgpt';
assert.equal(url,issuer+'/mcp');
assert.deepEqual(extensions['com.openai'].auth,{type:'oauth',authorizationUrl:issuer+'/authorize',tokenUrl:issuer+'/token',registrationUrl:issuer+'/register',client:{mode:'dcr'}});
if(process.argv.includes('--release')){
  assert.equal(process.env.BOJI_VERIFIED_PUBLISHER,m.author.name);
  assert.equal(m.author.name,m.interface.developerName);
  assert.match(ext.review.demo_recording_url,/^https:\/\//);
}
console.log('Local package OK: 4 files, 4 tools, 8 review cases, no private fixtures or embedded credentials.');
console.log('SHA256',createHash('sha256').update(execFileSync('unzip',['-p',pkg])).digest('hex'),'uncompressed payload');
if(process.argv.includes('--public')){
  const endpoints=[
    ['website','https://getboji.com/'],['support',m.interface.supportURL],['terms',m.interface.termsOfServiceURL],['privacy',m.interface.privacyPolicyURL],
    ['issuer','https://getboji.com/.well-known/oauth-authorization-server/boji/chatgpt'],
    ['resource','https://getboji.com/.well-known/oauth-protected-resource/boji/chatgpt/mcp'],
    ['plugin',url]
  ];
  const results=await Promise.all(endpoints.map(async([label,target])=>{
    try{
      const extra=label==='plugin'?['-H','Content-Type: application/json','--data','{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","clientInfo":{"name":"boji-preflight","version":"1"},"capabilities":{}}}']:[];
      const {stdout}=await promisify(execFile)('curl',['-q','-sS','--max-time','12','--proto','=https','--max-filesize','1048576','-w','\n%{http_code}',...extra,target]);
      const code=Number(stdout.trim().slice(-3)),body=stdout.slice(0,stdout.lastIndexOf('\n'));
      let pass=code===(label==='plugin'?401:200);
      if(pass&&label==='issuer')pass=JSON.parse(body).issuer===issuer;
      if(pass&&label==='resource')pass=JSON.parse(body).resource===url;
      if(pass&&label==='privacy')pass=body.includes('ChatGPT')&&!body.includes('when enabled');
      return [label,code,pass];
    }catch{return [label,'unverified',false];}
  }));
  for(const [label,code,pass] of results)console.log(label,code,pass?'OK':'CHECK');
  if(results.some(([, ,pass])=>!pass))process.exitCode=1;
}
