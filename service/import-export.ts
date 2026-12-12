import { createHash } from 'node:crypto';
import { z } from 'zod';
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { dataSchemas, type Actor, type WorkspaceRecord } from './schema.js';
import { DomainError, Store } from './store.js';
import { exerciseCatalog } from './catalog.js';

// Import never guesses: unknown exercise names stay as typed, unknown values stay empty,
// and every imported workout carries a deterministic id so re-importing the same file is a no-op.

export const importSourceSchema=z.enum(['strong','hevy','boji']);
export type ImportSource=z.infer<typeof importSourceSchema>;
export const importRequestSchema=z.object({source:importSourceSchema,csv:z.string().min(1).max(50*1024*1024),dryRun:z.boolean().default(false)}).strict();

export function parseCSV(text:string,delimiter?:string):string[][] {
  const body=text.replace(/^﻿/,'');
  const sep=delimiter??detectDelimiter(body);
  const rows:string[][]=[];let row:string[]=[],field='',quoted=false;
  for(let i=0;i<body.length;i++){
    const c=body[i];
    if(quoted){
      if(c==='"'){ if(body[i+1]==='"'){field+='"';i++;} else quoted=false; }
      else field+=c;
    } else if(c==='"') quoted=true;
    else if(c===sep){row.push(field);field='';}
    else if(c==='\n'||c==='\r'){ if(c==='\r'&&body[i+1]==='\n')i++; row.push(field);rows.push(row);row=[];field=''; }
    else field+=c;
  }
  if(field.length||row.length){row.push(field);rows.push(row);}
  return rows.filter(r=>r.some(cell=>cell.trim().length));
}
function detectDelimiter(text:string){
  const header=text.split(/\r?\n/,1)[0]??'';
  const counts=[',',';','\t'].map(d=>({d,n:header.split(d).length-1}));
  return counts.sort((a,b)=>b.n-a.n)[0]!.n>0?counts.sort((a,b)=>b.n-a.n)[0]!.d:',';
}
const normalizeName=(value:string)=>value.toLowerCase().replace(/[^a-z0-9一-鿿]+/g,' ').trim();
const catalogByName=new Map<string,typeof exerciseCatalog[number]>();
for(const exercise of exerciseCatalog) for(const name of [exercise.name,...(exercise.aliases??[])]) catalogByName.set(normalizeName(name),exercise);
export function matchCatalog(name:string){
  const key=normalizeName(name);
  if(!key)return null;
  const exact=catalogByName.get(key);
  if(exact)return exact;
  // "Bench Press (Barbell)" → tokens {bench, press, barbell}: pick the alias whose every token is present, preferring the most specific one.
  const tokens=new Set(key.split(' '));
  let best:{exercise:typeof exerciseCatalog[number],size:number}|null=null;
  for(const [alias,exercise] of catalogByName){
    const aliasTokens=alias.split(' ');
    if(aliasTokens.length>1&&aliasTokens.every(token=>tokens.has(token))&&(!best||aliasTokens.length>best.size))best={exercise,size:aliasTokens.length};
  }
  return best?.exercise??null;
}
const number=(value:string|undefined)=>{ const n=Number(String(value??'').trim().replace(',','.')); return value!==undefined&&String(value).trim()!==''&&Number.isFinite(n)?n:undefined; };
const LB_TO_KG=0.45359237,MI_TO_KM=1.609344;
function parseDate(value:string):string|null{
  const text=value.trim();if(!text)return null;
  // Strong: "2024-03-01 18:20:00"; Hevy: "1 Mar 2024, 18:20" or ISO. Treat bare local times as local time of the server.
  let date=new Date(text.replace(/^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}(?::\d{2})?)$/,'$1T$2'));
  if(Number.isNaN(date.getTime()))date=new Date(text.replace(',',''));
  return Number.isNaN(date.getTime())?null:date.toISOString();
}
const parseDuration=(value:string|undefined)=>{
  const text=String(value??'').trim().toLowerCase();if(!text)return undefined;
  if(/^\d+(\.\d+)?$/.test(text))return Number(text);
  let seconds=0,matched=false;
  for(const [,n,unit] of text.matchAll(/(\d+(?:\.\d+)?)\s*(h|hr|hours?|m|min|minutes?|s|sec|seconds?)/g)){matched=true;const v=Number(n);seconds+=unit.startsWith('h')?v*3600:unit.startsWith('m')?v*60:v;}
  return matched?seconds:undefined;
};
const stableID=(parts:string[])=>'import-'+createHash('sha256').update(parts.join('\u0000')).digest('hex').slice(0,32);

interface ImportedSet{reps?:number;weightKg?:number;durationSeconds?:number;distanceKm?:number;exertion?:number;notes?:string}
interface ImportedExercise{name:string;notes?:string;sets:ImportedSet[]}
export interface ImportedWorkout{key:string;title:string;occurredAt:string;endedAt?:string;notes:string;exercises:ImportedExercise[]}

function header(rows:string[][]){
  const head=rows[0]!.map(cell=>cell.trim().toLowerCase().replace(/^"|"$/g,''));
  const index=(...names:string[])=>{for(const name of names){const i=head.indexOf(name);if(i>=0)return i;}return -1;};
  return {head,index,rows:rows.slice(1)};
}
function groupWorkouts(entries:{key:string;title:string;occurredAt:string;endedAt?:string;notes:string;exercise:string;exerciseNotes?:string;order:number;set:ImportedSet;warmup:boolean}[]):ImportedWorkout[]{
  const workouts=new Map<string,ImportedWorkout>();
  for(const entry of entries){
    let workout=workouts.get(entry.key);
    if(!workout){workout={key:entry.key,title:entry.title,occurredAt:entry.occurredAt,endedAt:entry.endedAt,notes:entry.notes,exercises:[]};workouts.set(entry.key,workout);}
    let exercise=workout.exercises.find(item=>item.name===entry.exercise&&item===workout!.exercises.at(-1))??null;
    if(!exercise){exercise={name:entry.exercise,notes:entry.exerciseNotes,sets:[]};workout.exercises.push(exercise);}
    if(entry.warmup){exercise.sets.push({...entry.set,notes:[entry.set.notes,'热身组'].filter(Boolean).join(' · ')});}
    else exercise.sets.push(entry.set);
  }
  return [...workouts.values()].sort((a,b)=>a.occurredAt.localeCompare(b.occurredAt));
}
export function parseStrong(csv:string):ImportedWorkout[]{
  const rows=parseCSV(csv);if(rows.length<2)throw new DomainError(422,'import_empty','CSV 没有可导入的行。');
  const {index,rows:body}=header(rows);
  const iDate=index('date'),iTitle=index('workout name'),iExercise=index('exercise name'),iOrder=index('set order'),iWeight=index('weight'),iWeightUnit=index('weight unit'),iReps=index('reps'),iDistance=index('distance'),iDistanceUnit=index('distance unit'),iSeconds=index('seconds'),iNotes=index('notes'),iWorkoutNotes=index('workout notes'),iRPE=index('rpe'),iDuration=index('duration','workout duration');
  if(iDate<0||iExercise<0)throw new DomainError(422,'import_format','这不是 Strong 导出的 CSV：缺少 Date 或 Exercise Name 列。');
  const entries=[];
  for(const row of body){
    const occurredAt=parseDate(row[iDate]??'');if(!occurredAt)continue;
    const title=(row[iTitle]??'').trim()||'导入的训练',exercise=(row[iExercise]??'').trim();if(!exercise)continue;
    const orderText=(row[iOrder]??'').trim().toLowerCase(),warmup=orderText==='w'||orderText.startsWith('warm');
    if(orderText==='rest timer'||orderText==='note'||orderText==='d')continue;
    const unit=(iWeightUnit>=0?row[iWeightUnit]:'kg')?.trim().toLowerCase()||'kg';
    let weightKg=number(row[iWeight]);if(weightKg!==undefined&&unit.startsWith('lb'))weightKg=Math.round(weightKg*LB_TO_KG*100)/100;
    const distanceUnit=(iDistanceUnit>=0?row[iDistanceUnit]:'km')?.trim().toLowerCase()||'km';
    let distanceKm=number(row[iDistance]);if(distanceKm!==undefined&&(distanceUnit.startsWith('mi')))distanceKm=Math.round(distanceKm*MI_TO_KM*1000)/1000;
    else if(distanceKm!==undefined&&distanceUnit==='m')distanceKm=distanceKm/1000;
    const seconds=number(row[iSeconds]),rpe=number(row[iRPE]);
    const durationSeconds=iDuration>=0?parseDuration(row[iDuration]):undefined;
    const set:ImportedSet={};
    if(number(row[iReps])!==undefined)set.reps=Math.round(number(row[iReps])!);
    if(weightKg!==undefined&&weightKg>0)set.weightKg=weightKg;
    if(seconds!==undefined&&seconds>0)set.durationSeconds=seconds;
    if(distanceKm!==undefined&&distanceKm>0)set.distanceKm=distanceKm;
    if(rpe!==undefined&&rpe>=0&&rpe<=10)set.exertion=rpe;
    const notes=(row[iNotes]??'').trim();if(notes)set.notes=notes;
    entries.push({key:stableID(['strong',occurredAt,title]),title,occurredAt,endedAt:durationSeconds?new Date(Date.parse(occurredAt)+durationSeconds*1000).toISOString():undefined,notes:(row[iWorkoutNotes]??'').trim(),exercise,order:number(row[iOrder])??entries.length,set,warmup});
  }
  return groupWorkouts(entries);
}
export function parseHevy(csv:string):ImportedWorkout[]{
  const rows=parseCSV(csv);if(rows.length<2)throw new DomainError(422,'import_empty','CSV 没有可导入的行。');
  const {index,rows:body}=header(rows);
  const iTitle=index('title'),iStart=index('start_time'),iEnd=index('end_time'),iDescription=index('description'),iExercise=index('exercise_title'),iExerciseNotes=index('exercise_notes'),iSetIndex=index('set_index'),iSetType=index('set_type'),iWeight=index('weight_kg','weight_lbs'),iReps=index('reps'),iDistance=index('distance_km','distance_miles'),iDuration=index('duration_seconds'),iRPE=index('rpe');
  if(iStart<0||iExercise<0)throw new DomainError(422,'import_format','这不是 Hevy 导出的 CSV：缺少 start_time 或 exercise_title 列。');
  const weightInLb=index('weight_lbs')>=0&&index('weight_kg')<0,distanceInMiles=index('distance_miles')>=0&&index('distance_km')<0;
  const entries=[];
  for(const row of body){
    const occurredAt=parseDate(row[iStart]??'');if(!occurredAt)continue;
    const title=(row[iTitle]??'').trim()||'导入的训练',exercise=(row[iExercise]??'').trim();if(!exercise)continue;
    const setType=(row[iSetType]??'').trim().toLowerCase();
    let weightKg=number(row[iWeight]);if(weightKg!==undefined&&weightInLb)weightKg=Math.round(weightKg*LB_TO_KG*100)/100;
    let distanceKm=number(row[iDistance]);if(distanceKm!==undefined&&distanceInMiles)distanceKm=Math.round(distanceKm*MI_TO_KM*1000)/1000;
    const set:ImportedSet={};
    if(number(row[iReps])!==undefined)set.reps=Math.round(number(row[iReps])!);
    if(weightKg!==undefined&&weightKg>0)set.weightKg=weightKg;
    const duration=number(row[iDuration]);if(duration!==undefined&&duration>0)set.durationSeconds=duration;
    if(distanceKm!==undefined&&distanceKm>0)set.distanceKm=distanceKm;
    const rpe=number(row[iRPE]);if(rpe!==undefined&&rpe>=0&&rpe<=10)set.exertion=rpe;
    if(setType&&setType!=='normal'&&setType!=='warmup')set.notes=setType;
    const endedAt=iEnd>=0?parseDate(row[iEnd]??'')??undefined:undefined;
    entries.push({key:stableID(['hevy',occurredAt,title]),title,occurredAt,endedAt,notes:(row[iDescription]??'').trim(),exercise,exerciseNotes:(row[iExerciseNotes]??'').trim()||undefined,order:number(row[iSetIndex])??entries.length,set,warmup:setType==='warmup'});
  }
  return groupWorkouts(entries);
}
export function toWorkoutRecord(workout:ImportedWorkout,source:ImportSource){
  const data={
    title:workout.title.slice(0,300),occurredAt:workout.occurredAt,status:'completed' as const,
    notes:[workout.notes,`由 ${source==='strong'?'Strong':source==='hevy'?'Hevy':'波吉'} 导入`].filter(Boolean).join('\n').slice(0,40000),
    exercises:workout.exercises.map((exercise,index)=>{
      const match=matchCatalog(exercise.name);
      const cardio=exercise.sets.some(set=>set.distanceKm!==undefined||(set.durationSeconds!==undefined&&set.reps===undefined))&&!exercise.sets.some(set=>set.weightKg!==undefined);
      return {
        id:stableID([workout.key,'exercise',String(index)]),name:(match?.name??exercise.name).slice(0,200),kind:(match?.kind??(cardio?'cardio':'strength')) as 'strength'|'cardio',
        ...(match?{catalogID:match.id,equipment:match.equipment,bodyPart:match.bodyParts[0]}:{}),
        ...(match&&match.name!==exercise.name?{replacementNote:'原名称：'+exercise.name.slice(0,180)}:{}),
        sets:exercise.sets.map((set,setIndex)=>({id:stableID([workout.key,'set',String(index),String(setIndex)]),completed:true,...set,...(set.notes?{notes:set.notes.slice(0,40000)}:{}),...(exercise.notes&&setIndex===0?{notes:[set.notes,exercise.notes].filter(Boolean).join(' · ').slice(0,40000)}:{})})),
      };
    }),
  };
  return {id:workout.key,data:dataSchemas.workout.parse(data)};
}
export function importWorkouts(store:Store,input:z.infer<typeof importRequestSchema>,actor:Actor){
  const parsed=input.source==='strong'?parseStrong(input.csv):input.source==='hevy'?parseHevy(input.csv):parseBojiCSV(input.csv);
  const summary={source:input.source,workouts:parsed.length,imported:0,skipped:0,unmatchedExercises:[] as string[],dryRun:input.dryRun,records:[] as {id:string,title:string,occurredAt:string}[]};
  const unmatched=new Set<string>();
  for(const workout of parsed)for(const exercise of workout.exercises)if(!matchCatalog(exercise.name))unmatched.add(exercise.name);
  summary.unmatchedExercises=[...unmatched].sort();
  for(const workout of parsed){
    const {id,data}=toWorkoutRecord(workout,input.source);
    let existing:WorkspaceRecord|null=null;try{existing=store.getRecord(id);}catch{}
    if(existing){summary.skipped++;continue;}
    summary.imported++;summary.records.push({id,title:data.title,occurredAt:data.occurredAt});
    if(!input.dryRun)store.saveRecord({id,kind:'workout',data,expectedVersion:0,requestID:'import-'+id},{actor});
  }
  return summary;
}

// Export: JSON keeps every record with version, so an agent or a future import can rebuild the workspace.
export function exportJSON(store:Store){
  const records=store.listRecords(undefined,undefined,true);
  return {schemaVersion:'1.0',exportedAt:new Date().toISOString(),app:'boji',units:{weight:'kg',duration:'seconds',distance:'km',energy:'kcal',nutrition:'g',exertion:'0-10'},records};
}
const csvCell=(value:unknown)=>{const text=value===undefined||value===null?'':String(value);return /[",\n\r]/.test(text)?'"'+text.replace(/"/g,'""')+'"':text;};
export const workoutCSVHeader=['workout_id','title','occurred_at','status','exercise_index','exercise_name','catalog_id','equipment','body_part','set_index','completed','skipped','weight_kg','reps','duration_seconds','distance_km','exertion','set_notes','workout_notes'];
export function exportWorkoutsCSV(store:Store){
  const lines=[workoutCSVHeader.join(',')];
  for(const record of store.listRecords('workout').sort((a,b)=>String((a.data as any).occurredAt).localeCompare(String((b.data as any).occurredAt)))){
    const workout=dataSchemas.workout.parse(record.data);
    workout.exercises.forEach((exercise,exerciseIndex)=>exercise.sets.forEach((set,setIndex)=>{
      lines.push([record.id,workout.title,workout.occurredAt,workout.status,exerciseIndex+1,exercise.name,exercise.catalogID??'',exercise.equipment??'',exercise.bodyPart??'',setIndex+1,set.completed,set.skipped??false,set.weightKg??'',set.reps??'',set.durationSeconds??'',set.distanceKm??'',set.exertion??'',set.notes??'',workout.notes].map(csvCell).join(','));
    }));
  }
  return lines.join('\n')+'\n';
}
export const mealCSVHeader=['meal_id','title','occurred_at','status','food_index','food_name','quantity','calories_kcal','calories_source','protein_g','protein_source','carbs_g','carbs_source','fat_g','fat_source','meal_notes'];
export function exportMealsCSV(store:Store){
  const lines=[mealCSVHeader.join(',')];
  for(const record of store.listRecords('meal').sort((a,b)=>String((a.data as any).occurredAt).localeCompare(String((b.data as any).occurredAt)))){
    const meal=dataSchemas.meal.parse(record.data);
    if(!meal.foods.length)lines.push([record.id,meal.title,meal.occurredAt,meal.status,'','','','','','','','','','','',meal.notes].map(csvCell).join(','));
    meal.foods.forEach((food,index)=>lines.push([record.id,meal.title,meal.occurredAt,meal.status,index+1,food.name,food.quantity,food.caloriesKcal?.value??'',food.caloriesKcal?.source??'',food.proteinG?.value??'',food.proteinG?.source??'',food.carbsG?.value??'',food.carbsG?.source??'',food.fatG?.value??'',food.fatG?.source??'',meal.notes].map(csvCell).join(',')));
  }
  return lines.join('\n')+'\n';
}
export const bodyCSVHeader=['body_id','occurred_at','weight_kg','body_fat_percent','source','notes'];
export function exportBodyCSV(store:Store){
  const lines=[bodyCSVHeader.join(',')];
  for(const record of store.listRecords('body').sort((a,b)=>Date.parse((a.data as any).occurredAt)-Date.parse((b.data as any).occurredAt)||a.id.localeCompare(b.id))){
    const body=dataSchemas.body.parse(record.data);
    lines.push([record.id,body.occurredAt,body.weightKg,body.bodyFatPercent,body.source,body.notes].map(csvCell).join(','));
  }
  return lines.join('\n')+'\n';
}
/// Re-import of the workout CSV that export produced (round trip, also used by tests).
export function parseBojiCSV(csv:string):ImportedWorkout[]{
  const rows=parseCSV(csv,',');if(rows.length<2)throw new DomainError(422,'import_empty','CSV 没有可导入的行。');
  const {index,rows:body}=header(rows);
  const column=(name:string)=>{const i=index(name);if(i<0)throw new DomainError(422,'import_format','这不是波吉导出的训练 CSV：缺少 '+name+' 列。');return i;};
  const iID=column('workout_id'),iTitle=column('title'),iDate=column('occurred_at'),iExercise=column('exercise_name'),iSet=column('set_index'),iWeight=column('weight_kg'),iReps=column('reps'),iDuration=column('duration_seconds'),iDistance=column('distance_km'),iExertion=column('exertion'),iNotes=column('set_notes'),iWorkoutNotes=column('workout_notes'),iSkipped=index('skipped');
  const entries=[];
  for(const row of body){
    const occurredAt=parseDate(row[iDate]??'');if(!occurredAt)continue;
    if(iSkipped>=0&&(row[iSkipped]??'').trim()==='true')continue;
    const set:ImportedSet={};
    const reps=number(row[iReps]),weight=number(row[iWeight]),duration=number(row[iDuration]),distance=number(row[iDistance]),exertion=number(row[iExertion]);
    if(reps!==undefined)set.reps=reps;if(weight!==undefined)set.weightKg=weight;if(duration!==undefined)set.durationSeconds=duration;if(distance!==undefined)set.distanceKm=distance;if(exertion!==undefined)set.exertion=exertion;
    const notes=(row[iNotes]??'').trim();if(notes)set.notes=notes;
    entries.push({key:stableID(['boji',(row[iID]??'').trim()||occurredAt,(row[iTitle]??'').trim()]),title:(row[iTitle]??'').trim()||'导入的训练',occurredAt,notes:(row[iWorkoutNotes]??'').trim(),exercise:(row[iExercise]??'').trim(),order:number(row[iSet])??entries.length,set,warmup:false});
  }
  return groupWorkouts(entries.filter(entry=>entry.exercise));
}

export function registerImportExport(app:FastifyInstance,store:Store,actor:(request:FastifyRequest,roles?:Actor['role'][])=>Actor){
  app.post('/v1/import',{bodyLimit:50*1024*1024},async(request)=>{
    const who=actor(request,['owner']);
    return importWorkouts(store,importRequestSchema.parse(request.body),who);
  });
  app.get('/v1/export',async(request,reply)=>{
    actor(request,['owner']);
    const {format}=z.object({format:z.enum(['json','workouts.csv','meals.csv','body.csv']).default('json')}).parse(request.query);
    const stamp=new Date().toISOString().slice(0,10);
    if(format==='json')return reply.header('Content-Disposition','attachment; filename="boji-'+stamp+'.json"').send(exportJSON(store));
    const body=format==='workouts.csv'?exportWorkoutsCSV(store):format==='meals.csv'?exportMealsCSV(store):exportBodyCSV(store);
    return reply.header('Content-Disposition','attachment; filename="boji-'+format.replace('.csv','')+'-'+stamp+'.csv"').type('text/csv; charset=utf-8').send(body);
  });
}
