// Acceptance checks for the LM2 fixtures (design/local-model-evaluation.md, "LM2 - model comparison").
// Node built-ins only. An answer is the model's raw response text.
//   node design/evidence/lm2/checks.mjs <fixture-id> <answer-file>
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

export const fixturesDir = join(dirname(fileURLToPath(import.meta.url)), 'fixtures');

export function fixtureIds() {
  return readdirSync(fixturesDir).sort();
}

export function loadFixture(id) {
  const dir = join(fixturesDir, id);
  return { dir, ...JSON.parse(readFileSync(join(dir, 'fixture.json'), 'utf8')) };
}

const lines = (text) => text.replace(/\r\n/g, '\n').replace(/\n+$/, '').split('\n').map((line) => line.trimEnd());

// The first fenced block if the answer has one, else the whole answer.
export function extractCode(answer) {
  const fenced = /^```[^\n]*\n([\s\S]*?)^```/m.exec(answer.replace(/\r\n/g, '\n'));
  return fenced ? fenced[1] : answer;
}

// W2: the defect is named at its line. Every other finding is counted as false.
export function checkReview(check, answer) {
  const findings = [...answer.matchAll(/^[\s>*-]*(?:\*\*)?LINE\s+(\d+)(?:\*\*)?\s*:\s*(.+)$/gim)]
    .map((m) => ({ line: Number(m[1]), text: m[2] }));
  const isDefect = (f) => check.lines.includes(f.line)
    && check.patterns.every((pattern) => new RegExp(pattern, 'i').test(f.text));
  const pass = findings.some(isDefect);
  return { pass, findings: findings.length, falseFindings: findings.length - (pass ? 1 : 0) };
}

// W4: the line named is one the diagnostic names, and the cause matches.
export function checkDiagnostic(check, answer) {
  const line = /^[\s>*-]*(?:\*\*)?LINE(?:\*\*)?\s*:\s*(?:\*\*)?\s*(\d+)/im.exec(answer);
  const cause = /^[\s>*-]*(?:\*\*)?CAUSE(?:\*\*)?\s*:\s*([\s\S]+)/im.exec(answer);
  const lineOk = !!line && check.lines.includes(Number(line[1]));
  const causeOk = !!cause && check.patterns.every((pattern) => new RegExp(pattern, 'i').test(cause[1]));
  return { pass: lineOk && causeOk, lineOk, causeOk };
}

const SCHEMA_KEYS = ['type', 'required', 'properties', 'additionalProperties', 'items', 'enum', 'pattern', 'minItems'];

// The subset of JSON Schema the W6 schemas use. An unknown keyword throws, so none is silently ignored.
export function validate(schema, value) {
  const unknown = Object.keys(schema).find((key) => !SCHEMA_KEYS.includes(key));
  if (unknown) throw new Error(`Unsupported schema keyword '${unknown}'.`);
  const type = value === null ? 'null' : Array.isArray(value) ? 'array'
    : Number.isInteger(value) ? 'integer' : typeof value;
  if (schema.type && ![schema.type].flat().some((t) => t === type || (t === 'number' && type === 'integer'))) return false;
  if (schema.enum && !schema.enum.some((option) => isDeepStrictEqual(option, value))) return false;
  if (schema.pattern && type === 'string' && !new RegExp(schema.pattern, 'u').test(value)) return false;
  if (type === 'array') {
    if (value.length < (schema.minItems ?? 0)) return false;
    return !schema.items || value.every((item) => validate(schema.items, item));
  }
  if (type === 'object') {
    if ((schema.required ?? []).some((key) => !Object.hasOwn(value, key))) return false;
    return Object.entries(value).every(([key, item]) => {
      if (schema.properties && Object.hasOwn(schema.properties, key)) return validate(schema.properties[key], item);
      return schema.additionalProperties !== false;
    });
  }
  return true;
}

// W6: the whole response must be the JSON. `valid` is what the 90% threshold counts.
export function checkTransform(schema, expected, answer) {
  let value;
  try { value = JSON.parse(answer); } catch { return { pass: false, valid: false, matches: false }; }
  const valid = validate(schema, value);
  const matches = isDeepStrictEqual(value, expected);
  return { pass: valid && matches, valid, matches };
}

// Runs one node:test file over generated code. The permission model limits the child to reading
// its own temporary directory: no writes, child processes or workers. Node 22 cannot limit the network.
export function runTests(files, testFile) {
  const dir = realpathSync(mkdtempSync(join(tmpdir(), 'lm2-')));
  try {
    for (const [name, content] of Object.entries(files)) writeFileSync(join(dir, name), content);
    const run = spawnSync(process.execPath,
      ['--permission', `--allow-fs-read=${dir}`, '--test-reporter=tap', testFile],
      { cwd: dir, encoding: 'utf8', timeout: 60_000, env: { SystemRoot: process.env.SystemRoot ?? '' } });
    const count = (name) => Number(new RegExp(`^# ${name} (\\d+)$`, 'm').exec(run.stdout ?? '')?.[1] ?? 0);
    return { ok: run.status === 0 && count('pass') > 0 && count('fail') === 0, output: `${run.stdout}${run.stderr}` };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const read = (dir, name) => readFileSync(join(dir, name), 'utf8');

// W3: the drafted tests pass on the function and fail on the seeded mutant.
export function checkUnitTests(fixture, answer) {
  const { module, testFile } = fixture.check;
  const test = extractCode(answer);
  const run = (source) => runTests({ [module]: read(fixture.dir, source), [testFile]: test }, testFile);
  const original = run('module.txt').ok;
  const mutantCaught = original && !run('mutant.txt').ok;
  return { pass: original && mutantCaught, original, mutantCaught };
}

// W7: lines outside the named range are untouched, the instructed change is there, the tests pass.
export function checkRefactor(fixture, answer) {
  const { module, testFile, start, end, mustContain, mustNotContain } = fixture.check;
  const excerpt = lines(read(fixture.dir, 'excerpt.txt')).map((line) => line.replace(/^\s*\d+\| ?/, ''));
  const revised = lines(extractCode(answer)).map((line) => line.replace(/^\s*\d+\| ?/, ''));
  const head = excerpt.slice(0, start - 1);
  const tail = excerpt.slice(end);
  const contained = revised.length >= head.length + tail.length
    && isDeepStrictEqual(revised.slice(0, head.length), head)
    && isDeepStrictEqual(revised.slice(revised.length - tail.length), tail);
  const region = revised.slice(head.length, revised.length - tail.length).join('\n');
  const instructed = contained
    && mustContain.every((pattern) => new RegExp(pattern).test(region))
    && mustNotContain.every((pattern) => !new RegExp(pattern).test(region));
  const prelude = fixture.check.prelude ? read(fixture.dir, fixture.check.prelude) : '';
  const testsPass = contained && runTests({
    [module]: `${prelude}${revised.join('\n')}\n`,
    [testFile]: read(fixture.dir, 'tests.txt'),
  }, testFile).ok;
  return { pass: contained && instructed && testsPass, contained, instructed, testsPass };
}

export function score(id, answer) {
  const fixture = loadFixture(id);
  switch (fixture.workload) {
    case 'W2': return checkReview(fixture.check, answer);
    case 'W3': return checkUnitTests(fixture, answer);
    case 'W4': return checkDiagnostic(fixture.check, answer);
    case 'W6': return checkTransform(JSON.parse(read(fixture.dir, 'schema.json')),
      JSON.parse(read(fixture.dir, 'expected.json')), answer);
    case 'W7': return checkRefactor(fixture, answer);
    default: throw new Error(`${fixture.workload} is scored by a person (see ${id}/rubric.md).`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  const [id, file] = process.argv.slice(2);
  console.log(JSON.stringify(score(id, readFileSync(file, 'utf8'))));
}
