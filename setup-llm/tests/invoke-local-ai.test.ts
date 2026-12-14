// S11: the Invoke-LocalAI command entry. No real Ollama is contacted.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { existsSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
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
