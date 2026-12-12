import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {Store} from '../service/store.js';
import {createApp} from '../service/app.js';
test('Agent 显示资料独立保存，保留凭据和来源，限制 owner 修改并跨重启保留',async()=>{
 const dir=mkdtempSync(join(tmpdir(),'boji-agent-profile-'));const store=new Store(dir),app=createApp(store,{hooks:false});
 try{
 const owner=store.createClient('手机','owner'),agent=store.createClient('Muse','agent');
 const headers={authorization:'Bearer '+owner.token},url='/v1/agent/profiles/'+agent.id;
 const before=store.db.prepare('SELECT * FROM clients WHERE id=?').get(agent.id);
 const avatar='data:image/jpeg;base64,/9j/2Q==';
 let r=await app.inject({method:'PATCH',url,headers,payload:{name:'  我的教练  ',avatar}});assert.equal(r.statusCode,200,r.body);assert.equal(r.json().name,'我的教练');assert.equal(r.json().originalName,'Muse');
 assert.deepEqual(store.db.prepare('SELECT * FROM clients WHERE id=?').get(agent.id),before);
 const summary=(await app.inject({url:'/v1/agent/summary',headers})).json();assert.equal(summary.agents[0].connection.avatar,avatar);
 assert.equal((await app.inject({method:'PATCH',url,headers:{authorization:'Bearer '+agent.token},payload:{name:'冒充',avatar:null}})).statusCode,403);
 for(const payload of [{name:'',avatar:null},{name:'x',avatar:'https://example.com/a.jpg'},{name:'x',avatar:null,access:'write'}])assert.equal((await app.inject({method:'PATCH',url,headers,payload})).statusCode,422);
 const reopened=new Store(dir);assert.equal((reopened.db.prepare('SELECT display_name FROM agent_profiles WHERE client_id=?').get(agent.id) as any).display_name,'我的教练');reopened.db.close();
 assert.equal(store.authenticate(agent.token).id,agent.id);
 r=await app.inject({method:'PATCH',url,headers,payload:{name:'教练',avatar:null}});assert.equal(r.json().avatar,null);
 store.revokeClient(agent.id,owner);assert.equal((await app.inject({method:'PATCH',url,headers,payload:{name:'x',avatar:null}})).statusCode,404);
 }finally{await app.close();rmSync(dir,{recursive:true,force:true});}
});
