import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const root = new URL('../../', import.meta.url);
const publicDir = new URL('website/public/', root);
const data = new URL('website/src/data/', root);
const routes = ['', 'zh/'].flatMap((lang) =>
  ['', 'start/', 'story/', 'docs/', 'skills/', 'security/', 'privacy/'].map((page) => '/' + lang + page),
);
const domain = 'https://getboji.com';

await mkdir(new URL('assets/brands/', publicDir), { recursive: true });
await mkdir(new URL('assets/illustrations/', publicDir), { recursive: true });
await mkdir(data, { recursive: true });

await copyFile(
  new URL('ios/Boji/Assets.xcassets/AppIcon.appiconset/AppIcon.png', root),
  new URL('assets/logo.png', publicDir),
);

// Sync 7 official AI brand logos directly from the iOS asset catalog.
const brands = [
  ['claude', 'AgentLogoClaude'],
  ['chatgpt', 'AgentLogoChatGPT'],
  ['cursor', 'AgentLogoCursor'],
  ['codex', 'AgentLogoCodex'],
  ['antigravity', 'AgentLogoAntigravity'],
  ['deepseek', 'AgentLogoDeepSeek'],
  ['gemini', 'AgentLogoGemini'],
];
for (const [slug, imageset] of brands) {
  await copyFile(
    new URL(`ios/Boji/Assets.xcassets/${imageset}.imageset/icon.png`, root),
    new URL(`assets/brands/${slug}.png`, publicDir),
  );
}

// Sync 8 pre-optimized handcrafted wool-felt Boji mascot illustrations.
const illustrations = [
  'companion',
  'invitation',
  'coach',
  'handshake',
  'welcome',
  'open-source',
  'agent-bridge',
  'trophy-pr',
];
for (const name of illustrations) {
  await copyFile(
    new URL(`illustrations/${name}.jpg`, import.meta.url),
    new URL(`assets/illustrations/${name}.jpg`, publicDir),
  );
}

// Parse 5 authentic 60fps 3/4 IK exercise SVGs from ios/Boji/ExerciseVectors/ into compact JSON.
const demoSpecs = [
  {
    id: 'lat-pulldown',
    en: 'Lat pulldown',
    zh: '高位下拉',
    tabEn: 'Back',
    tabZh: '背',
    primaryEn: 'Lats',
    secondaryEn: 'Biceps · Rear delts',
    equipEn: 'Cable machine',
    equipZh: '高位拉背机',
    plan: '4×10',
    actual: '65 kg × 10 · RPE 8',
  },
  {
    id: 'barbell-bench-press',
    en: 'Barbell bench press',
    zh: '杠铃卧推',
    tabEn: 'Chest',
    tabZh: '胸',
    primaryEn: 'Pectorals',
    secondaryEn: 'Front delts · Triceps',
    equipEn: 'Flat bench · Barbell',
    equipZh: '平板凳 · 杠铃',
    plan: '4×8',
    actual: '80 kg × 8 · RPE 8',
  },
  {
    id: 'barbell-squat',
    en: 'Barbell back squat',
    zh: '杠铃深蹲',
    tabEn: 'Legs',
    tabZh: '腿',
    primaryEn: 'Quads · Glutes',
    secondaryEn: 'Hamstrings · Core',
    equipEn: 'Squat rack · Barbell',
    equipZh: '深蹲架 · 杠铃',
    plan: '4×5',
    actual: '105 kg × 5 · PR',
  },
  {
    id: 'barbell-overhead-press',
    en: 'Overhead press',
    zh: '杠铃推举',
    tabEn: 'Shoulders',
    tabZh: '肩',
    primaryEn: 'Deltoids',
    secondaryEn: 'Triceps · Upper chest',
    equipEn: 'Standing · Barbell',
    equipZh: '站姿 · 杠铃',
    plan: '3×8',
    actual: '47.5 kg × 8 · RPE 8',
  },
  {
    id: 'barbell-deadlift',
    en: 'Barbell deadlift',
    zh: '杠铃硬拉',
    tabEn: 'Posterior',
    tabZh: '后链',
    primaryEn: 'Glutes · Hamstrings',
    secondaryEn: 'Erector spinae · Lats',
    equipEn: 'Floor · Barbell',
    equipZh: '地面 · 杠铃',
    plan: '3×5',
    actual: '130 kg × 5 · RPE 8',
  },
];

const cmdPattern = /[MLCZ]|-?[0-9]+(?:\.[0-9]+)?/g;
const argCounts = { M: 2, L: 2, C: 6, Z: 0 };

function parseCommands(d) {
  const tokens = d.match(cmdPattern) ?? [];
  const types = [];
  const nums = [];
  let i = 0;
  while (i < tokens.length) {
    const t = tokens[i];
    const n = argCounts[t];
    if (n === undefined) throw new Error('Unexpected SVG path token: ' + t);
    types.push(t);
    for (let j = 1; j <= n; j++) {
      nums.push(Math.round(Number(tokens[i + j]) * 10) / 10);
    }
    i += n + 1;
  }
  return { types: types.join(''), nums };
}

function classifyRole(fill, stroke, animated) {
  const key = (fill !== 'none' ? fill : stroke).toUpperCase();
  if (key === '#E4572E') return 'primary';
  if (key === '#F0A07E') return 'secondary';
  if (key === '#9E3F24') return 'farPrimary';
  if (key === '#A87560') return 'farSecondary';
  if (key === '#C6E83A') return 'load';
  if (key === '#0D0E0C') return 'hole';
  if (key === '#E1E9E3') return fill !== 'none' ? 'floorFill' : 'floorLine';
  if (key === '#96ADA3') return animated ? 'equipMove' : 'equip';
  if (key === '#B8C8BD') return 'far';
  if (key === '#BCD984') return 'mat';
  return 'body';
}

function bboxCenter(nums) {
  let minX = Infinity,
    maxX = -Infinity,
    minY = Infinity,
    maxY = -Infinity;
  for (let i = 0; i < nums.length; i += 2) {
    const x = nums[i],
      y = nums[i + 1];
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  }
  return [Math.round(((minX + maxX) / 2) * 10) / 10, Math.round(((minY + maxY) / 2) * 10) / 10];
}

function parseAttr(tag, name, fallback = '') {
  const m = tag.match(new RegExp('(?:^|\\s)' + name + '="([^"]*)"'));
  return m ? m[1] : fallback;
}

const exerciseDemos = [];
for (const spec of demoSpecs) {
  const svg = await readFile(new URL(`ios/Boji/ExerciseVectors/${spec.id}.svg`, root), 'utf8');
  const rootTag = svg.match(/<svg[^>]*>/)?.[0] ?? '';
  const period = Number(parseAttr(rootTag, 'data-period', '3.6')) || 3.6;
  const contractedAtEnd = parseAttr(rootTag, 'data-contracted', 'b') !== 'a';
  const evenTempo = parseAttr(rootTag, 'data-tempo', 'lift') === 'even';
  const primaryZh = parseAttr(rootTag, 'data-primary', '');
  const secondaryZh = parseAttr(rootTag, 'data-secondary', '');

  const paths = [];
  const pathBlocks = svg.matchAll(/<path\b([^>]*)>([\s\S]*?)<\/path>/g);
  for (const [, attrs, inner] of pathBlocks) {
    const d = parseAttr(attrs, 'd');
    const fill = parseAttr(attrs, 'fill', 'none');
    const stroke = parseAttr(attrs, 'stroke', 'none');
    const width = Number(parseAttr(attrs, 'stroke-width', '0')) || 0;
    const opacity = Number(parseAttr(attrs, 'opacity', '1'));
    const base = parseCommands(d);
    const animMatch = inner.match(/<animate\b[^>]*attributeName="d"[^>]*values="([^"]+)"/);
    let frames = [base.nums];
    if (animMatch) {
      const rawFrames = animMatch[1].split(';');
      const half = Math.floor(rawFrames.length / 2);
      frames = rawFrames.slice(0, half + 1).map((f) => parseCommands(f).nums);
    }
    const animated = frames.length > 1;
    const role = classifyRole(fill, stroke, animated);
    const isBody = ['#243C32', '#D9BFA5', '#B8C8BD'].includes(fill.toUpperCase());
    paths.push({
      t: base.types,
      f: frames,
      r: role,
      fl: fill !== 'none' ? 1 : 0,
      st: stroke !== 'none' && width > 0 ? 1 : 0,
      w: width,
      o: opacity,
      b: isBody ? 1 : 0,
    });
  }

  // Compute load trail from the first animated load path.
  const loadPath = paths.find((p) => p.r === 'load' && p.f.length > 1);
  const trail = loadPath ? loadPath.f.map((nums) => bboxCenter(nums)) : [];

  exerciseDemos.push({
    ...spec,
    period,
    contractedAtEnd,
    evenTempo,
    primaryZh,
    secondaryZh,
    trail,
    paths,
  });
}

await writeFile(new URL('exercise-demos.json', data), JSON.stringify(exerciseDemos));

const catalog = JSON.parse(await readFile(new URL('mcp-contract.json', data), 'utf8'));
const contract = catalog.find((tool) => tool.name === 'get_agent_contract');
if (!contract || contract.mode !== 'read' || contract.required.length) {
  throw new Error('The public skill requires a read-only, zero-argument contract lookup.');
}
const skill = [
  '---', 'name: boji-fitness', 'description: 使用已连接的波吉 MCP 复盘训练与饮食记录。', '---', '',
  '## ' + contract.name, '', contract.zh, '', '`' + contract.name + '({})`', '',
  '## 用波吉安排下一练', '',
  '先核对连接权限。Demo 直接读合成资料。正式外部任务按契约登记并交回结果，附记录 ID 与版本。只读连接不可修改资料。', '',
  '调用 get_context 时按需传 view 和用户所在时区 timeZone。training 看全貌，next 查单次安排，today 查今天，review 对比最近两次同计划日，nutrition 查饮食，pending 查自己的待确认提案。旧服务改用默认上下文和 list_records。', '',
  '模板、单次目标与完成实绩分开。未知值留空，辅助重量不算外部负重。修改前重新读取原记录。对现有单次安排使用 propose_workout_change，解释理由，保留已记录组和原计划。提案提交后等待用户确认，按同一训练 ID 查阅决定及实际执行结果。', '',
  '在本地 Boji 仓库也可运行 ./boji --help。个人资料需选择已配对的桌面连接。./boji inbox --provider codex 可查看收件箱。', '',
  '## 协作收件箱', '',
  '授权连接用 list_requests 查询，无待办立即结束。用 get_request 核对上下文和 revision，再用 claim_request 领取，直接用返回的 task.id，切勿重复登记。仅按本轮 mode 提供建议或提交单次提案，新建草案使用新的 workoutID 和 baseVersion=0。用 finish_external_task 交回结果，有问题填 questions。定时执行由外部环境配置。', '',
].join('\n');
await writeFile(new URL('skill.md', publicDir), skill);
await writeFile(new URL('docs/skills/boji/SKILL.md', root), skill);

const exercises = JSON.parse(await readFile(new URL('shared/exercises.json', root), 'utf8'));
await writeFile(
  new URL('generated.json', data),
  JSON.stringify({ exerciseCount: exercises.length }) + '\n',
);
await writeFile(
  new URL('robots.txt', publicDir),
  [
    'User-agent: *',
    'Allow: /',
    ...['/boji/i/', '/boji/c/', '/boji/authorize', '/boji/consent', '/phone/', '/demo/mcp'].map(
      (route) => 'Disallow: ' + route,
    ),
    'Sitemap: ' + domain + '/sitemap.xml',
    '',
  ].join('\n'),
);
await writeFile(
  new URL('sitemap.xml', publicDir),
  '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' +
    routes.map((path) => '  <url><loc>' + domain + path + '</loc></url>').join('\n') +
    '\n</urlset>\n',
);
await writeFile(
  new URL('llms.txt', publicDir),
  [
    '# Boji · Local-first fitness for personal agents',
    '',
    'iPhone logging, 60fps 3/4 IK exercise vectors, ./boji CLI, and governed MCP access. Pair on your phone using OAuth 2.1 + PKCE (zero pairing code) or a scoped link.',
    'Public read-only Demo MCP sandbox (no login required): ' + domain + '/demo/mcp',
    'MCP workflow: ' + contract.name + '({}).',
    '',
    ...[...routes, '/skill.md', '/boji/about.txt'].map((path) => '- ' + domain + path),
    '- https://github.com/jjckson/boji',
    '',
  ].join('\n'),
);
await copyFile(new URL('og-card.svg', import.meta.url), new URL('assets/og-card.svg', publicDir));
console.log(
  'Synced ' +
    exercises.length +
    ' exercises (' +
    exerciseDemos.length +
    ' live IK demos), ' +
    brands.length +
    ' brand logos, ' +
    illustrations.length +
    ' illustrations, and public contracts to ' +
    fileURLToPath(publicDir),
);
