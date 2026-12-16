// Manual, isolated #101 prerequisite check. No real model or LAN acceptance claim.
// Plan: node setup-llm/ai-cluster/tests/qualify-lan-gateway.mjs
// Run:  node setup-llm/ai-cluster/tests/qualify-lan-gateway.mjs --apply
// Exit 2 means the pinned runtime failed the accepted LAN contract.
import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { copyFileSync, mkdtempSync, writeFileSync } from 'node:fs';
import { request as httpRequest } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const images = {
  gateway: 'ghcr.io/berriai/litellm@sha256:e66ca4822ce39747f4e27137370bc426d49432d5f0097ea23dfc4aafa4980aab',
  database: 'postgres:17.7-alpine@sha256:bb377b7239d2774ac8cc76f481596ce96c5a6b5e9d141f6d0a0ee371a6e7c0f2',
  fixture: 'python@sha256:f78d4aeebc7903c6a445e7480e2d765dc0f67e6d235564e66f1f556172e60612',
};
const aliases = ['coding', 'general', 'vision', 'multimodal', 'fast', 'embeddings'];
const routes = ['/v1/models', '/models', '/v1/chat/completions', '/chat/completions', '/v1/embeddings', '/embeddings'];
const args = process.argv.slice(2);
if (args.length > 1 || (args.length === 1 && args[0] !== '--apply')) {
  console.error('Usage: node qualify-lan-gateway.mjs [--apply]');
  process.exit(1);
}
if (!args.length) {
  console.log(JSON.stringify({ apply: false, images, publish: 'random loopback port only',
    scope: 'isolated PostgreSQL, LiteLLM and synthetic backends; no production .env or LAN changes',
    cleanup: 'stop own containers; retain private files, containers and database for inspection' }, null, 2));
  process.exit(0);
}

const root = mkdtempSync(join(tmpdir(), 'workspace101-qualification-'));
// Restrict the directory before generating or persisting any credential.
if (process.platform === 'win32') {
  const acl = `
    $ErrorActionPreference = 'Stop'
    $acl = Get-Acl -LiteralPath $env:WORKSPACE101_PROBE_ROOT
    $acl.SetAccessRuleProtection($true, $false)
    $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($user, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $env:WORKSPACE101_PROBE_ROOT -AclObject $acl
  `;
  try {
    execFileSync('pwsh', ['-NoProfile', '-NonInteractive', '-Command', acl], {
      windowsHide: true, stdio: 'pipe', env: { ...process.env, WORKSPACE101_PROBE_ROOT: root },
    });
  } catch {
    console.error('Could not restrict the qualification directory; no credentials generated.');
    process.exit(1);
  }
}
const project = `workspace101-qualification-${randomBytes(6).toString('hex')}`;
const master = `sk-${randomBytes(32).toString('hex')}`;
const password = randomBytes(32).toString('hex');
const canary = `synthetic-${randomBytes(12).toString('hex')}`;
const report = { images, project, synthetic: true, checks: [], qualified: false };
const write = (name, data) => writeFileSync(join(root, name), data, { mode: 0o600 });
const save = () => write('sanitized-results.json', JSON.stringify(report, null, 2) + '\n');
const check = (name, passed, facts) => { report.checks.push({ name, passed, ...facts }); save(); };
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
function docker(args) {
  try {
    return execFileSync('docker', args, { cwd: root, encoding: 'utf8', windowsHide: true,
      stdio: ['pipe', 'pipe', 'pipe'], maxBuffer: 32 * 1024 * 1024, timeout: 300000 });
  } catch (error) {
    // Docker output can contain credentials. Keep it private, never echo it.
    write('private-docker-error.log', String(error.stdout ?? '') + String(error.stderr ?? ''));
    throw new Error('Docker operation failed; details retained in the private directory.');
  }
}
const compose = (...args) => docker(['compose', '-p', project, '-f', join(root, 'compose.yaml'), ...args]);

write('private.env', `LITELLM_MASTER_KEY=${master}\nDATABASE_URL=postgresql://qualification:${password}@database:5432/qualification\nPOSTGRES_PASSWORD=${password}\n`);
write('config.yaml', `model_list:
${aliases.map(name => `  - model_name: ${name}
    litellm_params:
      model: openai/${name === 'embeddings' ? 'local-embeddings' : 'local-coding'}
      api_base: http://${name === 'embeddings' ? 'embeddings' : 'coding'}:8080/v1
      api_key: synthetic
`).join('')}general_settings:
  master_key: os.environ/LITELLM_MASTER_KEY
  disable_spend_logs: true
  disable_error_logs: true
  user_api_key_cache_ttl: 3
litellm_settings:
  success_callback: []
  failure_callback: []
`);
write('compose.yaml', `services:
  database:
    image: ${images.database}
    env_file: private.env
    environment:
      POSTGRES_USER: qualification
      POSTGRES_DB: qualification
    healthcheck:
      test: [CMD-SHELL, 'pg_isready -U qualification']
      interval: 2s
      retries: 30
  gateway:
    image: ${images.gateway}
    env_file: private.env
    command: ['--config', '/app/qualification.yaml', '--port', '4000', '--num_workers', '1']
    ports: ['127.0.0.1::4000']
    volumes: ['./config.yaml:/app/qualification.yaml:ro']
    depends_on:
      database:
        condition: service_healthy
  coding:
    image: ${images.fixture}
    command: ['python', '/mock.py', '--mode', 'chat', '--port', '8080', '--name', 'local-coding']
    volumes: ['./mock.py:/mock.py:ro']
  embeddings:
    image: ${images.fixture}
    command: ['python', '/mock.py', '--mode', 'embeddings', '--port', '8080', '--name', 'local-embeddings']
    volumes: ['./mock.py:/mock.py:ro']
`);
copyFileSync(fileURLToPath(new URL('./fixtures/mock-openai-backend.py', import.meta.url)), join(root, 'mock.py'));

let started = false;
try {
  started = true; // Also stop a partially created project if compose up fails.
  compose('up', '-d');
  const gateway = compose('ps', '-q', 'gateway').trim();
  const database = compose('ps', '-q', 'database').trim();
  const publish = compose('port', 'gateway', '4000').trim();
  if (!/^127\.0\.0\.1:\d+$/.test(publish)) throw new Error('Unexpected non-loopback publication.');
  const endpoint = `http://${publish}`;
  // Direct HTTP ignores proxy environment variables and never follows redirects.
  function request(path, key, body) {
    return new Promise((resolve, reject) => {
      const req = httpRequest(endpoint + path, { method: body === undefined ? 'GET' : 'POST',
        agent: false, headers: { ...(key ? { Authorization: `Bearer ${key}` } : {}), 'Content-Type': 'application/json' } }, res => {
        let text = '';
        res.setEncoding('utf8');
        res.on('data', chunk => {
          text += chunk;
          if (text.length > 1024 * 1024) req.destroy(new Error('Response too large.'));
        });
        res.on('error', reject);
        res.on('end', () => {
          let data = {};
          try { data = JSON.parse(text); } catch { /* Status still recorded. */ }
          resolve({ status: res.statusCode, data });
        });
      });
      req.setTimeout(15000, () => req.destroy(new Error('Request timed out.')));
      req.on('error', reject);
      req.end(body === undefined ? undefined : JSON.stringify(body));
    });
  }
  let ready = false;
  for (let n = 0; n < 150; n++) {
    try { if ((await request('/health/liveliness', master)).status === 200) { ready = true; break; } } catch {}
    await sleep(2000);
  }
  check('loopback-ready', ready, { endpoint });
  if (!ready) throw new Error('Gateway startup timeout.');
  const before = docker(['inspect', '--format', '{{.State.StartedAt}}', gateway]).trim();
  const issued = await request('/key/generate', master, { key_alias: 'qualification', models: aliases,
    allowed_routes: routes });
  if (issued.status !== 200 || typeof issued.data.key !== 'string') throw new Error('Key generation failed.');
  const key = issued.data.key;
  check('no-expiry', issued.data.expires === null, { status: issued.status });
  for (const [name, path, credential] of [
    ['missing-key-denied', '/v1/models', null], ['invalid-key-denied', '/v1/models', 'sk-invalid'],
    ['admin-denied', '/key/list', key],
  ]) {
    const r = await request(path, credential);
    check(name, [401, 403].includes(r.status), { status: r.status });
  }
  const models = await request('/v1/models', key);
  const actual = (models.data.data ?? []).map(item => item.id).sort();
  check('six-aliases', models.status === 200 && JSON.stringify(actual) === JSON.stringify([...aliases].sort()), { aliases: actual });
  const constrained = await request('/key/generate', master, { key_alias: 'ip-denial', models: aliases,
    allowed_routes: routes, allowed_ips: ['203.0.113.254'] });
  if (constrained.status !== 200 || typeof constrained.data.key !== 'string') throw new Error('IP probe key generation failed.');
  const ipProbe = await request('/v1/models', constrained.data.key);
  check('per-key-ip-filter', [401, 403].includes(ipProbe.status), {
    status: ipProbe.status, configuredAllowedIp: '203.0.113.254', returnedAllowedIps: constrained.data.allowed_ips ?? null,
  });
  const chat = await request('/v1/chat/completions', key, { model: 'coding', messages: [{ role: 'user', content: canary }], max_tokens: 32 });
  check('synthetic-chat', chat.status === 200 && !!chat.data.choices?.[0]?.message?.content, { status: chat.status });
  const embedding = await request('/v1/embeddings', key, { model: 'embeddings', input: canary });
  const vector = embedding.data.data?.[0]?.embedding;
  check('synthetic-embeddings', embedding.status === 200 && Array.isArray(vector) && vector.length === 8 && vector.every(Number.isFinite),
    { status: embedding.status, dimensions: vector?.length ?? 0 });
  const denied = await request('/v1/chat/completions', key, { model: 'cloud-alias', messages: [{ role: 'user', content: 'synthetic' }] });
  check('unlisted-model-denied', [401, 403].includes(denied.status), { status: denied.status });
  const revokedAt = Date.now();
  const blocked = await request('/key/block', master, { key });
  let rejection;
  for (let n = 0; n < 10; n++) {
    const r = await request('/v1/models', key);
    if ([401, 403].includes(r.status)) { rejection = { status: r.status, elapsedMs: Date.now() - revokedAt }; break; }
    await sleep(1000);
  }
  const after = docker(['inspect', '--format', '{{.State.StartedAt}}', gateway]).trim();
  check('revocation-without-restart', blocked.status === 200 && !!rejection && rejection.elapsedMs < 10000 && before === after,
    { ...rejection, unchangedStart: before === after });
  const dump = docker(['exec', database, 'pg_dump', '-U', 'qualification', '--inserts', 'qualification']);
  const logs = compose('logs', '--no-color');
  check('content-canary-absent', !dump.includes(canary) && !logs.includes(canary),
    { databaseContains: dump.includes(canary), logsContain: logs.includes(canary) });
  report.observedSourceAddresses = [...new Set([...logs.matchAll(/([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+):[0-9]+ - "(?:GET|POST)/g)].map(match => match[1]))];
  report.qualified = report.checks.every(item => item.passed);
  process.exitCode = report.qualified ? 0 : 2;
} catch {
  report.error = 'Qualification could not complete; inspect the retained private project.';
  process.exitCode = 1;
} finally {
  if (started) {
    try { compose('stop'); report.stopped = true; }
    catch { report.stopped = false; report.qualified = false; process.exitCode = 1; }
  }
  save();
  console.log(JSON.stringify({ ...report, retainedDirectory: root }, null, 2));
}
