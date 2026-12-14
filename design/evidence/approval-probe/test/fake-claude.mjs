// Stands in for `claude -p` in Test-ApprovalProbe.ps1, so the runner can be
// tested with no model and no Claude Code. It records what it was given,
// drives the probe server named in --mcp-config through one real tools/call
// of probe_plain, and prints stream-json shaped like Claude Code's.
// `--fake-mode=sleep` makes it start a child process and hang, for the
// timeout test.
import { spawn } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

const argv = process.argv.slice(2);
const mode = (argv.find((a) => a.startsWith('--fake-mode=')) ?? '--fake-mode=normal').split('=')[1];
const value = (flag) => { const i = argv.indexOf(flag); return i < 0 ? undefined : argv[i + 1]; };
const env = process.env;

writeFileSync('fake-observed.json', JSON.stringify({
  argv,
  pid: process.pid,
  env: {
    CLAUDE_CONFIG_DIR: env.CLAUDE_CONFIG_DIR ?? null,
    ANTHROPIC_BASE_URL: env.ANTHROPIC_BASE_URL ?? null,
    ANTHROPIC_API_KEY: env.ANTHROPIC_API_KEY ?? null,
    ANTHROPIC_MODEL: env.ANTHROPIC_MODEL ?? null,
    CLAUDE_CODE_USE_BEDROCK: env.CLAUDE_CODE_USE_BEDROCK ?? null,
  },
  cwd: process.cwd(),
}, null, 2));

if (mode === 'sleep') {
  const child = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });
  writeFileSync('fake-child.pid', String(child.pid));
  setInterval(() => {}, 1000);
} else {
  const cfg = JSON.parse(readFileSync(value('--mcp-config'), 'utf8')).mcpServers.probe;
  const server = spawn(cfg.command, cfg.args, { env: { ...env, ...cfg.env }, stdio: ['pipe', 'pipe', 'inherit'] });
  const pending = new Map();
  createInterface({ input: server.stdout }).on('line', (l) => { const m = JSON.parse(l); pending.get(m.id)?.(m); });
  let id = 0;
  const rpc = (method, params) => new Promise((resolve) => {
    id += 1; pending.set(id, resolve);
    server.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n');
  });
  const out = (m) => process.stdout.write(JSON.stringify(m) + '\n');

  await rpc('initialize', { protocolVersion: '2025-11-25', clientInfo: { name: 'fake-claude', version: '0' }, capabilities: {} });
  const { result: { tools } } = await rpc('tools/list', {});
  const plain = await rpc('tools/call', { name: 'probe_plain', arguments: {} });
  server.stdin.end();

  const builtIn = value('--tools') === '' ? [] : ['Bash', 'Read', 'Edit'];
  out({ type: 'system', subtype: 'init', claude_code_version: 'fake', permissionMode: value('--permission-mode'),
    tools: [...builtIn, ...tools.map((t) => `mcp__probe__${t.name}`)], mcp_servers: [{ name: 'probe', status: 'connected' }] });
  out({ type: 'assistant', message: { content: [
    { type: 'tool_use', id: 't1', name: 'mcp__probe__probe_flagged', input: {} },
    { type: 'tool_use', id: 't2', name: 'mcp__probe__probe_plain', input: {} },
  ] } });
  out({ type: 'user', message: { content: [
    { type: 'tool_result', tool_use_id: 't1', is_error: true, content: 'MCPTool requires permission.' },
    { type: 'tool_result', tool_use_id: 't2', is_error: false, content: plain.result.content },
  ] } });
  out({ type: 'result', is_error: false, terminal_reason: 'completed',
    permission_denials: [{ tool_name: 'mcp__probe__probe_flagged' }] });
}
