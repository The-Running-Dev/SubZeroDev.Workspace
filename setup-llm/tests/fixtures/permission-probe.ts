// S11.1: run under Node's permission model to show what a grant of one file
// leaves reachable. Prints one line per attempt.
import { openSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname } from 'node:path';
import { Worker } from 'node:worker_threads';
import { DEFAULTS } from '../../scripts/local-inference.ts';

const [granted, other]: string[] = process.argv.slice(2);
const attempt = (name: string, action: () => unknown): void => {
  try {
    action();
    console.log(`${name} allowed`);
  } catch (error) {
    console.log(`${name} ${(error as NodeJS.ErrnoException).code}`);
  }
};

attempt('import-own-code', () => DEFAULTS.ollamaUrl);
attempt('read-granted', () => readFileSync(granted));
attempt('read-second', () => readFileSync(other));
attempt('list-directory', () => readdirSync(dirname(granted)));
attempt('write-new', () => writeFileSync(`${other}.new`, 'x'));
attempt('write-granted', () => openSync(granted, 'r+'));
attempt('child-process', () => execFileSync(process.execPath, ['--version']));
attempt('worker', () => new Worker('0', { eval: true }));
