// One request per sample. Write raw observations before evaluating the gates.
import { appendFileSync, existsSync, writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { setTimeout as sleep } from 'node:timers/promises';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';

const context = process.env.PF_CONTEXT || 'kind-pf-ci';
assert.ok(['kind-pf-ci', 'pixelforge-uas'].includes(context));
const kube = async (...args) => (await promisify(execFile)('kubectl',
  ['--context', context, '-n', 'pixelforge', ...args], { timeout: 100000 })).stdout;
const frontend = 'http://127.0.0.1:18081';
const direct = 'http://127.0.0.1:18082';
const targets = {
  home: [frontend + '/', 200, 400],
  api: [frontend + '/api/', 200, 500],
  usage: [frontend + '/api/usage', 200, 2500],
  live: [direct + '/', 200, 800],
  ready: [direct + '/readyz', 204, 650],
  quota: [direct + '/usage', 200, 1500],
};
const rows = [];
let phase = 'before';
let done = false;
const errors = [];
const start = Date.now();
async function sample(key) {
  const [url, , delay] = targets[key];
  while (!done) {
    const row = { key, phase, at: Date.now(), status: 0 };
    try {
      const r = await fetch(url, { signal: AbortSignal.timeout(6000), headers: { connection: 'close' } });
      row.status = r.status;
      const body = await r.text();
      if (r.ok) {
        if (['usage', 'quota'].includes(key)) row.remaining = JSON.parse(body).uses_remaining;
        if (['api', 'live'].includes(key)) row.online = JSON.parse(body).status === 'online';
      }
    } catch (err) {
      row.error = err.name;
    }
    row.ms = Date.now() - row.at;
    rows.push(row);
    appendFileSync('evidence/probes.jsonl', JSON.stringify(row) + '\n');
    await sleep(delay);
  }
}

function valid(row) {
  if (row.error || row.status !== targets[row.key][1] || row.online === false) return false;
  if (row.key === 'quota') return row.remaining === 2;
  if (row.key === 'usage') return row.remaining === 3;
  return true;
}

function recent(since) {
  return Object.keys(targets).every(key => {
    const last = rows.findLast(row => row.key === key);
    return last && last.at >= since && valid(last);
  });
}

function report(name, data) {
  const summary = {};
  for (const [key, [, expected]] of Object.entries(targets)) {
    const series = data.filter(row => row.key === key).sort((a,b) => a.at-b.at);
    if (!series.length) continue;
    const statuses = {};
    for (const row of series) statuses[row.status] = (statuses[row.status] || 0) + 1;
    const ms = series.map(r => r.ms).sort((a,b) => a-b);
    const failed = series.filter(row => !valid(row));
    const recovered = failed.length && series.find(row => row.at > failed.at(-1).at && valid(row));
    summary[key] = { expected, statuses, count: ms.length, errors: failed.length,
      errorRate: failed.length / ms.length, perSecond: ms.length * 1000 / Math.max(1, series.at(-1).at + series.at(-1).ms - series[0].at),
      p50: ms[Math.ceil(ms.length * .5)-1], p95: ms[Math.ceil(ms.length * .95)-1],
      firstFailureToSuccessMs: recovered ? recovered.at + recovered.ms - failed[0].at : null };
  }
  writeFileSync('evidence/' + name + '.json', JSON.stringify(summary, null, 2));
  console.log(name, JSON.stringify(summary));
}

const backend = async () => {
  const { items } = JSON.parse(await kube('get', 'pods', '-l', 'app=backend', '-o', 'json'));
  assert.equal(items.length, 1);
  return [items[0].metadata.uid, items[0].status.containerStatuses[0].restartCount];
};
// Observe when the Service stops routing to the still-running API process.
async function endpoints() {
  while (phase === 'replacement') {
    const at = Date.now();
    const { items } = JSON.parse(await kube('get', 'endpointslice',
      '-l', 'kubernetes.io/service-name=backend', '-o', 'json'));
    const ready = items.flatMap(item => item.endpoints ?? []).filter(e => e.conditions.ready).length;
    appendFileSync('evidence/endpoints.jsonl', JSON.stringify({ at, ready }) + '\n');
    await sleep(500);
  }
}
const identity = await backend();
const monitors = Object.keys(targets).map(sample);
try {
  await sleep(3000);
  assert.ok(recent(start), 'check initial live, readiness and seeded usage responses');
  phase = 'replacement';
  const deleted = Date.now();
  monitors.push(endpoints().catch(err => { errors.push(err.message); }));
  await kube('delete', 'pod', 'db-0', '--timeout=90s');
  await kube('rollout', 'status', 'statefulset/db', '--timeout=90s');
  const ready = Date.now();
  while (!recent(ready) && Date.now() - ready < 45000) await sleep(250);
  assert.ok(recent(ready), 'database recovery within 45s of StatefulSet readiness');
  phase = 'stable';
  console.log('Deletion to all probes healthy (ms)', Date.now() - deleted);
  assert.deepEqual(await backend(), identity);
  writeFileSync('evidence/recovered.txt', JSON.stringify({ identity, deleted, ready, observed: Date.now() }));
  while (!existsSync('evidence/stop') && Date.now()-start < 1800000) {
    phase = existsSync('evidence/loading') ? 'load' : 'stable';
    await sleep(200);
  }
  assert.ok(existsSync('evidence/stop'), 'monitor deadline');
  assert.deepEqual(await backend(), identity);
} finally {
  phase = 'finished';
  done = true;
  await Promise.all(monitors);
  report('availability', rows);
  report('replacement', rows.filter(r => r.phase === 'replacement'));
  report('api-load', rows.filter(r => r.phase === 'load'));
  writeFileSync('evidence/http.log', rows.filter(r => r.key === 'home')
    .map(r => new Date(r.at).toISOString() + ' ' + r.status + '\n').join(''));
}
const unexpected = rows.filter(r => !valid(r) && !(r.phase === 'replacement' &&
  (['usage','api'].includes(r.key) ? [502,503].includes(r.status) :
    ['quota','ready'].includes(r.key) && r.status === 503)));
assert.deepEqual(errors, []);
assert.deepEqual(unexpected, []);
assert.ok(rows.filter(r => r.key === 'home').length >= 100);
assert.ok(rows.some(r => r.key === 'usage' && r.phase === 'load'));
