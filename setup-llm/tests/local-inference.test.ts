// S10: the shared local inference client, against a fake loopback Ollama that
// records every request. No real Ollama is contacted.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { afterEach, beforeEach, describe, test } from 'node:test';
import { promisify } from 'node:util';
import { ask, type AskRequest, type AskResult, type FailureCategory } from '../scripts/local-inference.ts';

const modulePath = new URL('../scripts/local-inference.ts', import.meta.url);
const run = promisify(execFile);

type Seen = { method: string; path: string; body: any; closedEarly: Promise<void> };
type Behaviour = (response: http.ServerResponse) => void;

const json = (status: number, body: unknown, headers: Record<string, string> = {}): Behaviour => (response) => {
  response.writeHead(status, { 'content-type': 'application/json', ...headers });
  response.end(typeof body === 'string' ? body : JSON.stringify(body));
};
const local = { name: 'fake:1b', model: 'fake:1b', digest: 'abc123def456789' };
const good = {
  done: true, done_reason: 'stop', prompt_eval_count: 20, eval_count: 5,
  message: { role: 'assistant', content: 'the answer', thinking: 'private thoughts' },
};

async function listen(server: http.Server, host = '127.0.0.1'): Promise<number> {
  await new Promise<void>((done) => server.listen(0, host, done));
  return (server.address() as AddressInfo).port;
}

const close = (server: http.Server) => {
  server.closeAllConnections();
  return new Promise((done) => server.close(done));
};

async function fakeOllama(host = '127.0.0.1') {
  const fake = {
    seen: [] as Seen[],
    tags: json(200, { models: [local] }),
    chat: json(200, good),
    url: '',
    server: http.createServer((request, response) => {
      let text = '';
      const closedEarly = new Promise<void>((done) => {
        response.on('close', () => { if (!response.writableFinished) done(); });
      });
      request.on('data', (chunk) => { text += chunk; });
      request.on('end', () => {
        fake.seen.push({ method: request.method!, path: request.url!, body: text && JSON.parse(text), closedEarly });
        (request.url === '/api/tags' ? fake.tags : fake.chat)(response);
      });
    }),
    paths: () => fake.seen.map((entry) => entry.path),
  };
  const port = await listen(fake.server, host);
  fake.url = `http://${host.includes(':') ? `[${host}]` : host}:${port}`;
  return fake;
}

let fake: Awaited<ReturnType<typeof fakeOllama>>;
beforeEach(async () => { fake = await fakeOllama(); });
afterEach(async () => { await close(fake.server); });

const request = (changes: Partial<AskRequest> = {}): AskRequest =>
  ({ task: 'Summarise.', excerpt: 'Some text.', model: 'fake:1b', device: 'CPU', ollamaUrl: fake.url, ...changes });

const categoryOf = (result: AskResult) => (result.ok ? 'success' : result.category);
const BOTH = ['/api/tags', '/api/chat'];

async function refused(changes: Partial<AskRequest>, category: FailureCategory) {
  const result = await ask(request(changes));
  assert.equal(categoryOf(result), category, JSON.stringify(changes).slice(0, 80));
  assert.deepEqual(fake.paths(), [], 'no request reaches Ollama');
  return result;
}

describe('S10.1 module', () => {
  test('imports only Node built-ins and holds no MCP or PowerShell code', () => {
    const source = readFileSync(modulePath, 'utf8');
    const imports = [...source.matchAll(/(?:from|import\()\s*'([^']+)'/g)].map((match) => match[1]);
    assert.deepEqual(imports, ['node:http']);
    assert.doesNotMatch(source, /child_process|modelcontextprotocol|pwsh|powershell/i);
  });
});

describe('S10.2 request', () => {
  test('a success makes the model list request and one generation request', async () => {
    const result = await ask(request());
    assert.equal(categoryOf(result), 'success');
    assert.deepEqual(fake.seen.map(({ method, path }) => [method, path]), [['GET', '/api/tags'], ['POST', '/api/chat']]);
    assert.deepEqual(fake.seen[1].body, {
      model: 'fake:1b:local', stream: false, think: false, truncate: false, shift: false,
      messages: [
        { role: 'system', content: 'Do the task using only the excerpt. Reply with the result only, with no preamble.' },
        { role: 'user', content: 'Summarise.\n\nSome text.' },
      ],
      options: { num_ctx: 16384, num_predict: 2048, num_gpu: 0 },
    });
  });

  test('the GPU sets no num_gpu, and C and R come from the settings', async () => {
    await ask(request({ device: 'GPU', contextSize: 4096, outputReserve: 512, templateReserve: 100 }));
    assert.deepEqual(fake.seen[1].body.options, { num_ctx: 4096, num_predict: 512 });
  });

  test('a tagless name gets :latest, and a registry port is not a tag', async () => {
    for (const [given, name] of [['fake', 'fake:latest'], ['host:5000/fake', 'host:5000/fake:latest']]) {
      fake.seen.length = 0;
      fake.tags = json(200, { models: [{ name, digest: 'd1' }] });
      assert.equal(categoryOf(await ask(request({ model: given }))), 'success');
      assert.equal(fake.seen[1].body.model, `${name}:local`);
    }
  });
});

describe('S10.3 budget', () => {
  const LIMIT = 16384 - 2048 - 1024;

  test('an oversized task, an over-limit input and a multibyte overflow are refused whole', async () => {
    const task = await refused({ task: 'x'.repeat(2049) }, 'input-too-large');
    assert.match((task as { message: string }).message, /2049 bytes; the limit is 2048/);
    const combined = await refused({ task: 'x'.repeat(100), excerpt: 'x'.repeat(LIMIT - 99) }, 'input-too-large');
    assert.match((combined as { message: string }).message, /13313 bytes; the limit is 13312/);
    const excerpt = 'é'.repeat(LIMIT / 2 + 1);
    assert.ok(excerpt.length < LIMIT, 'it fits in characters, not in bytes');
    await refused({ task: '', excerpt }, 'input-too-large');
  });

  test('exactly at each limit goes ahead', async () => {
    const result = await ask(request({ task: 'x'.repeat(2048), excerpt: 'é'.repeat((LIMIT - 2048) / 2) }));
    assert.equal(categoryOf(result), 'success');
    assert.deepEqual(fake.paths(), BOTH);
  });

  test('bad settings are invalid-arguments', async () => {
    const bad: Partial<AskRequest>[] = [
      { task: 1 as never }, { excerpt: undefined as never }, { device: 'TPU' as never }, { model: '' },
      { model: 'two words' }, { contextSize: 2047 }, { outputReserve: 0 }, { templateReserve: 1.5 },
      { timeoutSeconds: -1 }, { timeoutSeconds: 3_000_000 }, { outputReserve: 16384 },
    ];
    for (const changes of bad) await refused(changes, 'invalid-arguments');
  });
});

describe('S10.4 local only', () => {
  test('any URL but a literal loopback address with a port is refused', async () => {
    const { port } = new URL(fake.url);
    const urls = [
      `https://127.0.0.1:${port}`, `http://localhost:${port}`, `http://192.168.1.10:${port}`,
      `http://127.1:${port}`, `http://user@127.0.0.1:${port}`, `http://127.0.0.1:${port}/api`,
      'http://127.0.0.1', 'http://[::1]', 'http://127.0.0.1:0', 'http://127.0.0.1:65536', '',
    ];
    for (const ollamaUrl of urls) await refused({ ollamaUrl }, 'invalid-arguments');
  });

  test('[::1] with a port is accepted', async () => {
    const six = await fakeOllama('::1');
    try {
      assert.equal(categoryOf(await ask(request({ ollamaUrl: six.url }))), 'success');
      assert.deepEqual(six.paths(), BOTH);
    } finally {
      await close(six.server);
    }
  });

  test('a cloud model name is refused', async () => {
    for (const model of ['x:cloud', 'x:120b-cloud', 'x-cloud', 'X:CLOUD']) await refused({ model }, 'invalid-arguments');
  });

  test('a listed model that is remote or has no digest is refused after the model list only', async () => {
    const entries = [{ ...local, remote_model: 'big' }, { ...local, remote_host: 'https://example.invalid' },
      { name: 'fake:1b' }, { name: 'fake:1b', digest: '' }];
    for (const entry of entries) {
      fake.seen.length = 0;
      fake.tags = json(200, { models: [entry] });
      assert.equal(categoryOf(await ask(request())), 'model-not-local');
      assert.deepEqual(fake.paths(), ['/api/tags']);
    }
  });

  test('a redirect is followed nowhere', async () => {
    const trap = await fakeOllama();
    try {
      for (const stage of ['tags', 'chat'] as const) {
        fake.seen.length = 0;
        fake.tags = json(200, { models: [local] });
        fake[stage] = json(307, '', { location: `${trap.url}/api/${stage}` });
        assert.equal(categoryOf(await ask(request())), 'runtime-error');
        assert.deepEqual(fake.paths(), stage === 'tags' ? ['/api/tags'] : BOTH);
      }
      assert.deepEqual(trap.paths(), []);
    } finally {
      await close(trap.server);
    }
  });

  // LM1.2's counting proxy. Node reads the proxy settings at start-up, so each
  // case is a child process.
  const envProxy = process.allowedNodeEnvironmentFlags.has('--use-env-proxy');
  const call = `const { ask } = await import(process.argv[1]);
    const result = await ask({ task: 't', excerpt: 'e', model: 'fake:1b', device: 'CPU', ollamaUrl: process.argv[2] });
    process.exitCode = result.ok ? 0 : 1;`;
  const globalAgent = `const http = await import('node:http');
    await new Promise((done) => http.get(process.argv[2] + '/api/tags', (r) => r.resume().on('end', done)));`;

  async function throughProxy(script: string, flags: string[], extra: Record<string, string>) {
    let proxied = 0;
    const proxy = http.createServer((_, response) => { proxied++; response.writeHead(502).end(); });
    proxy.on('connect', (_, socket) => { proxied++; socket.destroy(); });
    const url = `http://127.0.0.1:${await listen(proxy)}`;
    const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !/proxy/i.test(name)));
    try {
      await run(process.execPath, ['--no-warnings', ...flags, '--input-type=module', '-e', script, modulePath.href, fake.url],
        { env: { ...env, HTTP_PROXY: url, HTTPS_PROXY: url, NO_PROXY: '', ...extra }, timeout: 30_000 });
    } finally {
      await close(proxy);
    }
    return proxied;
  }

  test('no request reaches a proxy', async () => {
    const cases: [string[], Record<string, string>][] = [[[], {}], [[], { NODE_USE_ENV_PROXY: '1' }]];
    if (envProxy) cases.push([['--use-env-proxy'], {}]);
    for (const [flags, env] of cases) {
      fake.seen.length = 0;
      assert.equal(await throughProxy(call, flags, env), 0, JSON.stringify([flags, env]));
      assert.deepEqual(fake.paths(), BOTH);
    }
  });

  test('control: the proxy counts a global agent request', {
    skip: envProxy ? false : 'this Node has no environment proxy support, so nothing can be proxied',
  }, async () => {
    // The proxy answers 502, so the fake sees nothing.
    assert.equal(await throughProxy(globalAgent, [], { NODE_USE_ENV_PROXY: '1' }), 1);
    assert.deepEqual(fake.paths(), []);
  });
});

const reset: Behaviour = (response) => {
  response.writeHead(200, { 'content-type': 'application/json' });
  response.write('{"done":', () => response.socket!.resetAndDestroy());
};
const chatCases: [string, Behaviour, FailureCategory][] = [
  ['context refusal', json(400, { error: 'request (3016 tokens) exceeds the available context size (2048 tokens)' }), 'input-too-large'],
  ['another 400', json(400, { error: 'use either :local or :cloud, not both' }), 'runtime-error'],
  ['done_reason length', json(200, { ...good, done_reason: 'length' }), 'output-truncated'],
  ['token sum reaching C', json(200, { ...good, prompt_eval_count: 16000, eval_count: 384 }), 'output-truncated'],
  ['token repeat', json(500, { error: 'prediction aborted, token repeat limit reached' }), 'degenerate-output'],
  ['device loss', json(500, { error: 'vk::DeviceLostError' }), 'runtime-error'],
  ['model gone', json(404, { error: 'not found' }), 'runtime-error'],
  ['error in a 200', json(200, { error: 'something' }), 'runtime-error'],
  ['reset mid-response', reset, 'runtime-error'],
  ['reset before a response', (response) => response.socket!.resetAndDestroy(), 'runtime-error'],
  ['not JSON', json(200, 'nonsense'), 'malformed-response'],
  ['not done', json(200, { ...good, done: false }), 'malformed-response'],
  ['another done_reason', json(200, { ...good, done_reason: 'load' }), 'malformed-response'],
  ['missing content', json(200, { ...good, message: {} }), 'malformed-response'],
  ['empty content', json(200, { ...good, message: { content: '' } }), 'malformed-response'],
  ['switching protocols', (response) => response.socket!.end(
    'HTTP/1.1 101 Switching Protocols\r\nUpgrade: x\r\nConnection: Upgrade\r\n\r\n'), 'runtime-error'],
];
describe('S10.5 outcomes', () => {
  test('a success carries the model and digest, and drops thinking text', async () => {
    assert.deepEqual(await ask(request()), { ok: true, answer: 'the answer', model: 'fake:1b', digest: local.digest });
  });

  async function nextCallSucceeds() {
    fake.seen.length = 0;
    fake.tags = json(200, { models: [local] });
    fake.chat = json(200, good);
    assert.equal(categoryOf(await ask(request())), 'success');
    assert.deepEqual(fake.paths(), BOTH);
  }

  for (const [label, behaviour, category] of chatCases) {
    test(`${label}: ${category}`, { timeout: 10_000 }, async () => {
      fake.chat = behaviour;
      assert.equal(categoryOf(await ask(request())), category);
      assert.deepEqual(fake.paths(), BOTH);
      await nextCallSucceeds();
    });
  }

  test('a model list that is not readable is malformed-response, and an HTTP error runtime-error', async () => {
    for (const [behaviour, category] of [[json(200, 'nonsense'), 'malformed-response'], [json(500, {}), 'runtime-error']] as const) {
      fake.seen.length = 0;
      fake.tags = behaviour;
      assert.equal(categoryOf(await ask(request())), category);
      assert.deepEqual(fake.paths(), ['/api/tags']);
    }
    await nextCallSucceeds();
  });

  test('a missing model gives the pull command and pulls nothing', async () => {
    fake.tags = json(200, { models: [] });
    const result = await ask(request());
    assert.equal(categoryOf(result), 'model-missing');
    assert.match((result as { message: string }).message, /ollama pull fake:1b$/);
    assert.deepEqual(fake.paths(), ['/api/tags']);
    await nextCallSucceeds();
  });

  test('nothing listening is runtime-unavailable', async () => {
    const gone = await fakeOllama();
    await close(gone.server);
    assert.equal(categoryOf(await ask(request({ ollamaUrl: gone.url }))), 'runtime-unavailable');
    assert.deepEqual(fake.paths(), []);
    await nextCallSucceeds();
  });

  for (const stage of ['tags', 'chat'] as const) {
    test(`a deadline passed during the ${stage} request is timeout and closes it`, { timeout: 10_000 }, async () => {
      fake[stage] = () => {};
      assert.equal(categoryOf(await ask(request({ timeoutSeconds: 1 }))), 'timeout');
      assert.deepEqual(fake.paths(), stage === 'tags' ? ['/api/tags'] : BOTH);
      await fake.seen.at(-1)!.closedEarly;
      await nextCallSucceeds();
    });
  }

  test('a cancelled call closes its connection', { timeout: 10_000 }, async () => {
    const cancel = new AbortController();
    fake.chat = () => cancel.abort();
    assert.equal(categoryOf(await ask(request({ signal: cancel.signal }))), 'cancelled');
    assert.deepEqual(fake.paths(), BOTH);
    await fake.seen.at(-1)!.closedEarly;
    await nextCallSucceeds();
  });

  test('a call cancelled before it starts sends nothing', async () => {
    await refused({ signal: AbortSignal.abort() }, 'cancelled');
  });

  test('no failure message holds the task, excerpt or response text', async () => {
    const secret = { task: 'TASK-CANARY', excerpt: 'EXCERPT-CANARY' };
    for (const behaviour of [json(500, { error: 'RESPONSE-CANARY' }), json(200, 'RESPONSE-CANARY'),
      json(200, { error: 'RESPONSE-CANARY' })]) {
      fake.chat = behaviour;
      assert.doesNotMatch(JSON.stringify(await ask(request(secret))), /CANARY/);
    }
  });
});

describe('S10.6 no files, no logging', () => {
  // The child may read but not write any file, so an attempted write fails.
  // Newer Node versions also deny the network unless it is allowed.
  const net = process.allowedNodeEnvironmentFlags.has('--allow-net') ? ['--allow-net'] : [];
  const permission = process.allowedNodeEnvironmentFlags.has('--permission') ? '--permission' : '--experimental-permission';
  const sandbox = ['--no-warnings', permission, '--allow-fs-read=*', ...net, '--input-type=module', '-e'];

  test('the module has no means to print or to write a file', () => {
    // With node:http as its only import (S10.1), these are the ways left.
    assert.doesNotMatch(readFileSync(modulePath, 'utf8'), /console\.|process\.|require\(|getBuiltinModule|import\(/);
  });

  test('every outcome runs with file writes denied and prints nothing', async () => {
    const behaviours = [json(200, good), ...chatCases.map(([, behaviour]) => behaviour)];
    const calls = behaviours.length;
    fake.chat = (response) => behaviours.shift()!(response);
    const script = `const { ask } = await import(process.argv[1]);
      const base = { task: 't', excerpt: 'e', model: 'fake:1b', device: 'CPU', ollamaUrl: process.argv[2] };
      let succeeded = 0;
      for (let i = 0; i < Number(process.argv[3]); i++) succeeded += (await ask(base)).ok;
      for (const changes of [{ model: 'absent:1b' }, { ollamaUrl: 'http://localhost:1' }, { task: 'x'.repeat(3000) },
        { signal: AbortSignal.abort() }, { ollamaUrl: 'http://127.0.0.1:1' }]) {
        succeeded += (await ask({ ...base, ...changes })).ok;
      }
      process.exitCode = succeeded === 1 ? 0 : 1;`;
    const { stdout, stderr } = await run(
      process.execPath, [...sandbox, script, modulePath.href, fake.url, String(calls)], { timeout: 30_000 });
    assert.equal(stdout, '');
    assert.equal(stderr, '');
    assert.deepEqual(fake.paths(), [...Array(calls).fill(BOTH).flat(), '/api/tags']);
  });

  test('control: the same child cannot write a file', async () => {
    const directory = mkdtempSync(join(tmpdir(), 's10-'));
    try {
      const script = `(await import('node:fs')).writeFileSync(process.argv[1], 'x');`;
      await assert.rejects(run(process.execPath, [...sandbox, script, join(directory, 'file')]), /ERR_ACCESS_DENIED/);
    } finally {
      rmSync(directory, { recursive: true, force: true });
    }
  });
});
