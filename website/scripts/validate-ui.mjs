import { chromium, expect } from '@playwright/test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { readFile, mkdir } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import { join, extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = fileURLToPath(new URL('../dist/', import.meta.url));
const output = process.env.BOJI_SITE_VALIDATION_DIR || fileURLToPath(new URL('../../validation/website-redesign/', import.meta.url));
const mime = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css',
  '.js': 'text/javascript',
  '.woff2': 'font/woff2',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.mp4': 'video/mp4',
  '.svg': 'image/svg+xml',
  '.md': 'text/markdown; charset=utf-8',
};
const server = createServer(async (req, res) => {
  try {
    const path = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
    const file = resolve(dist, '.' + path + (path.endsWith('/') ? 'index.html' : ''));
    if (!file.startsWith(resolve(dist) + sep)) throw Error('Invalid path');
    const bytes = await readFile(file);
    res.setHeader('Content-Type', mime[extname(file)] ?? 'text/plain');
    // Exercise the same seek behavior as a static server with byte ranges.
    if (file.endsWith('.mp4')) {
      res.setHeader('Accept-Ranges', 'bytes');
      const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '');
      if (range) {
        const start = Number(range[1]);
        const end = range[2] ? Math.min(Number(range[2]), bytes.length - 1) : bytes.length - 1;
        if (start > end) {
          res.writeHead(416, { 'Content-Range': 'bytes */' + bytes.length }).end();
          return;
        }
        res.writeHead(206, {
          'Content-Length': end - start + 1,
          'Content-Range': 'bytes ' + start + '-' + end + '/' + bytes.length,
        }).end(bytes.subarray(start, end + 1));
        return;
      }
    }
    res.setHeader('Content-Length', bytes.length);
    res.end(bytes);
  } catch {
    res.writeHead(404).end();
  }
});
await mkdir(output, { recursive: true });
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = 'http://127.0.0.1:' + server.address().port;
const viewports = [
  [320, 568],
  [1440, 900],
  [1024, 768],
  [390, 844],
];
const routes = ['', 'zh/'].flatMap((lang) =>
  ['', 'start/', 'story/', 'docs/', 'skills/', 'security/', 'privacy/'].map((page) => '/' + lang + page),
);
const problems = [];
let browser,
  visited = 0;

async function checkFilm(page, lang, reduced, width) {
  const player = page.locator('[data-film]');
  await expect(player.locator('img')).toHaveJSProperty('naturalWidth', 960);
  await expect(player.locator('img')).toHaveAttribute('src', new RegExp('/workout-help-' + lang + '[.].*webp$'));
  await expect(player.locator('video')).toHaveAttribute('data-src', new RegExp('/workout-help-' + lang + '[.].*mp4$'));
  const launch = page.locator('.launch');
  await expect(launch.locator('h1')).toBeInViewport();
  await expect(launch.locator('a[href="https://testflight.apple.com/join/88MrNG31"]')).toBeInViewport();
  await expect(launch.locator('img')).toHaveJSProperty('naturalWidth',960);
  await expect(launch.locator('a[href="#next-set"]')).toHaveCount(1);
  await expect(launch.locator('[data-play-film]')).toHaveCount(2);
  assert.ok(await page.locator('#playground').evaluate(el => el.getBoundingClientRect().top >= innerHeight * 0.8));
  if (reduced || width < 960) {
    await expect(player.locator('video[src]')).toHaveCount(0);
    assert.equal(await page.evaluate(() => performance.getEntriesByType('resource').some(e => e.name.endsWith('.mp4'))), false);
  }
  const full = player.locator('video');
  const url = page.url();
  await expect(page.locator('.navtools .langs')).toBeVisible();
  await expect(player.locator('.audio')).toBeVisible();
  await expect(full).toHaveJSProperty('playsInline',true);
  await launch.locator('.log').click();
  await expect.poll(() => full.evaluate(el => el.currentTime)).toBeGreaterThanOrEqual(13.34);
  await expect(full).toBeInViewport();
  await launch.locator('.play-film').click();
  await expect.poll(() => full.evaluate(el => el.currentTime)).toBeLessThan(3);
  await expect(page.locator('dialog[open]')).toHaveCount(0);
  await expect(full).toHaveJSProperty('muted', false);
  await expect(full).toHaveJSProperty('paused', false);
  await expect.poll(() => full.evaluate(el => el.currentTime)).toBeGreaterThan(0);
  await expect(full).toHaveJSProperty('duration', 27);
  await expect(full).toBeInViewport();
  await player.locator('.audio').click();
  await expect(full).toHaveJSProperty('muted', true);
  await player.locator('.audio').click();
  await expect(full).toHaveJSProperty('muted', false);
  await player.locator('.toggle').click();
  await expect(full).toHaveJSProperty('paused',true);
  const chapters = page.locator('#film [data-start]');
  await expect(chapters).toHaveCount(5);
  await chapters.nth(2).click();
  await expect.poll(() => full.evaluate(el => el.currentTime)).toBeGreaterThan(10.42);
  await chapters.nth(4).click();
  await expect.poll(() => full.evaluate(el => el.currentTime)).toBeGreaterThan(19.59);
  await expect.poll(() => full.evaluate(el => el.currentTime)).toBeLessThan(24.59);
  assert.equal(page.url(),url);
  await player.locator('.watch').click();
  await expect(full).toHaveJSProperty('paused',true);
  const sample = page.locator('[data-training-demo]');
  await page.locator('.film-link').click();
  await expect(sample).toBeInViewport();
  await expect(sample.locator('[data-value]')).toHaveText('4');
  const loads = sample.locator('[data-load]');
  const next = sample.locator('[data-next]');
  const zh = lang === 'zh';
  await next.click();
  await expect(loads).toHaveText(zh?['2 组','0 / 2 组','0 / 2 组','今天取消']:['2 sets','0 / 2 sets','0 / 2 sets','Skipped today']);
  for(let i=0;i<4;i++)await next.click();
  await expect(sample.locator('li.done')).toHaveCount(3);
  await expect(sample.locator('[data-value]')).toHaveText('6');
  await expect(sample.locator('[data-after]')).toBeVisible();
  await expect(sample.locator('[data-after] a[href="https://testflight.apple.com/join/88MrNG31"]')).toBeVisible();
  await page.locator('.sublinks a[href="#waitlist"]').click();
  await expect(page.locator('#join-email')).toBeFocused();
  await page.keyboard.press('Escape');
  await next.click();
  await expect(sample.locator('[data-after]')).toBeHidden();
  await sample.locator('[data-keep]').click();
  await expect(sample.locator('[data-value]')).toHaveText('8');
  for(let i=0;i<8;i++)await next.click();
  await expect(sample.locator('li.done')).toHaveCount(4);
  await expect(sample.locator('[data-value]')).toHaveText('10');
  await next.click();
}

async function checkHome(page, reduced, width) {
  const demo = page.locator('[data-demo]');
  await demo.locator('[data-mode="1"]').click();
  await expect(demo.locator('[data-status]')).toContainText('409');
  if (reduced) await demo.locator('[data-action]').click();
  await expect(demo.locator('[data-status]')).toContainText('v16', { timeout: 4000 });
  await demo.locator('[data-mode="2"]').click();
  await expect(demo.locator('.trace')).toContainText('get_changes_since');
  await expect(demo.locator('[data-status]')).toContainText('412');
  await demo.locator('[data-mode="0"]').click();
  await expect(demo.locator('[data-sets]')).toHaveText('3×10');
  await demo.locator('[data-action]').click();
  await expect(demo.locator('[data-sets]')).toHaveText('4×10');
  await expect(demo.locator('[data-version]')).toContainText('v16');
  await demo.locator('[data-action]').click();
  await expect(demo.locator('[data-sets]')).toHaveText('3×10');
  await expect(page.locator('.story')).toHaveClass(reduced || width < 960 ? /^(?!.*pinned)/ : /pinned/);
  if (reduced || width < 960) {
    await expect(page.locator('.screen:visible')).toHaveCount(4);
    await page.locator('input[value=meal]').check();
    await expect(page.locator('[data-scope]')).toContainText('meal');
    await page.locator('[data-audit]').click();
    await expect(page.locator('[data-audit-set]').first()).toHaveText('3×10 → 4×10');
  }
  if (!reduced && width >= 960) {
    const story = page.locator('.story');
    for (let i = 0; i < 4; i++) {
      await story.evaluate((el, step) => {
        const deck = el.querySelector('.frame');
        const start = el.getBoundingClientRect().top + scrollY - innerHeight / 4;
        window.scrollTo(0, start + ((el.offsetHeight - deck.offsetHeight) * (step + 0.4)) / 4);
      }, i);
      const screen = page.locator('.screen').nth(i);
      await expect(screen).toBeInViewport({ ratio: 0.9 });
      if (i === 2) {
        await expect(screen).toHaveCSS('opacity', '1');
        await expect(screen.locator('path').first()).toHaveCSS('stroke-dashoffset', '0px');
        await page.screenshot({ path: join(output, 'locking-' + width + '.png') });
      }
    }
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await expect(page.locator('.screen:visible')).toHaveCount(4);
    await expect(page.locator('.pin-spacer,html.lenis')).toHaveCount(0);
    await page.emulateMedia({ reducedMotion: 'no-preference' });
    await expect(story).toHaveClass(/pinned/);
  }
  const dial = page.locator('.gauge[role="slider"]');
  await dial.scrollIntoViewIfNeeded();
  const point = await dial.locator('svg').evaluate((svg) => {
    const angle = Math.PI * 0.9;
    const p = new DOMPoint(120 - 100 * Math.cos(angle), 120 - 100 * Math.sin(angle)).matrixTransform(
      svg.getScreenCTM(),
    );
    return { x: p.x, y: p.y };
  });
  if (width < 960) {
    await page.touchscreen.tap(point.x, point.y);
  } else {
    const center = await dial.boundingBox();
    await page.mouse.move(center.x + center.width / 2, center.y + 12);
    await page.mouse.down();
    await page.mouse.move(point.x, point.y, {steps:8});
    await page.mouse.up();
  }
  await expect(dial).toHaveAttribute('aria-valuenow', '9');
  await expect(page.locator('.feel strong')).toHaveText('Redline');
  assert.equal(
    await page.locator('.feel').evaluate((el) => getComputedStyle(el).color),
    'rgb(226, 128, 58)',
  );
  await dial.press('ArrowLeft');
  await expect(dial).toHaveAttribute('aria-valuenow', '8');
  await page.locator('[data-rpe-preset="10"]').click();
  await expect(dial).toHaveAttribute('aria-valuenow', '10');
  await page.locator('[data-rpe-preset="7"]').click();
  await expect(dial).toHaveAttribute('aria-valuenow', '7');
  await page.locator('[data-log-pr]').click();
  await expect(page.locator('[data-tonnage]')).toHaveText('4,645');
  await page.locator('[data-log-pr]').click();
  await expect(page.locator('[data-tonnage]')).toHaveText('4,120');
  await page.locator('[data-plate-step="2.5"]').click();
  await expect(page.locator('[data-pr-chip]')).toContainText('1RM');
  await page.locator('[data-rec-btn="2"]').click();
  await expect(page.locator('[data-rec-pct]')).toHaveText('75%');
  await page.locator('[data-rec-btn="0"]').click();
  const islandBtns = page.locator('[data-island]');
  await islandBtns.nth(2).click();
  await expect(page.locator('.island-card')).toHaveAttribute('data-island-tone', 'warn');
  await islandBtns.nth(0).click();
  await expect(page.locator('.island-card')).toHaveAttribute('data-island-tone', 'signal');
  await page
    .locator('#instruments')
    .screenshot({ path: join(output, 'bento-' + width + '.png'), animations: 'disabled' });
  if (!reduced && width === 1440) {
    await page
      .locator('.rack-two')
      .screenshot({ path: join(output, 'bento-row2-1440.png'), animations: 'disabled' });
    await page
      .locator('.studio-row')
      .screenshot({ path: join(output, 'bento-row3-1440.png'), animations: 'disabled' });
    await page
      .locator('.companion-sec')
      .screenshot({ path: join(output, 'companion-1440.png'), animations: 'disabled' });
  }
  await page.locator('.tabs button').nth(4).click();
  await expect(page.locator('#platform-4:visible')).toContainText('getboji.com/demo/mcp');
  await page.locator('.tabs button').nth(1).click();
  await expect(page.locator('#platform-1:visible')).toContainText('connection:check --provider=claude');
  if (!reduced && width === 1440) {
    await page.locator('.tabs button').nth(2).click();
    await page
      .locator('.console')
      .screenshot({ path: join(output, 'console-1440.png'), animations: 'disabled' });
    await page
      .locator('.cta')
      .screenshot({ path: join(output, 'cta-1440.png'), animations: 'disabled' });
  }
  await page.locator('.faq button').first().click();
  await expect(page.locator('#answer-0')).not.toHaveAttribute('inert', '');
  if (width < 860) {
    const menu = page.locator('.menu');
    await menu.click();
    await expect(page.locator('#drawer')).not.toHaveAttribute('inert', '');
    await menu.press('Escape');
    await expect(menu).toHaveAttribute('aria-expanded', 'false');
  }
}

try {
  const chrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  browser = await chromium.launch({
    executablePath:
      process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH || (existsSync(chrome) ? chrome : undefined),
    headless: true,
  });
  for (const [width, height] of viewports)
    for (const reduced of [false, true]) {
      const context = await browser.newContext({
        viewport: { width, height },
          hasTouch: width < 960,
        reducedMotion: reduced ? 'reduce' : 'no-preference',
        permissions: ['clipboard-read', 'clipboard-write'],
      });
      try {
        const page = await context.newPage();
        page.setDefaultTimeout(20000);
        const log = (m) => problems.push(width + ' ' + page.url() + ' ' + m);
        page.on('console', (m) => {
          if (m.type() === 'error') log(m.text());
        });
        page.on('pageerror', (e) => log(e.message));
        page.on('response', (r) => {
          if (r.status() >= 400) log(r.status() + ' ' + r.url());
        });
        page.on('requestfailed', (r) => {
          if (!r.failure()?.errorText.includes('ERR_ABORTED'))
            log(r.failure()?.errorText + ' ' + r.url());
        });
        await context.route('**/*', (route) => {
          if (new URL(route.request().url()).origin !== origin) {
            log('external ' + route.request().url());
            return route.abort();
          }
          return route.continue();
        });
        for (const path of routes) {
          await page.goto(origin + path, { waitUntil: 'networkidle' });
          await page.evaluate(() => document.fonts.ready);
          assert.equal(
            await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
            true,
            'overflow ' + width + ' ' + path,
          );
          if (reduced) {
            assert.ok(
              await page
                .locator('h1, h1 span')
                .evaluateAll((els) => els.every((el) => getComputedStyle(el).opacity === '1')),
            );
            assert.equal(await page.locator('.pin-spacer,html.lenis').count(), 0);
          }
          if (!reduced && (path === '/' || width === 1440 || width === 390)) {
            if (path === '/' || path === '/zh/') {
              await expect(page.locator('h1#promise')).toHaveCSS('opacity', '1');
              const stat = page.locator('.stats [data-count]').first();
              await expect(stat).toHaveText(await stat.getAttribute('data-count'));
            }
            await page.screenshot({
              path: join(
                output,
                (path === '/' ? 'home' : path.split('/').filter(Boolean).join('-')) +
                  '-' +
                  width +
                  '.png',
              ),
            });
          }
          if (path === '/' || path === '/zh/') await checkFilm(page, path === '/' ? 'en' : 'zh', reduced, width);
          if (path === '/') await checkHome(page, reduced, width);
          if (path === '/start/' || path === '/zh/start/') {
            await page.locator('#sampleRow').click();
            await expect(page.locator('#sampleQuestion')).toBeVisible();
            await page.locator('[data-mode-key=demo]').click();
            await page.locator('[data-path=codex]').click();
            await expect(page.locator('#demoCLI')).toBeVisible();
            await page.locator('[data-mode-key=personal]').click();
            await expect(page.locator('#demoCLI')).toBeHidden();
            await expect(page.locator('#readText')).toBeVisible();
            await page.locator('[data-issue=waiting]').click();
            await expect(page.locator('#answer')).not.toBeEmpty();
          }
          if (path === '/docs/') {
            if (!reduced && width === 1440) {
              await page
                .locator('#agents')
                .screenshot({ path: join(output, 'docs-agents-1440.png'), animations: 'disabled' });
            }
            await page.locator('[data-filter="write"]').click();
            const writes = page.locator('[data-tool]:visible');
            assert.ok((await writes.count()) > 0);
            assert.ok(await writes.evaluateAll((rows) => rows.every((r) => r.dataset.kind === 'write')));
            await page.getByRole('searchbox').fill('update_training_set');
            await expect(writes).toHaveCount(1);
            await writes.locator('summary').click();
            await expect(writes).toContainText('expectedVersion');
            if (width < 860) await page.locator('.menu').click();
            await page
              .locator(width < 860 ? '#drawer a[href="/zh/docs/"]' : '.langs a[href="/zh/docs/"]')
              .click();
            await expect(page).toHaveURL(origin + '/zh/docs/');
          }
          if (path === '/skills/') {
            await page.locator('[data-copy]').click();
            assert.equal(
              await page.evaluate(() => navigator.clipboard.readText()),
              await readFile(join(dist, 'skill.md'), 'utf8'),
            );
          }
          if (path === '/security/') {
            await page.locator('[data-layer="3"]').click();
            await expect(page.locator('.nodes .lit')).toHaveText('Version lock');
          }
          visited++;
          assert.deepEqual(problems, []);
        }
        console.log(
          'PASS ' + width + '×' + height + ' ' + (reduced ? 'reduce' : 'normal') + ' · ' + routes.length + ' routes',
        );
      } finally {
        await context.close();
      }
    }
  console.log(
    'PASS ' +
      visited +
      ' route/viewport/motion checks · 0 browser errors, HTTP failures, third-party requests or overflows',
  );
} finally {
  try {
    if (browser) await browser.close();
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
    assert.ok(!browser?.isConnected() && !server.listening);
    console.log('Closed test browser and local static server.');
  }
}
