import { createHash } from 'node:crypto';
import { z } from 'zod';
import { idSchema, recordKindSchema } from './schema.js';
import { Store, DomainError } from './store.js';

export const recordQuerySchema=z.object({kind:recordKindSchema.optional(),query:z.string().max(1000).optional(),includeArchived:z.boolean().default(false),from:z.string().datetime({offset:true}).optional(),to:z.string().datetime({offset:true}).optional(),limit:z.number().int().min(1).max(200).default(50),pageToken:z.string().max(2000).optional()}).strict();
const signature=(value:unknown)=>createHash('sha256').update(JSON.stringify(value)).digest('hex');
function offsetFor(token:string|undefined,cursor:number,filter:unknown) {
  if(!token)return 0;
  let value:any;
  try{value=JSON.parse(Buffer.from(token,'base64url').toString('utf8'));}catch{throw new DomainError(422,'page_token_invalid','分页编号无效。');}
  if(value.filter!==signature(filter)||!Number.isInteger(value.offset)||value.offset<0)throw new DomainError(422,'page_token_invalid','分页编号与查询条件不一致。');
  if(value.cursor!==cursor)throw new DomainError(409,'workspace_changed','查询期间资料有新修改，请重新开始分页。');
  return value.offset as number;
}
function paginate<T>(rows:T[],limit:number,offset:number,cursor:number,filter:unknown) {
  const values=rows.slice(offset,offset+limit),next=offset+values.length,hasMore=next<rows.length;
  return {values,total:rows.length,hasMore,nextPageToken:hasMore?Buffer.from(JSON.stringify({offset:next,cursor,filter:signature(filter)})).toString('base64url'):null};
}
export function findRecords(store:Store,raw:unknown) {
  const {pageToken,limit,...filter}=recordQuerySchema.parse(raw);
  if(filter.from&&filter.to&&Date.parse(filter.from)>Date.parse(filter.to))throw new DomainError(422,'date_range_invalid','起始时间不能晚于结束时间。');
  const cursor=store.changeCursor,offset=offsetFor(pageToken,cursor,filter);
  const rows=store.listRecords(filter.kind,filter.query,filter.includeArchived).filter(record=>{
    const date=Date.parse((record.data as any).occurredAt??record.updatedAt);
    return (!filter.from||date>=Date.parse(filter.from))&&(!filter.to||date<=Date.parse(filter.to));
  });
  const {values,...page}=paginate(rows,limit,offset,cursor,filter);
  return {schemaVersion:'1.0',readAt:new Date().toISOString(),cursor,records:values,...page,timeBasis:'训练、饮食和体重按 occurredAt；目标及页面按 updatedAt。按最近修改时间排序。'};
}
export const taskQuerySchema=z.object({conversationID:idSchema.optional(),origin:z.enum(['app','external']).optional(),limit:z.number().int().min(1).max(100).default(20),pageToken:z.string().max(2000).optional()}).strict();
export function findTasks(store:Store,raw:unknown) {
  const {limit,pageToken,...filter}=taskQuerySchema.parse(raw);
  const cursor=store.taskCursor,offset=offsetFor(pageToken,cursor,filter);
  const rows=store.taskRows(filter.conversationID).filter(task=>!filter.origin||task.origin===filter.origin);
  const {values,...page}=paginate(rows,limit,offset,cursor,filter);
  return {schemaVersion:'1.0',readAt:new Date().toISOString(),cursor,tasks:values.map(task=>store.publicTask(task)),...page};
}
export const conversationQuerySchema=z.object({conversationID:idSchema,beforeID:idSchema.optional(),limit:z.number().int().min(1).max(50).default(20)}).strict();
export function readConversation(store:Store,raw:unknown) {
  const {conversationID,beforeID,limit}=conversationQuerySchema.parse(raw),rows=store.taskRows(conversationID);
  if(!rows.length)throw new DomainError(404,'conversation_not_found','会话不存在。');
  const offset=beforeID?rows.findIndex(task=>task.id===beforeID)+1:0;
  if(beforeID&&offset===0)throw new DomainError(422,'conversation_cursor_invalid','分页编号不属于这次会话。');
  const selected=rows.slice(offset,offset+limit),hasMore=offset+selected.length<rows.length;
  return {schemaVersion:'1.0',readAt:new Date().toISOString(),conversationID,total:rows.length,turns:selected.reverse().map(task=>store.publicTask(task)),hasMore,nextBeforeID:hasMore?selected[0].id:null,contentTruncated:false};
}
