import assert from 'node:assert/strict';
import test from 'node:test';
import { answerKey, fixtureVerdict, judge, report, summarise } from './score.mjs';

const record = (extra) => ({ kind: 'request', phase: 'main', model: 'm', fixture: 'w4-memorykit-ids', variant: 'default',
  withFormat: false, outcome: 'success', category: 'success', content: 'x', promptTokens: 10, inputBytes: 20,
  thinkingChars: 0, ms: 1, ttftMs: 1, ...extra });

test('a fixture needs 3 passing answers of 5', () => {
  assert.equal(fixtureVerdict([true, true, true, false, false]), true);
  assert.equal(fixtureVerdict([true, true, false, false, false]), false);
  assert.equal(fixtureVerdict([true, true, null, false, false]), null);
});

test('a failed request never passes, and unscored work stays pending', () => {
  assert.equal(judge(record({ outcome: 'runtime-failure' }), { person: {} }), false);
  assert.equal(judge(record({ fixture: 'w5-plugins-confine' }), { person: {} }), null);
  assert.equal(judge(record({ fixture: 'w5-plugins-confine' }), { person: { [answerKey('w5-plugins-confine', 'x')]: true } }), true);
  const code = record({ fixture: 'w7-plugins-retryafter' });
  const checker = () => ({ pass: true });
  assert.equal(judge(code, { person: {}, checker }), null);
  assert.equal(judge(code, { person: {}, checker, screened: [answerKey(code.fixture, code.content)] }), true);
});

test('temperature 0 and format answers do not decide a fixture, and reliability counts every request', () => {
  const checker = (id, content) => ({ pass: content === 'good' });
  const records = [
    record({ phase: 'budget', fixture: 'empty', promptTokens: 5 }),
    ...Array.from({ length: 5 }, () => record({ variant: 'temp0', content: 'good' })),
    ...Array.from({ length: 5 }, () => record({ content: 'bad' })),
    record({ outcome: 'runtime-failure', category: 'timeout', promptTokens: null }),
  ];
  const [s] = summarise(records.slice(0, 11), { person: {}, checker });
  assert.equal(s.fixtures.find((f) => f.id === 'w4-memorykit-ids').pass, false);
  const [t] = summarise(records, { person: {}, checker });
  assert.deepEqual([t.sent, t.success, t.overBound, t.T], [12, 11, 0, 5]);
  assert.match(report([t]), /timeout 1/);
});
