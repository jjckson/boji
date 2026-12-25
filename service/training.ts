import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { exerciseCatalog } from './catalog.js';
import { idSchema, workoutSchema, type MutationContext } from './schema.js';
import type { Store } from './store.js';
import { DomainError } from './domain-error.js';

export const replacementInputSchema = z.object({
  workoutID: idSchema, exerciseID: idSchema, catalogID: idSchema,
  reason: z.string().min(1).max(1000), expectedVersion: z.number().int().min(1), requestID: idSchema,
}).strict();

export function exerciseAlternatives(catalogID: string, excludeIDs: string[] = []) {
  const source = exerciseCatalog.find(item => item.id === catalogID);
  if (!source) throw new DomainError(404, 'exercise_missing', '动作不在目录中。');
  return { source, alternatives: exerciseCatalog.filter(item => item.id !== source.id && !excludeIDs.includes(item.id) && item.kind === source.kind && item.movement === source.movement)
    .map(item => ({...item, reason: `同属${source.movementLabel}，使用${item.equipment}；难度和负荷不同，重量需重新记录。`})),
    scope: '本次未完成组；不会更新长期计划', emptyMeaning: '没有合适目录动作时不要按同一部位随意替换。' };
}

export function replaceWorkoutExercise(store: Store, raw: unknown, context: MutationContext) {
  const input = replacementInputSchema.parse(raw);
  return store.mutateWorkout(input.workoutID, input.expectedVersion, input.requestID, {operation:'replace_exercise',...input}, context, rawWorkout => {
    const workout = workoutSchema.parse(rawWorkout);
    const index = workout.exercises.findIndex(item => item.id === input.exerciseID), old = workout.exercises[index];
    if (!old) throw new DomainError(404, 'exercise_missing', '原动作不存在。');
    const chosen = exerciseAlternatives(old.catalogID ?? '').alternatives.find(item => item.id === input.catalogID);
    if (!chosen) throw new DomainError(422, 'incompatible_exercise', '请选择训练方式相近的替代；改变训练目的需要另外安排。');
    const count = old.sets.filter(set => !set.completed && !set.skipped).length;
    if (!count) throw new DomainError(422, 'exercise_completed', '这个动作已完成，可以另加补充动作。');
    const next = {
      id: randomUUID(), name: chosen.name, kind: old.kind, catalogID: chosen.id, equipment: chosen.equipment, bodyPart: chosen.bodyParts[0],
      sets: Array.from({length:count}, () => ({id:randomUUID(),completed:false})),
      targets: { ...(old.targets?.reps !== undefined ? {reps:old.targets.reps} : {}), ...(old.targets?.durationSeconds !== undefined ? {durationSeconds:old.targets.durationSeconds} : {}) },
      sourceExerciseIndex: old.sourceExerciseIndex ?? (old.replacesExerciseID ? undefined : index),
      replacesExerciseID: old.id, replacementNote: `替换 ${old.name} · ${input.reason}`,
    };
    const retained = {...old, sets:old.sets.filter(set => set.completed || ['reps','weightKg','durationSeconds','distanceKm','exertion','notes'].some(key => (set as any)[key] !== undefined))
      .map(set => set.completed ? set : {...set,skipped:true})};
    workout.exercises.splice(index, 1, ...(retained.sets.length ? [retained, next] : [next]));
    return workoutSchema.parse(workout);
  });
}
