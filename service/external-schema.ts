import { z } from 'zod';
import { idSchema, taskResultSchema } from './schema.js';

export const providerSchema=z.enum(['codex','chatgpt','claude','other']);
export const beginExternalSchema=z.object({
  prompt:z.string().min(1).max(20000),provider:providerSchema,
  routineEventID:idSchema.optional(),
  contextIDs:z.array(idSchema).max(200).default([]),conversationID:idSchema.optional(),
  externalSessionID:z.string().min(1).max(200).optional(),
  reportedModel:z.string().min(1).max(100).optional(),
  timeZone:z.string().max(100).default('Asia/Shanghai'),requestID:idSchema,
}).strict();
export const progressExternalSchema=z.object({taskID:idSchema,requestID:idSchema,summary:z.string().min(1).max(4000)}).strict();
export const externalResultSchema=taskResultSchema.extend({schemaVersion:z.literal('1.0'),evidence:z.array(z.object({recordID:idSchema,version:z.number().int().min(1)}).strict()).max(200)});
export const finishExternalSchema=z.object({
  taskID:idSchema,requestID:idSchema,status:z.enum(['succeeded','needs_input','failed']).optional(),
  result:externalResultSchema.nullable().optional(),error:z.string().min(1).max(2000).nullable().optional(),
}).strict();
