import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { validTimeZone } from './analytics.js';
import { idSchema, workoutSchema, type Actor, type WorkspaceRecord } from './schema.js';
import type { Store } from './store.js';
import { DomainError } from './domain-error.js';

const key='workoutReviewPolicy';
const policy=z.object({
  assignedActorID:idSchema,
  mode:z.enum(['advice','proposal']),
  timeZone:z.string().max(100).refine(validTimeZone)
}).strict();
type Preference={revision:number;policy:z.infer<typeof policy>|null};

export function reviewPreference(store:Store):Preference {
  const raw=store.getSetting(key);
  return raw?JSON.parse(raw):{revision:0,policy:null};
}

export function clearReviewRecipient(store:Store,actorID:string){
  const pref=reviewPreference(store);
  if(pref.policy?.assignedActorID===actorID)
    store.setSetting(key,JSON.stringify({revision:pref.revision+1,policy:null}));
}

export function configureReviews(store:Store,raw:unknown) {
  const input=z.object({expectedRevision:z.number().int().nonnegative(),policy:policy.nullable()}).strict().parse(raw);
  return store.transaction(()=>{
    const old=reviewPreference(store);
    if(old.revision!==input.expectedRevision)throw new DomainError(409,'revision_conflict','请刷新自动复盘设置。');
    if(input.policy){
      const {assignedActorID,mode}=input.policy;
      const recipient=store.collaboration.recipient(assignedActorID);
      if(store.collaboration.computer(assignedActorID)||(recipient.kinds&&!recipient.kinds.includes('workout'))||(mode==='proposal'&&recipient.access==='read'))
        throw new DomainError(403,'review_forbidden','该连接无法按所选权限处理训练复盘。');
      if(store.db.prepare("SELECT 1 FROM sqlite_master WHERE name='agent_webhooks'").get() &&
        store.db.prepare("SELECT 1 FROM agent_webhooks h,json_each(h.kinds) k WHERE k.value='followup'").get())
        throw new DomainError(409,'review_duplicate','已启用训练跟进推送，请先选择保留哪一种复盘方式。');
    }
    if(JSON.stringify(old.policy)===JSON.stringify(input.policy))return old;
    if(old.policy)store.collaboration.cancelReviews(old.policy.assignedActorID);
    const next={revision:old.revision+1,policy:input.policy};
    store.setSetting(key,JSON.stringify(next));
    store.setSetting('lastReviewError','null');
    return next;
  });
}

// Called in the owner save transaction. A review must never make saving the workout fail.
export function enqueueReview(store:Store,before:WorkspaceRecord|null,after:WorkspaceRecord,owner:Actor){
  if(after.kind!=='workout'||after.archived||store.paused)return;
  const pref=reviewPreference(store).policy;
  if(!pref)return;
  const workout=workoutSchema.parse(after.data);
  const closed=(w:z.infer<typeof workoutSchema>)=>w.status==='completed'&&(!w.startedAt||!!w.endedAt);
  if(!closed(workout)||before&&closed(workoutSchema.parse(before.data))||
    !workout.exercises.some(e=>e.sets.some(s=>s.completed&&!s.skipped)))return;
  const age=Date.now()-Date.parse(workout.endedAt??workout.occurredAt);
  if(age>48*3600000||age< -300000)return;
  const db=store.db;
  if(db.prepare('SELECT 1 FROM automatic_reviews WHERE workout_id=?').get(after.id)||
    db.prepare('SELECT 1 FROM routine_followups WHERE record_id=?').get(after.id))return;
  db.exec('SAVEPOINT enqueue_review');
  try{
    const request=store.collaboration.create({requestID:randomUUID(),assignedActorID:pref.assignedActorID,
      mode:pref.mode,source:'review',expiresAt:new Date(Date.now()+48*3600000).toISOString(),
      context:{workoutID:after.id,recordVersion:after.version,timeZone:pref.timeZone},
      prompt:'复盘这次已完成的训练。结合实绩与可比历史，给出一项观察和下次建议。未知数据不要猜。'+
        (pref.mode==='proposal'?'如有充分依据，可提交下次单次训练草案，等我确认。':'只给建议。')},owner);
    db.prepare('INSERT INTO automatic_reviews(workout_id,request_id) VALUES(?,?)').run(after.id,request.id);
    if(store.getSetting('lastReviewError')!=='null')store.setSetting('lastReviewError','null');
    db.exec('RELEASE enqueue_review');
  }catch(error){
    db.exec('ROLLBACK TO enqueue_review; RELEASE enqueue_review');
    const code=error instanceof DomainError?error.code:'review_enqueue_failed';
    store.setSetting('lastReviewError',JSON.stringify({code,at:new Date().toISOString()}));
  }
}
