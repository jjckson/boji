import {createHash,randomBytes,randomUUID} from 'node:crypto';
import {z} from 'zod';
import {type Actor,idSchema,workoutSchema} from './schema.js';
import {DomainError, type Store,type WorkoutProposal} from './store.js';
import {adjustmentSchema,adjustRemaining,liveSnapshot,timeBudgetSchema,untouched,validateBudget} from './live-workout.js';
import {exerciseAlternatives} from './training.js';

type Workout=z.infer<typeof workoutSchema>;
const sha=(input:string)=>createHash('sha256').update(input).digest('hex');
const seconds=4*60;
const problem=(code:string,message:string):never=>{throw new DomainError(409,code,message);};
const invalid=():never=>problem('invalid_decision','确认已过期或已使用，请查看最新提案。');
const stale=():never=>problem('stale_proposal','训练已更新，请按当前进度重新提案。');
export const proposeInput=z.object({
  workoutID:idSchema,baseVersion:z.number().int().positive(),requestID:idSchema,
  adjustment:adjustmentSchema,summary:z.string().trim().min(1).max(400),
  budget:timeBudgetSchema.optional(),
}).strict();
export const decideInput=z.object({
  proposalID:idSchema,proof:z.string().regex(/^[a-f0-9]{64}$/),decision:z.enum(['accept','reject'])
}).strict();

function ensure(store:Store){
  store.db.exec(`CREATE TABLE IF NOT EXISTS grok_proposals (
    proposal_id TEXT PRIMARY KEY, client_id TEXT NOT NULL, record_id TEXT NOT NULL,
    version INTEGER NOT NULL, data_hash TEXT NOT NULL, budget TEXT,
    proof_hash TEXT, expires INTEGER, decision TEXT, decided_at TEXT, saved_version INTEGER
  )`);
}

// The only identity used to record a click is the owner that explicitly granted
// this connection. Neither caller arguments nor client names select an owner.
export function authority(store:Store,agent:Actor):Actor {
  const at=new Date().toISOString();
  const row=store.db.prepare(`SELECT o.id,o.name FROM grok_grants g
    JOIN clients o ON o.id=g.owner_id JOIN clients c ON c.id=g.client_id
    JOIN agent_invites i ON i.id=g.invite_id AND i.client_id=c.id
    WHERE c.id=? AND c.role='agent' AND c.via='invite' AND c.approval='approved'
    AND c.revoked=0 AND c.access='write' AND c.kinds='["workout"]'
    AND i.used_at IS NOT NULL AND i.revoked=0 AND o.role='owner' AND o.revoked=0
    AND (o.expires_at IS NULL OR o.expires_at>?) AND (c.expires_at IS NULL OR c.expires_at>?)`).get(agent.id,at,at);
  if(!row||agent.role!=='agent'||agent.access==='read'||agent.via!=='invite')
    throw new DomainError(403,'grok_not_authorized','此连接未获授权或已失效。');
  if(store.paused)throw new DomainError(423,'agent_paused','波吉已暂停 Agent。');
  return {role:'owner',id:String(row.id),name:String(row.name)};
}

function remaining(ex:Workout['exercises'][number]){
  return ex.sets.filter(s=>!s.completed&&!s.skipped).length;
}
export function active(store:Store) {
  // Never allow arbitrary workout IDs or expose a user's history.
  const row=store.db.prepare(`SELECT id FROM records WHERE kind='workout' AND archived=0
    AND json_extract(data,'$.status') IN ('in_progress','planned')
    AND json_extract(data,'$.endedAt') IS NULL ORDER BY
    CASE json_extract(data,'$.status') WHEN 'in_progress' THEN 0 ELSE 1 END,
    CASE WHEN json_extract(data,'$.status')='planned' THEN julianday(json_extract(data,'$.occurredAt')) END,
    updated_at DESC, id LIMIT 1`).get();
  if(!row)return problem('no_workout','请先在波吉选择一节待开始或正在进行的训练。');
  const record=store.getRecord(String(row.id));
  return {id:record.id,version:record.version,workout:workoutSchema.parse(record.data)};
}
export function training(store:Store,agent:Actor,budget?:z.infer<typeof timeBudgetSchema>){
  authority(store,agent);
  const {workout:w,id,version}=active(store);
  const alternatives=(catalogID?:string)=>{
    if(!catalogID)return [];
    try{return exerciseAlternatives(catalogID,w.exercises.map(e=>e.catalogID??'')).alternatives.slice(0,3).map(a=>({catalogID:a.id,name:a.name}));}
    catch(e){if(e instanceof DomainError&&e.code==='exercise_missing')return [];throw e;}
  };
  const exercises=w.exercises.map(e=>({
    exerciseID:e.id,name:e.name,targets:e.targets,completed:e.sets.filter(s=>s.completed&&!s.skipped).length,
    remaining:remaining(e),editableSetIDs:e.sets.filter(untouched).map(s=>s.id),
    alternatives:alternatives(e.catalogID)
  }));
  return {workoutID:id,version,title:w.title,status:w.status,exercises,
    ...(budget&&w.status==='in_progress'?{budget:liveSnapshot(w,budget).budget}:{})};
}

function preview(before:Workout,after:Workout){
  const rows=[...new Set([...before.exercises,...after.exercises].map(e=>e.id))].map(id=>{
    const a=before.exercises.find(e=>e.id===id),b=after.exercises.find(e=>e.id===id);
    const from=a?remaining(a):0,to=b?remaining(b):0;
    const changedWeight=a&&b&&a.targets?.weightKg!==b.targets?.weightKg;
    return {name:(a??b)!.name,from,to,...(changedWeight?{oldKg:a.targets?.weightKg??null,newKg:b.targets?.weightKg}:{}),
      ...(b&&!a?{added:true}:{})};
  });
  return {title:before.title,completed:before.exercises.flatMap(e=>e.sets).filter(s=>s.completed&&!s.skipped).length,
    before:rows.reduce((n,e)=>n+e.from,0),after:rows.reduce((n,e)=>n+e.to,0),
    rows:rows.filter(r=>r.from||r.to)};
}

type Entry={client_id:string;record_id:string;version:number;data_hash:string;budget:string|null;
  proof_hash:string|null;expires:number|null;decision:string|null;saved_version:number|null};
function lookup(store:Store,agent:Actor,id:string){
  const entry=store.db.prepare('SELECT * FROM grok_proposals WHERE client_id=? AND proposal_id=?').get(agent.id,id) as Entry|undefined;
  if(!entry)return invalid();
  const raw=store.db.prepare('SELECT * FROM workout_proposals WHERE id=? AND actor_id=? AND record_id=?').get(id,agent.id,entry.record_id);
  const p=raw&&store.decodeProposal(raw);
  if(!p||p.actorID!==agent.id||p.baseVersion!==entry.version||p.recordID!==entry.record_id||
    !p.taskID||store.getTask(p.taskID).status!=='succeeded'||sha(JSON.stringify(p.data))!==entry.data_hash)return invalid();
  return {entry,p};
}
function current(store:Store,p:WorkoutProposal){
  const r=active(store);
  if(p.status!=='pending'||r.id!==p.recordID||r.version!==p.baseVersion)return stale();
  return r.workout;
}

export function propose(store:Store,agent:Actor,raw:unknown){
  const input=proposeInput.parse(raw);
  return store.transaction(()=>{
    authority(store,agent);ensure(store);store.assertResourceQuota();
    const id=store.idempotent(agent.id+':grok:'+input.requestID,input,()=>{
      const {workout:before,id,version}=active(store);
      if(input.workoutID!==id||input.baseVersion!==version)return stale();
      const after=adjustRemaining(before,input.adjustment,input.summary);
      if(input.budget)validateBudget(before,after,input.budget);
      if(input.adjustment.action==='weight'){
        const target=input.adjustment.exerciseID;
        const ex=after.exercises.find(e=>e.id===target)!;
        if(ex.sets.some(s=>!s.completed&&!s.skipped&&!untouched(s)))
          return problem('protected_set','此动作有正在填写的组，请先在波吉完成记录。');
        if(before.status==='in_progress')for(const set of ex.sets)if(untouched(set))set.useTargetValues=true;
      }
      const task=store.beginExternal({prompt:input.summary,provider:'other',contextIDs:[id],requestID:randomUUID()},agent);
      const p=store.createWorkoutProposal({recordID:id,baseVersion:version,data:after,summary:input.summary,requestID:randomUUID()},{actor:agent,taskID:task.id});
      store.collaboration.attachChat(task.id,agent,id,version,input.budget);
      store.finishExternal({taskID:task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary:input.summary,
        questions:[],referencedRecordIDs:[id],evidence:[{recordID:id,version}]}},agent);
      store.db.prepare(`INSERT INTO grok_proposals(proposal_id,client_id,record_id,version,data_hash,budget) VALUES (?,?,?,?,?,?)`)
        .run(p.id,agent.id,id,version,sha(JSON.stringify(p.data)),input.budget?JSON.stringify(input.budget):null);
      return p.id;
    });
    return showProposal(store,agent,id);
  });
}

export function showProposal(store:Store,agent:Actor,id:string){
  return store.transaction(()=>{
    authority(store,agent);ensure(store);
    const {p,entry}=lookup(store,agent,id);
    const before=current(store,p),after=workoutSchema.parse(p.data);
    if(entry.budget)validateBudget(before,after,timeBudgetSchema.parse(JSON.parse(entry.budget)));
    const proof=randomBytes(32).toString('hex'),expires=Date.now()+seconds*1000;
    store.db.prepare('UPDATE grok_proposals SET proof_hash=?,expires=? WHERE proposal_id=?').run(sha(proof),expires,id);
    return {card:{proposalID:id,version:p.baseVersion,state:'pending',...preview(before,after)},proof,expires};
  });
}

export function decide(store:Store,agent:Actor,raw:unknown){
  const input=decideInput.parse(raw);
  return store.transaction(()=>{
    const owner=authority(store,agent);ensure(store);
    const {p,entry}=lookup(store,agent,input.proposalID);
    const consumed=store.db.prepare(`UPDATE grok_proposals SET proof_hash=NULL,decision=?,decided_at=?
      WHERE proposal_id=? AND client_id=? AND proof_hash=? AND expires>? AND decision IS NULL`)
      .run(input.decision,new Date().toISOString(),p.id,agent.id,sha(input.proof),Date.now());
    if(!consumed.changes||p.status!=='pending')return invalid();
    if(input.decision==='accept'){
      store.assertResourceQuota();
      const before=current(store,p);
      if(entry.budget)validateBudget(before,workoutSchema.parse(p.data),timeBudgetSchema.parse(JSON.parse(entry.budget)));
    }
    const result=store.resolveWorkoutProposal(p.id,{decision:input.decision,expectedVersion:entry.version},owner);
    if(result.record)store.db.prepare('UPDATE grok_proposals SET saved_version=? WHERE proposal_id=?').run(result.record.version,p.id);
    return {state:result.proposal.status,version:result.record?.version??null};
  });
}

export function proposalStatus(store:Store,agent:Actor,id:string){
  const owner=authority(store,agent);ensure(store);
  const {p,entry}=lookup(store,agent,id);
  if(p.status==='pending'){
    try{current(store,p);}catch{return {state:'stale'};}
  }
  if(p.status==='accepted'&&!entry.saved_version){
    const saved=store.db.prepare("SELECT json_extract(after_json,'$.version') v FROM changes WHERE task_id=? AND record_id=? AND reason='proposal_accept'").get(p.taskID!,p.recordID);
    if(saved?.v)entry.saved_version=Number(saved.v);
  }
  if(p.status!=='accepted'||!entry.saved_version)return {state:p.status};
  const d=store.phoneDelivery(p.recordID,entry.saved_version,owner.id).devices[0];
  return {state:p.status,version:entry.saved_version,delivery:d?.state??'unsupported'};
}
