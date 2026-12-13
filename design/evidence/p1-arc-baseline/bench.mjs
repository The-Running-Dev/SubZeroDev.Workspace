// P1 (slices S2, S3) Arc B580 runtime stability baseline harness. Node built-ins only.
// Sends each request once and never retries: a failed request stays a failure
// even when the next one succeeds.
//
// Ollama (loopback, already running):
//   node bench.mjs --ctx 8192 --out results.jsonl --corpus <file> ...
// llama.cpp llama-server (spawned and supervised by this harness):
//   node bench.mjs --api llama-server --server <llama-server.exe> --gguf <model blob>
//     [--mmproj <projector blob>] --ctx 8192 --out results.jsonl --corpus <file> ...
//
// Common options: [--minutes 30] [--consecutive 20] [--timeout 240] [--predict 256]
//   [--fill 0.8] [--phases cold,warm,consecutive,sustained] [--fresh] [--unload-wait 60]
//   [--sustained-requests N] (sustained by count instead of --minutes)
// llama-server only: [--params <Ollama params blob>] (sample as Ollama would with that model, S6.6)
// Ollama only: [--num-gpu N] (sent as options.num_gpu on every request; 0 keeps the model off the GPU)
//
// Phases, in order: cold (model unloaded, or server freshly started), warm,
// consecutive (identical requests, or unique ones with --fresh), sustained
// (unique prefix per request, back to back, for --minutes). Device-loss and runner-exit lines are counted in the
// runtime's log between each request's start and end offsets, so each event is
// attributed to a request.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { parseArgs } from 'node:util';
import { logPosition, logWindowProblem, logEvents, unloadConfirmed, ollamaOptions, placementOf, sustainedContinues, repeatCounter, llamaSse, tokenText, ollamaSampling } from './checks.mjs';

const { values: a } = parseArgs({ options: {
  api: { type: 'string', default: 'ollama' },
  ctx: { type: 'string' }, out: { type: 'string' }, minutes: { type: 'string', default: '30' },
  consecutive: { type: 'string', default: '20' }, model: { type: 'string', default: 'qwen3.5:9b' },
  url: { type: 'string' }, timeout: { type: 'string', default: '240' },
  predict: { type: 'string', default: '256' }, fill: { type: 'string', default: '0.8' },
  log: { type: 'string' }, corpus: { type: 'string', multiple: true },
  phases: { type: 'string', default: 'cold,warm,consecutive,sustained' },
  server: { type: 'string' }, gguf: { type: 'string' }, mmproj: { type: 'string' },
  label: { type: 'string' }, env: { type: 'string', multiple: true },
  fresh: { type: 'boolean', default: false }, 'unload-wait': { type: 'string', default: '60' },
  'num-gpu': { type: 'string' }, params: { type: 'string' }, 'sustained-requests': { type: 'string' },
} });
const llama = a.api === 'llama-server';
if (!a.ctx || !a.out || (llama && (!a.server || !a.gguf || !a.log))) {
  console.error('--ctx and --out are required; llama-server also needs --server, --gguf and --log'); process.exit(2);
}
const ctx = Number(a.ctx), predict = Number(a.predict), timeoutMs = Number(a.timeout) * 1000;
const numGpu = a['num-gpu'] != null ? Number(a['num-gpu']) : null;
const sustainedRequests = a['sustained-requests'] != null ? Number(a['sustained-requests']) : null;
if (llama && numGpu != null) { console.error('--num-gpu is Ollama only'); process.exit(2); }
if (!llama && a.params) { console.error('--params is llama-server only'); process.exit(2); }
const sampling = !llama ? null : a.params
  ? ollamaSampling(JSON.parse(fs.readFileSync(a.params, 'utf8')), { ctx, predict })
  : { max_tokens: predict, temperature: 0, seed: 1 };
const base = new URL(a.url ?? (llama ? 'http://127.0.0.1:18091' : 'http://127.0.0.1:11434'));
if (!['127.0.0.1', '[::1]'].includes(base.hostname)) { console.error('loopback only'); process.exit(2); }
const logPath = a.log ?? path.join(process.env.LOCALAPPDATA ?? '', 'Ollama', 'server.log');
const agent = new http.Agent({ keepAlive: false, proxyEnv: {} });
const out = fs.createWriteStream(a.out, { flags: 'a' });
const emit = o => out.write(JSON.stringify({ runtime: a.label ?? a.api, ...o }) + '\n');

// Prompt body: committed design text, repeated to --fill of the context at an
// assumed 3 characters per token (about 4 were measured, so 0.8 fills ~60%).
const corpus = (a.corpus ?? []).map(f => fs.readFileSync(f, 'utf8')).join('\n\n');
if (!corpus) { console.error('--corpus is required'); process.exit(2); }
const chars = Math.floor(ctx * Number(a.fill) * 3);
let body = corpus; while (body.length < chars) body += '\n\n' + corpus;
body = body.slice(0, chars);
const ask = '\n\nList the five most important constraints stated in the text above, one line each.';

// Log text between two positions, or '' when the window spans a rotation.
function logText(from, to) {
  if (logWindowProblem(from, to) || to.size === from.size) return '';
  const fd = fs.openSync(logPath, 'r'); const buf = Buffer.alloc(to.size - from.size);
  fs.readSync(fd, buf, 0, buf.length, from.size); fs.closeSync(fd); return buf.toString('utf8');
}

function call(method, p, payload, { stream = false } = {}) {
  return new Promise(resolve => {
    const t0 = performance.now(), rep = repeatCounter(); let ttft = null, buf = '', last = null, settled = false;
    const done = r => { if (!settled) { settled = true; clearTimeout(timer); resolve({ ...r, ms: Math.round(performance.now() - t0), ttftMs: ttft, rep }); } };
    const onLine = line => {
      if (llama) {
        const j = llamaSse(line); if (!j) return;
        if (j.error) { last = { error: j.error.message ?? j.error }; return; }
          const s = tokenText(j); if (s !== null) rep.push(s);
          if (ttft === null && j.choices?.[0]?.delta?.content) ttft = Math.round(performance.now() - t0);
          if (j.choices?.[0]?.finish_reason || j.timings) last = { ...(last ?? {}), ...j };
      } else {
        try { const j = JSON.parse(line); last = j; if (ttft === null && j.message?.content) ttft = Math.round(performance.now() - t0); if (j.error) last = { error: j.error }; } catch { }
      }
    };
    const req = http.request(new URL(p, base), { method, agent, headers: { 'content-type': 'application/json' } }, res => {
      res.setEncoding('utf8');
      res.on('data', c => {
        buf += c;
        if (!stream || res.statusCode !== 200) return;
        let i; while ((i = buf.indexOf('\n')) >= 0) { const line = buf.slice(0, i); buf = buf.slice(i + 1); if (line.trim()) onLine(line); }
      });
      res.on('end', () => {
        if (!stream || res.statusCode !== 200) { try { last = JSON.parse(buf); } catch { last = buf ? { error: buf.slice(0, 300) } : null; } }
        else if (buf.trim()) onLine(buf);
        done({ status: res.statusCode, body: last });
      });
      res.on('error', e => done({ status: res.statusCode, err: e }));
      res.on('aborted', () => done({ status: res.statusCode, err: Object.assign(new Error('aborted'), { code: 'ECONNRESET' }) }));
    });
    const timer = setTimeout(() => { req.destroy(Object.assign(new Error('timeout'), { code: 'ETIMEDOUT_CLIENT' })); }, timeoutMs);
    req.on('error', e => done({ status: null, err: e }));
    if (payload) req.write(JSON.stringify(payload));
    req.end();
  });
}

const sanitize = s => String(s ?? '').replace(/(?:\d{1,3}\.){3}\d{1,3}:\d+/g, '<addr>').replace(/[A-Z]:\\[^\s"']+/gi, '<path>').slice(0, 300);
const sleep = ms => new Promise(s => setTimeout(s, ms));

// llama-server supervision. The server mirrors Ollama's launch of the same
// llama.cpp server (-np 1, --flash-attn auto, -b/-ub 1024, chatml without
// Jinja, the same projector). When it exits, it is restarted before the next
// request, as Ollama reloads its runner; each exit is recorded as an event.
let proc = null, restarts = 0;
let lastStartOk = true;
async function startServer(reason) {
  const args = ['-m', a.gguf, '-c', String(ctx), '-ngl', '999', '-np', '1', '--host', base.hostname, '--port', base.port,
    '--no-webui', '--flash-attn', 'auto', '-b', '1024', '-ub', '1024', '--no-jinja', '--chat-template', 'chatml', '--log-verbosity', '4'];
  if (a.mmproj) args.push('--mmproj', a.mmproj);
  const env = { ...process.env };
  for (const kv of a.env ?? []) { const i = kv.indexOf('='); env[kv.slice(0, i)] = kv.slice(i + 1); }
  const logFd = fs.openSync(logPath, 'a');
  const t0 = performance.now(), from = logPosition(logPath);
  proc = spawn(a.server, args, { cwd: path.dirname(a.server), env, stdio: ['ignore', logFd, logFd], windowsHide: true });
  const me = proc;
  me.on('exit', code => { if (proc === me) { proc = null; emit({ kind: 'server-exit', ctx, code, at: new Date().toISOString() }); console.log(`server exit ${code}`); } });
  // Ready means /health answered 200 within about five minutes; a server that is still loading is stopped.
  let ok = false;
  for (let i = 0; i < 600 && proc === me; i++) {
    const r = await call('GET', '/health'); if (r.status === 200) { ok = true; break; } await sleep(500);
  }
  if (!ok && proc === me) await stopServer();
  const t = logText(from, logPosition(logPath)), off = t.match(/offloaded (\d+)\/(\d+) layers to GPU/);
  const dev = t.match(/using device (\S+) \((.*?)\) (?:\(|-)/);
  emit({ kind: 'server-start', ctx, reason, ok, ms: Math.round(performance.now() - t0), offloaded: off ? `${off[1]}/${off[2]}` : null,
    fullyOnGpu: off ? off[1] === off[2] : null, device: dev ? `${dev[1]} (${dev[2]})` : null, at: new Date().toISOString() });
  console.log(`server start (${reason}) ok=${ok} offloaded=${off ? off[0] : '?'}`);
  lastStartOk = ok;
  return ok;
}
async function stopServer() {
  const p = proc; if (!p) return; proc = null;
  p.kill(); for (let i = 0; i < 60 && p.exitCode === null; i++) await sleep(250);
}

async function chat(phase, idx, prefix, extra = {}) {
  if (llama && !proc) { restarts++; await startServer(lastStartOk ? 'after-exit' : 'after-failed-start'); }
  const from = logPosition(logPath), started = new Date().toISOString();
  if (llama && !proc) {
    const rec = { kind: 'request', ctx, phase, idx, started, outcome: 'not_ready', status: null, error: 'server did not become ready', ms: 0, deviceLost: 0, runnerExit: 0, ...extra };
    emit(rec); console.log(`${phase}#${idx} not_ready`); return rec;
  }
  const content = prefix + body + ask;
  const r = llama
    ? await call('POST', '/v1/chat/completions', { messages: [{ role: 'user', content }], stream: true,
        ...sampling, cache_prompt: true }, { stream: true })
    : await call('POST', '/api/chat', { model: a.model, stream: true, think: false, truncate: false,
        messages: [{ role: 'user', content }], options: ollamaOptions({ ctx, predict, numGpu }) }, { stream: true });
  if (llama) await sleep(200); // let the server flush its log before the window closes
  const to = logPosition(logPath), b = r.body ?? {};
  let outcome = 'success';
  if (r.err) outcome = r.err.code === 'ETIMEDOUT_CLIENT' ? 'timeout' : /ECONNRESET|socket hang up|aborted/i.test(r.err.code + r.err.message) ? 'reset' : /ECONNREFUSED/.test(r.err.code) ? 'refused' : 'error';
  else if (r.status !== 200) outcome = `http_${r.status}`;
  else if (b.error) outcome = 'stream_error';
  else if (llama ? !b.choices?.[0]?.finish_reason : !b.done) outcome = 'incomplete';
  const t = llama ? b.timings ?? {} : null;
  const m = llama
    ? { loadMs: null, promptTokens: t.prompt_n ?? null, promptMs: t.prompt_ms != null ? Math.round(t.prompt_ms) : null,
        evalTokens: t.predicted_n ?? null, evalMs: t.predicted_ms != null ? Math.round(t.predicted_ms) : null,
        promptTps: t.prompt_per_second != null ? +t.prompt_per_second.toFixed(1) : null,
        evalTps: t.predicted_per_second != null ? +t.predicted_per_second.toFixed(1) : null,
        doneReason: b.choices?.[0]?.finish_reason ?? null, maxTokenRepeat: r.rep.max, repeatReached: r.rep.reached }
    : { loadMs: b.load_duration ? Math.round(b.load_duration / 1e6) : null,
        promptTokens: b.prompt_eval_count ?? null, promptMs: b.prompt_eval_duration ? Math.round(b.prompt_eval_duration / 1e6) : null,
        evalTokens: b.eval_count ?? null, evalMs: b.eval_duration ? Math.round(b.eval_duration / 1e6) : null,
        promptTps: b.prompt_eval_duration ? +(b.prompt_eval_count / (b.prompt_eval_duration / 1e9)).toFixed(1) : null,
        evalTps: b.eval_duration ? +(b.eval_count / (b.eval_duration / 1e9)).toFixed(1) : null,
        doneReason: b.done_reason ?? null };
  const rec = { kind: 'request', ctx, phase, idx, started, outcome, status: r.status,
    error: outcome === 'success' ? undefined : sanitize(r.err?.message ?? b.error ?? JSON.stringify(b).slice(0, 200)),
    ms: r.ms, ttftMs: r.ttftMs, ...m, ...logEvents(logPath, from, to), ...extra };
  emit(rec);
  // Ollama reloads its runner after a device loss; do the same so the next
  // request measures recovery rather than a server left on a lost device.
  // Ollama also reloads a runner that stops responding; restart after a timeout.
  if (llama && proc && (rec.deviceLost || outcome === 'timeout')) { restarts++; await stopServer(); await startServer(rec.deviceLost ? 'after-device-loss' : 'after-timeout'); }
  console.log(`${phase}#${idx} ${outcome} ${r.status ?? '-'} ${r.ms}ms ttft=${r.ttftMs} p=${rec.promptTokens} e=${rec.evalTokens} ${rec.evalTps}t/s dl=${rec.deviceLost}${llama ? ` rep=${rec.maxTokenRepeat}` : ''}`);
  return rec;
}

async function placement(phase) {
  if (llama) { emit({ kind: 'placement', ctx, phase, at: new Date().toISOString(), loaded: !!proc, note: 'llama-server: see server-start offloaded' }); return; }
  const r = await call('GET', '/api/ps');
  const m = (r.body?.models ?? []).find(x => x.name === a.model || x.model === a.model);
  const rec = { kind: 'placement', ctx, phase, at: new Date().toISOString(), loaded: !!m, ...placementOf(m) };
  emit(rec); return rec;
}

// Unloads every loaded model, so the cold request starts with the GPU free.
// Confirmed only by a successful /api/ps response that lists no model; a
// failed or malformed response is never read as "nothing loaded".
async function unload() {
  if (llama) { await stopServer(); return { ok: true, psStatus: null }; }
  let r = await call('GET', '/api/ps');
  for (const m of r.body?.models ?? []) await call('POST', '/api/chat', { model: m.name ?? m.model, messages: [], keep_alive: 0 });
  for (let i = 0; i < Number(a['unload-wait']); i++) {
    r = await call('GET', '/api/ps');
    if (unloadConfirmed(r)) return { ok: true, psStatus: r.status };
    await sleep(1000);
  }
  return { ok: false, psStatus: r.status, error: sanitize(r.err?.message ?? JSON.stringify(r.body ?? null)) };
}

const phases = a.phases.split(',');
const ver = llama ? null : await call('GET', '/api/version');
emit({ kind: 'run', ctx, model: llama ? path.basename(a.gguf).slice(0, 19) : a.model, ollama: ver?.body?.version ?? null,
  server: llama ? path.basename(path.dirname(a.server)) : null, predict, fill: Number(a.fill),
  promptChars: body.length + ask.length, minutes: Number(a.minutes), consecutive: Number(a.consecutive), fresh: a.fresh,
  numGpu, sustainedRequests, sampling, timeoutS: Number(a.timeout), at: new Date().toISOString() });
if (phases.includes('cold')) {
  const u = await unload(); emit({ kind: 'unload', ctx, ...u, at: new Date().toISOString() });
  if (llama) await startServer('cold');
  await chat('cold', 0, 'Run cold.\n\n', { unloadConfirmed: u.ok }); await placement('cold');
} else if (llama) await startServer('start');
if (phases.includes('warm')) { await chat('warm', 0, 'Run warm.\n\n'); await placement('warm'); }
if (phases.includes('consecutive')) {
  for (let i = 0; i < Number(a.consecutive); i++) await chat('consecutive', i, a.fresh ? `Run consecutive ${i} ${Date.now()}.\n\n` : 'Run consecutive.\n\n');
  await placement('consecutive');
}
if (phases.includes('sustained')) {
  const end = Date.now() + Number(a.minutes) * 60_000; let i = 0;
  while (sustainedContinues(i, { count: sustainedRequests, end, now: Date.now() })) { await chat('sustained', i, `Run sustained ${i} ${Date.now()}.\n\n`); i++; if (i % 10 === 0) await placement('sustained'); }
  await placement('sustained');
}
if (llama) { emit({ kind: 'restarts', ctx, count: restarts }); await stopServer(); }
emit({ kind: 'end', ctx, at: new Date().toISOString() });
out.end();
