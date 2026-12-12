import { z } from 'zod';
import { loadMode, validTimeZone } from './analytics.js';
import { dataSchemas, type Actor, type WorkspaceRecord } from './schema.js';
import { DomainError, type Store } from './store.js';

export const contextView = z.enum(['training', 'next', 'today', 'review', 'nutrition', 'pending']);
type Workout = z.infer<typeof dataSchemas.workout>;
type Meal = z.infer<typeof dataSchemas.meal>;
type Page = z.infer<typeof dataSchemas.page>;
type Session = WorkspaceRecord & { data: Workout };
const reference = ({id,version}:WorkspaceRecord) => ({id,version});

function session(record: Session, plans: Map<string, Page & {version:number}>) {
  const w = record.data;
  const plan = w.planID ? plans.get(w.planID) : undefined;
  const template = plan?.trainingProgram?.days.find(d => d.id === w.planDayID)?.template ?? plan?.trainingTemplate;
  return {
    ...reference(record), title:w.title, status:w.status, occurredAt:w.occurredAt,
    notes:w.notes.slice(0,500), notesTruncated:w.notes.length>500,
    ...(plan ? {planID:w.planID, planDayID:w.planDayID, sourceVersion:w.planVersion, currentPlanVersion:plan.version} : {}),
    exercises:w.exercises.map(ex => {
      const source = ex.sourceExerciseIndex == null ? undefined : template?.exercises[ex.sourceExerciseIndex];
      const match = source && (ex.catalogID ? source.catalogID === ex.catalogID : source.name === ex.name);
      const actual = ex.sets.filter(s => s.completed && !s.skipped && w.status !== 'planned');
      return {
        id:ex.id, name:ex.name, catalogID:ex.catalogID, load:loadMode(ex) ?? null,
        templateSets:match ? source.setCount : null, targets:ex.targets ?? null,
        totalSets:ex.sets.length, skipped:ex.sets.filter(s=>s.skipped).length, completed:actual.length,
        actual:actual.map(({id,reps,weightKg,durationSeconds,distanceKm,exertion}) =>
          ({id,reps,weightKg,durationSeconds,distanceKm,exertion})),
      };
    }),
  };
}

// Only use the scoped view of the store passed by the MCP handler. No direct DB access here.
export function readView(store:Store, actor:Actor, view:z.infer<typeof contextView>, timeZone:string, now=new Date()) {
  if (!validTimeZone(timeZone)) throw new DomainError(422,'time_zone_invalid','请指定有效时区。');
  const needed = view === 'nutrition' ? 'meal' : 'workout';
  if (actor.kinds && !actor.kinds.includes(needed)) throw new DomainError(403,'kind_out_of_scope','未获授权读取该类型资料。');
  const format = new Intl.DateTimeFormat('sv-SE',{timeZone,year:'numeric',month:'2-digit',day:'2-digit'});
  const today = format.format(now);
  const profileRecord = store.listRecords('profile')[0];
  const profile = profileRecord?.data as z.infer<typeof dataSchemas.profile> | undefined;
  const common = {view, timeZone, today, scope:actor.kinds ?? ['profile','page','workout','meal','body']};
  if (view === 'nutrition') {
    const meals = store.listRecords('meal').map(record=>({...reference(record),meal:record.data as Meal}))
      .filter(({meal})=>format.format(Date.parse(meal.occurredAt))===today);
    const eaten = meals.filter(({meal})=>meal.status==='eaten').flatMap(({meal})=>meal.foods);
    const totals = Object.fromEntries((['caloriesKcal','proteinG','carbsG','fatG'] as const).map(key=>{
      const known = eaten.flatMap(food=>food[key] ? [food[key]] : []);
      return [key, {knownSubtotal:known.length ? known.reduce((n,v)=>n+v.value,0) : null,
        unknownFoods:eaten.length-known.length, estimates:known.filter(v=>v.source==='agent_estimate').length}];
    }));
    return {...common,targets:profile?.nutritionTargets ?? null,totals,
      meals:meals.map(({id,version,meal})=>({id,version,title:meal.title,status:meal.status,foodCount:meal.foods.length}))};
  }

  const records = store.listRecords('workout') as Session[];
  const byID = new Map(records.map(r=>[r.id,r]));
  const proposals = (status:'pending'|'all') => store.listWorkoutProposals(actor,{status})
    .filter(p=>byID.has(p.recordID))
    .map(p=>({id:p.id,workoutID:p.recordID,baseVersion:p.baseVersion,status:p.status,
      currentVersion:byID.get(p.recordID)!.version, createdAt:p.createdAt,resolvedAt:p.resolvedAt,
      scope:'single_workout',summary:p.summary}));
  if (view==='pending') return {...common,pending:proposals('pending'),limit:100};

  const pages = new Map(store.listRecords('page').map(r=>[r.id,{...r.data as Page,version:r.version}]));
  const sorted = records.sort((a,b)=>Date.parse(a.data.occurredAt)-Date.parse(b.data.occurredAt)||a.id.localeCompare(b.id));
  const planned = sorted.filter(r=>r.data.status==='planned' && format.format(Date.parse(r.data.occurredAt))>=today);
  const compact = (r:Session)=>session(r,pages);
  if (view==='today') {
    const rows = sorted.filter(r=>format.format(Date.parse(r.data.occurredAt))===today);
    return {...common, total:rows.length, workouts:rows.slice(0,10).map(compact)};
  }
  const next = planned[0] ? compact(planned[0]) : null;
  if (view==='next') return {...common,next,scheduledCount:planned.length,source:'scheduled_workouts_only'};
  const history = sorted.filter(r=>r.data.status!=='planned' && Date.parse(r.data.occurredAt)<=now.getTime()).reverse();
  const finished = history.filter(r=>r.data.status==='completed' && (!r.data.startedAt || r.data.endedAt) &&
    r.data.exercises.some(ex=>ex.sets.some(s=>s.completed && !s.skipped)));
  const last = finished[0];
  const previous = last?.data.planID ? finished.slice(1).find(r=>r.data.planID===last.data.planID && r.data.planDayID===last.data.planDayID) : undefined;
  const latest = last ? compact(last) : null;
  const decisions = proposals('all').filter(p=>p.status!=='pending').slice(0,10);
  if (view==='review') return {...common,latest,previousSameDay:previous ? compact(previous) : null,decisions};
  const ongoing = history.filter(r=>!r.data.endedAt && (r.data.status==='in_progress'||r.data.startedAt));
  const primary = profile?.activeTrainingProgramID;
  return {...common,goal:profile?.goal,preferences:profile?.trainingPreferences,
    activePlan:primary && pages.has(primary) ? {id:primary,title:pages.get(primary)!.title,version:pages.get(primary)!.version} : null,
    ongoing:ongoing.slice(0,3).map(compact),ongoingCount:ongoing.length,latest,completedCount:finished.length,
    next,scheduledCount:planned.length,pending:proposals('pending').slice(0,10),decisions};
}
