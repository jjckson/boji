export interface VectorPathData {
  t: string;
  f: number[][];
  r: string;
  fl: number;
  st: number;
  w: number;
  o: number;
  b: number;
}

export interface ExerciseDemoData {
  id: string;
  en: string;
  zh: string;
  tabEn: string;
  tabZh: string;
  primaryEn: string;
  secondaryEn: string;
  primaryZh: string;
  secondaryZh: string;
  equipEn: string;
  equipZh: string;
  plan: string;
  actual: string;
  period: number;
  contractedAtEnd: boolean;
  evenTempo: boolean;
  trail: number[][];
  paths: VectorPathData[];
}

export function strengthTempo(cycle: number, even: boolean): { progress: number; phase: 'concentric' | 'peak' | 'eccentric' | 'rest' } {
  const c = ((cycle % 1) + 1) % 1;
  if (even) {
    const p = 0.5 - 0.5 * Math.cos(c * Math.PI * 2);
    return { progress: p, phase: c < 0.5 ? 'concentric' : 'eccentric' };
  }
  // Authentic lifting cadence: fast concentric (36%), peak squeeze (12%), controlled eccentric (42%), bottom hold (10%)
  if (c < 0.36) {
    const u = c / 0.36;
    return { progress: 1 - Math.pow(1 - u, 3), phase: 'concentric' };
  }
  if (c < 0.48) return { progress: 1, phase: 'peak' };
  if (c < 0.9) {
    const u = (c - 0.48) / 0.42;
    const ease = u < 0.5 ? 2 * u * u : 1 - Math.pow(-2 * u + 2, 2) / 2;
    return { progress: 1 - ease, phase: 'eccentric' };
  }
  return { progress: 0, phase: 'rest' };
}

function buildPath2D(item: VectorPathData, progress: number): { path: Path2D; minX: number; minY: number; maxX: number; maxY: number } {
  const frames = item.f;
  const pos = Math.max(0, Math.min(1, progress)) * (frames.length - 1);
  const lo = Math.min(Math.floor(pos), frames.length - 1);
  const hi = Math.min(lo + 1, frames.length - 1);
  const frac = pos - lo;
  const a = frames[lo];
  const b = frames[hi];

  const path = new Path2D();
  let minX = Infinity,
    minY = Infinity,
    maxX = -Infinity,
    maxY = -Infinity;
  let k = 0;

  const val = (idx: number) => (frac === 0 ? a[idx] : a[idx] + (b[idx] - a[idx]) * frac);
  const track = (x: number, y: number) => {
    if (x < minX) minX = x;
    if (x > maxX) maxX = x;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
  };

  for (let i = 0; i < item.t.length; i++) {
    const cmd = item.t[i];
    if (cmd === 'M') {
      const x = val(k++),
        y = val(k++);
      track(x, y);
      path.moveTo(x, y);
    } else if (cmd === 'L') {
      const x = val(k++),
        y = val(k++);
      track(x, y);
      path.lineTo(x, y);
    } else if (cmd === 'C') {
      const x1 = val(k++),
        y1 = val(k++),
        x2 = val(k++),
        y2 = val(k++),
        x3 = val(k++),
        y3 = val(k++);
      track(x1, y1);
      track(x2, y2);
      track(x3, y3);
      path.bezierCurveTo(x1, y1, x2, y2, x3, y3);
    } else if (cmd === 'Z') {
      path.closePath();
    }
  }
  return { path, minX, minY, maxX, maxY };
}

function readPalette() {
  const css = getComputedStyle(document.documentElement);
  const get = (v: string) => css.getPropertyValue(v).trim();
  return {
    iron: get('--iron'),
    plate: get('--plate'),
    ironLine: get('--iron-line'),
    chalk: get('--chalk'),
    ash: get('--ash'),
    graphite: get('--graphite'),
    signal: get('--signal'),
    muscle: get('--muscle'),
    warn: get('--warn'),
  };
}

export function renderExerciseFrame(
  canvas: HTMLCanvasElement,
  demo: ExerciseDemoData,
  progress: number,
  options: { showsRange?: boolean } = {},
) {
  const rect = canvas.getBoundingClientRect();
  if (rect.width < 4 || rect.height < 4) return;
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  const pw = Math.round(rect.width * dpr);
  const ph = Math.round(rect.height * dpr);
  if (canvas.width !== pw || canvas.height !== ph) {
    canvas.width = pw;
    canvas.height = ph;
  }
  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  const p = readPalette();
  const showsRange = options.showsRange ?? true;
  ctx.save();
  ctx.scale(dpr, dpr);

  // 1. Dark Iron Studio radial spotlight
  const bg = ctx.createRadialGradient(
    rect.width * 0.5,
    rect.height * 0.42,
    4,
    rect.width * 0.5,
    rect.height * 0.42,
    Math.max(rect.width, rect.height) * 0.72,
  );
  bg.addColorStop(0, p.plate);
  bg.addColorStop(1, p.iron);
  ctx.fillStyle = bg;
  ctx.fillRect(0, 0, rect.width, rect.height);

  const scale = Math.min(rect.width / 360, rect.height / 250);
  ctx.translate((rect.width - 360 * scale) / 2, (rect.height - 250 * scale) / 2);
  ctx.scale(scale, scale);

  // 2. Studio horizon & ground contact shadow
  if (showsRange) {
    ctx.save();
    ctx.strokeStyle = p.chalk;
    ctx.globalAlpha = 0.09;
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(18, 226);
    ctx.lineTo(342, 226);
    ctx.stroke();

    ctx.fillStyle = p.iron;
    ctx.globalAlpha = 0.55;
    ctx.beginPath();
    ctx.ellipse(180, 227, 94, 7, 0, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  // 3. Signal-lime load trajectory trail
  const contraction = demo.contractedAtEnd ? progress : 1 - progress;
  if (showsRange && demo.trail.length > 1) {
    ctx.save();
    ctx.strokeStyle = p.signal;
    ctx.globalAlpha = 0.44;
    ctx.lineWidth = 2.2;
    ctx.lineCap = 'round';
    ctx.setLineDash([2.5, 6]);
    ctx.beginPath();
    demo.trail.forEach(([x, y], idx) => {
      if (idx === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.stroke();
    ctx.setLineDash([]);

    const [sx, sy] = demo.trail[0];
    const [ex, ey] = demo.trail[demo.trail.length - 1];
    ctx.fillStyle = p.signal;
    ctx.globalAlpha = 0.55;
    ctx.beginPath();
    ctx.arc(sx, sy, 3, 0, Math.PI * 2);
    ctx.fill();
    ctx.globalAlpha = 0.95;
    ctx.beginPath();
    ctx.arc(ex, ey, 3.6, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  }

  // 4. Build geometry + body clipping mask
  const built = demo.paths.map((item) => buildPath2D(item, progress));
  const bodyClip = new Path2D();
  for (let i = 0; i < demo.paths.length; i++) {
    if (demo.paths[i].b) bodyClip.addPath(built[i].path);
  }

  // 5. Render layers with sculptural lighting & dynamic muscle glow
  for (let i = 0; i < demo.paths.length; i++) {
    const item = demo.paths[i];
    const g = built[i];
    const role = item.r;
    const isMuscle = role === 'primary' || role === 'secondary' || role === 'farPrimary' || role === 'farSecondary';

    let color = p.chalk;
    let roleOpacity = 1;
    switch (role) {
      case 'primary':
        color = p.muscle;
        roleOpacity = 0.62 + 0.38 * contraction;
        break;
      case 'secondary':
        color = p.muscle;
        roleOpacity = 0.3 + 0.18 * contraction;
        break;
      case 'farPrimary':
        color = p.muscle;
        roleOpacity = 0.3 + 0.2 * contraction;
        break;
      case 'farSecondary':
        color = p.muscle;
        roleOpacity = 0.16 + 0.08 * contraction;
        break;
      case 'load':
        color = p.signal;
        break;
      case 'hole':
        color = p.iron;
        break;
      case 'floorFill':
      case 'floorLine':
      case 'mat':
        color = p.ironLine;
        break;
      case 'equip':
        color = p.graphite;
        roleOpacity = 0.86;
        break;
      case 'equipMove':
        color = p.ash;
        roleOpacity = 0.72;
        break;
      case 'far':
        color = p.graphite;
        roleOpacity = 0.92;
        break;
      default:
        color = p.chalk;
        break;
    }

    ctx.save();
    ctx.globalAlpha = item.o * roleOpacity;
    if (isMuscle) ctx.clip(bodyClip);

    if (item.fl) {
      if (role === 'body' && g.maxX - g.minX > 1 && g.maxY - g.minY > 1) {
        const grad = ctx.createLinearGradient(g.minX, g.minY, g.maxX, g.maxY);
        grad.addColorStop(0, p.chalk);
        grad.addColorStop(1, p.ash);
        ctx.fillStyle = grad;
        ctx.fill(g.path);
        if (showsRange) {
          ctx.save();
          ctx.globalAlpha = 0.26;
          ctx.strokeStyle = p.iron;
          ctx.lineWidth = 0.9;
          ctx.lineJoin = 'round';
          ctx.stroke(g.path);
          ctx.restore();
        }
      } else if (role === 'far' && g.maxX - g.minX > 1 && g.maxY - g.minY > 1) {
        const grad = ctx.createLinearGradient(g.minX, g.minY, g.maxX, g.maxY);
        grad.addColorStop(0, p.ash);
        grad.addColorStop(1, p.graphite);
        ctx.fillStyle = grad;
        ctx.fill(g.path);
      } else if (isMuscle) {
        if (showsRange && (role === 'primary' || role === 'secondary')) {
          ctx.save();
          ctx.shadowColor = p.muscle;
          ctx.shadowBlur = 8 + 10 * contraction;
          ctx.fillStyle = p.muscle;
          ctx.fill(g.path);
          ctx.restore();
        }
        ctx.fillStyle = color;
        ctx.fill(g.path);
      } else {
        ctx.fillStyle = color;
        ctx.fill(g.path);
      }
    }

    if (item.st && item.w > 0) {
      ctx.strokeStyle = color;
      ctx.lineWidth = item.w;
      ctx.lineCap = 'round';
      ctx.lineJoin = 'round';
      ctx.stroke(g.path);
    }

    ctx.restore();
  }

  ctx.restore();
}
