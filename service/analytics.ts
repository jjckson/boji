import { z } from 'zod';
import type { WorkspaceRecord } from './schema.js';
import { exerciseCatalog } from './catalog.js';

// Reference implementation:
// scripts/generate-analytics-fixture.py; the iOS app (TrainingAnalytics.swift) computes the same numbers.
// These are pure functions over records so they can be checked against shared/fixtures/analytics-cases.json.

export interface AnalyticsOptions { now: Date; timeZone: string }
export interface SetRef { workoutID: string; occurredAt: string }
export interface HistorySession {
  workoutID: string; version: number; occurredAt: string; completedSets: number; volumeKg: number;
  bestSet: {weightKg: number; reps: number | null} | null; estimated1RMKg: number | null;
}
export interface HistoryResult {
  exercise: {key: string; name: string; catalogID: string | null};
  sessions: HistorySession[]; total: number; hasMore: boolean;
}
export interface PersonalRecord {
  key: string; name: string; catalogID: string | null;
  heaviest: ({weightKg: number; reps: number | null} & SetRef) | null;
  bestEstimated1RM: ({valueKg: number; weightKg: number; reps: number} & SetRef) | null;
  bestSetVolume: ({volumeKg: number; weightKg: number; reps: number} & SetRef) | null;
}
export interface WeekVolume {
  weekStart: string; sessions: number; completedSets: number; volumeKg: number;
  byMuscle: Record<string, {sets: number; volumeKg: number}>;
}

interface SetLike { completed?: boolean; skipped?: boolean; notes?: string; weightKg?: number; reps?: number }
interface ExerciseLike { name: string; catalogID?: string; bodyPart?: string; sets: SetLike[] }
interface WorkoutLike { occurredAt: string; status: string; exercises: ExerciseLike[] }
interface Active { id: string; version: number; data: WorkoutLike; instant: number }

const catalog=new Map(exerciseCatalog.map(item=>[item.id,item]));
export const roundTenth=(x:number)=>Math.floor(x*10+0.5)/10;
export const exerciseKey=(exercise:{catalogID?:string;name:string})=>exercise.catalogID?exercise.catalogID:exercise.name.trim().toLowerCase();
export const nameKey=(name:string)=>name.trim().toLowerCase();
const catalogNames = new Map<string, string>();
for (const entry of exerciseCatalog) {
  for (const label of [entry.name, ...entry.aliases]) catalogNames.set(nameKey(label), entry.id);
}
export const loadMode = (exercise: ExerciseLike) =>
  catalog.get(exercise.catalogID ?? catalogNames.get(nameKey(exercise.name)) ?? '')?.load;
const counted=(set:SetLike)=>set.completed===true&&set.skipped!==true;
const warmup=(set:SetLike)=>(set.notes??'').includes('热身组');
const volume=(set:SetLike)=>set.weightKg!==undefined&&set.reps!==undefined?set.weightKg*set.reps:0;
const estimate=(set:SetLike)=>set.weightKg===undefined||set.reps===undefined||set.reps<1||set.reps>12?null:roundTenth(set.weightKg*(1+set.reps/30));
// Repeated additions of decimals (61.5 × 3 …) must match the reference implementation, which sums in floating point too.

function activeWorkouts(records:WorkspaceRecord[],now:Date):Active[] {
  return records
    .filter(record=>record.kind==='workout'&&!record.archived)
    .map(record => {
      const data = record.data as WorkoutLike;
      return { id: record.id, version: record.version, data, instant: Date.parse(data.occurredAt) };
    })
    .filter(record => record.data.status !== 'planned' && record.instant <= now.getTime())
    .sort((a, b) => a.instant - b.instant || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}
function displayName(key:string,names:string[]){
  return catalog.get(key)?.name??(names.at(-1)??key).trim();
}

export function exerciseHistory(records:WorkspaceRecord[],selector:{catalogID?:string;name?:string},range:{from?:string;to?:string;limit?:number},options:AnalyticsOptions):HistoryResult {
  const label = nameKey(selector.name ?? '');
  // A separately recorded custom exercise with this exact name keeps its own history.
  const custom = !selector.catalogID && records.some(r => r.kind === 'workout' && !r.archived &&
    (r.data as WorkoutLike).exercises.some(ex => !ex.catalogID && nameKey(ex.name) === label));
  const key = selector.catalogID ?? (custom ? label : catalogNames.get(label) ?? label);
  const sessions:HistorySession[]=[],names:string[]=[];
  for(const record of activeWorkouts(records,options.now)){
    const when=record.instant;
    if(range.from&&when<Date.parse(range.from))continue;
    if(range.to&&when>Date.parse(range.to))continue;
    const matching=record.data.exercises.filter(exercise=>exerciseKey(exercise)===key);
    const sets=matching.flatMap(exercise=>exercise.sets).filter(counted);
    const loaded = matching.filter(ex => loadMode(ex) !== 'assisted').flatMap(ex => ex.sets).filter(counted);
    if(!sets.length)continue;
    names.push(...matching.map(exercise=>exercise.name));
    let best:SetLike|null=null,bestEstimate:number|null=null;
    for(const set of loaded){
      if(warmup(set))continue;
      const value=estimate(set);
      if(value!==null&&(bestEstimate===null||value>bestEstimate)){best=set;bestEstimate=value;}
    }
    if(best===null)for(const set of loaded){
      if(warmup(set))continue;
      if(set.weightKg!==undefined&&(best===null||set.weightKg>(best.weightKg as number)))best=set;
    }
    sessions.push({workoutID:record.id,version:record.version,occurredAt:record.data.occurredAt,completedSets:sets.length,
      volumeKg:loaded.reduce((sum,set)=>sum+volume(set),0),
      bestSet:best===null?null:{weightKg:best.weightKg as number,reps:best.reps??null},estimated1RMKg:bestEstimate});
  }
  sessions.reverse();
  const limit=range.limit??50;
  return {exercise:{key,name:names.length||catalog.has(key)?displayName(key,names):(selector.name??key).trim(),catalogID:catalog.has(key)?key:null},
    sessions:sessions.slice(0,limit),total:sessions.length,hasMore:sessions.length>limit};
}

export function personalRecords(records:WorkspaceRecord[],filter:{catalogID?:string},options:AnalyticsOptions):PersonalRecord[] {
  const active=activeWorkouts(records,options.now);
  const keys:string[]=[],names=new Map<string,string[]>();
  for(const record of active)for(const exercise of record.data.exercises){
    const key=exerciseKey(exercise);
    if(!exercise.sets.some(counted))continue;
    if(!keys.includes(key))keys.push(key);
    names.set(key,[...(names.get(key)??[]),exercise.name]);
  }
  const selected=keys.filter(key=>!filter.catalogID||key===filter.catalogID).sort((a,b)=>a<b?-1:a>b?1:0);
  return selected.map(key=>{
    let heaviest:PersonalRecord['heaviest']=null,bestEstimated:PersonalRecord['bestEstimated1RM']=null,bestVolume:PersonalRecord['bestSetVolume']=null;
    for(const record of active)for(const exercise of record.data.exercises){
      if(exerciseKey(exercise)!==key)continue;
      for(const set of exercise.sets){
        if(!counted(set)||warmup(set)||loadMode(exercise)==='assisted')continue;
        const ref={workoutID:record.id,occurredAt:record.data.occurredAt};
        if(set.weightKg!==undefined&&(heaviest===null||set.weightKg>heaviest.weightKg))heaviest={weightKg:set.weightKg,reps:set.reps??null,...ref};
        const value=estimate(set);
        if(value!==null&&(bestEstimated===null||value>bestEstimated.valueKg))bestEstimated={valueKg:value,weightKg:set.weightKg as number,reps:set.reps as number,...ref};
        const setVolume=volume(set);
        if(setVolume>0&&(bestVolume===null||setVolume>bestVolume.volumeKg))bestVolume={volumeKg:setVolume,weightKg:set.weightKg as number,reps:set.reps as number,...ref};
      }
    }
    return {key,name:displayName(key,names.get(key)??[]),catalogID:catalog.has(key)?key:null,heaviest,bestEstimated1RM:bestEstimated,bestSetVolume:bestVolume};
  });
}

/** Local calendar date (UTC-anchored) of an instant in the given time zone. */
function localDate(instant:Date,timeZone:string){
  const parts=new Intl.DateTimeFormat('en-CA',{timeZone,year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(instant);
  const get=(type:string)=>Number(parts.find(part=>part.type===type)!.value);
  return new Date(Date.UTC(get('year'),get('month')-1,get('day')));
}
function mondayOf(instant:Date,timeZone:string){
  const date=localDate(instant,timeZone),weekday=(date.getUTCDay()+6)%7;
  return new Date(date.getTime()-weekday*86400000);
}
const isoDay=(date:Date)=>date.toISOString().slice(0,10);
function muscleOf(exercise:ExerciseLike){
  const part=exercise.bodyPart||(exercise.catalogID?catalog.get(exercise.catalogID)?.bodyParts[0]:undefined);
  return !part||part==='cardio'?'unclassified':part;
}

export function trainingVolume(records:WorkspaceRecord[],weeks:number,options:AnalyticsOptions):WeekVolume[] {
  const current=mondayOf(options.now,options.timeZone);
  const starts=Array.from({length:weeks},(_,index)=>isoDay(new Date(current.getTime()-(weeks-1-index)*7*86400000)));
  const table=new Map(starts.map(start=>[start,{weekStart:start,sessions:0,completedSets:0,volumeKg:0,byMuscle:{} as WeekVolume['byMuscle']}]));
  for(const record of activeWorkouts(records,options.now)){
    const row=table.get(isoDay(mondayOf(new Date(record.data.occurredAt),options.timeZone)));
    if(!row)continue;
    let any=false;
    for(const exercise of record.data.exercises)for(const set of exercise.sets){
      if(!counted(set))continue;
      any=true;
      const muscle=row.byMuscle[muscleOf(exercise)]??={sets:0,volumeKg:0};
      const load = loadMode(exercise) === 'assisted' ? 0 : volume(set);
      muscle.sets+=1;muscle.volumeKg+=load;
      row.completedSets+=1;row.volumeKg+=load;
    }
    if(any)row.sessions+=1;
  }
  return starts.map(start=>{
    const row=table.get(start)!;
    return {...row,byMuscle:Object.fromEntries(Object.entries(row.byMuscle).sort(([a],[b])=>a<b?-1:a>b?1:0))};
  });
}

export const historyInputSchema=z.object({
  catalogID:z.string().min(1).max(100).optional(),name:z.string().min(1).max(200).optional(),
  from:z.string().datetime({offset:true}).optional(),to:z.string().datetime({offset:true}).optional(),
  limit:z.number().int().min(1).max(200).default(50),timeZone:z.string().max(100).default('Asia/Shanghai'),
}).strict();
export const recordsInputSchema=z.object({catalogID:z.string().min(1).max(100).optional()}).strict();
export const volumeInputSchema=z.object({weeks:z.number().int().min(1).max(52).default(12),timeZone:z.string().max(100).default('Asia/Shanghai')}).strict();
export function validTimeZone(timeZone:string){
  try{new Intl.DateTimeFormat('en-US',{timeZone});return true;}catch{return false;}
}
