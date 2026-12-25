// Run from the repository root against the private kind port forwards.
import { chromium } from 'playwright';
import { readFileSync, writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const phase = process.argv[2];
const grafana = 'http://127.0.0.1:13000';
const prometheus = 'http://127.0.0.1:19090';
const browser = await chromium.launch();
const context = await browser.newContext({
  viewport: { width: 1600, height: 1200 },
  recordVideo: { dir: 'evidence', size: { width: 1440, height: 1080 } },
});
const api = context.request;
async function json(url, options) {
  const response = await api.get(url, options);
  assert.ok(response.ok(), `HTTP ${response.status()} from ${url}`);
  return response.json();
}

try {
  const login = await api.post(grafana + '/login', {
    data: { user: 'admin', password: process.env.GRAFANA_PASSWORD },
  });
  assert.ok(login.ok(), 'Grafana login');
  const { dashboard } = await json(grafana + '/api/dashboards/uid/pixelforge');
  assert.equal(dashboard.panels.length, 10);
  const targets = (await json(prometheus + '/api/v1/targets')).data.activeTargets;
  const health = targets.map(({ labels, health, lastError }) => ({
    job: labels.job, instance: labels.instance, health, lastError,
  }));
  writeFileSync(`evidence/targets-${phase}.json`, JSON.stringify(health, null, 2));
  for (const job of ['nginx', 'resources', 'state', 'api']) {
    const active = health.filter(t => t.job === job);
    assert.ok(active.length >= (job === 'nginx' ? 2 : 1) && active.every(t => t.health === 'up'), job);
  }
  const results = {};
  for (const panel of dashboard.panels) {
    const query = panel.targets[0].expr;
    const response = await json(grafana + '/api/datasources/proxy/uid/pixel/api/v1/query', {
      params: { query },
    });
    results[panel.id] = { query, result: response.data.result };
    writeFileSync(`evidence/queries-${phase}.json`, JSON.stringify(results, null, 2));
    const values = response.data.result.map(row => Number(row.value[1]));
    assert.ok(values.length && values.every(Number.isFinite), panel.title);
    if ([6, 9, 10].includes(panel.id)) {
      assert.ok(values.every(value => value === 1), panel.title + JSON.stringify(response.data.result));
    }
    if (panel.id === 6) assert.equal(values.length, health.filter(t => t.job === 'nginx').length);
    if (panel.id === 10) assert.equal(values.length, 4);
  }
  const rate = data => Number(data[4].result[0].value[1]);
  if (phase === 'load') {
    assert.ok(rate(results) > rate(JSON.parse(readFileSync('evidence/queries-baseline.json'))));
  }
  const page = await context.newPage();
  await page.goto('http://127.0.0.1:18081/', { waitUntil: 'domcontentloaded' });
  await page.getByRole('link', { name: 'Enter the image editor' }).waitFor();
  await page.waitForFunction(() => [...document.images].some(image =>
    image.currentSrc.includes('/demo/') && image.complete && image.naturalWidth > 0
  ));
  await page.evaluate(() => document.fonts.ready);
  assert.match(await page.title(), /PixelForge/i);
  await page.screenshot({ path: `evidence/app-${phase}.png` });
  await page.waitForTimeout(2000);
  // A full-page capture can resize Grafana's virtualized grid mid-render.
  await page.setViewportSize({ width: 1600, height: 1900 });
  await page.goto(grafana + '/d/pixelforge/pixelforge-operations?kiosk');
  await page.getByText('Working memory', { exact: true }).first().waitFor();
  await page.waitForFunction(count => [...document.querySelectorAll('canvas')].filter(c =>
    c.clientWidth > 100 && c.clientHeight > 50 && c.getBoundingClientRect().bottom <= innerHeight
  ).length >= count, dashboard.panels.length);
  await page.waitForTimeout(5000);
  const png = await page.screenshot({ path: `evidence/dashboard-${phase}.png` });
  // Check the captured pixels below the toolbar, not just the live DOM.
  const painted = await page.evaluate(async data => {
    const image = new Image();
    image.src = 'data:image/png;base64,' + data;
    await image.decode();
    const canvas = document.createElement('canvas');
    canvas.width = 400;
    canvas.height = 450;
    const ctx = canvas.getContext('2d');
    ctx.drawImage(image, 0, 80, 1600, 1800, 0, 0, 400, 450);
    return Array.from({ length: 10 }, (_, i) => {
      const pixels = ctx.getImageData(i % 2 * 200, Math.floor(i / 2) * 86, 200, 86);
      return new Set(new Uint32Array(pixels.data.buffer)).size;
    });
  }, png.toString('base64'));
  assert.ok(painted.every(colors => colors > 20), 'Blank dashboard region: ' + painted);
} finally {
  await context.close();
  await browser.close();
}
