// The one inference client that the local model tool and the local command share.
// Rules: design/local-model-tool.md (Budget, Failures, Local only) and
// design/local-command.md (Shape). Node built-ins only. It makes at most one
// model-list request and one generation request, never retries, and writes no
// file and nothing to stdout or stderr.
import http from 'node:http';

export type Device = 'GPU' | 'CPU';

export type FailureCategory =
  | 'invalid-arguments' | 'input-too-large' | 'runtime-unavailable' | 'model-missing'
  | 'model-not-local' | 'output-truncated' | 'degenerate-output' | 'runtime-error'
  | 'malformed-response' | 'timeout' | 'cancelled';

export interface AskRequest {
  task: string;
  excerpt: string;
  model: string;
  device: Device;
  ollamaUrl?: string;
  /** C: the context size. */
  contextSize?: number;
  /** R: the most tokens the model may generate. */
  outputReserve?: number;
  /** T: the chat template plus the system message. */
  templateReserve?: number;
  /** One deadline for the whole call, both requests included. */
  timeoutSeconds?: number;
  signal?: AbortSignal;
}

export type Failure = { ok: false; category: FailureCategory; message: string };
export type AskResult = { ok: true; answer: string; model: string; digest: string } | Failure;

export const DEFAULTS = {
  ollamaUrl: 'http://127.0.0.1:11434',
  contextSize: 16384,
  outputReserve: 2048,
  templateReserve: 1024,
  timeoutSeconds: { GPU: 300, CPU: 1200 },
} as const;

export const TASK_LIMIT_BYTES = 2048;
const MIN_CONTEXT = 2048;
const MAX_TIMEOUT_SECONDS = 2_147_483;
const SYSTEM_MESSAGE = 'Do the task using only the excerpt. Reply with the result only, with no preamble.';

// Its own agent with an empty proxy environment: never the global agent, so no
// proxy setting applies to these requests.
const agentOptions = { keepAlive: false, proxyEnv: {} };
const agent = new http.Agent(agentOptions);

type Settings = Required<Omit<AskRequest, 'signal'>> & { name: string };
type Reply = { status: number; text: string } | { error: string };

const fail = (category: FailureCategory, message: string): Failure => ({ ok: false, category, message });

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

const parse = (text: string): unknown => {
  try { return JSON.parse(text); } catch { return undefined; }
};

const isLoopbackUrl = (url: string): boolean => {
  const port = /^http:\/\/(?:127\.0\.0\.1|\[::1\]):(\d{1,5})\/?$/.exec(url)?.[1];
  return port !== undefined && Number(port) >= 1 && Number(port) <= 65535;
};

const positive = (value: number) => Number.isSafeInteger(value) && value > 0;

/** The most bytes the task and excerpt may hold together. */
export const inputLimit = (input: Pick<AskRequest, 'contextSize' | 'outputReserve' | 'templateReserve'>): number =>
  (input.contextSize ?? DEFAULTS.contextSize) - (input.outputReserve ?? DEFAULTS.outputReserve)
  - (input.templateReserve ?? DEFAULTS.templateReserve);

function check(input: AskRequest): Settings | Failure {
  const invalid = (message: string) => fail('invalid-arguments', message);
  const { task, excerpt, model, device } = input;
  if (typeof task !== 'string' || typeof excerpt !== 'string') return invalid('The task and the excerpt must be text.');
  if (device !== 'GPU' && device !== 'CPU') return invalid('The device must be GPU or CPU.');
  if (typeof model !== 'string' || !/^[^\s\p{C}]+$/u.test(model)) return invalid('A model name with no spaces is required.');
  // The tag is after the last path part, so a registry port is not read as one.
  const name = model.slice(model.lastIndexOf('/') + 1).includes(':') ? model : `${model}:latest`;
  if (/[:-]cloud(:latest)?$/i.test(name)) return invalid('Cloud models are refused.');
  const ollamaUrl = input.ollamaUrl ?? DEFAULTS.ollamaUrl;
  if (typeof ollamaUrl !== 'string' || !isLoopbackUrl(ollamaUrl)) {
    return invalid('The Ollama URL must be http://127.0.0.1:<port> or http://[::1]:<port>.');
  }
  const contextSize = input.contextSize ?? DEFAULTS.contextSize;
  const outputReserve = input.outputReserve ?? DEFAULTS.outputReserve;
  const templateReserve = input.templateReserve ?? DEFAULTS.templateReserve;
  const timeoutSeconds = input.timeoutSeconds ?? DEFAULTS.timeoutSeconds[device];
  if (![contextSize, outputReserve, templateReserve, timeoutSeconds].every(positive)) {
    return invalid('The budget settings must be positive whole numbers.');
  }
  if (contextSize < MIN_CONTEXT) return invalid(`The context size must be at least ${MIN_CONTEXT}.`);
  if (timeoutSeconds > MAX_TIMEOUT_SECONDS) return invalid(`The timeout must be at most ${MAX_TIMEOUT_SECONDS} seconds.`);
  const limit = inputLimit(input);
  if (limit <= 0) return invalid('The output and template reserves leave no room for input.');

  const taskBytes = Buffer.byteLength(task);
  if (taskBytes > TASK_LIMIT_BYTES) {
    return fail('input-too-large', `The task is ${taskBytes} bytes; the limit is ${TASK_LIMIT_BYTES}.`);
  }
  const bytes = taskBytes + Buffer.byteLength(excerpt);
  if (bytes > limit) {
    return fail('input-too-large', `The task and excerpt are ${bytes} bytes; the limit is ${limit}.`);
  }
  return { task, excerpt, model, name, device, ollamaUrl, contextSize, outputReserve, templateReserve, timeoutSeconds };
}

// One request. node:http follows no redirect.
function exchange(url: URL, payload: unknown, signal: AbortSignal): Promise<Reply> {
  return new Promise((done) => {
    const failed = (error: NodeJS.ErrnoException) => done({ error: error.code ?? 'error' });
    if (signal.aborted) return done({ error: 'ABORT_ERR' });
    let answered = false;
    const request = http.request(url, {
      agent, signal, method: payload === undefined ? 'GET' : 'POST',
      headers: { 'content-type': 'application/json' },
    }, (response) => {
      answered = true;
      let text = '';
      response.setEncoding('utf8');
      response.on('data', (chunk: string) => { text += chunk; });
      response.on('end', () => done({ status: response.statusCode ?? 0, text }));
      response.on('error', failed);
      // A later call to done is ignored, so this only counts when no 'end' came.
      response.on('close', () => done({ error: 'ECONNRESET' }));
    });
    request.on('error', failed);
    // A '101 Switching Protocols' answer closes with neither a response nor an error.
    request.on('close', () => { if (!answered) done({ error: 'ECONNRESET' }); });
    request.end(payload === undefined ? undefined : JSON.stringify(payload));
  });
}

const connectionFailure = (error: string): Failure => error === 'ECONNREFUSED'
  ? fail('runtime-unavailable', 'Ollama is not listening.')
  : fail('runtime-error', `The connection to Ollama failed (${error}).`);

function localDigest(reply: { status: number; text: string }, name: string): string | Failure {
  if (reply.status !== 200) return fail('runtime-error', `Ollama answered HTTP ${reply.status} to the model list.`);
  const body = parse(reply.text);
  if (!isRecord(body) || !Array.isArray(body.models)) return fail('malformed-response', 'The model list is not readable.');
  const entry = body.models.filter(isRecord).find((model) => model.name === name || model.model === name);
  if (!entry) return fail('model-missing', `The model is not installed. To install it: ollama pull ${name}`);
  if (entry.remote_model || entry.remote_host || typeof entry.digest !== 'string' || !entry.digest) {
    return fail('model-not-local', `Ollama does not list ${name} as a local model.`);
  }
  return entry.digest;
}

function answerOf(reply: { status: number; text: string }, contextSize: number): string | Failure {
  const body = parse(reply.text);
  const error = isRecord(body) && typeof body.error === 'string' ? body.error : '';
  if (/token repeat limit/i.test(error)) return fail('degenerate-output', 'The model repeated itself and Ollama stopped it.');
  if (reply.status === 400 && /context size|too (long|large)/i.test(error)) {
    return fail('input-too-large', 'Ollama refused the prompt as larger than the context.');
  }
  if (reply.status !== 200) return fail('runtime-error', `Ollama answered HTTP ${reply.status}.`);
  if (!isRecord(body)) return fail('malformed-response', 'The answer is not JSON.');
  if (body.error !== undefined) return fail('runtime-error', 'Ollama reported an error.');
  if (body.done !== true) return fail('malformed-response', 'The answer is not complete.');
  const tokens = (Number(body.prompt_eval_count) || 0) + (Number(body.eval_count) || 0);
  if (body.done_reason === 'length' || tokens >= contextSize) return fail('output-truncated', 'The answer was cut short.');
  if (body.done_reason !== 'stop') return fail('malformed-response', 'The answer did not stop normally.');
  const content = isRecord(body.message) ? body.message.content : undefined;
  if (typeof content !== 'string' || content === '') return fail('malformed-response', 'The answer has no content.');
  return content;
}

export async function ask(input: AskRequest): Promise<AskResult> {
  const settings = check(input);
  if ('ok' in settings) return settings;
  const { name, device, contextSize, outputReserve, timeoutSeconds, ollamaUrl } = settings;

  const stop = new AbortController();
  let stopped: Failure | undefined;
  const halt = (failure: Failure) => {
    stopped ??= failure;
    stop.abort();
  };
  const cancel = () => halt(fail('cancelled', 'The call was cancelled.'));
  if (input.signal?.aborted) cancel();
  input.signal?.addEventListener('abort', cancel, { once: true });
  const timer = setTimeout(
    () => halt(fail('timeout', `No answer within ${timeoutSeconds} seconds.`)), timeoutSeconds * 1000);

  try {
    const list = await exchange(new URL('/api/tags', ollamaUrl), undefined, stop.signal);
    if (stopped) return stopped;
    if ('error' in list) return connectionFailure(list.error);
    const digest = localDigest(list, name);
    if (typeof digest !== 'string') return digest;

    const reply = await exchange(new URL('/api/chat', ollamaUrl), {
      // ':local' makes Ollama refuse to run the model remotely.
      model: `${name}:local`,
      stream: false, think: false, truncate: false, shift: false,
      messages: [
        { role: 'system', content: SYSTEM_MESSAGE },
        { role: 'user', content: `${settings.task}\n\n${settings.excerpt}` },
      ],
      options: { num_ctx: contextSize, num_predict: outputReserve, ...(device === 'CPU' ? { num_gpu: 0 } : {}) },
    }, stop.signal);
    if (stopped) return stopped;
    if ('error' in reply) return connectionFailure(reply.error);
    const answer = answerOf(reply, contextSize);
    return typeof answer === 'string' ? { ok: true, answer, model: name, digest } : answer;
  } finally {
    clearTimeout(timer);
    input.signal?.removeEventListener('abort', cancel);
  }
}
