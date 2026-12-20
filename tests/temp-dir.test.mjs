import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

for (const outcome of ['passes', 'fails']) {
  test(`test directories are removed and neighboring folders survive when the test ${outcome}`, (t) => {
    const root = mkdtempSync(join(tmpdir(), 'tauracle-cleanup-'));
    t.after(() => rmSync(root, { recursive: true, force: true, maxRetries: 3 }));
    mkdirSync(join(root, 'fixture-keep'));
    const env = { ...process.env, TEMP: root, TMP: root, TMPDIR: root };
    delete env.NODE_TEST_CONTEXT;
    const child = spawnSync(process.execPath, ['temp-dir-probe.mjs', outcome], {
      cwd: import.meta.dirname,
      env,
      encoding: 'utf8',
      timeout: 15000,
    });
    assert.ifError(child.error);
    assert.equal(child.status, outcome === 'passes' ? 0 : 1, child.stdout + child.stderr);
    assert.match(child.stdout, /both fixtures created/);
    if (outcome === 'fails') assert.match(child.stdout, /intentional failure/);
    assert.deepEqual(readdirSync(root), ['fixture-keep']);
  });
}
