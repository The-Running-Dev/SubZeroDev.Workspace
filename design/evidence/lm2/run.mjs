// S9 (LM2 on the CPU) harness. Node built-ins only. Sends each request once and
// never retries. Re-running with the same --out skips every request already
// recorded, failed ones included.
//   node design/evidence/lm2/run.mjs check --out <file.jsonl>   placement and latency per context
//   node design/evidence/lm2/run.mjs main  --out <file.jsonl>   budget checks and the fixture runs
import { appendFileSync, existsSync, readFileSync } from 'node:fs';
import http from 'node:http';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';
import { fixtureIds, fixturesDir, loadFixture } from './checks.mjs';
import { logEvents, logPosition, placementOf, unloadConfirmed } from '../p1-arc-baseline/checks.mjs';

export const MODELS = ['qwen3.5:9b', 'gemma4:12b', 'gemma4:e4b'];
export const CTX = 16384;
export const PREDICT = 2048;
export const TIMEOUT_S = 1200;
export const REPEATS = 5;
export const INSTRUCTION = 'Do the task using only the excerpt. Reply with the result only, with no preamble.';
const LARGEST_W1 = 'w1-memorykit-retrieve';

// The request local_ask sends. It sets no temperature or seed, so each
// model's own default applies unless the caller passes them.
export function buildRequest({ model, task, excerpt, ctx = CTX, temperature, seed, format }) {
  return {
    model: `${model}:local`, stream: true, think: false, truncate: false, shift: false,
    messages: [{ role: 'system', content: INSTRUCTION }, { role: 'user', content: `${task}\n\n${excerpt}` }],
    options: { num_ctx: ctx, num_predict: PREDICT, num_gpu: 0,
      ...(temperature === undefined ? {} : { temperature }), ...(seed === undefined ? {} : { seed }) },
    ...(format ? { format } : {}),
  };
}

// success: a complete answer. model-failure: degenerate, truncated or empty
// output. runtime-failure: everything the runtime did instead of answering.
export function classify({ error, status, body }, ctx = CTX) {
  const runtime = (category) => ({ outcome: 'runtime-failure', category });
  const model = (category) => ({ outcome: 'model-failure', category });
  if (/token repeat limit/i.test(body?.error ?? '')) return model('degenerate-output');
  if (error) return runtime(error === 'ETIMEDOUT_CLIENT' ? 'timeout' : 'connection');
  if (status !== 200) return runtime(status === 400 && /context|too (long|large)/i.test(body?.error ?? '') ? 'input-too-large' : `http-${status}`);
  if (body?.error) return runtime('stream-error');
  if (body?.done !== true) return runtime('incomplete');
  if (body.done_reason === 'length' || (body.prompt_eval_count ?? 0) + (body.eval_count ?? 0) >= ctx) return model('output-truncated');
  if (body.done_reason !== 'stop') return runtime(`done-${body.done_reason}`);
  if (!body.content) return model('empty');
  return { outcome: 'success', category: 'success' };
}

// One POST or GET. A streamed chat is folded into its final event plus the
// whole content and thinking text.
export function call(base, path, payload, { timeoutMs = TIMEOUT_S * 1000 } = {}) {
  return new Promise((done) => {
    const t0 = performance.now();
    let ttftMs = null, buffer = '', content = '', thinking = '', last = null, settled = false, status = null;
    const finish = (error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      done({ status, error, ms: Math.round(performance.now() - t0), ttftMs,
        body: last && { ...last, content, thinking } });
    };
    const take = (line) => {
      if (!line.trim()) return;
      let event;
      try { event = JSON.parse(line); } catch { return; }
      const { message } = event;
      if (ttftMs === null && (message?.content || message?.thinking)) ttftMs = Math.round(performance.now() - t0);
      content += message?.content ?? '';
      thinking += message?.thinking ?? '';
      last = event;
    };
    const req = http.request(new URL(path, base), { method: payload ? 'POST' : 'GET',
      agent: new http.Agent({ proxyEnv: {} }), headers: { 'content-type': 'application/json' } }, (res) => {
      status = res.statusCode;
      res.setEncoding('utf8');
      res.on('data', (chunk) => {
        buffer += chunk;
        if (!payload?.stream || status !== 200) return;
        const parts = buffer.split('\n');
        buffer = parts.pop();
        parts.forEach(take);
      });
      res.on('end', () => {
        if (payload?.stream && status === 200) take(buffer);
        else try { last = JSON.parse(buffer); } catch { last = null; }
        finish();
      });
      res.on('aborted', () => finish('ECONNRESET'));
      res.on('error', (e) => finish(e.code ?? 'error'));
    });
    const timer = setTimeout(() => { finish('ETIMEDOUT_CLIENT'); req.destroy(); }, timeoutMs);
    req.on('error', (e) => finish(e.code ?? 'error'));
    req.end(payload ? JSON.stringify(payload) : undefined);
  });
}

const read = (id, name) => readFileSync(join(fixturesDir, id, name), 'utf8');
const budget = (name) => JSON.parse(readFileSync(join(fixturesDir, '..', 'budget', `${name}.json`), 'utf8'));
const fixtureInput = (id) => ({ task: read(id, 'task.txt'), excerpt: read(id, 'excerpt.txt') });

// The fixture runs for one model, in order. `variant` is temp0 (seed 1) or
// default; W6 is also run with its schema as Ollama's format.
export function schedule(ids = fixtureIds()) {
  const steps = [];
  for (const id of ids) {
    const formats = loadFixture(id).workload === 'W6' ? [false, true] : [false];
    for (const withFormat of formats) {
      for (const variant of ['temp0', 'default']) {
        for (let i = 1; i <= REPEATS; i++) steps.push({ fixture: id, variant, withFormat, i });
      }
    }
  }
  return steps;
}

async function main() {
  const { values: a, positionals: [phase] } = parseArgs({ allowPositionals: true, options: {
    out: { type: 'string' }, url: { type: 'string', default: 'http://127.0.0.1:11434' },
    models: { type: 'string', default: MODELS.join(',') }, fixtures: { type: 'string' },
    log: { type: 'string', default: join(process.env.LOCALAPPDATA ?? '', 'Ollama', 'server.log') },
    timeout: { type: 'string', default: String(TIMEOUT_S) },
  } });
  if (!['check', 'main'].includes(phase) || !a.out) throw new Error('usage: run.mjs check|main --out <file.jsonl>');
  const base = new URL(a.url);
  if (!['127.0.0.1', '[::1]'].includes(base.hostname)) throw new Error('loopback only');
  const timeoutMs = Number(a.timeout) * 1000;
  const recorded = new Set(!existsSync(a.out) ? [] : readFileSync(a.out, 'utf8').split('\n').filter(Boolean)
    .map((line) => JSON.parse(line)).filter((r) => r.kind === 'request').map((r) => r.key));
  const emit = (record) => appendFileSync(a.out, `${JSON.stringify({ at: new Date().toISOString(), ...record })}\n`);

  const version = (await call(base, '/api/version')).body?.version;
  const tags = (await call(base, '/api/tags')).body?.models ?? [];
  const models = a.models.split(',').map((name) => {
    const tag = tags.find((m) => m.name === name);
    if (!tag?.digest || tag.remote_model || tag.remote_host) throw new Error(`${name} is not an installed local model`);
    return { name, digest: tag.digest, details: tag.details };
  });
  emit({ kind: 'meta', phase, version, models, instruction: INSTRUCTION });

  const unload = async () => {
    for (const m of (await call(base, '/api/ps')).body?.models ?? []) await call(base, '/api/generate', { model: m.name, keep_alive: 0 });
    for (let i = 0; i < 60; i++) {
      const ps = await call(base, '/api/ps');
      if (unloadConfirmed(ps)) return true;
      await new Promise((s) => setTimeout(s, 1000));
    }
    return false;
  };

  // A placement with any VRAM use invalidates the run, so it stops there.
  const placement = async (model, ctx, label) => {
    const loaded = (await call(base, '/api/ps')).body?.models?.find((m) => m.digest === model.digest);
    const record = { kind: 'placement', model: model.name, ctx, label, loaded: !!loaded, ...placementOf(loaded) };
    emit(record);
    if (loaded && !record.cpuOnly) throw new Error(`${model.name} used VRAM at ctx ${ctx}: run invalid`);
  };

  // Sends one scheduled request unless it is already recorded.
  const send = async (model, key, input, settings, extra = {}) => {
    if (recorded.has(key)) return;
    const ctx = settings.ctx ?? CTX;
    const request = buildRequest({ model: model.name, ...input, ...settings });
    const from = logPosition(a.log);
    const result = await call(base, '/api/chat', request, { timeoutMs });
    if (result.error === 'ECONNREFUSED') throw new Error('Ollama is not listening; nothing was sent');
    const b = result.body ?? {};
    const { outcome, category } = classify(result, ctx);
    const inputBytes = Buffer.byteLength(input.task) + Buffer.byteLength(input.excerpt);
    emit({ kind: 'request', key, model: model.name, ctx, ...extra, outcome, category, status: result.status,
      error: result.error ?? b.error, ms: result.ms, ttftMs: result.ttftMs, doneReason: b.done_reason ?? null,
      loadMs: b.load_duration ? Math.round(b.load_duration / 1e6) : null,
      promptTokens: b.prompt_eval_count ?? null, evalTokens: b.eval_count ?? null,
      evalMs: b.eval_duration ? Math.round(b.eval_duration / 1e6) : null,
      inputBytes, thinkingChars: (b.thinking ?? '').length, content: b.content ?? '',
      ...logEvents(a.log, from, logPosition(a.log)) });
    console.log(`${new Date().toISOString()} ${key} ${category} ${result.ms}ms`);
  };

  for (const model of models) {
    if (phase === 'check') {
      for (const ctx of [16384, 8192, 32768]) {
        const unloadConfirmedFirst = await unload();
        for (const step of ['cold', 'warm']) {
          await send(model, `check|${model.name}|${ctx}|${step}`, fixtureInput(LARGEST_W1), { ctx },
            { phase, step, fixture: LARGEST_W1, unloadConfirmed: step === 'cold' ? unloadConfirmedFirst : undefined });
        }
        await placement(model, ctx, 'check');
      }
      continue;
    }
    // T, on a cold cache, then the byte bound on the multibyte input.
    const unloaded = await unload();
    await send(model, `budget|${model.name}|empty`, budget('empty'), {}, { phase: 'budget', fixture: 'empty', unloadConfirmed: unloaded });
    await send(model, `budget|${model.name}|multibyte`, budget('multibyte'), {}, { phase: 'budget', fixture: 'multibyte' });
    await placement(model, CTX, 'budget');
    let previous = null;
    for (const step of schedule(a.fixtures?.split(','))) {
      if (previous && previous !== step.fixture) await placement(model, CTX, previous);
      previous = step.fixture;
      const format = step.withFormat ? JSON.parse(read(step.fixture, 'schema.json')) : undefined;
      const sampling = step.variant === 'temp0' ? { temperature: 0, seed: 1 } : {};
      await send(model, `main|${model.name}|${step.fixture}|${step.variant}|${step.withFormat ? 'format' : 'plain'}|${step.i}`,
        fixtureInput(step.fixture), { ...sampling, format }, { phase, ...step });
    }
    await placement(model, CTX, previous);
  }
  emit({ kind: 'done', phase });
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) await main();
