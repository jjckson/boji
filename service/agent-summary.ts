import {agentProfileMap} from './agent-profile.js';
import type { Store } from './store.js';
import { accessTotals } from './agent-access.js';

/** Complete UTC calendar-day aggregates, independent of the activity feed's page size. */
export function agentSummary(store:Store) {
 const since=new Date(Date.now()-6*86400000).toISOString().slice(0,10)+'T00:00:00.000Z';
 const calls=accessTotals(store),profiles=agentProfileMap(store);
 const changes=store.db.prepare(`SELECT c.actor_id,COUNT(*) AS n,COUNT(DISTINCT c.record_id) AS records
   FROM changes c WHERE c.actor_role='agent' AND c.created_at>=?
   AND NOT EXISTS(SELECT 1 FROM agent_activity_hidden h WHERE h.change_id=c.id) GROUP BY c.actor_id`).all(since) as any[];
 const modifications=new Map(changes.map(row=>[row.actor_id,row]));
 const rows=store.db.prepare("SELECT id,name,via,access,kinds,approval,expires_at,created_at,last_seen_at FROM clients WHERE role='agent' AND revoked=0 ORDER BY last_seen_at DESC,created_at DESC").all() as any[];
 const agents=rows.map(row=>({connection:{id:row.id,name:row.name,via:row.via??'direct',access:row.access,
   kinds:row.kinds?JSON.parse(row.kinds):null,approved:row.approval!=='pending',expiresAt:row.expires_at,
   expired:!!row.expires_at&&Date.parse(row.expires_at)<=Date.now(),createdAt:row.created_at,lastSeenAt:row.last_seen_at,calls7d:calls[row.id]??0,...profiles.get(row.id)},
   changes7d:Number(modifications.get(row.id)?.n??0),records7d:Number(modifications.get(row.id)?.records??0)}));
 return {since,days:7,timeZone:'UTC',agents,totals:{calls:agents.reduce((n,a)=>n+a.connection.calls7d,0),changes:agents.reduce((n,a)=>n+a.changes7d,0)}};
}
