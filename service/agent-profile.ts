import {z} from 'zod';
import {Store,DomainError} from './store.js';
const prepared=new WeakSet<Store>();
function ensure(store:Store){if(prepared.has(store))return;store.db.exec('CREATE TABLE IF NOT EXISTS agent_profiles(client_id TEXT PRIMARY KEY,display_name TEXT NOT NULL,avatar TEXT)');prepared.add(store);}
export function agentProfileMap(store:Store){ensure(store);return new Map((store.db.prepare('SELECT client_id,display_name,avatar FROM agent_profiles').all() as any[]).map(r=>[r.client_id,{name:r.display_name as string,avatar:r.avatar as string|null}]));}
export function agentProfile(store:Store,id:string){
 const client=store.db.prepare("SELECT id,name FROM clients WHERE id=? AND role='agent' AND revoked=0").get(id) as any;
 if(!client)throw new DomainError(404,'agent_not_found','这个 Agent 不存在或已删除。');
 const profile=agentProfileMap(store).get(id);
 return {id,name:profile?.name??client.name,avatar:profile?.avatar??null,originalName:client.name};
}
export const agentProfileInput=z.object({name:z.string().trim().min(1).max(60).refine(s=>!/[\u0000-\u001f\u007f]/.test(s)),avatar:z.string().max(100000).regex(/^data:image\/jpeg;base64,[A-Za-z0-9+/]+={0,2}$/).refine(s=>{const b=Buffer.from(s.slice(23),'base64');return b.length>=4&&b.length<=74000&&b[0]===255&&b[1]===216&&b.at(-2)===255&&b.at(-1)===217;}).nullable()}).strict();
export function updateAgentProfile(store:Store,id:string,raw:unknown){
 agentProfile(store,id);const value=agentProfileInput.parse(raw);
 store.db.prepare('INSERT INTO agent_profiles(client_id,display_name,avatar) VALUES(?,?,?) ON CONFLICT(client_id) DO UPDATE SET display_name=excluded.display_name,avatar=excluded.avatar').run(id,value.name,value.avatar);
 store.notify('clients');return agentProfile(store,id);
}
