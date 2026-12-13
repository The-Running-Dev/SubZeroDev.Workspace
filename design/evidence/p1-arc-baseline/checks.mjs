// Qualification checks shared by bench.mjs and summarize.mjs. Node built-ins only.
import fs from 'node:fs';

// A log position names the file as well as the offset, so a window that spans
// a rotation (the file replaced or truncated) is detected rather than read as
// an empty span. null means the log could not be read.
export function logPosition(file) {
  try {
    const s = fs.statSync(file, { bigint: true });
    return { size: Number(s.size), ino: String(s.ino), birth: String(s.birthtimeNs) };
  } catch { return null; }
}

// Why the window from..to cannot be counted, or null when it can.
export function logWindowProblem(from, to) {
  if (!from || !to) return 'missing';
  if (from.ino !== to.ino || from.birth !== to.birth || to.size < from.size) return 'rotated';
  return null;
}

// Device-loss and runner-exit lines in a readable window. An unreadable window
// reports null counts and the reason: unknown is not zero.
export function countLogEvents(text) {
  return { deviceLost: (text.match(/device[ _]?lost/gi) ?? []).length,
    runnerExit: (text.match(/runner (?:terminated|exited|process has terminated)|exit status/gi) ?? []).length };
}
export function logEvents(file, from, to) {
  const problem = logWindowProblem(from, to);
  if (problem) return { deviceLost: null, runnerExit: null, logProblem: problem };
  if (to.size === from.size) return { deviceLost: 0, runnerExit: 0 };
  const fd = fs.openSync(file, 'r'); const buf = Buffer.alloc(to.size - from.size);
  try { fs.readSync(fd, buf, 0, buf.length, from.size); } finally { fs.closeSync(fd); }
  return countLogEvents(buf.toString('utf8'));
}

// An unload is confirmed only by a successful /api/ps response listing no model.
export function unloadConfirmed(ps) {
  return ps?.status === 200 && Array.isArray(ps.body?.models) && ps.body.models.length === 0;
}

export const PHASES = ['cold', 'warm', 'consecutive', 'sustained'];
const runtimeOf = r => r.runtime ?? 'ollama';

// The S2/S3 qualification rule for one runtime and context: every phase ran,
// every request succeeded, device loss is known and zero, the cold phase
// followed a confirmed unload, and every placement shows the model fully on GPU.
export function qualify(rows, runtime, ctx) {
  const mine = rows.filter(r => runtimeOf(r) === runtime && String(r.ctx) === String(ctx));
  const reqs = mine.filter(r => r.kind === 'request');
  const reasons = [];
  for (const p of PHASES) if (!reqs.some(r => r.phase === p)) reasons.push(`${p} phase missing`);
  const failed = reqs.filter(r => r.outcome !== 'success');
  if (failed.length) reasons.push(`${failed.length} failed request(s)`);
  const lost = reqs.reduce((n, r) => n + (r.deviceLost ?? 0), 0);
  if (lost) reasons.push(`${lost} device-lost line(s)`);
  const unknown = reqs.filter(r => r.deviceLost == null && r.outcome !== 'not_ready');
  if (unknown.length) reasons.push(`device loss unknown for ${unknown.length} request(s): log ${[...new Set(unknown.map(r => r.logProblem ?? 'missing'))].join(', ')}`);
  const cold = reqs.filter(r => r.phase === 'cold');
  if (cold.length && !cold.every(r => r.unloadConfirmed === true)) reasons.push('cold phase invalid: unload not confirmed');
  const gpu = runtime === 'ollama'
    ? mine.filter(r => r.kind === 'placement').map(r => r.fullyOnGpu)
    : mine.filter(r => r.kind === 'server-start').map(r => r.fullyOnGpu);
  if (!gpu.length) reasons.push('GPU placement not recorded');
  else if (!gpu.every(x => x === true)) reasons.push(`not fully on GPU in ${gpu.filter(x => x !== true).length} of ${gpu.length} placement(s)`);
  return { qualifies: reasons.length === 0, reasons };
}

// S5: Ollama request options. num_gpu is sent only when asked for; 0 asks for
// no layers on the GPU. temperature 0 and seed 1 are the S2-S4 settings.
export function ollamaOptions({ ctx, predict, numGpu = null }) {
  return { num_ctx: ctx, num_predict: predict, temperature: 0, seed: 1, ...(numGpu != null ? { num_gpu: numGpu } : {}) };
}

// One /api/ps model entry as a placement record. CPU only means nothing in VRAM.
export function placementOf(m) {
  return { size: m?.size ?? null, sizeVram: m?.size_vram ?? null, contextLength: m?.context_length ?? null,
    fullyOnGpu: m ? m.size_vram === m.size : null, cpuOnly: m ? m.size_vram === 0 : null };
}

// Sustained load runs for a count of requests when one is given, else until the clock passes end.
export function sustainedContinues(i, { count, end, now }) {
  return count != null ? i < count : now < end;
}

// "token repeat limit reached" aborts (Ollama) or repeats (llama-server) for one context, by 1-based position in
// run order. persistsToEnd: from the first abort of the final run, every
// remaining request aborted. Timeouts are counted apart and are not aborts.
// A llama-server request counts as one when its stream reached Ollama's limit (S6).
const isRepeatAbort = r => (r.outcome === 'stream_error' && /repeat limit/i.test(r.error ?? '')) || r.repeatReached === true;
export function repeatAborts(rows, ctx) {
  const reqs = rows.filter(r => r.kind === 'request' && String(r.ctx) === String(ctx));
  const positions = []; let run = 0, longestRun = 0;
  reqs.forEach((r, i) => { if (isRepeatAbort(r)) { positions.push(i + 1); run++; longestRun = Math.max(longestRun, run); } else run = 0; });
  return { count: positions.length, positions, longestRun, persistsToEnd: run > 0,
    timeouts: reqs.filter(r => r.outcome === 'timeout').length };
}

// S6: Ollama 0.40.21 (llm/llama_server.go) compares each streamed event's
// content, whitespace trimmed, with the previous one, and aborts with "token
// repeat limit reached" once the count of repeats exceeds 100. llama.cpp has
// no such abort, so the harness runs the same counter over llama-server's
// stream and records the highest count.
export const OLLAMA_REPEAT_LIMIT = 100;
export function repeatCounter() {
  let last = '', n = 0, max = 0;
  return {
    push(content) { const s = String(content ?? '').trim(); if (s === last) n++; else { last = s; n = 0; } if (n > max) max = n; },
    get max() { return max; },
    get reached() { return max > OLLAMA_REPEAT_LIMIT; },
  };
}

// One line of llama-server's /v1/chat/completions stream as JSON, or null for
// anything that is not a data event. The token text of an event, or null for
// events that carry none (the role chunk, the finish chunk, the timings chunk):
// only events with text are tokens to Ollama's counter.
export function llamaSse(line) {
  if (!line.startsWith('data: ')) return null; const d = line.slice(6).trim(); if (d === '[DONE]') return null;
  try { return JSON.parse(d); } catch { return null; }
}
export function tokenText(j) { const s = j?.choices?.[0]?.delta?.content; return typeof s === 'string' ? s : null; }

// S6.6: the sampling Ollama 0.40.21 sends to its llama-server for a request
// with temperature 0 and seed 1 (llm/llama_server.go builds it from
// api.DefaultOptions overlaid with the model's params blob). Given that blob,
// llama-server requests sample as the S4 Ollama requests did.
const OLLAMA_DEFAULTS = { top_k: 40, top_p: 0.9, min_p: 0, typical_p: 1, repeat_last_n: 64, repeat_penalty: 1,
  presence_penalty: 0, frequency_penalty: 0, num_keep: 4 };
export function ollamaSampling(params, { ctx, predict }) {
  const o = { ...OLLAMA_DEFAULTS };
  for (const k of Object.keys(o)) if (params?.[k] != null) o[k] = params[k];
  return { max_tokens: predict, temperature: 0, seed: 1, top_k: o.top_k, top_p: o.top_p, min_p: o.min_p,
    typical_p: o.typical_p, repeat_penalty: o.repeat_penalty, repeat_last_n: o.repeat_last_n < 0 ? ctx : o.repeat_last_n,
    presence_penalty: o.presence_penalty, frequency_penalty: o.frequency_penalty, n_keep: o.num_keep };
}
