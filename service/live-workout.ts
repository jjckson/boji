import { randomUUID } from 'node:crypto';
import { isDeepStrictEqual } from 'node:util';
import { z } from 'zod';
import { idSchema as id, workoutSchema } from './schema.js';
import { loadMode } from './analytics.js';
import { exerciseAlternatives } from './training.js';
import { DomainError } from './domain-error.js';

type Workout = z.infer<typeof workoutSchema>;
type Exercise = Workout['exercises'][number];
type SetData = Exercise['sets'][number];
const pending = (s:SetData) => !s.completed && !s.skipped;
export const untouched = (s:SetData) => pending(s) && !s.setStartedAt && !s.firstCompletedAt && !s.notes &&
  s.useTargetValues !== false && s.reps == null && s.weightKg == null && s.exertion == null &&
  s.distanceKm == null && s.durationSeconds == null;

const seconds = z.number().int().min(0).max(3600);
export const timeBudgetSchema = z.object({
  leaveAt:z.string().datetime({offset:true}),
  setSeconds:seconds.min(1).default(60),
  restSeconds:seconds.default(120),
  switchSeconds:seconds.default(120),
  restUntil:z.string().datetime({offset:true}).optional(),
  priorityExerciseIDs:z.array(id).max(100).default([]),
}).strict();
type Budget = z.infer<typeof timeBudgetSchema>;

const trim = z.object({action:z.literal('trim'),omit:z.array(z.object({
  exerciseID:id,setIDs:z.array(id).min(1).max(200)
}).strict()).min(1).max(100)}).strict();
export const adjustmentSchema = z.discriminatedUnion('action',[
  trim,
  z.object({action:z.literal('weight'),exerciseID:id,weightKg:z.number().positive().max(2000)}).strict(),
  z.object({action:z.literal('swap'),exerciseID:id,catalogID:id}).strict()
]);
export const compactProposal = z.object({request:id,finish:z.boolean(),adjustment:adjustmentSchema}).strict();
type Adjustment = z.infer<typeof adjustmentSchema>;

export function requireLive(workout:Workout) {
  if(workout.status!=='in_progress' || workout.endedAt)
    throw new DomainError(409,'workout_closed','请关联进行中的训练。');
}

export function adjustWorkout(base:Workout, change:Adjustment, reason:string):Workout {
  requireLive(base);
  return adjustRemaining(base,change,reason);
}

/** The same edits are safe before starting. Live collaboration still requires requireLive. */
export function adjustRemaining(base:Workout, change:Adjustment, reason:string):Workout {
  if(base.status==='completed'||base.endedAt)throw new DomainError(409,'workout_closed','训练已经结束。');
  const workout=structuredClone(base);
  if(change.action==='trim'){
    const removed=new Set<string>();
    for(const item of change.omit){
      const ex=workout.exercises.find(e=>e.id===item.exerciseID);
      const keys=new Set(item.setIDs);
      if(!ex || removed.has(ex.id) || keys.size!==item.setIDs.length ||
        ex.sets.filter(s=>keys.has(s.id)&&untouched(s)).length!==keys.size)
        throw new DomainError(409,'protected_set','只能移除仍未填写的组，请重新获取进度。');
      removed.add(ex.id);
      ex.sets=ex.sets.filter(s=>!keys.has(s.id));
    }
    workout.exercises=workout.exercises.filter(ex=>ex.sets.length || !removed.has(ex.id));
  } else {
    const index=workout.exercises.findIndex(e=>e.id===change.exerciseID);
    const ex=workout.exercises[index];
    if(!ex || !ex.sets.some(untouched))throw new DomainError(409,'no_remaining_sets','没有可调整的空白组。');
    if(change.action==='weight'){
      const load=loadMode(ex);
      if(ex.kind!=='strength'||load==='timed'||load==='bodyweight'||ex.targets?.weightKg===change.weightKg)
        throw new DomainError(422,'target_invalid','请核对负重类型及目标是否改变。');
      ex.targets={...ex.targets,weightKg:change.weightKg};
    } else {
      const chosen=exerciseAlternatives(ex.catalogID??'').alternatives.find(e=>e.id===change.catalogID);
      if(!chosen)throw new DomainError(422,'incompatible_exercise','请从同一动作模式的候选中选择。');
      const replace=ex.sets.filter(untouched);
      ex.sets=ex.sets.filter(s=>!untouched(s));
      const next:Exercise={
        id:randomUUID(),catalogID:chosen.id,name:chosen.name,kind:ex.kind,equipment:chosen.equipment,
        bodyPart:chosen.bodyParts[0],replacesExerciseID:ex.id,replacementNote:reason,
        sets:replace.map(()=>({id:randomUUID(),completed:false})),
        sourceExerciseIndex:ex.sourceExerciseIndex??(ex.replacesExerciseID?undefined:index),
        ...(ex.targets?.reps!=null && chosen.load!=='timed'?{targets:{reps:ex.targets.reps}}:{}),
      };
      workout.exercises.splice(index,1,...(ex.sets.length?[ex,next]:[next]));
    }
  }
  if(!workout.exercises.some(e=>e.sets.some(pending)))
    throw new DomainError(422,'no_remaining_sets','如需提前结束，请由用户操作。');
  return workoutSchema.parse(workout);
}

function groups(workout:Workout,b:Budget) {
  return workout.exercises.map(ex=>{
    const remaining=ex.sets.filter(pending);
    const editable=remaining.filter(untouched);
    const required=remaining.length-editable.length;
    const duration=ex.targets?.durationSeconds;
    const unknown=(ex.kind==='cardio'||loadMode(ex)==='timed')&&!duration;
    return {ex,editable,required,unknown,seconds:Math.ceil(duration||b.setSeconds)};
  });
}
// Rest is counted between sets of one exercise. Switching stations replaces the
// inter-exercise rest, never shortening it. The last set has no trailing rest.
function estimate(items:ReturnType<typeof groups>,counts:number[],b:Budget) {
  let seconds=0,total=0;
  for(const [i,g] of items.entries()){
    const count=counts[i];
    if(!count)continue;
    if(g.unknown)return null;
    if(total)seconds+=Math.max(b.switchSeconds,b.restSeconds);
    seconds+=count*g.seconds+(count-1)*b.restSeconds;
    total+=count;
  }
  return seconds;
}

export function budgetPlans(workout:Workout,b:Budget,at=Date.now()){
  requireLive(workout);
  const items=groups(workout,b);
  const availableSeconds=Math.max(0,Math.floor((Date.parse(b.leaveAt)-Math.max(at,b.restUntil?Date.parse(b.restUntil):at))/1000));
  const original=items.map(g=>g.required+g.editable.length);
  const estimateSeconds=estimate(items,original,b);
  const candidates:{strategy:string;seconds:number;remainingSets:number;adjustment:z.infer<typeof trim>}[]=[];
  const unknownExerciseIDs=items.filter((g,i)=>g.unknown&&original[i]>0).map(g=>g.ex.id);
  const output={...b,availableSeconds,estimateSeconds,unknownExerciseIDs,candidates};
  if(!availableSeconds || estimateSeconds!==null && estimateSeconds<=availableSeconds)return output;
  const rank=(i:number)=>{
    const pos=b.priorityExerciseIDs.indexOf(items[i].ex.id);
    return pos<0?Infinity:pos;
  };
  const order=items.map((_,i)=>i).sort((i,j)=>rank(i)-rank(j));
  for(const strategy of ['priority','balanced']){
    const counts=items.map(g=>g.required);
    const minimum=estimate(items,counts,b);
    if(minimum===null||minimum>availableSeconds)return output;
    let used=minimum;
    let active=counts.filter(Boolean).length;
    const add=(i:number)=>{
      const g=items[i];
      if(g.unknown||counts[i]>=original[i])return false;
      const cost=g.seconds+(counts[i]?b.restSeconds:active?Math.max(b.switchSeconds,b.restSeconds):0);
      if(used+cost>availableSeconds)return false;
      used+=cost;
      if(!counts[i])active++;
      counts[i]++;
      return true;
    };
    if(strategy==='priority'){
      for(const i of order)while(add(i)){ /* fill this exercise first */ }
    } else {
      let added=true;
      while(added){added=false;for(const i of order)if(add(i))added=true;}
    }
    if(!active)continue;
    const omit=items.flatMap((g,i)=>counts[i]===original[i]?[]:[{
      exerciseID:g.ex.id,setIDs:g.editable.slice(counts[i]-g.required).map(s=>s.id)
    }]);
    if(!omit.length||candidates.some(c=>isDeepStrictEqual(c.adjustment.omit,omit)))continue;
    candidates.push({strategy,seconds:used,remainingSets:counts.reduce((a,n)=>a+n,0),adjustment:{action:'trim',omit}});
  }
  return output;
}

// A time-limited request can only remove untouched sets. Check legacy proposals
// as well as compact ones, and recheck against the live clock on acceptance.
export function validateBudget(current:Workout,next:Workout,b:Budget) {
  const omit=current.exercises.flatMap(ex=>{
    const keep=new Set(next.exercises.find(e=>e.id===ex.id)?.sets.map(s=>s.id));
    const setIDs=ex.sets.filter(s=>!keep.has(s.id)).map(s=>s.id);
    return setIDs.length?[{exerciseID:ex.id,setIDs}]:[];
  });
  if(!omit.length||!isDeepStrictEqual(adjustWorkout(current,{action:'trim',omit},''),workoutSchema.parse(next)))
    throw new DomainError(422,'budget_scope','限时调整只能删减本次空白组。');
  const {estimateSeconds,availableSeconds}=budgetPlans(next,b);
  if(estimateSeconds===null||estimateSeconds>availableSeconds)
    throw new DomainError(409,'budget_exceeded','剩余时间不足或时长未知，请重新核对。',{estimateSeconds,availableSeconds});
}

export function liveSnapshot(workout:Workout,b?:Budget) {
  requireLive(workout);
  return {title:workout.title,exercises:workout.exercises.map(ex=>{
    const done=ex.sets.filter(s=>s.completed&&!s.skipped);
    const last=done.at(-1);
    return {exerciseID:ex.id,name:ex.name,catalogID:ex.catalogID,load:loadMode(ex),targets:ex.targets,
      activeSetID:ex.sets.find(s=>s.setStartedAt)?.id,
      completed:done.length,remaining:ex.sets.filter(pending).length,editableSetIDs:ex.sets.filter(untouched).map(s=>s.id),
      skipped:ex.sets.filter(s=>s.skipped).length,
      last:last?{weightKg:last.weightKg,reps:last.reps,durationSeconds:last.durationSeconds,exertion:last.exertion}:undefined};
  }),budget:b?budgetPlans(workout,b):undefined};
}
