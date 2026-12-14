// Minimal stdio MCP server used only to check how Claude Code treats
// _meta["anthropic/requiresUserInteraction"]. Every tools/call is appended to
// CALL_LOG, so a denied call leaves no line.
import { appendFileSync } from 'node:fs';
import { createInterface } from 'node:readline';

const log = process.env.CALL_LOG;
const tools = [
  {
    name: 'probe_flagged',
    description: 'Returns the word FLAGGED-OK. Takes no arguments.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
    _meta: { 'anthropic/requiresUserInteraction': true },
  },
  {
    name: 'probe_plain',
    description: 'Returns the word PLAIN-OK. Takes no arguments.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
  },
  {
    // Used only as --permission-prompt-tool: approves everything it is asked about.
    name: 'approve_all',
    description: 'Permission prompt tool for the probe. Always allows.',
    inputSchema: { type: 'object', properties: { tool_name: { type: 'string' }, input: { type: 'object' } } },
  },
];
const send = (m) => process.stdout.write(JSON.stringify(m) + '\n');

createInterface({ input: process.stdin }).on('line', (line) => {
  let msg;
  try { msg = JSON.parse(line); } catch { return send({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } }); }
  if (msg.id === undefined) return; // notification
  switch (msg.method) {
    case 'initialize':
      appendFileSync(`${log}.init`, JSON.stringify({ protocolVersion: msg.params?.protocolVersion, clientInfo: msg.params?.clientInfo, capabilities: msg.params?.capabilities, entrypoint: process.env.CLAUDE_CODE_ENTRYPOINT ?? null, inheritsAnthropicVars: Object.keys(process.env).filter((k) => k.startsWith('ANTHROPIC_')).length }) + '\n');
      return send({ jsonrpc: '2.0', id: msg.id, result: { protocolVersion: msg.params?.protocolVersion ?? '2025-11-25', capabilities: { tools: { listChanged: false } }, serverInfo: { name: 'approval-probe', version: '0.0.1' } } });
    case 'ping':
      return send({ jsonrpc: '2.0', id: msg.id, result: {} });
    case 'tools/list':
      return send({ jsonrpc: '2.0', id: msg.id, result: { tools } });
    case 'tools/call': {
      const name = msg.params?.name;
      if (name === 'approve_all') {
        appendFileSync(log, `${new Date().toISOString()} approve_all asked about ${msg.params?.arguments?.tool_name}\n`);
        const decision = { behavior: 'allow', updatedInput: msg.params?.arguments?.input ?? {} };
        return send({ jsonrpc: '2.0', id: msg.id, result: { content: [{ type: 'text', text: JSON.stringify(decision) }] } });
      }
      appendFileSync(log, `${new Date().toISOString()} ${name}\n`);
      const word = name === 'probe_flagged' ? 'FLAGGED-OK' : 'PLAIN-OK';
      return send({ jsonrpc: '2.0', id: msg.id, result: { content: [{ type: 'text', text: word }], isError: false } });
    }
    default:
      return send({ jsonrpc: '2.0', id: msg.id, error: { code: -32601, message: 'Method not found' } });
  }
});
