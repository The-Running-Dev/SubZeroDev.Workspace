// Regression tests for the S3 qualification checks: node --test design/evidence/p1-arc-baseline/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { logPosition, logWindowProblem, logEvents, unloadConfirmed, qualify } from './checks.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'p1-checks-'));

// --- S3.1: missing or rotated logs are unknown, never zero ---

test('a missing log reports device loss as unknown', () => {
  const f = path.join(tmp(), 'absent.log');
  const e = logEvents(f, logPosition(f), logPosition(f));
  assert.equal(e.deviceLost, null);
  assert.equal(e.logProblem, 'missing');
});

test('a log replaced during the window reports device loss as unknown', () => {
  const f = path.join(tmp(), 'server.log');
  fs.writeFileSync(f, 'old line\n'.repeat(10));
  const from = logPosition(f);
  fs.renameSync(f, f + '.1');
  fs.writeFileSync(f, 'old line\n'.repeat(20) + 'device lost\n');
  const e = logEvents(f, from, logPosition(f));
  assert.equal(e.deviceLost, null);
  assert.equal(e.logProblem, 'rotated');
});

test('a log truncated during the window reports device loss as unknown', () => {
  const f = path.join(tmp(), 'server.log');
  fs.writeFileSync(f, 'line\n'.repeat(50));
  const from = logPosition(f);
  fs.truncateSync(f, 0); fs.appendFileSync(f, 'x\n');
  assert.equal(logWindowProblem(from, logPosition(f)), 'rotated');
});

test('a readable window counts device-lost lines', () => {
  const f = path.join(tmp(), 'server.log');
  fs.writeFileSync(f, 'start\n');
  const from = logPosition(f);
  fs.appendFileSync(f, 'ggml_vulkan: device lost\nvk::Result::eErrorDeviceLost\n');
  assert.deepEqual(logEvents(f, from, logPosition(f)), { deviceLost: 2, runnerExit: 0 });
  const quiet = logPosition(f);
  assert.deepEqual(logEvents(f, quiet, logPosition(f)), { deviceLost: 0, runnerExit: 0 });
});

// --- S3.2: the cold phase needs a confirmed unload ---

test('only a successful empty /api/ps confirms an unload', () => {
  assert.equal(unloadConfirmed({ status: 200, body: { models: [] } }), true);
  assert.equal(unloadConfirmed({ status: 500, body: { error: 'boom' } }), false);
  assert.equal(unloadConfirmed({ status: null, body: null, err: new Error('ECONNREFUSED') }), false);
  assert.equal(unloadConfirmed({ status: 200, body: {} }), false);
  assert.equal(unloadConfirmed({ status: 200, body: { models: [{ name: 'm' }] } }), false);
});

// --- qualify() over records ---

const base = () => [
  ...['cold', 'warm', 'consecutive', 'sustained'].map(phase => ({ kind: 'request', ctx: 8192, phase, outcome: 'success', deviceLost: 0, ...(phase === 'cold' ? { unloadConfirmed: true } : {}) })),
  { kind: 'placement', ctx: 8192, phase: 'cold', fullyOnGpu: true },
];

test('a clean run qualifies', () => assert.deepEqual(qualify(base(), 'ollama', 8192), { qualifies: true, reasons: [] }));

test('unknown device loss blocks qualification', () => {
  const rows = base(); rows[3] = { ...rows[3], deviceLost: null, logProblem: 'rotated' };
  const q = qualify(rows, 'ollama', 8192);
  assert.equal(q.qualifies, false);
  assert.match(q.reasons.join(), /device loss unknown for 1 request\(s\): log rotated/);
});

test('an unconfirmed unload invalidates the cold phase', () => {
  for (const unload of [false, undefined]) {
    const rows = base(); rows[0] = { ...rows[0], unloadConfirmed: unload };
    const q = qualify(rows, 'ollama', 8192);
    assert.equal(q.qualifies, false);
    assert.match(q.reasons.join(), /cold phase invalid/);
  }
});

// --- End to end: bench.mjs against a fake loopback Ollama, then summarize.mjs ---

function fakeOllama({ psStatus = 200 } = {}) {
  let loaded = false;
  const server = http.createServer((req, res) => {
    let body = ''; req.on('data', c => body += c); req.on('end', () => {
      res.setHeader('content-type', 'application/json');
      if (req.url === '/api/version') return res.end('{"version":"fake"}');
      if (req.url === '/api/ps') {
        res.statusCode = psStatus;
        return res.end(psStatus === 200 ? JSON.stringify({ models: loaded ? [{ name: 'm', model: 'm', size: 10, size_vram: 10, context_length: 512 }] : [] }) : '{"error":"ps failed"}');
      }
      const j = JSON.parse(body || '{}');
      if (j.keep_alive === 0) { loaded = false; return res.end('{"done":true}'); }
      loaded = true;
      res.write('{"message":{"content":"x"},"done":false}\n');
      res.end('{"done":true,"done_reason":"stop","prompt_eval_count":10,"prompt_eval_duration":1000000,"eval_count":1,"eval_duration":1000000}\n');
    });
  });
  return new Promise(r => server.listen(0, '127.0.0.1', () => r(server)));
}
const run = (file, args) => new Promise((resolve, reject) =>
  execFile(process.execPath, [path.join(here, file), ...args], { timeout: 60_000 }, (e, out, err) => e ? reject(new Error(err || e.message)) : resolve(out)));

async function bench({ psStatus, logExists }) {
  const dir = tmp(), corpus = path.join(dir, 'corpus.md'), log = path.join(dir, 'server.log'), out = path.join(dir, 'r.jsonl');
  fs.writeFileSync(corpus, 'A constraint.\n');
  if (logExists) fs.writeFileSync(log, 'start\n');
  const server = await fakeOllama({ psStatus });
  try {
    await run('bench.mjs', ['--url', `http://127.0.0.1:${server.address().port}`, '--model', 'm', '--ctx', '512', '--out', out,
      '--log', log, '--corpus', corpus, '--consecutive', '2', '--minutes', '0.01', '--unload-wait', '2', '--fresh']);
  } finally { server.close(); }
  const rows = fs.readFileSync(out, 'utf8').trim().split('\n').map(l => JSON.parse(l));
  return { rows, summary: await run('summarize.mjs', [out]) };
}

test('end to end: a clean fake run qualifies', async () => {
  const { rows, summary } = await bench({ psStatus: 200, logExists: true });
  assert.equal(rows.find(r => r.kind === 'unload').ok, true);
  assert.match(summary, /\| ollama \| 512 \| yes \| – \|/);
});

test('end to end: a failing /api/ps invalidates the cold phase', async () => {
  const { rows, summary } = await bench({ psStatus: 500, logExists: true });
  assert.equal(rows.find(r => r.kind === 'unload').ok, false);
  assert.equal(rows.find(r => r.phase === 'cold').unloadConfirmed, false);
  assert.match(summary, /\| ollama \| 512 \| no \| [^\n]*cold phase invalid: unload not confirmed/);
});

test('end to end: a missing log is reported as unknown device loss', async () => {
  const { rows, summary } = await bench({ psStatus: 200, logExists: false });
  assert.ok(rows.filter(r => r.kind === 'request').every(r => r.deviceLost === null && r.logProblem === 'missing'));
  assert.match(summary, /\| cold \| 1 \| 1 \| none \| 0, unknown for 1 \|/);
  assert.match(summary, /\| ollama \| 512 \| no \| [^\n]*device loss unknown for \d+ request\(s\): log missing/);
});
