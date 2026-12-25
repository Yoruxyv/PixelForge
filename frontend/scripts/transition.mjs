// Run against the dedicated Service, never a port-forward tied to one frontend Pod.
import { chromium, expect } from '@playwright/test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { writeFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';
import { promisify } from 'node:util';

const phase = process.argv[2];
const base = 'http://127.0.0.1:18081';
const { PREVIOUS, FRONTEND, ASSET_REVISION, CHROMIUM_PATH } = process.env;
const old = PREVIOUS?.split(':').at(-1);
const context = process.env.PF_CONTEXT || 'kind-pf-ci';
assert.ok(['kind-pf-ci', 'pixelforge-uas'].includes(context));
async function kube(...args) {
  const result = await promisify(execFile)('kubectl',
    ['--context', context, '-n', 'pixelforge', ...args], { timeout: 190000 });
  return result.stdout;
}

const browser = await chromium.launch({ executablePath: CHROMIUM_PATH });
const errors = [];
const sessions = [];
const samples = [];
const start = Date.now();

async function home(label, expected) {
  const page = await browser.newPage();
  const record = { label, time: new Date().toISOString(), assets: [] };
  sessions.push(record);
  page.on('pageerror', err => errors.push(err.message));
  page.on('console', msg => {
    if (msg.type() === 'error') errors.push(msg.text());
  });
  page.on('requestfailed', req => errors.push([req.url(), req.failure()?.errorText]));
  page.on('response', response => {
    if (response.status() >= 400) errors.push([response.url(), response.status()]);
  });
  page.on('requestfinished', req => {
    const path = new URL(req.url()).pathname;
    const kind = req.resourceType();
    if (path.startsWith('/assets/')) record.assets.push(path);
    if (['document', 'script', 'stylesheet'].includes(kind)) {
      samples.push({ kind, ms: req.timing().responseEnd });
    }
  });
  await page.goto(base, { waitUntil: 'load' });
  await expect(page.getByRole('link', { name: 'Enter the image editor' })).toBeVisible();
  const src = await page.locator('script[type=module][src]').first().getAttribute('src');
  record.revision = src.split('/')[2];
  if (expected) assert.equal(record.revision, expected);
  assert.ok(record.assets.some(path => path.endsWith('.css')));
  assert.ok(!record.assets.some(path => path.includes('/ImageEditor-')), 'editor must still be lazy');
  record.homeReady = new Date().toISOString();
  return { page, record };
}

async function edit({ page, record }) {
  const started = Date.now();
  record.editorOpened = new Date(started).toISOString();
  await page.getByRole('link', { name: 'Enter the image editor' }).click();
  await page.locator('input[type=file]').setInputFiles('frontend/e2e/fixtures/color-grid.jpg');
  const preview = page.getByAltText('Edited preview');
  await expect(preview).toBeVisible();
  const before = await preview.getAttribute('src');
  await page.getByLabel('Brightness').fill('35');
  await expect.poll(() => preview.getAttribute('src')).not.toBe(before);
  const [file] = await Promise.all([
    page.waitForEvent('download'),
    page.getByRole('button', { name: 'Export Image', exact: true }).click(),
  ]);
  assert.match(file.suggestedFilename(), /edited.*\.jpg$/i);
  assert.equal(await file.failure(), null);
  assert.ok(record.assets.some(path => path.includes('/ImageEditor-') && path.endsWith('.js')));
  assert.ok(record.assets.every(path => path.startsWith('/assets/' + record.revision + '/')));
  record.exported = true;
  record.completed = new Date().toISOString();
  samples.push({ kind: 'edit-export', ms: Date.now() - started });
  await page.close();
}

async function transition() {
  const undo = phase === 'undo';
  const [from, to] = undo ? [ASSET_REVISION, old] : [old, ASSET_REVISION];
  assert.ok(from && to && from !== to);
  const existing = await home('existing-during', from);
  const delayed = await home('existing-after', from);
  if (undo) await kube('rollout', 'undo', 'deployment/frontend');
  else await kube('set', 'image', 'deployment/frontend', 'frontend=' + FRONTEND);
  await expect.poll(async () => {
    const { items } = JSON.parse(await kube('get', 'pods', '-l', 'app=frontend', '-o', 'json'));
    const ready = items.filter(p => !p.metadata.deletionTimestamp &&
      p.status.conditions?.some(c => c.type === 'Ready' && c.status === 'True'));
    return new Set(ready.map(p => p.spec.containers.find(c => c.name === 'frontend').image));
  }, { timeout: 120000, intervals: [500] }).toEqual(new Set([PREVIOUS, FRONTEND]));
  console.log(phase, 'both images Ready', new Date().toISOString());
  const fresh = await home('fresh-during');
  assert.ok([from, to].includes(fresh.record.revision));
  await Promise.all([edit(existing), edit(fresh)]);
  await kube('rollout', 'status', 'deployment/frontend', '--timeout=180s');
  await edit(delayed);
  await edit(await home('fresh-after', to));
}

try {
  if (phase === 'traffic') {
    for (let i = 0; i < 12; i++) {
      await sleep(Math.max(0, start + i * 10000 - Date.now()));
      await edit(await home('load-' + i, ASSET_REVISION));
    }
  } else if (phase === 'smoke') {
    await edit(await home(phase, ASSET_REVISION));
  } else {
    assert.ok(['forward', 'undo', 'restore'].includes(phase));
    await transition();
  }
  assert.deepEqual(errors, []);
} finally {
  await browser.close();
  const seconds = (Date.now() - start) / 1000;
  const stats = {};
  for (const kind of new Set(samples.map(row => row.kind))) {
    const ms = samples.filter(row => row.kind === kind).map(row => row.ms).sort((a,b) => a-b);
    stats[kind] = { count: ms.length, perSecond: ms.length / seconds,
      p50: ms[Math.ceil(ms.length * .5)-1], p95: ms[Math.ceil(ms.length * .95)-1] };
  }
  console.log(phase, stats, errors);
  writeFileSync('evidence/' + phase + '.json', JSON.stringify({ seconds, stats, errors, sessions }, null, 2));
}
