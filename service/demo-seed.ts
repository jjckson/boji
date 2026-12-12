import { Store } from './store.js';

function isoOffset(now: Date, daysAgo: number, hour: number, minute = 0): string {
  const d = new Date(now.getTime() - daysAgo * 86_400_000);
  d.setUTCHours(hour - 8, minute, 0, 0); // Asia/Shanghai (+08:00) aligned wall time
  return d.toISOString();
}

function addMinutes(iso: string, mins: number): string {
  return new Date(Date.parse(iso) + mins * 60_000).toISOString();
}

interface SetSpec {
  reps: number;
  weightKg: number;
  exertion?: number;
  notes?: string;
}

function completedSets(prefix: string, startIso: string, offsetMin: number, specs: SetSpec[]) {
  return specs.map((s, i) => ({
    id: `${prefix}-s${i + 1}`,
    reps: s.reps,
    weightKg: s.weightKg,
    ...(s.exertion !== undefined ? { exertion: s.exertion } : {}),
    ...(s.notes ? { notes: s.notes } : {}),
    completed: true,
    firstCompletedAt: addMinutes(startIso, offsetMin + i * 3),
  }));
}

function plannedSets(prefix: string, count: number) {
  return Array.from({ length: count }, (_, i) => ({
    id: `${prefix}-s${i + 1}`,
    completed: false,
  }));
}

export interface DemoSeedSummary {
  records: number;
  workouts: number;
  meals: number;
  bodyLogs: number;
  latestCursor: number;
  seededAt: string;
}

/**
 * Populates an isolated SQLite Store with 4 weeks of realistic synthetic fitness,
 * nutrition, body-weight, training plan, and governed agent-change history.
 * Used exclusively by the public read-only Demo MCP sandbox.
 */
export function seedDemoWorkspace(store: Store, now: Date = new Date()): DemoSeedSummary {
  const owner = store.createClient('Demo Owner (Synthetic)', 'owner');
  const claude = store.createClient('Claude Coach (Demo)', 'agent');
  let reqSeq = 1;
  const req = (tag: string) => `demo-req-${tag}-${reqSeq++}`;

  const save = (
    id: string,
    kind: 'profile' | 'page' | 'workout' | 'meal' | 'body',
    data: unknown,
    expectedVersion = 0,
    actor = owner,
    taskID?: string,
  ) => store.saveRecord({ id, kind, data, expectedVersion, requestID: req(id) }, { actor, taskID });

  // 1. Active 4-day Upper/Lower Training Program
  const programID = 'plan-upper-lower-4d';
  const programData = {
    title: '上下肢四分化 · 增肌力量循环',
    category: 'training_plan' as const,
    body: '每周 4 练（上肢 A / 下肢 A / 上肢 B / 下肢 B）。复合动作控制 RPE 7.5–8.5，每 4 周视疲劳度安排轻减载。',
    linkedRecordIDs: [],
    active: true,
    trainingProgram: {
      schedule: 'cycle' as const,
      days: [
        {
          id: 'day-upper-a',
          title: '上肢 A · 卧推与背阔',
          rest: false,
          notes: '主项杠铃卧推，注意肩胛稳定；左肩偏紧时可改上斜哑铃。',
          template: {
            weekdays: [],
            exercises: [
              { name: '杠铃卧推', kind: 'strength', catalogID: 'barbell-bench-press', equipment: '杠铃、平板卧推凳', bodyPart: 'chest', setCount: 4, targetReps: 6, targetWeightKg: 80 },
              { name: '高位下拉', kind: 'strength', catalogID: 'lat-pulldown', equipment: '高位下拉机', bodyPart: 'back', setCount: 4, targetReps: 10, targetWeightKg: 60 },
              { name: '上斜哑铃卧推', kind: 'strength', catalogID: 'incline-dumbbell-press', equipment: '哑铃、可调训练凳', bodyPart: 'chest', setCount: 3, targetReps: 10, targetWeightKg: 26 },
              { name: '哑铃侧平举', kind: 'strength', catalogID: 'lateral-raise', equipment: '哑铃', bodyPart: 'shoulders', setCount: 3, targetReps: 14, targetWeightKg: 10 },
              { name: '绳索下压', kind: 'strength', catalogID: 'triceps-pushdown', equipment: '龙门架、绳索或直杆', bodyPart: 'arms', setCount: 3, targetReps: 12, targetWeightKg: 27.5 },
            ],
          },
        },
        {
          id: 'day-lower-a',
          title: '下肢 A · 深蹲与股四',
          rest: false,
          notes: '主项杠铃深蹲，组间休息 2.5–3 分钟。',
          template: {
            weekdays: [],
            exercises: [
              { name: '杠铃深蹲', kind: 'strength', catalogID: 'barbell-squat', equipment: '深蹲架、杠铃', bodyPart: 'legs', setCount: 4, targetReps: 5, targetWeightKg: 105 },
              { name: '罗马尼亚硬拉', kind: 'strength', catalogID: 'romanian-deadlift', equipment: '杠铃或哑铃', bodyPart: 'glutes', setCount: 3, targetReps: 8, targetWeightKg: 90 },
              { name: '腿举', kind: 'strength', catalogID: 'leg-press', equipment: '腿举机', bodyPart: 'legs', setCount: 3, targetReps: 12, targetWeightKg: 160 },
              { name: '坐姿腿弯举', kind: 'strength', catalogID: 'seated-leg-curl', equipment: '坐姿腿弯举机', bodyPart: 'legs', setCount: 3, targetReps: 12, targetWeightKg: 45 },
              { name: '提踵', kind: 'strength', catalogID: 'calf-raise', equipment: '提踵机', bodyPart: 'legs', setCount: 3, targetReps: 15, targetWeightKg: 55 },
            ],
          },
        },
        {
          id: 'day-upper-b',
          title: '上肢 B · 划船与推肩',
          rest: false,
          notes: '强化中上背厚度与肩部控制，关注下拉和划船离心节奏。',
          template: {
            weekdays: [],
            exercises: [
              { name: '坐姿绳索划船', kind: 'strength', catalogID: 'seated-cable-row', equipment: '低位划船机', bodyPart: 'back', setCount: 4, targetReps: 10, targetWeightKg: 65 },
              { name: '哑铃推肩', kind: 'strength', catalogID: 'dumbbell-shoulder-press', equipment: '哑铃、训练凳', bodyPart: 'shoulders', setCount: 4, targetReps: 8, targetWeightKg: 22 },
              { name: '高位下拉', kind: 'strength', catalogID: 'lat-pulldown', equipment: '高位下拉机', bodyPart: 'back', setCount: 4, targetReps: 10, targetWeightKg: 60 },
              { name: '绳索面拉', kind: 'strength', catalogID: 'face-pull', equipment: '龙门架、绳索把手', bodyPart: 'shoulders', setCount: 3, targetReps: 15, targetWeightKg: 20 },
              { name: '哑铃弯举', kind: 'strength', catalogID: 'dumbbell-curl', equipment: '哑铃', bodyPart: 'arms', setCount: 3, targetReps: 12, targetWeightKg: 14 },
            ],
          },
        },
        {
          id: 'day-lower-b',
          title: '下肢 B · 髋铰链与单侧',
          rest: false,
          notes: '以罗马尼亚硬拉与哈克深蹲为主，收尾核心稳定。',
          template: {
            weekdays: [],
            exercises: [
              { name: '罗马尼亚硬拉', kind: 'strength', catalogID: 'romanian-deadlift', equipment: '杠铃或哑铃', bodyPart: 'glutes', setCount: 4, targetReps: 8, targetWeightKg: 95 },
              { name: '哈克深蹲', kind: 'strength', catalogID: 'hack-squat', equipment: '哈克深蹲机', bodyPart: 'legs', setCount: 3, targetReps: 10, targetWeightKg: 100 },
              { name: '坐姿腿屈伸', kind: 'strength', catalogID: 'leg-extension', equipment: '坐姿腿屈伸机', bodyPart: 'legs', setCount: 3, targetReps: 12, targetWeightKg: 55 },
              { name: '平板支撑', kind: 'strength', catalogID: 'plank', equipment: '训练垫', bodyPart: 'core', setCount: 3, targetDurationSeconds: 60 },
            ],
          },
        },
        {
          id: 'day-rest',
          title: '主动恢复日',
          rest: true,
          notes: '散步 8,000 步或轻度拉伸，保障 7.5 小时睡眠。',
          template: { weekdays: [], exercises: [] },
        },
      ],
    },
  };
  save(programID, 'page', programData);

  // 2. Profile with clear Demo Sandbox notice + goals + nutrition targets
  save('profile', 'profile', {
    goal: '目标标签：增肌塑形、深蹲突破 110kg、控制体脂。在保持每周 4 练的前提下稳步推进下肢力量，同时改善卧推左肩紧绷问题。',
    trainingPreferences: '通常晚上 18:30 训练，每次 55–65 分钟；商业健身房器械齐全；左肩前束偶发紧绷，大重量平板卧推需充分热身。',
    dietPreferences: '工作日午餐在公司食堂或轻食外卖，晚餐偏好高蛋白快手餐；乳糖轻度敏感，优先分离乳清或无糖希腊酸奶。',
    notes: 'PUBLIC READ-ONLY DEMO SANDBOX: This workspace contains 4 weeks of realistic synthetic training, nutrition, body-weight, and governed agent-change data for demo user "Alex" on Boji (https://getboji.com). You can inspect workouts, progression, PRs, weekly muscle volume, exercise alternatives, meals, and change history freely. Writes are disabled in this public sandbox.',
    activeTrainingProgramID: programID,
    nutritionTargets: {
      caloriesKcal: 2350,
      proteinG: 155,
      carbsG: 260,
      fatG: 72,
      basis: '体重约 74 kg 轻度重组期：蛋白质 ~2.1 g/kg，训练日碳水向练前/练后倾斜。',
    },
  });

  // 3. Training Note Page
  save('note-shoulder-check', 'page', {
    title: '左肩状态与动作观察笔记',
    category: 'note',
    body: '近两周杠铃卧推上到 80 kg 后，第 3 组左肩前侧略有发紧；上斜哑铃卧推 26 kg 完全无不适。如果下周卧推 RPE 仍高于 9，考虑先换成上斜哑铃或坐姿推胸过渡 1–2 周。',
    linkedRecordIDs: ['workout-w4-upper-a'],
    active: true,
  });

  // 4. Four Weeks of Completed Workouts (realistic progression: Squat climbing to 105kg PR; Bench plateauing at 80kg RPE 9.5)
  const squatWeeks = [
    { id: 'workout-w1-lower-a', daysAgo: 25, squat: 95, rpe: 7, rdl: 85, legPress: 145, note: '第一周找节奏，深蹲深度稳定。' },
    { id: 'workout-w2-lower-a', daysAgo: 18, squat: 100, rpe: 7.5, rdl: 87.5, legPress: 150, note: '100 kg 全程速度不错，核心更稳。' },
    { id: 'workout-w3-lower-a', daysAgo: 11, squat: 102.5, rpe: 8, rdl: 90, legPress: 155, note: '第 4 组最后一下略慢，但姿势未变形。', swapped: true },
    { id: 'workout-w4-lower-a', daysAgo: 4, squat: 105, rpe: 8.5, rdl: 92.5, legPress: 160, note: '杠铃深蹲 105 kg × 5 新 PR！恢复良好。' },
  ];

  for (const w of squatWeeks) {
    const start = isoOffset(now, w.daysAgo, 18, 30);
    const end = addMinutes(start, 62);
    const exercises: unknown[] = [
      {
        id: `${w.id}-ex1`,
        name: '杠铃深蹲',
        kind: 'strength',
        catalogID: 'barbell-squat',
        equipment: '深蹲架、杠铃',
        bodyPart: 'legs',
        sourceExerciseIndex: 0,
        targets: { reps: 5, weightKg: w.squat },
        sets: completedSets(`${w.id}-sq`, start, 6, [
          { reps: 5, weightKg: w.squat, exertion: Math.max(6, w.rpe - 0.5) },
          { reps: 5, weightKg: w.squat, exertion: w.rpe },
          { reps: 5, weightKg: w.squat, exertion: w.rpe },
          { reps: 5, weightKg: w.squat, exertion: Math.min(9.5, w.rpe + 0.5), notes: w.squat === 105 ? '新 PR，起杠很稳' : undefined },
        ]),
      },
      {
        id: `${w.id}-ex2`,
        name: '罗马尼亚硬拉',
        kind: 'strength',
        catalogID: 'romanian-deadlift',
        equipment: '杠铃或哑铃',
        bodyPart: 'glutes',
        sourceExerciseIndex: 1,
        targets: { reps: 8, weightKg: w.rdl },
        sets: completedSets(`${w.id}-rdl`, start, 22, [
          { reps: 8, weightKg: w.rdl, exertion: 7.5 },
          { reps: 8, weightKg: w.rdl, exertion: 8 },
          { reps: 8, weightKg: w.rdl, exertion: 8 },
        ]),
      },
    ];

    if (w.swapped) {
      // Showcase Boji's mid-session equipment swap: 1 set on leg press completed, remaining skipped & replaced by hack squat
      exercises.push(
        {
          id: `${w.id}-ex3`,
          name: '腿举',
          kind: 'strength',
          catalogID: 'leg-press',
          equipment: '腿举机',
          bodyPart: 'legs',
          sourceExerciseIndex: 2,
          targets: { reps: 12, weightKg: w.legPress },
          sets: [
            { id: `${w.id}-lp-s1`, reps: 12, weightKg: w.legPress, exertion: 7.5, completed: true, firstCompletedAt: addMinutes(start, 35) },
            { id: `${w.id}-lp-s2`, completed: false, skipped: true, notes: '器械多人排队，换哈克深蹲完成剩余 2 组' },
            { id: `${w.id}-lp-s3`, completed: false, skipped: true },
          ],
        },
        {
          id: `${w.id}-ex3-swap`,
          name: '哈克深蹲',
          kind: 'strength',
          catalogID: 'hack-squat',
          equipment: '哈克深蹲机',
          bodyPart: 'legs',
          replacesExerciseID: `${w.id}-ex3`,
          replacementNote: '腿举机排队较长，临时换哈克深蹲完成剩余 2 组。',
          targets: { reps: 10 },
          sets: completedSets(`${w.id}-hs`, start, 40, [
            { reps: 10, weightKg: 95, exertion: 8 },
            { reps: 10, weightKg: 95, exertion: 8.5 },
          ]),
        },
      );
    } else {
      exercises.push({
        id: `${w.id}-ex3`,
        name: '腿举',
        kind: 'strength',
        catalogID: 'leg-press',
        equipment: '腿举机',
        bodyPart: 'legs',
        sourceExerciseIndex: 2,
        targets: { reps: 12, weightKg: w.legPress },
        sets: completedSets(`${w.id}-lp`, start, 35, [
          { reps: 12, weightKg: w.legPress, exertion: 7.5 },
          { reps: 12, weightKg: w.legPress, exertion: 8 },
          { reps: 12, weightKg: w.legPress, exertion: 8.5 },
        ]),
      });
    }

    exercises.push({
      id: `${w.id}-ex4`,
      name: '坐姿腿弯举',
      kind: 'strength',
      catalogID: 'seated-leg-curl',
      equipment: '坐姿腿弯举机',
      bodyPart: 'legs',
      sourceExerciseIndex: 3,
      targets: { reps: 12, weightKg: 45 },
      sets: completedSets(`${w.id}-lc`, start, 48, [
        { reps: 12, weightKg: 45, exertion: 7.5 },
        { reps: 12, weightKg: 45, exertion: 8 },
        { reps: 11, weightKg: 45, exertion: 8.5 },
      ]),
    });

    save(w.id, 'workout', {
      title: '下肢 A · 深蹲与股四',
      occurredAt: start,
      startedAt: start,
      endedAt: end,
      lastInteractionAt: end,
      status: 'completed',
      notes: w.note,
      planID: programID,
      planDayID: 'day-lower-a',
      planVersion: 1,
      exercises,
    });
  }

  const upperAWeeks = [
    { id: 'workout-w1-upper-a', daysAgo: 27, bench: 75, reps: [6, 6, 6, 6], rpe: [7, 7.5, 7.5, 8], pulldown: 57.5, note: '卧推 75 kg 轻松可控。' },
    { id: 'workout-w2-upper-a', daysAgo: 20, bench: 77.5, reps: [6, 6, 6, 6], rpe: [7.5, 8, 8, 8.5], pulldown: 60, note: '加到 77.5 kg，后两组略有吃力。' },
    { id: 'workout-w3-upper-a', daysAgo: 13, bench: 80, reps: [6, 5, 5, 5], rpe: [8.5, 9, 9, 9], pulldown: 60, note: '80 kg 第 3 组左肩前束稍紧，减了 1 次。' },
    { id: 'workout-w4-upper-a', daysAgo: 6, bench: 80, reps: [5, 5, 5, 4], rpe: [9, 9, 9.5, 9.5], pulldown: 60, note: '卧推 80 kg 出现平台与疲劳，左肩第 3 组再次发紧；上斜哑铃无不适。' },
  ];

  for (const w of upperAWeeks) {
    const start = isoOffset(now, w.daysAgo, 18, 40);
    const end = addMinutes(start, 58);
    save(w.id, 'workout', {
      title: '上肢 A · 卧推与背阔',
      occurredAt: start,
      startedAt: start,
      endedAt: end,
      lastInteractionAt: end,
      status: 'completed',
      notes: w.note,
      planID: programID,
      planDayID: 'day-upper-a',
      planVersion: 1,
      exercises: [
        {
          id: `${w.id}-ex1`,
          name: '杠铃卧推',
          kind: 'strength',
          catalogID: 'barbell-bench-press',
          equipment: '杠铃、平板卧推凳',
          bodyPart: 'chest',
          sourceExerciseIndex: 0,
          targets: { reps: 6, weightKg: w.bench },
          sets: completedSets(
            `${w.id}-bp`,
            start,
            5,
            w.reps.map((r, i) => ({
              reps: r,
              weightKg: w.bench,
              exertion: w.rpe[i],
              notes: w.id === 'workout-w4-upper-a' && i === 2 ? '左肩前束偏紧，放慢离心' : undefined,
            })),
          ),
        },
        {
          id: `${w.id}-ex2`,
          name: '高位下拉',
          kind: 'strength',
          catalogID: 'lat-pulldown',
          equipment: '高位下拉机',
          bodyPart: 'back',
          sourceExerciseIndex: 1,
          targets: { reps: 10, weightKg: w.pulldown },
          sets: completedSets(`${w.id}-lp`, start, 20, [
            { reps: 10, weightKg: w.pulldown, exertion: 7.5 },
            { reps: 10, weightKg: w.pulldown, exertion: 8 },
            { reps: 10, weightKg: w.pulldown, exertion: 8.5 },
            { reps: 9, weightKg: w.pulldown, exertion: 9 },
          ]),
        },
        {
          id: `${w.id}-ex3`,
          name: '上斜哑铃卧推',
          kind: 'strength',
          catalogID: 'incline-dumbbell-press',
          equipment: '哑铃、可调训练凳',
          bodyPart: 'chest',
          sourceExerciseIndex: 2,
          targets: { reps: 10, weightKg: 26 },
          sets: completedSets(`${w.id}-idb`, start, 34, [
            { reps: 10, weightKg: 26, exertion: 7.5 },
            { reps: 10, weightKg: 26, exertion: 8 },
            { reps: 10, weightKg: 26, exertion: 8 },
          ]),
        },
        {
          id: `${w.id}-ex4`,
          name: '哑铃侧平举',
          kind: 'strength',
          catalogID: 'lateral-raise',
          equipment: '哑铃',
          bodyPart: 'shoulders',
          sourceExerciseIndex: 3,
          targets: { reps: 14, weightKg: 10 },
          sets: completedSets(`${w.id}-lr`, start, 45, [
            { reps: 14, weightKg: 10, exertion: 8 },
            { reps: 14, weightKg: 10, exertion: 8.5 },
            { reps: 13, weightKg: 10, exertion: 9 },
          ]),
        },
        {
          id: `${w.id}-ex5`,
          name: '绳索下压',
          kind: 'strength',
          catalogID: 'triceps-pushdown',
          equipment: '龙门架、绳索或直杆',
          bodyPart: 'arms',
          sourceExerciseIndex: 4,
          targets: { reps: 12, weightKg: 27.5 },
          sets: completedSets(`${w.id}-tp`, start, 52, [
            { reps: 12, weightKg: 27.5, exertion: 7.5 },
            { reps: 12, weightKg: 27.5, exertion: 8 },
            { reps: 12, weightKg: 27.5, exertion: 8.5 },
          ]),
        },
      ],
    });
  }

  const upperBWeeks = [
    { id: 'workout-w1-upper-b', daysAgo: 23, row: 60, ohp: 20, pulldown: 57.5 },
    { id: 'workout-w2-upper-b', daysAgo: 16, row: 62.5, ohp: 22, pulldown: 60 },
    { id: 'workout-w3-upper-b', daysAgo: 9, row: 65, ohp: 22, pulldown: 60 },
    { id: 'workout-w4-upper-b', daysAgo: 2, row: 67.5, ohp: 22, pulldown: 62.5 },
  ];

  for (const w of upperBWeeks) {
    const start = isoOffset(now, w.daysAgo, 18, 30);
    const end = addMinutes(start, 56);
    save(w.id, 'workout', {
      title: '上肢 B · 划船与推肩',
      occurredAt: start,
      startedAt: start,
      endedAt: end,
      lastInteractionAt: end,
      status: 'completed',
      notes: w.id === 'workout-w4-upper-b' ? '坐姿划船 67.5 kg 控制感很好，高位下拉后两组力竭偏高（RPE 9）。' : '背部发力感清晰。',
      planID: programID,
      planDayID: 'day-upper-b',
      planVersion: 1,
      exercises: [
        {
          id: `${w.id}-ex1`,
          name: '坐姿绳索划船',
          kind: 'strength',
          catalogID: 'seated-cable-row',
          equipment: '低位划船机',
          bodyPart: 'back',
          sourceExerciseIndex: 0,
          targets: { reps: 10, weightKg: w.row },
          sets: completedSets(`${w.id}-row`, start, 5, [
            { reps: 10, weightKg: w.row, exertion: 7.5 },
            { reps: 10, weightKg: w.row, exertion: 8 },
            { reps: 10, weightKg: w.row, exertion: 8 },
            { reps: 10, weightKg: w.row, exertion: 8.5 },
          ]),
        },
        {
          id: `${w.id}-ex2`,
          name: '哑铃推肩',
          kind: 'strength',
          catalogID: 'dumbbell-shoulder-press',
          equipment: '哑铃、训练凳',
          bodyPart: 'shoulders',
          sourceExerciseIndex: 1,
          targets: { reps: 8, weightKg: w.ohp },
          sets: completedSets(`${w.id}-ohp`, start, 19, [
            { reps: 8, weightKg: w.ohp, exertion: 7.5 },
            { reps: 8, weightKg: w.ohp, exertion: 8 },
            { reps: 8, weightKg: w.ohp, exertion: 8.5 },
            { reps: 8, weightKg: w.ohp, exertion: 8.5 },
          ]),
        },
        {
          id: `${w.id}-ex3`,
          name: '高位下拉',
          kind: 'strength',
          catalogID: 'lat-pulldown',
          equipment: '高位下拉机',
          bodyPart: 'back',
          sourceExerciseIndex: 2,
          targets: { reps: 10, weightKg: w.pulldown },
          sets: completedSets(`${w.id}-lat`, start, 33, [
            { reps: 10, weightKg: w.pulldown, exertion: 8 },
            { reps: 10, weightKg: w.pulldown, exertion: 8.5 },
            { reps: 9, weightKg: w.pulldown, exertion: 9 },
            { reps: 8, weightKg: w.pulldown, exertion: 9 },
          ]),
        },
        {
          id: `${w.id}-ex4`,
          name: '哑铃弯举',
          kind: 'strength',
          catalogID: 'dumbbell-curl',
          equipment: '哑铃',
          bodyPart: 'arms',
          sourceExerciseIndex: 4,
          targets: { reps: 12, weightKg: 14 },
          sets: completedSets(`${w.id}-curl`, start, 46, [
            { reps: 12, weightKg: 14, exertion: 7.5 },
            { reps: 12, weightKg: 14, exertion: 8 },
            { reps: 12, weightKg: 14, exertion: 8.5 },
          ]),
        },
      ],
    });
  }

  // Two Lower B sessions to round out posterior-chain & core volume
  for (const w of [
    { id: 'workout-w2-lower-b', daysAgo: 14, rdl: 92.5, hack: 95 },
    { id: 'workout-w4-lower-b', daysAgo: 1, rdl: 95, hack: 102.5 },
  ]) {
    const start = isoOffset(now, w.daysAgo, 18, 20);
    const end = addMinutes(start, 52);
    save(w.id, 'workout', {
      title: '下肢 B · 髋铰链与单侧',
      occurredAt: start,
      startedAt: start,
      endedAt: end,
      lastInteractionAt: end,
      status: 'completed',
      notes: '腘绳肌拉伸感明显，收尾核心稳定。',
      planID: programID,
      planDayID: 'day-lower-b',
      planVersion: 1,
      exercises: [
        {
          id: `${w.id}-ex1`,
          name: '罗马尼亚硬拉',
          kind: 'strength',
          catalogID: 'romanian-deadlift',
          equipment: '杠铃或哑铃',
          bodyPart: 'glutes',
          sourceExerciseIndex: 0,
          targets: { reps: 8, weightKg: w.rdl },
          sets: completedSets(`${w.id}-rdl`, start, 5, [
            { reps: 8, weightKg: w.rdl, exertion: 7.5 },
            { reps: 8, weightKg: w.rdl, exertion: 8 },
            { reps: 8, weightKg: w.rdl, exertion: 8.5 },
            { reps: 8, weightKg: w.rdl, exertion: 8.5 },
          ]),
        },
        {
          id: `${w.id}-ex2`,
          name: '哈克深蹲',
          kind: 'strength',
          catalogID: 'hack-squat',
          equipment: '哈克深蹲机',
          bodyPart: 'legs',
          sourceExerciseIndex: 1,
          targets: { reps: 10, weightKg: w.hack },
          sets: completedSets(`${w.id}-hs`, start, 21, [
            { reps: 10, weightKg: w.hack, exertion: 8 },
            { reps: 10, weightKg: w.hack, exertion: 8.5 },
            { reps: 10, weightKg: w.hack, exertion: 8.5 },
          ]),
        },
        {
          id: `${w.id}-ex3`,
          name: '坐姿腿屈伸',
          kind: 'strength',
          catalogID: 'leg-extension',
          equipment: '坐姿腿屈伸机',
          bodyPart: 'legs',
          sourceExerciseIndex: 2,
          targets: { reps: 12, weightKg: 55 },
          sets: completedSets(`${w.id}-le`, start, 35, [
            { reps: 12, weightKg: 55, exertion: 8 },
            { reps: 12, weightKg: 55, exertion: 8.5 },
            { reps: 12, weightKg: 55, exertion: 9 },
          ]),
        },
        {
          id: `${w.id}-ex4`,
          name: '平板支撑',
          kind: 'strength',
          catalogID: 'plank',
          equipment: '训练垫',
          bodyPart: 'core',
          sourceExerciseIndex: 3,
          targets: { durationSeconds: 60 },
          sets: [
            { id: `${w.id}-pl-s1`, durationSeconds: 60, exertion: 7, completed: true, firstCompletedAt: addMinutes(start, 44) },
            { id: `${w.id}-pl-s2`, durationSeconds: 60, exertion: 7.5, completed: true, firstCompletedAt: addMinutes(start, 47) },
            { id: `${w.id}-pl-s3`, durationSeconds: 60, exertion: 8, completed: true, firstCompletedAt: addMinutes(start, 50) },
          ],
        },
      ],
    });
  }

  // 5. Tomorrow's Planned Workout + Example Governed Agent Adjustment (v1 -> v2 via external task)
  const tomorrowStart = isoOffset(now, -1, 18, 30);
  const tomorrowID = 'workout-tomorrow-upper-deload';
  const tomorrowBase = {
    title: '明日上肢 · 轻量减载',
    occurredAt: tomorrowStart,
    status: 'planned' as const,
    notes: '原计划按常规容量训练。',
    planID: programID,
    planDayID: 'day-upper-b',
    planVersion: 1,
    exercises: [
      {
        id: 'tmr-ex1',
        name: '高位下拉',
        kind: 'strength',
        catalogID: 'lat-pulldown',
        equipment: '高位下拉机',
        bodyPart: 'back',
        sourceExerciseIndex: 2,
        targets: { reps: 10, weightKg: 60 },
        sets: plannedSets('tmr-lat', 4),
      },
      {
        id: 'tmr-ex2',
        name: '坐姿绳索划船',
        kind: 'strength',
        catalogID: 'seated-cable-row',
        equipment: '低位划船机',
        bodyPart: 'back',
        sourceExerciseIndex: 0,
        targets: { reps: 10, weightKg: 62.5 },
        sets: plannedSets('tmr-row', 3),
      },
      {
        id: 'tmr-ex3',
        name: '上斜哑铃卧推',
        kind: 'strength',
        catalogID: 'incline-dumbbell-press',
        equipment: '哑铃、可调训练凳',
        bodyPart: 'chest',
        targets: { reps: 10, weightKg: 24 },
        sets: plannedSets('tmr-idb', 3),
      },
      {
        id: 'tmr-ex4',
        name: '绳索面拉',
        kind: 'strength',
        catalogID: 'face-pull',
        equipment: '龙门架、绳索把手',
        bodyPart: 'shoulders',
        sourceExerciseIndex: 3,
        targets: { reps: 15, weightKg: 20 },
        sets: plannedSets('tmr-fp', 3),
      },
    ],
  };
  const v1 = save(tomorrowID, 'workout', tomorrowBase, 0, owner);

  // Governed External Task: Claude reduces Lat Pulldown from 4x10 to 3x10 for a gentle deload
  const extTask = store.beginExternal(
    {
      prompt: '参考最近背部和卧推疲劳度，把明天的训练调整为轻量减载，但不改长期计划。',
      provider: 'claude',
      contextIDs: ['workout-w4-upper-b', tomorrowID],
      requestID: req('begin-deload'),
    },
    claude,
  );
  const v2 = save(
    tomorrowID,
    'workout',
    {
      ...tomorrowBase,
      notes: '轻量减载：高位下拉由 4 组减为 3 组，保留 2 次余力；上斜哑铃替代平板杠铃以保护左肩，不改动长期计划。',
      exercises: tomorrowBase.exercises.map((ex) =>
        ex.id === 'tmr-ex1' ? { ...ex, sets: plannedSets('tmr-lat', 3) } : ex,
      ),
    },
    v1.version,
    claude,
    extTask.id,
  );
  store.finishExternal(
    {
      taskID: extTask.id,
      requestID: req('finish-deload'),
      result: {
        schemaVersion: '1.0',
        summary: '已将明日上肢训练调整为轻量减载：高位下拉从 4 组 × 10 降至 3 组 × 10，并补充护肩说明；来源长期计划保持未动。',
        questions: [],
        referencedRecordIDs: ['workout-w4-upper-b', tomorrowID],
        evidence: [
          { recordID: 'workout-w4-upper-b', version: 1 },
          { recordID: tomorrowID, version: v2.version },
        ],
      },
    },
    claude,
  );

  // 6. Body Weight Trend (10 records over 28 days, 74.8 kg -> 73.9 kg)
  const bodyPoints = [
    { daysAgo: 27, kg: 74.8, bf: 16.4, source: 'healthkit' as const },
    { daysAgo: 24, kg: 74.6, source: 'healthkit' as const },
    { daysAgo: 21, kg: 74.7, source: 'healthkit' as const },
    { daysAgo: 18, kg: 74.4, bf: 16.2, source: 'user' as const },
    { daysAgo: 15, kg: 74.5, source: 'healthkit' as const },
    { daysAgo: 12, kg: 74.2, source: 'healthkit' as const },
    { daysAgo: 9, kg: 74.1, bf: 16.0, source: 'user' as const },
    { daysAgo: 6, kg: 74.2, source: 'healthkit' as const },
    { daysAgo: 3, kg: 74.0, source: 'healthkit' as const },
    { daysAgo: 0, kg: 73.9, bf: 15.8, source: 'user' as const },
  ];
  bodyPoints.forEach((b, idx) => {
    save(`body-day-${idx + 1}`, 'body', {
      occurredAt: isoOffset(now, b.daysAgo, 7, 45),
      weightKg: b.kg,
      ...(b.bf !== undefined ? { bodyFatPercent: b.bf } : {}),
      source: b.source,
      notes: idx === bodyPoints.length - 1 ? '晨起空腹称重，四周稳步下降 0.9 kg。' : '',
    });
  });

  // 7. Meals (mixing label, user, agent_estimate, and intentionally unknown macros)
  const meals = [
    {
      id: 'meal-today-breakfast',
      daysAgo: 0,
      hour: 8,
      title: '早餐 · 希腊酸奶燕麦杯',
      status: 'eaten' as const,
      notes: '包装营养标签直接录入。',
      foods: [
        {
          id: 'f-yogurt',
          name: '无糖希腊酸奶',
          quantity: '200 g',
          caloriesKcal: { value: 130, source: 'label' as const },
          proteinG: { value: 20, source: 'label' as const },
          carbsG: { value: 7, source: 'label' as const },
          fatG: { value: 2, source: 'label' as const },
        },
        {
          id: 'f-oats',
          name: '即食燕麦片',
          quantity: '60 g',
          caloriesKcal: { value: 228, source: 'label' as const },
          proteinG: { value: 8, source: 'label' as const },
          carbsG: { value: 40, source: 'label' as const },
          fatG: { value: 4, source: 'label' as const },
        },
        {
          id: 'f-eggs',
          name: '水煮鸡蛋',
          quantity: '2 个',
          caloriesKcal: { value: 144, source: 'user' as const },
          proteinG: { value: 12.6, source: 'user' as const },
          carbsG: { value: 1.2, source: 'user' as const },
          fatG: { value: 9.6, source: 'user' as const },
        },
      ],
      attachmentIDs: [],
    },
    {
      id: 'meal-today-lunch',
      daysAgo: 0,
      hour: 12,
      title: '午餐 · 三文鱼波奇饭',
      status: 'eaten' as const,
      notes: '外食轻食碗，由 Agent 估算份量与酱汁。',
      foods: [
        {
          id: 'f-poke',
          name: '三文鱼牛油果糙米波奇碗（少酱）',
          quantity: '1 份',
          caloriesKcal: { value: 680, source: 'agent_estimate' as const, basis: '按三文鱼 130g + 熟糙米 200g + 牛油果半颗 + 少量焙煎芝麻酱估算。' },
          proteinG: { value: 38, source: 'agent_estimate' as const, basis: '三文鱼约 27g + 糙米与毛豆约 11g。' },
          carbsG: { value: 68, source: 'agent_estimate' as const },
          fatG: { value: 26, source: 'agent_estimate' as const },
        },
      ],
      attachmentIDs: [],
    },
    {
      id: 'meal-today-snack',
      daysAgo: 0,
      hour: 16,
      title: '练前加餐 · 蛋白奶昔与香蕉',
      status: 'planned' as const,
      notes: '计划 17:30 练前补充。',
      foods: [
        {
          id: 'f-whey',
          name: '分离乳清蛋白粉',
          quantity: '1 勺（30 g）',
          caloriesKcal: { value: 115, source: 'label' as const },
          proteinG: { value: 26, source: 'label' as const },
          carbsG: { value: 1, source: 'label' as const },
          fatG: { value: 0.5, source: 'label' as const },
        },
        {
          id: 'f-banana',
          name: '香蕉',
          quantity: '1 根中等大小',
          caloriesKcal: { value: 105, source: 'user' as const },
          proteinG: { value: 1.3, source: 'user' as const },
          carbsG: { value: 27, source: 'user' as const },
          fatG: { value: 0.4, source: 'user' as const },
        },
      ],
      attachmentIDs: [],
    },
    {
      id: 'meal-today-dinner-candidate',
      daysAgo: 0,
      hour: 20,
      title: '晚餐备选 · 煎牛排配烤土豆',
      status: 'candidate' as const,
      notes: '还未决定吃这个还是鸡胸肉意面，营养暂留空待估算。',
      foods: [
        { id: 'f-steak', name: '西冷牛排（去肥边）', quantity: '200 g 生重' },
        { id: 'f-potato', name: '空气炸锅烤土豆', quantity: '220 g' },
        { id: 'f-broccoli', name: '白灼西兰花', quantity: '150 g' },
      ],
      attachmentIDs: [],
    },
    {
      id: 'meal-yesterday-dinner',
      daysAgo: 1,
      hour: 20,
      title: '昨日练后晚餐 · 嫩煎鸡胸杂粮饭',
      status: 'eaten' as const,
      notes: '下肢 B 练后高蛋白补碳。',
      foods: [
        {
          id: 'f-chicken',
          name: '嫩煎鸡胸肉',
          quantity: '220 g 熟重',
          caloriesKcal: { value: 363, source: 'user' as const },
          proteinG: { value: 68, source: 'user' as const },
          carbsG: { value: 0, source: 'user' as const },
          fatG: { value: 7.9, source: 'user' as const },
        },
        {
          id: 'f-rice',
          name: '熟米饭',
          quantity: '250 g',
          caloriesKcal: { value: 325, source: 'user' as const },
          proteinG: { value: 6.5, source: 'user' as const },
          carbsG: { value: 71, source: 'user' as const },
          fatG: { value: 0.7, source: 'user' as const },
        },
      ],
      attachmentIDs: [],
    },
  ];
  for (const m of meals) {
    save(m.id, 'meal', {
      title: m.title,
      occurredAt: isoOffset(now, m.daysAgo, m.hour, 15),
      status: m.status,
      notes: m.notes,
      foods: m.foods,
      attachmentIDs: m.attachmentIDs,
    });
  }

  return {
    records: store.listRecords().length,
    workouts: store.listRecords('workout').length,
    meals: store.listRecords('meal').length,
    bodyLogs: store.listRecords('body').length,
    latestCursor: store.changeCursor,
    seededAt: now.toISOString(),
  };
}
