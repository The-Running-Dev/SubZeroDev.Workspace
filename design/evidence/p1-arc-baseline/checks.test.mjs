// Regression tests for the S3 qualification checks: node --test design/evidence/p1-arc-baseline/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { logPosition, logWindowProblem, logEvents, unloadConfirmed, qualify, ollamaOptions, placementOf, sustainedContinues, repeatAborts, repeatCounter, OLLAMA_REPEAT_LIMIT, llamaSse, tokenText, ollamaSampling } from './checks.mjs';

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

// --- S5.1, S5.2: CPU placement, sustained by count, repeat-limit aborts ---

test('num_gpu is sent only when asked for, and 0 is sent', () => {
  assert.deepEqual(ollamaOptions({ ctx: 8192, predict: 256 }), { num_ctx: 8192, num_predict: 256, temperature: 0, seed: 1 });
  assert.equal(ollamaOptions({ ctx: 8192, predict: 256, numGpu: 0 }).num_gpu, 0);
});

test('placement is CPU only only when nothing is in VRAM', () => {
  assert.equal(placementOf({ size: 10, size_vram: 0 }).cpuOnly, true);
  assert.equal(placementOf({ size: 10, size_vram: 1 }).cpuOnly, false);
  assert.equal(placementOf({ size: 10, size_vram: 10 }).fullyOnGpu, true);
  assert.deepEqual([placementOf(undefined).cpuOnly, placementOf(undefined).fullyOnGpu], [null, null]);
});

test('sustained by count ignores the clock; by time ignores the count', () => {
  assert.equal(sustainedContinues(2, { count: 3, end: 0, now: 1 }), true);
  assert.equal(sustainedContinues(3, { count: 3, end: Infinity, now: 0 }), false);
  assert.equal(sustainedContinues(99, { count: null, end: 2, now: 1 }), true);
  assert.equal(sustainedContinues(0, { count: null, end: 1, now: 1 }), false);
});

test('repeat-limit aborts are counted by run position, with the longest run and persistence to the end', () => {
  const ok = { kind: 'request', ctx: 8192, outcome: 'success' };
  const ab = { kind: 'request', ctx: 8192, outcome: 'stream_error', error: 'prediction aborted, token repeat limit reached' };
  const other = { kind: 'request', ctx: 8192, outcome: 'timeout', error: 'timeout' };
  assert.deepEqual(repeatAborts([ok, ab, ok, other, ab, ab], 8192), { count: 3, positions: [2, 5, 6], longestRun: 2, persistsToEnd: true, timeouts: 1 });
  assert.deepEqual(repeatAborts([ok, ab, ok], 8192), { count: 1, positions: [2], longestRun: 1, persistsToEnd: false, timeouts: 0 });
  assert.deepEqual(repeatAborts([ok, ab, ok], 16384), { count: 0, positions: [], longestRun: 0, persistsToEnd: false, timeouts: 0 });
});

// --- End to end: bench.mjs against a fake loopback Ollama, then summarize.mjs ---

function fakeOllama({ psStatus = 200, seen = [] } = {}) {
  let loaded = false, vram = 10;
  const server = http.createServer((req, res) => {
    let body = ''; req.on('data', c => body += c); req.on('end', () => {
      res.setHeader('content-type', 'application/json');
      if (req.url === '/api/version') return res.end('{"version":"fake"}');
      if (req.url === '/api/ps') {
        res.statusCode = psStatus;
        return res.end(psStatus === 200 ? JSON.stringify({ models: loaded ? [{ name: 'm', model: 'm', size: 10, size_vram: vram, context_length: 512 }] : [] }) : '{"error":"ps failed"}');
      }
      const j = JSON.parse(body || '{}');
      if (j.keep_alive === 0) { loaded = false; return res.end('{"done":true}'); }
      loaded = true; seen.push(j); vram = j.options?.num_gpu === 0 ? 0 : 10;
      res.write('{"message":{"content":"x"},"done":false}\n');
      res.end('{"done":true,"done_reason":"stop","prompt_eval_count":10,"prompt_eval_duration":1000000,"eval_count":1,"eval_duration":1000000}\n');
    });
  });
  return new Promise(r => server.listen(0, '127.0.0.1', () => r(server)));
}
const run = (file, args) => new Promise((resolve, reject) =>
  execFile(process.execPath, [path.join(here, file), ...args], { timeout: 60_000 }, (e, out, err) => e ? reject(new Error(err || e.message)) : resolve(out)));

async function bench({ psStatus, logExists, extra = ['--minutes', '0.01'], seen }) {
  const dir = tmp(), corpus = path.join(dir, 'corpus.md'), log = path.join(dir, 'server.log'), out = path.join(dir, 'r.jsonl');
  fs.writeFileSync(corpus, 'A constraint.\n');
  if (logExists) fs.writeFileSync(log, 'start\n');
  const server = await fakeOllama({ psStatus, seen });
  try {
    await run('bench.mjs', ['--url', `http://127.0.0.1:${server.address().port}`, '--model', 'm', '--ctx', '512', '--out', out,
      '--log', log, '--corpus', corpus, '--consecutive', '2', '--unload-wait', '2', '--fresh', ...extra]);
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

test('end to end: --num-gpu 0 and --sustained-requests run a counted CPU-only control', async () => {
  const seen = [];
  const { rows, summary } = await bench({ psStatus: 200, logExists: true, seen, extra: ['--num-gpu', '0', '--sustained-requests', '3', '--minutes', '0'] });
  const chats = seen.filter(j => j.messages?.length);
  assert.equal(chats.length, 1 + 1 + 2 + 3);
  assert.ok(chats.every(j => j.options.num_gpu === 0));
  assert.equal(rows.filter(r => r.kind === 'request' && r.phase === 'sustained').length, 3);
  const run = rows.find(r => r.kind === 'run');
  assert.deepEqual([run.numGpu, run.sustainedRequests, run.timeoutS], [0, 3, 240]);
  const places = rows.filter(r => r.kind === 'placement');
  assert.ok(places.length && places.every(p => p.cpuOnly === true && p.sizeVram === 0));
  assert.match(summary, /\| ollama \| 512 \| 0 \| – \| 0 \| no \|/);
});

// --- S6: Ollama's repeat counter applied to llama-server's stream ---

const feed = xs => { const c = repeatCounter(); xs.forEach(x => c.push(x)); return c; };

test('the repeat counter reaches the limit only past 100 repeats, as Ollama 0.40.21 aborts', () => {
  assert.equal(OLLAMA_REPEAT_LIMIT, 100);
  const at = feed(['a', ...Array(100).fill('x'), 'x']);
  assert.deepEqual([at.max, at.reached], [100, false]);
  const past = feed(['a', ...Array(101).fill('x'), 'x']);
  assert.deepEqual([past.max, past.reached], [101, true]);
});

test('the repeat counter trims whitespace, counts empty content, and resets on a new token', () => {
  assert.equal(feed(['x', ' x', 'x\n']).max, 2);
  assert.equal(feed([undefined, '']).max, 2);
  assert.equal(feed(['x', 'x', 'y', 'y']).max, 1);
});

test('llama-server requests that reach the limit count as repeat-limit aborts by position', () => {
  const req = (repeatReached, outcome = 'success') => ({ kind: 'request', ctx: 8192, outcome, repeatReached });
  const r = repeatAborts([req(false), req(true), req(false), req(true), req(true)], 8192);
  assert.deepEqual([r.count, r.positions, r.longestRun, r.persistsToEnd], [3, [2, 4, 5], 2, true]);
});

test('summarize shows the highest repeat count for llama-server and none for Ollama', async () => {
  const f = path.join(tmp(), 'r.jsonl');
  const rows = [
    { kind: 'request', runtime: 'llamacpp-sycl', ctx: 8192, phase: 'warm', outcome: 'success', ms: 1, maxTokenRepeat: 7, repeatReached: false },
    { kind: 'request', runtime: 'llamacpp-sycl', ctx: 8192, phase: 'warm', outcome: 'success', ms: 1, maxTokenRepeat: 140, repeatReached: true },
    { kind: 'request', ctx: 8192, phase: 'warm', outcome: 'success', ms: 1 },
  ];
  fs.writeFileSync(f, rows.map(r => JSON.stringify(r)).join('\n'));
  const out = await run('summarize.mjs', [f]);
  assert.match(out, /\| llamacpp-sycl \| 8192 \| 1 \| 2 \| 0 \| yes \| 140 \|/);
  assert.match(out, /\| ollama \| 8192 \| 0 \| – \| 0 \| no \| – \|/);
});

test('only llama-server events that carry text reach the repeat counter', () => {
  const lines = [
    'data: {"choices":[{"index":0,"delta":{"role":"assistant","content":null}}]}',
    ...Array(102).fill('data: {"choices":[{"index":0,"delta":{"content":" the"}}]}'),
    'data: {"choices":[{"index":0,"finish_reason":"length","delta":{}}]}',
    'data: {"choices":[],"timings":{"predicted_n":102}}',
    'data: [DONE]', ': keep-alive', 'data: {not json',
  ];
  const c = repeatCounter();
  for (const l of lines) { const j = llamaSse(l); const s = j && tokenText(j); if (s != null) c.push(s); }
  assert.deepEqual([c.max, c.reached], [101, true]);
  assert.equal(llamaSse('data: [DONE]'), null);
  assert.equal(tokenText(llamaSse(lines[0])), null);
});

test('llama-server sampling follows Ollama defaults overlaid with the model params, at temperature 0 and seed 1', () => {
  const qwen = { presence_penalty: 1.5, temperature: 1, top_k: 20, top_p: 0.95 };
  assert.deepEqual(ollamaSampling(qwen, { ctx: 8192, predict: 256 }), { max_tokens: 256, temperature: 0, seed: 1,
    top_k: 20, top_p: 0.95, min_p: 0, typical_p: 1, repeat_penalty: 1, repeat_last_n: 64,
    presence_penalty: 1.5, frequency_penalty: 0, n_keep: 4 });
  assert.equal(ollamaSampling({ repeat_last_n: -1 }, { ctx: 16384, predict: 8 }).repeat_last_n, 16384);
  assert.equal(ollamaSampling(null, { ctx: 8192, predict: 8 }).presence_penalty, 0);
});
