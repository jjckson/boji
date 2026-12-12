import exercises from '../shared/exercises.json' with { type: 'json' };

export const exerciseCatalog = exercises;
export const catalogIDs = new Set(exerciseCatalog.map(item => item.id));
