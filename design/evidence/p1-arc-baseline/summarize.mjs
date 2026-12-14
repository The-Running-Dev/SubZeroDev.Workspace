// Summarise bench.mjs JSONL output per runtime, context and phase as a Markdown table.
// node summarize.mjs results-8k.jsonl [results-16k.jsonl ...]
import fs from 'node:fs';
import { qualify, repeatAborts } from './checks.mjs';

const rows = process.argv.slice(2).flatMap(f => fs.readFileSync(f, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)));
const rt = r => r.runtime ?? 'ollama';
const pct = (xs, p) => { const s = xs.filter(x => x != null).sort((a, b) => a - b); return s.length ? s[Math.max(0, Math.ceil(p * s.length) - 1)] : null; };
const sec = ms => ms == null ? '–' : (ms / 1000).toFixed(1);
const groups = new Map();
for (const r of rows.filter(r => r.kind === 'request')) {
  const k = `${rt(r)}|${r.ctx}|${r.phase}`; if (!groups.has(k)) groups.set(k, []); groups.get(k).push(r);
}
const yesNo = xs => xs.length ? (xs.every(Boolean) ? `yes (${xs.length}/${xs.length})` : `no (${xs.filter(Boolean).length}/${xs.length})`) : '–';
console.log('| runtime | ctx | phase | requests | ok | failed (outcome × n) | device-lost lines | latency p50 / p95 / max s | TTFT p50 s | prompt tok | gen tok/s p50 | fully on GPU | CPU only |');
console.log('|---|---|---|---|---|---|---|---|---|---|---|---|---|');
for (const [k, rs] of groups) {
  const [runtime, ctx, phase] = k.split('|');
  const ok = rs.filter(r => r.outcome === 'success');
  const fails = Object.entries(rs.filter(r => r.outcome !== 'success').reduce((m, r) => (m[r.outcome] = (m[r.outcome] ?? 0) + 1, m), {})).map(([o, n]) => `${o} × ${n}`).join(', ') || 'none';
  // A request whose log window could not be read has unknown device loss, never zero.
  const unknown = rs.filter(r => r.deviceLost == null && r.outcome !== 'not_ready').length;
  const lost = rs.reduce((n, r) => n + (r.deviceLost ?? 0), 0);
  const dl = unknown ? `${lost}, unknown for ${unknown}` : lost;
  const ms = rs.map(r => r.ms);
  const same = r => rt(r) === runtime && String(r.ctx) === ctx;
  // Ollama: /api/ps after the phase. llama-server: the offload line of every server start in the run.
  const gpu = runtime === 'ollama'
    ? rows.filter(p => p.kind === 'placement' && same(p) && p.phase === phase).map(p => p.fullyOnGpu)
    : rows.filter(p => p.kind === 'server-start' && same(p)).map(p => p.fullyOnGpu);
  const cpu = rows.filter(p => p.kind === 'placement' && same(p) && p.phase === phase && 'cpuOnly' in p).map(p => p.cpuOnly);
  console.log(`| ${runtime} | ${ctx} | ${phase} | ${rs.length} | ${ok.length} | ${fails} | ${dl} | ${sec(pct(ms, 0.5))} / ${sec(pct(ms, 0.95))} / ${sec(Math.max(...ms))} | ${sec(pct(ok.map(r => r.ttftMs), 0.5))} | ${pct(ok.map(r => r.promptTokens), 0.5) ?? '–'} | ${pct(ok.map(r => r.evalTps), 0.5) ?? '–'} | ${yesNo(gpu)} | ${yesNo(cpu)} |`);
}
const starts = rows.filter(r => r.kind === 'server-start');
if (starts.length) {
  console.log('\n| runtime | ctx | server starts | not ready | after device loss | after timeout | after exit | offloaded | device |\n|---|---|---|---|---|---|---|---|---|');
  for (const key of [...new Set(starts.map(s => `${rt(s)}|${s.ctx}`))]) {
    const ss = starts.filter(s => `${rt(s)}|${s.ctx}` === key), [runtime, ctx] = key.split('|');
    console.log(`| ${runtime} | ${ctx} | ${ss.length} | ${ss.filter(s => !s.ok).length} | ${ss.filter(s => s.reason === 'after-device-loss').length} | ${ss.filter(s => s.reason === 'after-timeout').length} | ${ss.filter(s => s.reason === 'after-exit').length} | ${[...new Set(ss.map(s => s.offloaded))].join(', ')} | ${[...new Set(ss.map(s => s.device))].join(', ')} |`);
  }
}
const pairs = [...new Set(rows.filter(r => r.kind === 'request').map(r => `${rt(r)}|${r.ctx}`))];
if (pairs.length) {
  console.log('\n| runtime | ctx | qualifies | reasons |\n|---|---|---|---|');
  for (const key of pairs) {
    const [runtime, ctx] = key.split('|'), q = qualify(rows, runtime, ctx);
    console.log(`| ${runtime} | ${ctx} | ${q.qualifies ? 'yes' : 'no'} | ${q.reasons.join('; ') || '–'} |`);
  }
}
// llama-server only: the highest count of Ollama's repeat counter in any request (S6).
const maxRepeat = (runtime, ctx) => { const xs = rows.filter(x => x.kind === 'request' && rt(x) === runtime && String(x.ctx) === ctx && x.maxTokenRepeat != null).map(x => x.maxTokenRepeat); return xs.length ? Math.max(...xs) : '–'; };
if (pairs.length) {
  console.log('\n| runtime | ctx | repeat-limit aborts | positions in run order | timeouts | persists to end | highest repeat count |\n|---|---|---|---|---|---|---|');
  for (const key of pairs) {
    const [runtime, ctx] = key.split('|'), r = repeatAborts(rows.filter(x => rt(x) === runtime), ctx);
    console.log(`| ${runtime} | ${ctx} | ${r.count} | ${r.positions.join(', ') || '–'} | ${r.timeouts} | ${r.persistsToEnd ? 'yes' : 'no'} | ${maxRepeat(runtime, ctx)} |`);
  }
}
