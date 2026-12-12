import Fastify from 'fastify';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';
import { handleMCP } from './mcp.js';
import { Store } from './store.js';
import { seedDemoWorkspace, type DemoSeedSummary } from './demo-seed.js';
import type { Actor } from './schema.js';

export interface DemoServerOptions {
  /** Public URL advertised in GET / discovery output (e.g. https://getboji.com/demo/mcp). */
  publicURL?: string;
  /** Maximum MCP requests per minute per client IP. */
  rateLimitPerMinute?: number;
  /** Optional clock override for deterministic seeding in tests. */
  now?: Date;
}

export interface DemoServerHandle {
  app: ReturnType<typeof Fastify>;
  store: Store;
  summary: DemoSeedSummary;
  close: () => Promise<void>;
}

const DEMO_ACTOR: Actor = {
  id: 'boji-public-demo',
  name: 'Boji Public Demo (Read-Only)',
  role: 'owner',
  access: 'read',
};

export function createDemoServer(options: DemoServerOptions = {}): DemoServerHandle {
  const publicURL = options.publicURL ?? 'https://getboji.com/demo/mcp';
  const limit = options.rateLimitPerMinute ?? 60;
  const root = mkdtempSync(resolve(tmpdir(), 'boji-demo-sandbox-'));
  const store = new Store(root);
  const summary = seedDemoWorkspace(store, options.now ?? new Date());

  const app = Fastify({
    logger: false,
    bodyLimit: 64 * 1024,
    requestTimeout: 20_000,
    trustProxy: 'loopback',
  });

  const hits = new Map<string, { at: number; count: number }>();

  app.addHook('onRequest', async (request, reply) => {
    reply.header('X-Content-Type-Options', 'nosniff');
    reply.header('Cache-Control', 'no-store');
    reply.header('Access-Control-Allow-Origin', '*');
    reply.header('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
    reply.header('Access-Control-Allow-Headers', 'Content-Type, Accept, MCP-Protocol-Version, MCP-Session-Id');

    if (request.method === 'OPTIONS') {
      return reply.code(204).send();
    }

    const path = request.url.split('?')[0];
    if (path === '/mcp' || path === '/demo/mcp') {
      reply.header('X-Robots-Tag', 'noindex, nofollow');
      const ip = request.ip || 'unknown';
      const now = Date.now();
      const current = hits.get(ip);
      if (current && now - current.at < 60_000 && current.count >= limit) {
        return reply.code(429).send({
          error: 'rate_limited',
          message: 'Demo sandbox rate limit reached. Please retry in a minute or self-host Boji locally.',
        });
      }
      hits.set(ip, current && now - current.at < 60_000 ? { at: current.at, count: current.count + 1 } : { at: now, count: 1 });
      if (hits.size > 5000) {
        for (const [k, v] of hits) {
          if (now - v.at >= 60_000) hits.delete(k);
        }
      }
    }
  });

  const infoPayload = () => ({
    name: 'Boji Public Demo MCP Sandbox',
    mode: 'read_only',
    authentication: 'none (public synthetic dataset)',
    mcpEndpoint: publicURL,
    skillURL: 'https://getboji.com/skill.md',
    website: 'https://getboji.com',
    repository: 'https://github.com/jjckson/boji',
    dataset: summary,
    tryPrompts: [
      'Review my squat and bench progression over the last 4 weeks and flag any fatigue or plateaus.',
      'Audit my weekly training volume by muscle group and check what I changed recently with my agent.',
      'Check my nutrition and body weight trend this week, distinguishing label vs agent-estimated macros.',
      '复盘我最近 4 周深蹲和卧推的进步与疲劳情况，并看看明天训练被 Agent 做了什么调整。',
    ],
  });

  app.get('/', async () => infoPayload());
  app.get('/demo', async () => infoPayload());
  app.get('/demo/', async () => infoPayload());

  const health = async () => ({
    ok: true,
    service: 'boji-demo-mcp',
    mode: 'read_only',
    ...summary,
  });
  app.get('/health', health);
  app.get('/demo/health', health);

  const mcpHandler = async (request: Parameters<typeof handleMCP>[2], reply: Parameters<typeof handleMCP>[3]) => {
    if (!['POST', 'GET', 'DELETE'].includes(request.method)) {
      return reply.code(405).send({ error: 'method_not_allowed' });
    }
    // handleMCP calls reply.hijack() and writes directly to reply.raw, so apply security/CORS headers on raw too.
    reply.raw.setHeader('X-Content-Type-Options', 'nosniff');
    reply.raw.setHeader('Cache-Control', 'no-store');
    reply.raw.setHeader('X-Robots-Tag', 'noindex, nofollow');
    reply.raw.setHeader('Access-Control-Allow-Origin', '*');
    reply.raw.setHeader('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
    reply.raw.setHeader('Access-Control-Allow-Headers', 'Content-Type, Accept, MCP-Protocol-Version, MCP-Session-Id');
    await handleMCP(store, { actor: DEMO_ACTOR }, request, reply);
  };

  app.route({ method: ['GET', 'POST', 'DELETE'], url: '/mcp', handler: mcpHandler });
  app.route({ method: ['GET', 'POST', 'DELETE'], url: '/demo/mcp', handler: mcpHandler });

  let closed = false;
  const close = async () => {
    if (closed) return;
    closed = true;
    await app.close();
    store.close();
    rmSync(root, { recursive: true, force: true });
  };

  return { app, store, summary, close };
}
