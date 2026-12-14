// S11: the Invoke-LocalAI command entry. No real Ollama is contacted. The
// PowerShell function has its own tests in invoke-local-ai.Tests.ps1.
import assert from 'node:assert/strict';
import { execFile, type ChildProcess } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, describe, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const run = promisify(execFile);
const script = (path: string) => fileURLToPath(new URL(path, import.meta.url));

let directory: string;
before(() => { directory = realpathSync(mkdtempSync(join(tmpdir(), 'invoke-local-ai-'))); });
after(() => { rmSync(directory, { recursive: true, force: true }); });

const file = (name: string, content: string | Uint8Array) => {
  const path = join(directory, name);
  writeFileSync(path, content);
  return path;
};

describe('S11.1 permission model', () => {
  // A comma in a name must not split one grant into two.
  for (const [granted, other] of [['granted.txt', 'second.txt'], ['one,two.txt', 'one']]) {
    test(`a grant of ${granted} allows that file and nothing else`, async () => {
      const probe = script('./fixtures/permission-probe.ts');
      const readable = file(granted, 'granted');
      const second = file(other, 'second');
      const { stdout } = await run(process.execPath, [
        '--permission', '--no-warnings',
        ...[probe, script('../scripts/local-inference.ts'), readable].map((path) => `--allow-fs-read=${path}`),
        probe, readable, second,
      ]);
      assert.deepEqual(stdout.trim().split('\n'), [
        'import-own-code allowed',
        'read-granted allowed',
        'read-second ERR_ACCESS_DENIED',
        'list-directory ERR_ACCESS_DENIED',
        'write-new ERR_ACCESS_DENIED',
        'write-granted ERR_ACCESS_DENIED',
        'child-process ERR_ACCESS_DENIED',
        'worker ERR_ACCESS_DENIED',
      ]);
      assert.equal(existsSync(`${second}.new`), false);
    });
  }
});

type Chat = { messages: { content: string }[] };
const chats: Chat[] = [];
let requests = 0;
let server: http.Server;
let url: string;
let reply: Record<string, unknown> = {};
let hang: ((closed: Promise<void>) => void) | undefined;

before(async () => {
  server = http.createServer((request, response) => {
    let text = '';
    requests += 1;
    request.setEncoding('utf8');
    request.on('data', (chunk) => { text += chunk; });
    request.on('end', () => {
      if (request.url === '/api/tags') {
        response.end(JSON.stringify({ models: [{ name: 'fake:1b', digest: 'abc123def456789' }] }));
      } else {
        chats.push(JSON.parse(text) as Chat);
        if (hang) return hang(new Promise((done) => response.on('close', () => done())));
        response.end(JSON.stringify({ done: true, done_reason: 'stop', message: { content: 'the answer ☃' }, ...reply }));
      }
    });
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  url = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
});
after(() => { server.close(); });

type Outcome = { stdout: string; stderr: string; code: number };
let started: ChildProcess;

/** Starts the entry as the PowerShell function does. */
async function invoke(values: Record<string, string>, input = ''): Promise<Outcome> {
  const entry = script('../scripts/invoke-local-ai.ts');
  const readable = [entry, script('../scripts/local-inference.ts'), ...(values.path ? [values.path] : [])];
  const running = run(process.execPath, [
    '--permission', '--no-warnings',
    ...(process.allowedNodeEnvironmentFlags.has('--allow-net') ? ['--allow-net'] : []),
    ...readable.map((path) => `--allow-fs-read=${path}`),
    entry, ...Object.entries({ url, ...values }).map(([name, value]) => `${name}=${value}`),
  ], { env: { ...process.env, CANARY: 'canary-env' } });
  started = running.child;
  started.stdin?.end(input);
  try {
    return { ...await running, code: 0 };
  } catch (error) {
    return error as Outcome;
  }
}

const base = { task: 'Say it', model: 'fake:1b', device: 'CPU' };

async function refused(category: string, values: Record<string, string>, input = ''): Promise<string> {
  const before = requests;
  const { stdout, stderr, code } = await invoke(values, input);
  assert.equal(code, 1);
  assert.equal(stdout, '');
  assert.match(stderr, new RegExp(`^Invoke-LocalAI: ${category}: [^\n]*\n$`));
  assert.equal(requests, before, 'no request reaches the server');
  assert.doesNotMatch(stderr, /canary/);
  return stderr;
}

describe('S11.2 parameters', () => {
  test('each bad value is refused with one line and no request', async () => {
    for (const name of ['task', 'model', 'device']) {
      const values: Record<string, string> = { ...base };
      delete values[name];
      await refused('invalid-arguments', values, 'x');
    }
    await refused('invalid-arguments', { ...base, model: 'big:cloud' }, 'x');
    await refused('invalid-arguments', { ...base, url: 'http://example.com:11434' }, 'x');
    await refused('invalid-arguments', { ...base, device: 'TPU' }, 'x');
    await refused('invalid-arguments', { ...base, contextSize: 'many' }, 'x');
    await refused('invalid-arguments', base, '');
    await refused('invalid-arguments', { ...base, path: file('empty.txt', '') });
  });
});

describe('S11.3 task presets', () => {
  const texts = {
    Summarize: 'Summarise the change in this git diff for a reviewer in at most 8 bullet points. State only what the diff shows.',
    Review: 'Review this code or diff. Report each real defect as one line saying where it is, what is wrong and its effect. Report nothing else. If there is none, reply `No defects found`.',
  };
  for (const [name, text] of Object.entries(texts)) {
    test(`${name} in any case sends its text and names itself`, async () => {
      for (const task of [name, name.toUpperCase(), name.toLowerCase()]) {
        const { stdout } = await invoke({ ...base, task }, 'the diff');
        assert.equal(chats.at(-1)?.messages[1].content, `${text}\n\nthe diff`);
        assert.match(stdout, new RegExp(`\nPreset: ${name}\n`));
      }
    });
  }

  test('anything else is sent as written', async () => {
    for (const task of ['Reviews', 'review this', 'toString']) {
      const { stdout } = await invoke({ ...base, task }, 'x');
      assert.equal(chats.at(-1)?.messages[1].content, `${task}\n\nx`);
      assert.doesNotMatch(stdout, /Preset:/);
    }
  });
});

describe('S11.5 files', () => {
  test('refusals', async () => {
    await refused('file-not-found', { ...base, path: join(directory, 'absent.txt') });
    await refused('not-a-file', { ...base, path: directory });
    await refused('not-text', { ...base, path: file('latin1.txt', Uint8Array.of(0x63, 0xe9)) });
    await refused('not-text', { ...base, path: file('nul.bin', 'a\0b') });
    await refused('input-too-large', { ...base, path: file('big.txt', 'canary'.repeat(3000)) });
    await refused('input-too-large', { ...base, path: file('task.txt', 'x'), task: 'x'.repeat(2049) });
    await refused('invalid-arguments', { ...base, path: file('budget.txt', 'x'), contextSize: 'many' });
  });

  test('a file at the limit is sent without its byte-order mark', async () => {
    const budget = { contextSize: '2048', outputReserve: '512' };
    const room = 2048 - 512 - 1024 - base.task.length;
    const { code } = await invoke({ ...base, ...budget, path: file('bom.txt', `\ufeff${'é'.repeat(room / 2)}`) });
    assert.equal(code, 0);
    assert.equal(chats.at(-1)?.messages[1].content, `Say it\n\n${'é'.repeat(room / 2)}`);
  });
});

describe('S11.6 output', () => {
  test('success prints the label, a blank line and the answer', async () => {
    const outcome = await invoke(base, 'x');
    assert.deepEqual(outcome, {
      stdout: 'Local model: fake:1b (abc123def456)\nUnverified output from a local model.\n\nthe answer ☃\n',
      stderr: '',
      code: 0,
    });
  });

  test('a failure repeats no task, excerpt, file, response or environment text', async () => {
    reply = { done_reason: 'canary-response', message: { content: 'canary-answer' } };
    const path = file('canary.txt', 'canary-file');
    for (const [values, input] of [[{ path }, ''], [{}, 'canary-excerpt']] as const) {
      const { stdout, stderr, code } = await invoke({ ...base, task: 'canary-task', ...values }, input);
      assert.equal(code, 1);
      assert.equal(stdout, '');
      assert.match(stderr, /^Invoke-LocalAI: malformed-response: [^\n]*\n$/);
      assert.doesNotMatch(stderr, /canary/);
    }
    reply = {};
  });

  test('no run adds a file beside the input', async () => {
    const before = readdirSync(directory);
    await invoke({ ...base, path: file(before[0] ?? 'kept.txt', 'x') });
    assert.deepEqual(readdirSync(directory), before.length ? before : ['kept.txt']);
  });
});

describe('S11.7 cancellation', () => {
  // Windows cannot send a signal to one process; there Node gets Ctrl+C from the console.
  test('a signal closes the connection and prints one line', { skip: process.platform === 'win32' }, async () => {
    // Boxed: a bare promise would be adopted, and waited for before the signal.
    const reached = new Promise<{ closed: Promise<void> }>((done) => { hang = (closed) => done({ closed }); });
    const running = invoke(base, 'x');
    const { closed } = await reached;
    started.kill('SIGINT');
    const { stdout, stderr, code } = await running;
    await closed;
    hang = undefined;
    assert.deepEqual([stdout, code], ['', 1]);
    assert.match(stderr, /^Invoke-LocalAI: cancelled: [^\n]*\n$/);
  });
});
