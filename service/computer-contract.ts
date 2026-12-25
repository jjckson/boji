import { z } from 'zod';

export const computerProvider=z.enum(['codex','antigravity','claude','cursor','copilot','opencode','kimi',
  'qwen','dsh','gemini','grok_build','amp','droid','pi','ccr']);
export type ComputerProvider=z.infer<typeof computerProvider>;
export const computerLabels:Record<ComputerProvider,string>={
  codex:'Codex',antigravity:'Antigravity',claude:'Claude Code',cursor:'Cursor',copilot:'GitHub Copilot',
  opencode:'OpenCode',kimi:'Kimi',qwen:'Qwen Code',dsh:'DeepSeek Harness',gemini:'Gemini CLI',
  grok_build:'Grok Build',amp:'Amp',droid:'Factory Droid',pi:'Pi',ccr:'Claude Code Router'
};
export const computerScope='live_workout_only';
export const computerDevice=z.object({
  id:z.string().uuid(), provider:computerProvider, token:z.string().min(32)
}).strict();
export type ComputerDevice=z.infer<typeof computerDevice>;

// The model can select a server-generated candidate. It cannot supply a record,
// task id, arbitrary patch, tool name, command or URL.
export const answerSchema=z.object({
  action:z.enum(['advice','clarify','priority','balanced','weight']),
  summary:z.string().trim().min(1).max(500),
  exerciseID:z.string().max(200),
  weightKg:z.number().min(0).max(2000)
}).strict();
export type ComputerAnswer=z.infer<typeof answerSchema>;
export const answerJSON={
  type:'object',additionalProperties:false,required:['action','summary','exerciseID','weightKg'],
  properties:{
    action:{type:'string',enum:answerSchema.shape.action.options},summary:{type:'string'},
    exerciseID:{type:'string'},weightKg:{type:'number'}
  }
};
export interface ComputerJob {
  taskID:string; leaseToken:string; provider:ComputerProvider;
  snapshot:{workoutID:string;baseVersion:number;expiresAt:string|null;[key:string]:unknown};
}
