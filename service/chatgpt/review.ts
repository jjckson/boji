import {createHash, randomBytes, timingSafeEqual} from 'node:crypto';
import {readFileSync,statSync} from 'node:fs';
import {z} from 'zod';
import {Store} from '../store.js';
import {exerciseCatalog} from '../catalog.js';

export const reviewerSchema=z.object({
  login:z.string().regex(/^review-[0-9a-f]{12}$/),
  verifier:z.string().regex(/^[0-9a-f]{64}$/)
}).strict();
export type Reviewer=z.infer<typeof reviewerSchema>;
const hash=(login:string,password:string)=>createHash('sha256').update(login+'\0'+password).digest();

export function generateReviewer(){
  const login='review-'+randomBytes(6).toString('hex'),password=randomBytes(32).toString('base64url');
  return {credentials:{login,password},config:{login,verifier:hash(login,password).toString('hex')}};
}
export function loadReviewer(file:string):Reviewer {
  if(statSync(file).mode&0o077)throw new Error('Reviewer configuration must be private.');
  return reviewerSchema.parse(JSON.parse(readFileSync(file,'utf8')));
}
export function checkReviewer(cfg:Reviewer|undefined,login:string,password:string){
  return !!cfg && timingSafeEqual(hash(login,password),Buffer.from(cfg.verifier,'hex')) && cfg.login===login;
}

// A separate store, never resolved from email or the hosted accounts table.
export function reviewStore(path:string){
  const store=new Store(path);
  if(store.getSetting('chatgpt_review_fixture')==='1')return store;
  if(store.listRecords().some(r=>!['review-live','review-last'].includes(r.id))) {
    store.close();
    throw new Error('Use a dedicated empty reviewer workspace.');
  }
  const owner=store.createClient('Synthetic fixture','owner');
  for(const live of [false,true]){
    const id=live?'review-live':'review-last';
    if(store.listRecords().some(r=>r.id===id))continue;
    const start=Date.now()-(live?10:7*24*60)*60000;
    const occurredAt=new Date(start).toISOString();
    const exercises=['lat-pulldown','seated-cable-row','dumbbell-curl'].map((catalogID,i)=>{
      const name=exerciseCatalog.find(x=>x.id===catalogID)!.name;
      const weightKg=[45,40,12][i];
      return {id:'ex-'+i,catalogID,name,kind:'strength',targets:{weightKg,reps:12},
        sets:Array.from({length:i?3:4},(_,j)=>!live||(!i&&j<2)
          ?{id:'s-'+i+'-'+j,completed:true,weightKg,reps:!live&&!i&&j===3?10:12}
          :{id:'s-'+i+'-'+j,completed:false})};
    });
    store.saveRecord({id,kind:'workout',requestID:id,expectedVersion:0,data:{
      status:live?'in_progress':'completed',occurredAt,startedAt:occurredAt,
      ...(!live?{endedAt:new Date(start+45*60000).toISOString()}:{}),
      title:'Example pull session',notes:'PRIVATE_FIXTURE_NOTE',exercises
    }},{actor:owner});
  }
  store.setSetting('chatgpt_review_fixture','1');
  return store;
}
