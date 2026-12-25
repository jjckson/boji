import { z } from 'zod';
import { modelTierSchema, taskIntentSchema, type ModelTier, type TaskIntent } from './model-policy.js';

export const idSchema = z.string().min(1).max(100).regex(/^[a-zA-Z0-9_-]+$/);
const text = z.string().max(40000);
const date = z.string().datetime({ offset: true });
const nonnegative = z.number().finite().min(0);
export const nutritionValueSchema = z.object({
  value: nonnegative.max(100000),
  source: z.enum(['user', 'agent_estimate', 'label']),
  basis: z.string().max(2000).optional(),
}).strict();
const targetValue = nonnegative.max(100000).optional();
export const nutritionTargetsSchema = z.object({
  caloriesKcal: targetValue, proteinG: targetValue, carbsG: targetValue, fatG: targetValue,
  basis: z.string().max(2000).optional(),
}).strict();
export const profileSchema = z.object({
  goal: text, trainingPreferences: text, dietPreferences: text, notes: text,
  activeTrainingProgramID: idSchema.optional(),
  nutritionTargets: nutritionTargetsSchema.optional(),
}).strict();
export const setSchema = z.object({
  id: idSchema, reps: z.number().int().min(0).max(10000).optional(),
  weightKg: nonnegative.max(2000).optional(),
  durationSeconds: nonnegative.max(604800).optional(),
  distanceKm: nonnegative.max(10000).optional(),
  exertion: z.number().min(0).max(10).optional(), completed: z.boolean(), notes: text.optional(),
  useTargetValues: z.boolean().optional(),
  skipped: z.boolean().optional(),
  firstCompletedAt: date.optional(), setStartedAt: date.optional(),
}).strict();
export const exerciseTargetsSchema = z.object({
  reps: z.number().int().min(0).max(10000).optional(), weightKg: nonnegative.max(2000).optional(),
  durationSeconds: nonnegative.max(604800).optional(), distanceKm: nonnegative.max(10000).optional(),
}).strict();
const exerciseDetails = {
  catalogID: idSchema.optional(), equipment: z.string().max(500).optional(),
  bodyPart: z.string().max(100).optional(),
};
export const exerciseSchema = z.object({
  id: idSchema, name: z.string().min(1).max(200),
  kind: z.enum(['strength', 'cardio']), sets: z.array(setSchema).max(200),
  ...exerciseDetails, targets: exerciseTargetsSchema.optional(),
  sourceExerciseIndex: z.number().int().min(0).max(99).optional(),
  replacesExerciseID: idSchema.optional(), replacementNote: z.string().max(2000).optional(),
}).strict();
export const templateSchema = z.object({
  weekdays: z.array(z.number().int().min(1).max(7)).max(7),
  exercises: z.array(z.object({
    name: z.string().min(1).max(200), kind: z.enum(['strength', 'cardio']),
    ...exerciseDetails,
    setCount: z.number().int().min(1).max(50),
    targetReps: z.number().int().min(0).max(10000).optional(),
    targetWeightKg: nonnegative.max(2000).optional(),
    targetDurationSeconds: nonnegative.max(604800).optional(),
    targetDistanceKm: nonnegative.max(10000).optional(),
  }).strict()).max(100),
}).strict();
export const trainingProgramSchema = z.object({
  schedule: z.enum(['cycle', 'weekdays']),
  days: z.array(z.object({
    id: idSchema, title: z.string().min(1).max(300), rest: z.boolean(),
    notes: text, template: templateSchema,
    sourcePageID: idSchema.optional(),
  }).strict()).min(1).max(60),
}).strict().superRefine((program, ctx) => {
  if(new Set(program.days.map(day => day.id)).size !== program.days.length) ctx.addIssue({code:'custom', message:'训练日编号不能重复。'});
  if(program.days.some(day => day.rest && day.template.exercises.length)) ctx.addIssue({code:'custom',message:'休息日不应包含训练动作。'});
  if(program.schedule === 'weekdays' && program.days.some(day => !day.template.weekdays.length)) ctx.addIssue({code:'custom',message:'按星期安排时，每个训练日需要选择星期。'});
});
export const foodSchema = z.object({
  id: idSchema, name: z.string().min(1).max(300),
  quantity: z.string().max(500),
  caloriesKcal: nutritionValueSchema.optional(), proteinG: nutritionValueSchema.optional(),
  carbsG: nutritionValueSchema.optional(), fatG: nutritionValueSchema.optional(),
}).strict();
export const nutritionPlanSchema=z.object({meals:z.array(z.object({id:idSchema,title:z.string().trim().min(1).max(300),notes:text,foods:z.array(foodSchema).min(1).max(100)}).strict()).min(1).max(12)}).strict().superRefine((plan,ctx)=>{if(new Set(plan.meals.map(m=>m.id)).size!==plan.meals.length)ctx.addIssue({code:'custom',message:'餐次编号不能重复。'});});
export const pageSchema = z.object({
  title: z.string().min(1).max(300),
  category: z.enum(['note', 'training_plan', 'nutrition_plan', 'review']),
  body: text, linkedRecordIDs: z.array(idSchema).max(500), active: z.boolean(),
  trainingTemplate: templateSchema.optional(),
  trainingProgram: trainingProgramSchema.optional(),
  nutritionPlan: nutritionPlanSchema.optional(),
}).strict();
export const workoutSchema = z.object({
  title: z.string().min(1).max(300), occurredAt: date,
  startedAt: date.optional(), endedAt: date.optional(), lastInteractionAt: date.optional(),
  status: z.enum(['planned', 'in_progress', 'completed']),
  notes: text, exercises: z.array(exerciseSchema).max(100),
  planID: idSchema.optional(),
  planDayID: idSchema.optional(), planVersion: z.number().int().min(0).optional(),
}).strict().superRefine((workout, ctx) => {
  if (new Set(workout.exercises.map(ex => ex.id)).size !== workout.exercises.length ||
      workout.exercises.some(ex => new Set(ex.sets.map(s => s.id)).size !== ex.sets.length)) {
    ctx.addIssue({code:'custom',path:['exercises'],message:'动作编号和同一动作中的组编号必须唯一。'});
  }
  const running=workout.exercises.flatMap(ex=>ex.sets.filter(s=>s.setStartedAt));
  if(running.length && (running.length>1 || workout.status!=='in_progress' || !workout.startedAt ||
      workout.endedAt || running[0].completed || running[0].skipped)) {
    ctx.addIssue({code:'custom',path:['exercises'],message:'只有进行中的训练可以标记一个未完成、未跳过的计时组。'});
  }
  if(workout.startedAt && workout.endedAt && Date.parse(workout.endedAt)<Date.parse(workout.startedAt)) {
    ctx.addIssue({code:'custom',path:['endedAt'],message:'结束时间不能早于开始时间。'});
  }
});
export const mealSchema = z.object({
  title: z.string().min(1).max(300), occurredAt: date,
  status: z.enum(['candidate', 'planned', 'eaten']),
  notes: text, foods: z.array(foodSchema).max(100),
  attachmentIDs: z.array(idSchema).max(20),
}).strict();
export const bodySchema = z.object({
  occurredAt: date,
  weightKg: z.number().positive().max(500).optional(),
  bodyFatPercent: z.number().min(1).max(75).optional(),
  source: z.enum(['user', 'healthkit', 'agent']),
  healthKitUUID: z.string().max(100).optional(),
  notes: z.string().max(2000),
}).strict().refine(body => body.weightKg !== undefined || body.bodyFatPercent !== undefined, '体重与体脂至少填写一项。');
export const recordKindSchema = z.enum(['profile', 'page', 'workout', 'meal', 'body']);
export type RecordKind = z.infer<typeof recordKindSchema>;
export const dataSchemas = {
  profile: profileSchema, page: pageSchema, workout: workoutSchema, meal: mealSchema, body: bodySchema,
};
export const saveRecordSchema = z.object({
  id: idSchema, kind: recordKindSchema, data: z.unknown(),
  expectedVersion: z.number().int().min(0), requestID: idSchema,
}).strict();
export type SaveRecordInput = z.infer<typeof saveRecordSchema>;
export interface WorkspaceRecord {
  id: string; kind: RecordKind; data: unknown; version: number;
  archived: boolean; createdAt: string; updatedAt: string;
}
export interface Actor {
  id: string; name: string; role: 'owner' | 'worker' | 'agent'; access?: 'read';
  /** Record kinds this agent may see; absent = all. */
  kinds?: RecordKind[];
  via?: 'link' | 'invite';
  /** Set while an Agent link waits for the owner's approval in the App; tools then explain how to approve. */
  pendingApproval?: { code: string; name: string };
}
export interface MutationContext { actor: Actor; taskID?: string; leaseToken?: string }
export const taskInputSchema = z.object({
  prompt: z.string().min(1).max(20000),
  contextIDs: z.array(idSchema).max(200),
  requestID: idSchema, conversationID: idSchema.optional(),
  timeZone: z.string().max(100).default('Asia/Shanghai'),
  purpose: z.enum(['general', 'identify_equipment']).default('general'),
  attachmentIDs: z.array(idSchema).max(5).default([]),
  intent: taskIntentSchema.optional(), modelTier: modelTierSchema.optional(),
  focus: z.object({workoutID:idSchema,exerciseID:idSchema,setID:idSchema}).strict().optional(),
}).strict();
export interface Task {
  collaborationMode?:string;
  id: string; conversationID: string; prompt: string; contextIDs: string[];
  origin: 'app' | 'external'; provider: string | null; externalSessionID: string | null;
  externalActorID: string | null; reportedModel: string | null;
  timeZone: string; status: string; createdAt: string; updatedAt: string;
  result: string | null; error: string | null; threadID: string | null;
  workerID: string | null; leaseToken: string | null;
  purpose: 'general' | 'identify_equipment'; attachmentIDs: string[];
  intent: TaskIntent; modelTier: ModelTier | null; model: string | null;
  reasoningEffort: 'low' | 'medium' | 'high' | null;
  focus: {workoutID:string;exerciseID:string;setID:string} | null;
  execution: {durationMs:number;inputTokens:number;cachedInputTokens:number;outputTokens:number;toolCalls:number;usageScope?:'turn'|'thread_total';sdkInputTokens?:number;sdkCachedInputTokens?:number;sdkOutputTokens?:number} | null;
  usageBaseline?: {inputTokens:number;cachedInputTokens:number;outputTokens:number} | null;
}
export const equipmentRecognitionSchema = z.object({
  equipmentName: z.string().max(500), visibleText: z.string().max(2000),
  confidence: z.enum(['high','medium','low']), needsClearerPhoto: z.boolean(),
  matches: z.array(z.object({catalogID: idSchema, reason: z.string().max(2000)}).strict()).max(5),
}).strict();
export const taskResultSchema = z.object({
  summary: z.string().max(40000),
  questions: z.array(z.string().max(3000)).max(20),
  referencedRecordIDs: z.array(idSchema).max(200),
  equipmentRecognition: equipmentRecognitionSchema.optional(),
  schemaVersion: z.literal('1.0').optional(),
  evidence: z.array(z.object({recordID:idSchema,version:z.number().int().min(1)}).strict()).max(200).optional(),
  setFeedback: z.object({workoutID:idSchema,exerciseID:idSchema,setID:idSchema,recordVersion:z.number().int().min(1),completed:z.boolean(),summary:z.string().max(3000),nextStep:z.string().max(3000)}).strict().optional(),
}).strict();
export const taskOutputJSONSchema = {
  type: 'object',
  properties: {
    schemaVersion: {type:'string',enum:['1.0']},
    evidence: {type:'array',items:{type:'object',properties:{recordID:{type:'string'},version:{type:'integer',minimum:1}},required:['recordID','version'],additionalProperties:false}},
    summary: { type: 'string' },
    questions: { type: 'array', items: { type: 'string' } },
    referencedRecordIDs: { type: 'array', items: { type: 'string' } },
  },
  required: ['schemaVersion', 'summary', 'questions', 'referencedRecordIDs', 'evidence'],
  additionalProperties: false,
};
export const setOutputJSONSchema = {
  ...taskOutputJSONSchema,
  properties: {...taskOutputJSONSchema.properties,setFeedback:{type:'object',properties:{
    workoutID:{type:'string'},exerciseID:{type:'string'},setID:{type:'string'},recordVersion:{type:'integer',minimum:1},completed:{type:'boolean'},summary:{type:'string'},nextStep:{type:'string'},
  },required:['workoutID','exerciseID','setID','recordVersion','completed','summary','nextStep'],additionalProperties:false}},
  required:[...taskOutputJSONSchema.required,'setFeedback'],
};
export const equipmentOutputJSONSchema = {
  ...taskOutputJSONSchema,
  properties: {
    ...taskOutputJSONSchema.properties,
    equipmentRecognition: {
      type: 'object', properties: {
        equipmentName: {type:'string'}, visibleText: {type:'string'},
        confidence: {type:'string',enum:['high','medium','low']}, needsClearerPhoto: {type:'boolean'},
        matches: {type:'array',items:{type:'object',properties:{catalogID:{type:'string'},reason:{type:'string'}},required:['catalogID','reason'],additionalProperties:false}},
      }, required: ['equipmentName','visibleText','confidence','needsClearerPhoto','matches'], additionalProperties:false,
    },
  },
  required: [...taskOutputJSONSchema.required, 'equipmentRecognition'],
};
