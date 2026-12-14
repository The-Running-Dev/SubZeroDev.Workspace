// Runs a harness as a child process against a fake Ollama (S9.1). Set
// LM2_HARNESS=s5 to run the same assertions against the S5 harness, which
// they must reject.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { fixturesDir } from './checks.mjs';
import { INSTRUCTION, classify } from './run.mjs';

const s5 = process.env.LM2_HARNESS === 's5';
const model = 'qwen3.5:9b';
const fixture = 'w4-memorykit-ids';
const read = (name) => readFileSync(join(fixturesDir, fixture, name), 'utf8');
const ok = { message: { content: 'answer' }, done: true, done_reason: 'stop', prompt_eval_count: 10, eval_count: 5 };

// `reply` answers one chat request: [status, body], or 'hang' or 'reset'.
async function run(t, reply, { timeout = '30' } = {}) {
  const chats = [];
  const server = http.createServer((req, res) => {
    let raw = '';
    req.on('data', (c) => { raw += c; });
    req.on('end', () => {
      const json = (status, body) => { res.writeHead(status); res.end(JSON.stringify(body)); };
      if (req.url === '/api/version') return json(200, { version: 'fake' });
      if (req.url === '/api/tags') return json(200, { models: [{ name: model, digest: 'abc' }] });
      if (req.url === '/api/ps') return json(200, { models: [] });
      if (req.url !== '/api/chat') return json(200, {});
      const body = JSON.parse(raw);
      chats.push(body);
      const answer = reply(body, chats.length);
      if (answer === 'reset') return req.socket.destroy();
      if (answer !== 'hang') json(...answer);
    });
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  const dir = mkdtempSync(join(tmpdir(), 'lm2-run-'));
  const out = join(dir, 'out.jsonl');
  const url = `http://127.0.0.1:${server.address().port}`;
  const corpus = join(dir, 'corpus.txt');
  writeFileSync(corpus, read('excerpt.txt'));
  const args = s5
    ? [fileURLToPath(new URL('../p1-arc-baseline/bench.mjs', import.meta.url)), '--ctx', '16384', '--out', out, '--url', url,
      '--corpus', corpus, '--num-gpu', '0', '--phases', 'warm', '--timeout', timeout, '--model', model]
    : [fileURLToPath(new URL('./run.mjs', import.meta.url)), 'main', '--out', out, '--url', url,
      '--models', model, '--fixtures', fixture, '--timeout', timeout, '--log', join(dir, 'none.log')];
  const once = () => new Promise((done) => spawn(process.execPath, args, { stdio: 'ignore' }).on('exit', done));
  const records = () => readFileSync(out, 'utf8').trim().split('\n').map((l) => JSON.parse(l)).filter((r) => r.kind === 'request');
  t.after(() => { server.closeAllConnections(); server.close(); rmSync(dir, { recursive: true, force: true }); });
  return { chats, once, records };
}

test('each fixture request is the one local_ask would build', async (t) => {
  const h = await run(t, () => [200, ok]);
  await h.once();
  const fixtureChats = h.chats.slice(s5 ? 0 : 2);
  const [temp0] = fixtureChats;
  assert.equal(temp0.model, `${model}:local`);
  assert.deepEqual([temp0.think, temp0.truncate, temp0.shift], [false, false, false]);
  assert.deepEqual(temp0.messages, [{ role: 'system', content: INSTRUCTION },
    { role: 'user', content: `${read('task.txt')}\n\n${read('excerpt.txt')}` }]);
  assert.deepEqual(temp0.options, { num_ctx: 16384, num_predict: 2048, num_gpu: 0, temperature: 0, seed: 1 });
  assert.equal(fixtureChats.length, 10);
  assert.deepEqual(fixtureChats[5].options, { num_ctx: 16384, num_predict: 2048, num_gpu: 0 });
});

test('each request is classified as success, model failure or runtime failure', async (t) => {
  const replies = [
    [200, ok],
    [200, { ...ok, done_reason: 'length' }],
    [200, { error: 'token repeat limit reached' }],
    [200, { ...ok, message: { content: '' } }],
    [500, { error: 'boom' }],
    'reset',
    'hang',
  ];
  const h = await run(t, (body, n) => replies[n - 1] ?? [200, ok], { timeout: '2' });
  await h.once();
  assert.deepEqual(h.records().slice(0, 7).map((r) => `${r.outcome}/${r.category}`), [
    'success/success', 'model-failure/output-truncated', 'model-failure/degenerate-output', 'model-failure/empty',
    'runtime-failure/http-500', 'runtime-failure/connection', 'runtime-failure/timeout']);
});

test('a failed request is never sent again, in this run or the next', async (t) => {
  const h = await run(t, () => [500, { error: 'boom' }]);
  await h.once();
  const sent = h.chats.length;
  assert.equal(sent, 12);
  await h.once();
  assert.equal(h.chats.length, sent);
});

test('the token sum reaching the context size is truncation', () => {
  assert.equal(classify({ status: 200, body: { done: true, done_reason: 'stop', content: 'x', prompt_eval_count: 16000, eval_count: 384 } }).category, 'output-truncated');
});
