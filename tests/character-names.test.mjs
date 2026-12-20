import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { loadConfig, repoRoot } from '../tools/config.mjs';
import { checkSources } from '../tools/sources.mjs';
import { skipIf } from './skip-if.mjs';

let characters = [];
try {
  characters = checkSources(join(loadConfig().wowRoot, 'WTF'), []).map((r) => r.character);
} catch {
  characters = [];
}
const skip = characters.length ? false : 'no installed game with characters';

test(
  "no tracked test or skill file holds an installed character's surname, in its path or its text",
  skipIf(skip),
  () => {
    const surnames = [...new Set(characters.map((c) => c.split('-')[1]).filter(Boolean))];
    assert.ok(surnames.length, 'a character folder is named First-Surname');
    const held = new RegExp(
      `(?<![a-z])(${surnames.map((s) => [...s].join(' ?')).join('|')})(?![a-z])`,
      'i',
    );
    const files = execFileSync('git', ['-C', repoRoot, 'ls-files', '-z', 'tests', '.claude'], {
      encoding: 'utf8',
    })
      .split('\0')
      .filter((f) => f && existsSync(join(repoRoot, f)));
    assert.deepEqual(
      files.filter((f) => held.test(f) || held.test(readFileSync(join(repoRoot, f), 'utf8'))),
      [],
    );
  },
);
