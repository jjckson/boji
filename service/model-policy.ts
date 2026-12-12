import { z } from 'zod';

export const modelTierSchema = z.enum(['luna', 'terra', 'sol']);
export const taskIntentSchema = z.enum(['routine', 'plan', 'analysis']);
export type ModelTier = z.infer<typeof modelTierSchema>;
export type TaskIntent = z.infer<typeof taskIntentSchema>;
export const modelPolicy = {
  luna: { model: 'gpt-5.6-luna', reasoningEffort: 'low', label: '5.6 Luna', use: '每组反馈、日常记录和食物选择' },
  terra: { model: 'gpt-5.6-terra', reasoningEffort: 'medium', label: '5.6 Terra', use: '完整训练与饮食计划' },
  sol: { model: 'gpt-6.1-sol', reasoningEffort: 'high', label: '6.1 Sol', use: '综合复盘和复杂分析' },
} as const;

export function inferIntent(prompt: string): TaskIntent {
  if (/(复盘|综合分析|深入分析|长期趋势|多周对比)/.test(prompt)) return 'analysis';
  if (/(制定|设计|生成|安排|调整|完善|重新规划)[\s\S]{0,60}(计划|训练|一周|本周|下周)|完整.{0,12}(计划|训练)|训练计划|饮食计划/.test(prompt)) return 'plan';
  return 'routine';
}
export function routeTask(input: { prompt: string; intent?: TaskIntent; modelTier?: ModelTier; purpose?: string }) {
  const intent = input.intent ?? (input.purpose === 'identify_equipment' ? 'routine' : inferIntent(input.prompt));
  const modelTier = input.modelTier ?? ({ routine: 'luna', plan: 'terra', analysis: 'sol' } as const)[intent];
  return { intent, modelTier, ...modelPolicy[modelTier] };
}
