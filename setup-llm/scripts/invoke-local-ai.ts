// The entry behind Invoke-LocalAI (design/local-command.md). The PowerShell
// function starts it under Node's permission model. It takes `name=value`
// arguments, reads the excerpt from the named file or from standard input,
// calls the shared client once, and prints the answer or one failure line.
import { readFileSync, statSync } from 'node:fs';
import { ask, inputLimit, type AskRequest, type Device, type FailureCategory } from './local-inference.ts';

type Category = FailureCategory | 'file-not-found' | 'not-a-file' | 'not-text';

/** A preset's text changes only with design/local-command.md, *Task*. */
const PRESETS: Record<string, string> = {
  Summarize: 'Summarise the change in this git diff for a reviewer in at most 8 bullet points. State only what the diff shows.',
  Review: 'Review this code or diff. Report each real defect as one line saying where it is, what is wrong and its effect. '
    + 'Report nothing else. If there is none, reply `No defects found`.',
};

class Refusal extends Error {
  category: Category;
  constructor(category: Category, message: string) {
    super(message);
    this.category = category;
  }
}

function fileText(path: string, limit: number): string {
  let bytes: Buffer;
  try {
    const stats = statSync(path);
    if (!stats.isFile()) throw new Refusal('not-a-file', 'The path is not a regular file.');
    // Checked before reading, so none of an oversized file is read. A byte-order
    // mark is dropped, so it is allowed for; the client checks the text itself.
    if (stats.size > limit + 3) {
      throw new Refusal('input-too-large', `The file is ${stats.size} bytes; the limit left for it is ${limit}.`);
    }
    bytes = readFileSync(path);
  } catch (error) {
    if (error instanceof Refusal) throw error;
    const missing = (error as NodeJS.ErrnoException).code === 'ENOENT';
    throw new Refusal(missing ? 'file-not-found' : 'runtime-error',
      missing ? 'The file does not exist.' : 'The file could not be read.');
  }
  let text: string;
  try {
    // The decoder drops a leading byte-order mark.
    text = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  } catch {
    throw new Refusal('not-text', 'The file is not UTF-8.');
  }
  if (text.includes('\0')) throw new Refusal('not-text', 'The file holds a NUL byte.');
  return text;
}

async function standardInput(): Promise<string> {
  const chunks: Buffer[] = [];
  for await (const chunk of process.stdin) chunks.push(chunk as Buffer);
  return Buffer.concat(chunks).toString('utf8');
}

// Ctrl+C reaches this process too, so it answers for itself.
const cancel = new AbortController();
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP', 'SIGBREAK'] as const) process.on(signal, () => cancel.abort());

async function main(): Promise<string> {
  const given = new Map(process.argv.slice(2).map((argument) => {
    const split = argument.indexOf('=');
    return [argument.slice(0, split), argument.slice(split + 1)];
  }));
  const [task, model, device] = ['task', 'model', 'device'].map((name) => given.get(name));
  if (!task?.trim() || !model || !device) {
    throw new Refusal('invalid-arguments', '-Task, -Model and -Device are all required.');
  }
  const preset = Object.keys(PRESETS).find((name) => name.toLowerCase() === task.toLowerCase());
  const number = (name: string) => (given.has(name) ? Number(given.get(name)) : undefined);
  const settings: Omit<AskRequest, 'excerpt'> = {
    task: preset ? PRESETS[preset] : task,
    model,
    device: device.toUpperCase() as Device,
    ollamaUrl: given.get('url'),
    contextSize: number('contextSize'),
    outputReserve: number('outputReserve'),
    timeoutSeconds: number('timeoutSeconds'),
  };

  const path = given.get('path');
  // No room left, or a budget that is not a number: the client refuses the call
  // before any request, so the file is not read.
  const room = inputLimit(settings) - Buffer.byteLength(settings.task);
  const excerpt = path === undefined ? await standardInput() : room >= 0 ? fileText(path, room) : 'unread';
  if (excerpt === '') throw new Refusal('invalid-arguments', 'The input is empty.');

  const result = await ask({ ...settings, excerpt, signal: cancel.signal });
  if (!result.ok) throw new Refusal(result.category, result.message);
  return [
    `Local model: ${result.model} (${result.digest.slice(0, 12)})`,
    'Unverified output from a local model.',
    ...(preset ? [`Preset: ${preset}`] : []),
    '',
    result.answer,
    '',
  ].join('\n');
}

try {
  process.stdout.write(await main());
} catch (error) {
  // Never the error's own text for anything unexpected: it could quote input.
  const refusal = error instanceof Refusal ? error : new Refusal('runtime-error', 'The command failed.');
  process.stderr.write(`Invoke-LocalAI: ${refusal.category}: ${refusal.message}\n`);
  process.exitCode = 1;
}
