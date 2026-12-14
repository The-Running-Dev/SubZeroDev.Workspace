// Scores the S9 run records and prints the two LM2 tables, kept separate.
//   node design/evidence/lm2/score.mjs [--screened keys.json] [--person scores.json] [--sheet dir] <run.jsonl>...
// Model-written tests and code (W3, W7) run only for the answer keys listed in
// --screened. Any other W3/W7 answer, and a W1/W5 answer with no person score,
// leaves its fixture pending.
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';
import { fixtureIds, loadFixture, score } from './checks.mjs';

export const answerKey = (fixture, content) => `${fixture}:${createHash('sha256').update(content).digest('hex').slice(0, 12)}`;

const median = (xs) => {
  const s = xs.filter((x) => typeof x === 'number').sort((a, b) => a - b);
  return s.length ? (s[(s.length - 1) >> 1] + s[s.length >> 1]) / 2 : null;
};
const percent = (part, whole) => whole ? `${part}/${whole} (${(100 * part / whole).toFixed(1)}%)` : '-';

// true, false or null (pending).
export function judge(record, { screened = [], person, checker = score }) {
  if (record.outcome !== 'success') return false;
  const { workload } = loadFixture(record.fixture);
  if (workload === 'W1' || workload === 'W5') return person[answerKey(record.fixture, record.content)] ?? null;
  if ((workload === 'W3' || workload === 'W7') && !screened.includes(answerKey(record.fixture, record.content))) return null;
  return checker(record.fixture, record.content).pass;
}

// A fixture passes on 3 of its 5 default-temperature answers without format.
export function fixtureVerdict(verdicts) {
  const passes = verdicts.filter((v) => v === true).length;
  if (passes >= 3) return true;
  return passes + verdicts.filter((v) => v === null).length >= 3 ? null : false;
}

export function summarise(records, options) {
  const requests = records.filter((r) => r.kind === 'request');
  return [...new Set(requests.map((r) => r.model))].map((model) => {
    const all = requests.filter((r) => r.model === model);
    const main = all.filter((r) => r.phase === 'main');
    const fixtures = fixtureIds().map((id) => {
      const mine = main.filter((r) => r.fixture === id);
      const decisive = mine.filter((r) => r.variant === 'default' && !r.withFormat);
      const identical = (variant) => {
        const counts = {};
        for (const r of mine.filter((x) => x.variant === variant && !x.withFormat && x.outcome === 'success')) counts[r.content] = (counts[r.content] ?? 0) + 1;
        return Math.max(0, ...Object.values(counts));
      };
      return { id, workload: loadFixture(id).workload, sent: decisive.length,
        pass: decisive.length === 5 ? fixtureVerdict(decisive.map((r) => judge(r, options))) : null,
        temp0: identical('temp0'), default: identical('default') };
    });
    const w6 = (withFormat) => {
      const done = main.filter((r) => r.variant === 'default' && r.withFormat === withFormat && r.outcome === 'success' && loadFixture(r.fixture).workload === 'W6');
      return [done.filter((r) => (options.checker ?? score)(r.fixture, r.content).valid).length, done.length];
    };
    const T = all.find((r) => r.fixture === 'empty')?.promptTokens ?? null;
    const counted = all.filter((r) => r.promptTokens !== null);
    return { model, fixtures, w6Format: w6(true), w6Plain: w6(false), T,
      overBound: T === null ? null : counted.filter((r) => r.promptTokens > r.inputBytes + T).length,
      thinking: all.filter((r) => r.thinkingChars > 0).length,
      sent: all.length,
      success: all.filter((r) => r.outcome === 'success').length,
      modelFailures: all.filter((r) => r.outcome === 'model-failure'),
      runtimeFailures: all.filter((r) => r.outcome === 'runtime-failure'),
      deviceLost: all.reduce((n, r) => n + (r.deviceLost ?? 0), 0),
      logProblems: all.filter((r) => r.logProblem).length,
      placements: records.filter((r) => r.kind === 'placement' && r.model === model),
      check: all.filter((r) => r.phase === 'check'),
      warmMs: median(main.filter((r) => r.outcome === 'success').map((r) => r.ms)),
      warmTtftMs: median(main.filter((r) => r.outcome === 'success').map((r) => r.ttftMs)),
      tokensPerSecond: median(all.map((r) => r.evalMs ? r.evalTokens / (r.evalMs / 1000) : null)) };
  });
}

export function report(summaries) {
  const table = (head, rows) => [`| ${head.join(' | ')} |`, `|${head.map(() => '---').join('|')}|`, ...rows.map((r) => `| ${r.join(' | ')} |`)].join('\n');
  const names = summaries.map((s) => s.model);
  const row = (label, f) => [label, ...summaries.map(f)];
  const passes = (s, list = s.fixtures) => `${list.filter((f) => f.pass === true).length}/${list.length}`
    + (list.some((f) => f.pass === null) ? ` (${list.filter((f) => f.pass === null).length} pending)` : '');
  const workloads = [...new Set(summaries[0]?.fixtures.map((f) => f.workload))];
  const failures = (list) => Object.entries(list.reduce((n, r) => ({ ...n, [r.category]: (n[r.category] ?? 0) + 1 }), {}))
    .map(([category, n]) => `${category} ${n}`).join(', ') || '0';
  return [
    '## Model correctness', '',
    table(['Measure', ...names], [
      row('Fixtures passed', (s) => passes(s)),
      ...workloads.map((w) => row(w, (s) => passes(s, s.fixtures.filter((f) => f.workload === w)))),
      row('W6 valid with `format`', (s) => percent(...s.w6Format)),
      row('W6 valid without', (s) => percent(...s.w6Plain)),
      row('Results over the byte bound', (s) => s.overBound ?? '-'),
      row('T (empty excerpt, tokens)', (s) => s.T ?? '-'),
      row('Answers with thinking text', (s) => s.thinking),
      row('Fixtures with 5 identical, temperature 0', (s) => `${s.fixtures.filter((f) => f.temp0 === 5).length}/${s.fixtures.length}`),
      row('Fixtures with 5 identical, default', (s) => `${s.fixtures.filter((f) => f.default === 5).length}/${s.fixtures.length}`),
    ]), '',
    '## Operational reliability', '',
    table(['Measure', ...names], [
      row('Complete answers', (s) => percent(s.success, s.sent)),
      row('Model failures', (s) => failures(s.modelFailures)),
      row('Runtime failures', (s) => failures(s.runtimeFailures)),
      row('Device losses', (s) => s.deviceLost),
      row('Requests with an unreadable log window', (s) => s.logProblems),
      row('Placement records with VRAM use', (s) => `${s.placements.filter((p) => p.loaded && !p.cpuOnly).length}/${s.placements.length}`),
      row('Median total time, ms', (s) => s.warmMs ?? '-'),
      row('Median time to first token, ms', (s) => s.warmTtftMs ?? '-'),
      row('Median generated tokens/s', (s) => s.tokensPerSecond?.toFixed(1) ?? '-'),
    ]), '',
    '## Placement and latency by context', '',
    table(['Model', 'Context', 'Request', 'Total ms', 'First token ms', 'Load ms', 'Outcome'],
      summaries.flatMap((s) => s.check.map((r) => [s.model, r.ctx, r.step, r.ms, r.ttftMs ?? '-', r.loadMs ?? '-', r.category]))),
    '',
  ].join('\n');
}

// Each distinct W1/W5 answer once, without the model's name.
export function sheet(records, dir) {
  const answers = new Map();
  for (const r of records) {
    if (r.phase !== 'main' || r.outcome !== 'success' || r.variant !== 'default' || r.withFormat) continue;
    if (['W1', 'W5'].includes(loadFixture(r.fixture).workload)) answers.set(answerKey(r.fixture, r.content), r);
  }
  mkdirSync(dir, { recursive: true });
  const keys = [...answers.keys()].sort();
  writeFileSync(join(dir, 'sheet.md'), keys.map((key) => {
    const r = answers.get(key);
    const rubric = readFileSync(join(loadFixture(r.fixture).dir, 'rubric.md'), 'utf8').trim();
    return `# ${key}\n\n${rubric}\n\n## Answer\n\n~~~~text\n${r.content}\n~~~~\n`;
  }).join('\n'));
  writeFileSync(join(dir, 'scores.template.json'), `${JSON.stringify(Object.fromEntries(keys.map((k) => [k, null])), null, 2)}\n`);
  return keys.length;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const { values: a, positionals } = parseArgs({ allowPositionals: true,
    options: { screened: { type: 'string' }, person: { type: 'string' }, sheet: { type: 'string' } } });
  const records = positionals.flatMap((file) => readFileSync(file, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)));
  const person = a.person ? JSON.parse(readFileSync(a.person, 'utf8')) : {};
  console.log(report(summarise(records, { screened: a.screened ? JSON.parse(readFileSync(a.screened, 'utf8')) : [], person })));
  if (a.sheet) console.error(`${sheet(records, a.sheet)} answers on the scoring sheet`);
}
