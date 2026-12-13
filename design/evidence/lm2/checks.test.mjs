// node --test design/evidence/lm2/checks.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkRefactor, fixtureIds, loadFixture, runTests, score, validate } from './checks.mjs';

const root = dirname(fileURLToPath(import.meta.url));
const TASK_LIMIT = 2048;
const TOTAL_LIMIT = 13312;
const AUTOMATED = ['W2', 'W3', 'W4', 'W6', 'W7'];
const PERSON = ['W1', 'W5'];
const fixtures = fixtureIds().map(loadFixture);
const read = (path) => readFileSync(path, 'utf8');
const bytes = (text) => Buffer.byteLength(text, 'utf8');
const lineCount = (text) => text.replace(/\n+$/, '').split('\n').length;

test('every workload has at least three fixtures, each naming a public source', () => {
  for (const workload of [...AUTOMATED, ...PERSON]) {
    const of = fixtures.filter((f) => f.workload === workload);
    assert.ok(of.length >= 3, `${workload} has ${of.length}`);
    assert.equal(new Set(of.map((f) => `${f.repository} ${f.commit} ${f.path}`)).size, of.length, `${workload} repeats a source`);
  }
  for (const f of fixtures) {
    assert.match(f.repository, /^https:\/\/github\.com\/The-Running-Dev\/[\w.-]+$/, f.id);
    assert.match(f.commit, /^[0-9a-f]{40}$/, f.id);
    assert.equal(f.licence, 'MIT', f.id);
    assert.ok(read(join(root, f.licenceFile)).includes(f.copyright), f.id);
  }
});

test('task and excerpt are within the LM1 byte limits', () => {
  for (const f of fixtures) {
    const task = bytes(read(join(f.dir, 'task.txt')));
    const total = task + bytes(read(join(f.dir, 'excerpt.txt')));
    assert.ok(task <= TASK_LIMIT, `${f.id}: task is ${task} bytes`);
    assert.ok(total <= TOTAL_LIMIT, `${f.id}: task + excerpt is ${total} bytes`);
  }
});

test('excerpts are the size the method states', () => {
  for (const f of fixtures) {
    const excerpt = read(join(f.dir, 'excerpt.txt'));
    const range = { W1: [100, 300], W2: [30, 80], W7: [20, 60] }[f.workload];
    if (range) assert.ok(lineCount(excerpt) >= range[0] && lineCount(excerpt) <= range[1], `${f.id}: ${lineCount(excerpt)} lines`);
  }
});

test('W1 and W5 rubrics are marked as scored by a person', () => {
  for (const f of fixtures.filter((f) => PERSON.includes(f.workload))) {
    assert.equal(f.scoredBy, 'person', f.id);
    assert.match(read(join(f.dir, 'rubric.md')), /Scored by a person/, f.id);
    assert.throws(() => score(f.id, ''), /scored by a person/);
  }
});

test('every automated check accepts its known-good answer and rejects its known-bad one', (t) => {
  let accepted = 0;
  let rejected = 0;
  const automated = fixtures.filter((f) => AUTOMATED.includes(f.workload));
  for (const f of automated) {
    const good = score(f.id, read(join(f.dir, 'known-good.txt')));
    const bad = score(f.id, read(join(f.dir, 'known-bad.txt')));
    assert.equal(good.pass, true, `${f.id} good: ${JSON.stringify(good)}`);
    assert.equal(bad.pass, false, `${f.id} bad: ${JSON.stringify(bad)}`);
    accepted += good.pass ? 1 : 0;
    rejected += bad.pass ? 0 : 1;
  }
  t.diagnostic(`known-good accepted: ${accepted}/${automated.length}; known-bad rejected: ${rejected}/${automated.length}`);
});

test('W3: the seeded mutant differs, and the weak known-bad test passes the original but misses it', () => {
  for (const f of fixtures.filter((f) => f.workload === 'W3')) {
    assert.notEqual(read(join(f.dir, 'module.txt')), read(join(f.dir, 'mutant.txt')), f.id);
    assert.deepEqual(score(f.id, read(join(f.dir, 'known-bad.txt'))), { pass: false, original: true, mutantCaught: false }, f.id);
  }
});

test('W7: an unchanged excerpt, and a change outside the named lines, are rejected', () => {
  for (const f of fixtures.filter((f) => f.workload === 'W7')) {
    const excerpt = read(join(f.dir, 'excerpt.txt'));
    const unchanged = checkRefactor(f, excerpt);
    assert.deepEqual([unchanged.contained, unchanged.testsPass, unchanged.pass], [true, true, false], f.id);
    const outside = read(join(f.dir, 'known-good.txt')).replace('```ts\n', '```ts\n// added\n');
    assert.equal(checkRefactor(f, outside).contained, false, f.id);
  }
});

test('generated code cannot write files or start processes', () => {
  for (const source of [
    "import { writeFileSync } from 'node:fs'; writeFileSync('x', 'y');",
    "import { spawnSync } from 'node:child_process'; spawnSync(process.execPath, ['-v']);",
  ]) {
    const run = runTests({ 'a.test.mjs': `import { test } from 'node:test';\n${source}\ntest('t', () => {});` }, 'a.test.mjs');
    assert.equal(run.ok, false);
    assert.match(run.output, /ERR_ACCESS_DENIED/);
  }
  assert.equal(runTests({ 'a.test.mjs': '' }, 'a.test.mjs').ok, false, 'a file with no test is not a pass');
});

test('an unsupported schema keyword is refused, not ignored', () => {
  assert.throws(() => validate({ type: 'string', maxLength: 1 }, 'x'), /maxLength/);
});

test('budget fixtures: an empty excerpt, and a multibyte excerpt that fills the limit', () => {
  const [empty, multibyte] = ['empty', 'multibyte'].map((name) => {
    assert.ok(existsSync(join(root, 'budget', `${name}.json`)));
    return JSON.parse(read(join(root, 'budget', `${name}.json`)));
  });
  assert.equal(empty.excerpt, '');
  assert.ok(bytes(empty.task) <= TASK_LIMIT);
  assert.ok(bytes(multibyte.task) <= TASK_LIMIT);
  assert.equal(bytes(multibyte.task) + bytes(multibyte.excerpt), TOTAL_LIMIT);
  assert.ok(bytes(multibyte.excerpt) > multibyte.excerpt.length * 1.5, 'mostly multibyte');
});
