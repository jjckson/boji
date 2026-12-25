import {mkdtempSync,rmSync,mkdirSync,readFileSync,copyFileSync,writeFileSync,renameSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {resolve} from 'node:path';
import assert from 'node:assert/strict';
import {fileURLToPath} from 'node:url';

const root=fileURLToPath(new URL('../',import.meta.url)),source=resolve(root,'plugins/boji'),out=resolve(root,'output/boji-plugin-review');
const manifest=JSON.parse(readFileSync(resolve(source,'.codex-plugin/plugin.json'),'utf8'));
const ext=manifest.extensions['com.openai'];
const publisher=process.env.BOJI_VERIFIED_PUBLISHER?.trim(),video=process.env.BOJI_REVIEW_VIDEO_URL;
const final=process.argv.includes('--release');
if(final&&(!publisher||!video))throw new Error('Supply verified personal publisher and a public walkthrough URL for the release package.');
if(publisher){
  assert.ok(publisher.length<=80);
  manifest.interface.developerName=publisher;
  manifest.author={name:publisher,email:'hello@getboji.com',url:'https://getboji.com/'};
}
if(video){
  const u=new URL(video);assert.ok(u.protocol==='https:'&&!u.username&&!u.password&&!u.search&&!u.hash);
  ext.review.demo_recording_url=u.href;
}
if(process.env.BOJI_PLUGIN_CATEGORY)manifest.interface.category=process.env.BOJI_PLUGIN_CATEGORY;
const listing=manifest.interface;
assert.ok(listing.shortDescription.length<=30&&listing.displayName.length<=30);
for(const k of ['websiteURL','supportURL','privacyPolicyURL','termsOfServiceURL'])assert.equal(new URL(listing[k]).origin,'https://getboji.com');
assert.equal(ext.review.test_cases.positive.length,5);assert.equal(ext.review.test_cases.negative.length,3);
const mcp=JSON.parse(readFileSync(resolve(source,'.mcp.json'),'utf8'));
const gateway=mcp.mcpServers.boji;
assert.equal(gateway.url,'https://getboji.com/boji/chatgpt/mcp');
assert.equal(gateway.extensions['com.openai'].auth.type,'oauth');
assert.ok(!gateway.headers&&Object.keys(mcp.mcpServers).length===1);
mkdirSync(out,{recursive:true});
const tmp=mkdtempSync(resolve(out,'stage-'));
try{
  mkdirSync(resolve(tmp,'.codex-plugin'));mkdirSync(resolve(tmp,'assets'));mkdirSync(resolve(tmp,'skills/setup'),{recursive:true});
  writeFileSync(resolve(tmp,'.codex-plugin/plugin.json'),JSON.stringify(manifest,null,2)+'\n');
  for(const f of ['.mcp.json','skills/setup/SKILL.md'])copyFileSync(resolve(source,f),resolve(tmp,f));
  copyFileSync(resolve(root,'ios/Boji/Assets.xcassets/AppIcon.appiconset/AppIcon.png'),resolve(tmp,'assets/logo.png'));
  const files=['.codex-plugin/plugin.json','.mcp.json','skills/setup/SKILL.md','assets/logo.png'];
  execFileSync('zip',['-X','-q','package.zip',...files],{cwd:tmp,env:{...process.env,COPYFILE_DISABLE:'1'}});
  const names=execFileSync('unzip',['-Z1','package.zip'],{cwd:tmp,encoding:'utf8'}).trim().split('\n');
  assert.deepEqual(names.sort(),files.sort());
  const destination=resolve(out,final?'Boji.zip':'Boji-draft.zip');
  renameSync(resolve(tmp,'package.zip'),destination);
  console.log('Built',destination);
}finally{rmSync(tmp,{recursive:true,force:true});}
