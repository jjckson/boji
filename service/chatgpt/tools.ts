import { createHash, randomUUID } from 'node:crypto';
import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { z } from 'zod';
import { exerciseCatalog } from '../catalog.js';
import { exerciseAlternatives } from '../training.js';
import { adjustWorkout, untouched } from '../live-workout.js';
import { workoutSchema, type Actor } from '../schema.js';
import { recordAccess } from '../agent-access.js';
import type { Store } from '../store.js';

type Session = { store: Store; actor: Actor };
type Exercise = z.infer<typeof workoutSchema>['exercises'][number];
const byID = new Map(exerciseCatalog.map(e=>[e.id,e]));
function canonical(ex: Exercise) {
  return (ex.catalogID && byID.get(ex.catalogID)) ||
    exerciseCatalog.find(c=>c.name===ex.name || c.aliases.includes(ex.name));
}
const digest=(s:string)=>createHash('sha256').update(s).digest('hex').slice(0,24);
const validRef=z.string().regex(/^[0-9a-f]{24}$/);
const index=z.number().int().min(1).max(100);
const reads={readOnlyHint:true,destructiveHint:false,openWorldHint:false};
const ok=(v:unknown)=>({content:[{type:'text' as const,text:JSON.stringify(v)}]});
const fail=(text:string)=>({isError:true,content:[{type:'text' as const,text}]});
const stale=()=>fail('Refresh list_workouts. This workout is unavailable or has changed.');
const invalid=()=>fail('Cannot make that change. Recheck the current workout and leave recorded sets intact.');
// Recompute the window for each call. References change with the account, grant and record revision.
function recent({store,actor}:Session){
  const rows=store.db.prepare(`SELECT id FROM records WHERE kind='workout' AND archived=0
    ORDER BY julianday(json_extract(data,'$.occurredAt')) DESC, id DESC LIMIT 10`).all();
  return rows.map(({id})=>{
    const r=store.getRecord(String(id)), data=workoutSchema.parse(r.data);
    return {id:r.id,version:r.version,data,ref:digest(JSON.stringify([actor.id,id,r.version]))};
  });
}
function describe(ex:Exercise,i:number){
  const c=canonical(ex);
  return {number:i+1,name:c?.name??'Custom exercise',movement:c?.movementLabel??null,
    completed:ex.sets.filter(s=>s.completed).length,remaining:ex.sets.filter(s=>!s.completed&&!s.skipped).length};
}
export function trainingPlugin(resolve:()=>Session) {
  const server=new McpServer({name:'boji',version:'1.0.0'},{
    instructions:'Use only the connected Boji training data. Refresh the list when progress changes. Only propose trimming untouched sets after an explicit request. A proposal does not apply itself. Never request credentials or health records in chat.'
  });
  function safe(tool:string,fn:(s:Session)=>ReturnType<typeof ok>){
    try{
      const s=resolve();
      if(s.actor.role!=='agent'||s.actor.kinds?.length!==1||s.actor.kinds[0]!=='workout'||s.store.paused)return fail('Access is paused or unavailable.');
      const result=fn(s);
      recordAccess(s.store,s.actor.id,tool);
      return result;
    }catch{return fail('The request could not be completed. Refresh the workout or reconnect Boji.');}
  }
  server.registerTool('list_workouts',{
    description:'List the ten most recent non-archived Boji workouts by workout date. Returns short-lived workout references, exercise names and set counts, never notes.',
    inputSchema:{},annotations:reads
  },()=>safe('list_workouts',s=>ok({workouts:recent(s).map(({data,ref})=>({ref,dayUTC:new Date(data.occurredAt).toISOString().slice(0,10),status:data.status,exercises:data.exercises.map(describe)}))})));
  server.registerTool('get_workout_progress',{
    description:'Read one workout from list_workouts. Completed sets show recorded reps and kg. Planned targets are distinct from actual results. Exercise and set numbers are one-based.',
    inputSchema:{ref:validRef},annotations:reads
  },({ref})=>safe('get_workout_progress',s=>{
    const r=recent(s).find(w=>w.ref===ref);
    if(!r)return stale();
    return ok({ref,status:r.data.status,exercises:r.data.exercises.map((e,i)=>({
      ...describe(e,i),targetReps:e.targets?.reps??null,targetKg:e.targets?.weightKg??null,
      sets:e.sets.map((v,n)=>({number:n+1,state:v.completed?'done':v.skipped?'skipped':untouched(v)?'planned':'draft',
        ...(v.completed?{reps:v.reps??null,kg:v.weightKg??null}:{})}))
    }))});
  }));
  server.registerTool('get_exercise_alternatives',{
    description:'Find same-movement exercises from the Boji catalog for one exercise in a listed workout. Does not change the workout.',
    inputSchema:{ref:validRef,exercise:index},annotations:reads
  },({ref,exercise})=>safe('get_exercise_alternatives',s=>{
    const r=recent(s).find(w=>w.ref===ref),ex=r?.data.exercises[exercise-1];
    if(!r||!ex)return stale();
    const source=canonical(ex);
    if(!source)return ok({alternatives:[]});
    const exclude=r.data.exercises.map(e=>canonical(e)?.id??'');
    return ok({alternatives:exerciseAlternatives(source.id,exclude).alternatives.slice(0,12).map(e=>({name:e.name,equipment:e.equipment}))});
  }));
  server.registerTool('propose_workout_change',{
    description:'Only when explicitly asked to shorten an in-progress workout, submit a pending suggestion to omit specific blank planned sets. Read fresh progress first. Never alters the workout directly. User must review in Boji. A new proposal can supersede a previous pending proposal.',
    inputSchema:{ref:validRef,omit:z.array(z.object({exercise:index,sets:z.array(z.number().int().min(1).max(200)).min(1).max(200)}).strict()).min(1).max(100)},
    annotations:{readOnlyHint:false,destructiveHint:true,openWorldHint:false}
  },({ref,omit})=>safe('propose_workout_change',s=>{
    const {store,actor}=s,r=recent(s).find(w=>w.ref===ref);
    if(!r)return stale();
    if(actor.access==='read'||r.data.status!=='in_progress'||r.data.endedAt)return invalid();
    const remove=[];
    for(const item of omit){
      const ex=r.data.exercises[item.exercise-1];
      if(!ex||item.sets.some(n=>!ex.sets[n-1]||!untouched(ex.sets[n-1])))return invalid();
      remove.push({exerciseID:ex.id,setIDs:item.sets.map(n=>ex.sets[n-1].id)});
    }
    const count=remove.reduce((n,x)=>n+x.setIDs.length,0);
    const summary='建议从进行中的训练移除 '+count+' 个未填写的后续组，保留已记录组。';
    let data;
    try{data=adjustWorkout(r.data,{action:'trim',omit:remove},summary);}catch{return invalid();}
    const pending=store.listWorkoutProposals(actor,{recordID:r.id,status:'pending'});
    const response={status:'pending',omittedSets:count,applied:false,next:'Confirm or reject in Boji.'};
    if(pending.some(p=>p.actorID===actor.id&&p.baseVersion===r.version&&JSON.stringify(p.data)===JSON.stringify(data)))return ok(response);
    return store.transaction(()=>{
      const task=store.beginExternal({requestID:randomUUID(),prompt:summary,provider:'chatgpt',contextIDs:[r.id]},actor);
      store.createWorkoutProposal({recordID:r.id,baseVersion:r.version,requestID:randomUUID(),data,summary},{actor,taskID:task.id});
      store.finishExternal({taskID:task.id,requestID:randomUUID(),result:{schemaVersion:'1.0',summary,questions:[],referencedRecordIDs:[r.id],evidence:[{recordID:r.id,version:r.version}]}},actor);
      return ok(response);
    });
  }));
  return server;
}
