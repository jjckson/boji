import {randomUUID} from 'node:crypto';
import {z} from 'zod';
import {idSchema as id,workoutSchema} from '../service/schema.js';
import {adjustmentSchema} from '../service/live-workout.js';
import {listSchema} from '../service/collaboration.js';

export class Failure extends Error {}
type Options={'request-id'?:string;provider?:string;demo?:boolean;status?:string;before?:string;limit?:string;stdin?:boolean};
export async function inbox(args:string[],options:Options,read:(name:string,args:Record<string,unknown>)=>Promise<any>,stdin=process.stdin){
  if(options.demo)throw new Failure('demo_has_no_inbox');
  const [,verb='list',key]=args;
  if(options['request-id']!==undefined&&(verb!=='claim'||!id.safeParse(options['request-id']).success))throw new Failure('invalid_arguments');
  if(verb==='list'){
    if(args.length>2||options.stdin)throw new Failure('invalid_arguments');
    const parsed=listSchema.safeParse({status:options.status,limit:options.limit,before:options.before});
    if(!parsed.success)throw new Failure('invalid_arguments');
    return read('list_requests',parsed.data);
  }
  if(args.length!==3||!id.safeParse(key).success||options.status||options.before||options.limit)throw new Failure('invalid_arguments');
  if(verb==='show'&&!options.stdin)return read('get_request',{id:key});
  if(verb==='brief'&&!options.stdin){
    const {activeTaskID}=await read('get_request',{id:key});
    if(!activeTaskID)throw new Failure('claim_required');
    const {snapshot}=await read('get_context',{taskID:activeTaskID,view:'live'});
    if(snapshot?.request!==key)throw new Failure('task_mismatch');
    return snapshot;
  }
  if(verb==='claim'&&!options.stdin){
    const {revision}=await read('get_request',{id:key});
    const requestID=options['request-id']??randomUUID();
    return read('claim_request',{id:key,expectedRevision:revision,requestID,provider:options.provider});
  }
  if(!['ask','reply','progress','propose','respond'].includes(verb)||!options.stdin)throw new Failure('invalid_arguments');
  let raw='';
  stdin.setEncoding('utf8');
  for await (const part of stdin){raw+=part;if(raw.length>1500000)throw new Failure('input_too_large');}
  const common={taskID:id,requestID:id};
  const statement=z.string().trim().min(1);
  let body;
  try{body=JSON.parse(raw);}catch{throw new Failure('invalid_stdin');}
  if(verb==='respond'){
    const parsed=z.object({...common,workoutID:id,baseVersion:z.number().int().positive(),
      summary:statement.max(500),adjustment:adjustmentSchema}).strict().safeParse(body);
    if(!parsed.success)throw new Failure('invalid_stdin');
    const {adjustment,...input}=parsed.data;
    const {proposal,deliveryNote}=await read('propose_workout_change',{...input,data:{request:key,finish:true,adjustment}});
    return {proposalID:proposal.id,workoutID:proposal.recordID,baseVersion:proposal.baseVersion,deliveryNote};
  }
  const schema=verb==='reply' && body?.status==='failed'
    ?z.object({...common,status:z.literal('failed'),error:statement.max(4000)})
    :verb==='progress'?z.object({...common,summary:statement.max(4000)}):
    verb==='propose'?z.object({...common,summary:statement.max(500),workoutID:id,baseVersion:z.number().int().nonnegative(),data:workoutSchema}):
    z.object({...common,summary:statement,questions:z.array(statement).default([]),
      evidence:z.array(z.object({recordID:id,version:z.number().int().positive()})).default([]),referencedRecordIDs:z.array(id).default([])});
  let input;
  try{input=schema.strict().parse(body);}catch{throw new Failure('invalid_stdin');}
  const {taskID,requestID,...rest}=input;
  const detail=await read('get_request',{id:key});
  if(!detail.runs.some((r:{taskID:string})=>r.taskID===taskID))throw new Failure('task_mismatch');
  if('status' in rest)return read('finish_external_task',input);
  if(verb==='progress')return read('report_external_progress',input);
  if(verb==='propose')return read('propose_workout_change',input);
  if(!('questions' in rest)||!Array.isArray(rest.questions)||!!rest.questions.length!==(verb==='ask'))throw new Failure('invalid_questions');
  return read('finish_external_task',{taskID,requestID,result:{schemaVersion:'1.0',...rest}});
}
