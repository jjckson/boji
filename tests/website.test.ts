import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

const dist = 'website/dist';
const origin = 'https://getboji.com';
const routes = ['', 'zh/'].flatMap((lang) =>
  ['', 'docs/', 'skills/', 'security/', 'privacy/'].map((page) => '/' + lang + page),
);
const read = (name: string) => readFileSync(join(dist, name), 'utf8');

test('bilingual pages, metadata, static assets and local anchors', () => {
  assert.ok(existsSync(join(dist, 'index.html')), 'Run pnpm site:install and pnpm site:build first.');
  for (const route of routes) {
    const html = read(route + 'index.html');
    const en = route.replace(/^\/zh\//, '/');
    const zh = '/zh' + en;
    assert.ok(html.includes('<html lang="' + (route.startsWith('/zh/') ? 'zh-CN' : 'en') + '"'));
    assert.ok(html.includes('rel="canonical" href="' + origin + route + '"'));
    for (const [lang, path] of [
      ['en', en],
      ['zh-CN', zh],
      ['x-default', en],
    ]) {
      assert.ok(html.includes('hreflang="' + lang + '" href="' + origin + path + '"'));
    }
    assert.doesNotMatch(
      html,
      /fonts\.googleapis|fonts\.gstatic|cdn\.jsdelivr|unpkg\.com|googletagmanager|cloudflareinsights/i,
    );
    for (const [, attr, ref] of html.matchAll(/\s(href|src)="([^"]+)"/g)) {
      const target = new URL(ref, origin + route);
      if (attr === 'src') assert.equal(target.origin, origin, ref);
      if (target.origin !== origin || target.pathname.startsWith('/boji/')) continue;
      const file = target.pathname.endsWith('/') ? target.pathname + 'index.html' : target.pathname;
      assert.ok(existsSync(join(dist, file)), route + ' → ' + ref);
      if (target.hash)
        assert.ok(read(file).includes('id="' + decodeURIComponent(target.hash.slice(1)) + '"'), ref);
    }
  }
});

test('icon, skill and machine-readable contracts', () => {
  for (const [asset, source] of [
    ['assets/logo.png', 'ios/Boji/Assets.xcassets/AppIcon.appiconset/AppIcon.png'],
    ['skill.md', 'docs/skills/boji/SKILL.md'],
  ]) {
    assert.deepEqual(readFileSync(join(dist, asset)), readFileSync(source));
  }
  for (const path of ['/boji/i/', '/boji/c/', '/boji/authorize', '/boji/consent', '/phone/'])
    assert.ok(read('robots.txt').includes('Disallow: ' + path));
  for (const route of routes)
    assert.ok(read('sitemap.xml').includes('<loc>' + origin + route + '</loc>'));
  for (const entry of ['/skill.md', '/boji/about.txt', 'get_agent_contract'])
    assert.ok(read('llms.txt').includes(entry));
  assert.match(read('assets/og-card.svg'), /<svg[^>]+viewBox="0 0 1200 630"/);
  const count = JSON.parse(readFileSync('shared/exercises.json', 'utf8')).length;
  for (const route of ['/', '/zh/'])
    assert.ok(read(route + 'index.html').includes('data-count="' + count + '"'));
});

test('published tool catalog matches the live external-agent tools/list contract', async () => {
  const { mkdtempSync, rmSync } = await import('node:fs');
  const { tmpdir } = await import('node:os');
  const { createApp } = await import('../service/app.js');
  const { Store } = await import('../service/store.js');
  const { connectMCP } = await import('./mcp-client.js');
  const root = mkdtempSync(join(tmpdir(), 'boji-website-contract-'));
  const store = new Store(root);
  const app = createApp(store, { hooks: false });
  try {
    const actor = store.createClient('Catalog fixture', 'agent');
    const client = await connectMCP(app, { authorization: 'Bearer ' + actor.token });
    try {
      const { tools } = await client.listTools();
      const catalog = JSON.parse(readFileSync('website/src/data/mcp-contract.json', 'utf8'));
      const actual = tools.map((t) => ({
        name: t.name,
        mode: t.annotations?.readOnlyHint ? 'read' : 'write',
        required: t.inputSchema.required ?? [],
        optional: Object.keys(t.inputSchema.properties ?? {}).filter(
          (k) => !t.inputSchema.required?.includes(k),
        ),
        zh: t.description,
      }));
      assert.deepEqual(catalog, actual);
      for (const tool of actual)
        assert.ok(read('/docs/index.html').includes('data-tool="' + tool.name + '"'));
    } finally {
      await client.close();
    }
  } finally {
    await app.close();
    rmSync(root, { recursive: true, force: true });
  }
});

test('website palette matches the fourteen approved BojiStyle tokens and font files are local', async () => {
  const { readdirSync } = await import('node:fs');
  const swift = readFileSync('ios/Boji/Components.swift', 'utf8');
  const tokens = readFileSync('website/src/styles/tokens.css', 'utf8');
  const approved = [
    'paper',
    'card',
    'sunk',
    'line',
    'ink',
    'graphite',
    'iron',
    'plate',
    'iron-line',
    'chalk',
    'ash',
    'signal',
    'warn',
    'muscle',
  ];
  const colors = new Set<string>();
  for (const token of approved) {
    const swiftName = token === 'iron-line' ? 'ironLine' : token;
    const hex = swift.match(
      new RegExp('static let ' + swiftName + ' = Color\\(hex: 0x([0-9A-F]{6})\\)'),
    )?.[1];
    assert.ok(hex, swiftName);
    assert.match(tokens, new RegExp('--' + token + ':\\s*#' + hex + '\\b', 'i'));
    colors.add(hex);
  }
  const files = readdirSync('website/src', { recursive: true, encoding: 'utf8' })
    .filter((f) => /\.(css|astro|ts)$/.test(f))
    .map((f) => join('website/src', f));
  for (const file of [...files, 'website/scripts/og-card.svg']) {
    const source = readFileSync(file, 'utf8');
    for (const [, hex] of source.matchAll(/#([0-9a-f]{3,8})\b/gi))
      assert.ok(colors.has(hex.toUpperCase()), file + ' ' + hex);
    assert.doesNotMatch(source, /drop-shadow\(|fonts\.googleapis/i);
  }
  const assets = readdirSync(join(dist, 'assets'));
  for (const family of ['plus-jakarta-sans', 'inter', 'jetbrains-mono'])
    assert.ok(
      assets.some((f) => f.startsWith(family + '-latin-wght-normal') && f.endsWith('.woff2')),
      family,
    );
  for (const sheet of assets.filter((f) => f.endsWith('.css'))) {
    const css = read('assets/' + sheet);
    for (const [, url] of css.matchAll(/url\(["']?([^'")]+)["']?\)/g)) {
      const target = new URL(url, origin + '/assets/' + sheet);
      assert.equal(target.origin, origin, url);
      assert.ok(existsSync(join(dist, target.pathname)), url);
    }
  }
});
