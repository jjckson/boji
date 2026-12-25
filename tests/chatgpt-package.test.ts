import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {trainingPlugin} from '../service/chatgpt/tools.js';
import {InMemoryTransport} from '@modelcontextprotocol/sdk/inMemory.js';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';

test('ChatGPT 插件包 · 引导、审核用例与实际工具清单一致，固定 OAuth 地址不夹带凭据',async()=>{
  const pkg=resolve('plugins','boji');
  const manifest=JSON.parse(readFileSync(resolve(pkg,'.codex-plugin/plugin.json'),'utf8'));
  const ext=manifest.extensions['com.openai'];
  const mcp=JSON.parse(readFileSync(resolve(pkg,manifest.mcpServers),'utf8'));
  assert.equal(manifest.name,'boji');
  assert.equal(manifest.interface.shortDescription.length<=30,true);
  assert.equal(manifest.interface.defaultPrompt.length,3);
  assert.equal(ext.review.commerce,false);
  assert.equal(ext.review.test_cases.positive.length,5);
  assert.equal(ext.review.test_cases.negative.length,3);
  assert.deepEqual(Object.keys(mcp.mcpServers),['boji']);
  const provider=mcp.mcpServers.boji;
  assert.equal(provider.url,'https://getboji.com/boji/chatgpt/mcp');
  assert.equal(provider.headers,undefined);
  const issuer=provider.url.slice(0,-4);
  assert.deepEqual(provider.extensions['com.openai'].auth,{
    type:'oauth',authorizationUrl:issuer+'/authorize',tokenUrl:issuer+'/token',registrationUrl:issuer+'/register',client:{mode:'dcr'}
  });
  const [a,b]=InMemoryTransport.createLinkedPair();
  const server=trainingPlugin(()=>{throw new Error('Listing tools must not read accounts.');});
  const client=new Client({name:'contract',version:'1'});
  try{
    await server.connect(a);await client.connect(b);
    const names=(await client.listTools()).tools.map(t=>t.name);
    const cases=ext.review.test_cases.positive.flatMap((c:{tools_triggered:string})=>c.tools_triggered.split(/, */));
    assert.deepEqual(new Set(cases),new Set(names));
    const skill=readFileSync(resolve(pkg,ext.onboardingSkill),'utf8');
    assert.match(skill,/name: setup/);assert.match(skill,/list_workouts/);
    assert.doesNotMatch(skill,/https:\/\/[^\s]*\/i\/|bearer [A-Za-z0-9_-]+/i);
  }finally{await client.close();await server.close();}
});
