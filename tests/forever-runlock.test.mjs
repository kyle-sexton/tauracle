// tools/forever/lib/runlock.mjs: one lock file shared by every long Forever runner; a live holder or a running scrape
// process blocks a second run (logged, exit 0), a dead holder's lock is taken over, and child runners inherit it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  LOCK_ENV,
  RUNNER,
  blockedLine,
  holderAlive,
  scanRunners,
  takeSharedLock,
  withRunLock,
} from '../tools/forever/lib/runlock.mjs';

function sandbox(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-runlock-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return { path: join(dir, 'state', 'run.lock') };
}
const NOW = () => new Date('2026-12-04T03:00:00Z');
const none = () => [];

test('the first runner takes the lock with its pid and start time; a second, while the first lives, is refused', (t) => {
  const { path } = sandbox(t);
  const env = {};
  const a = takeSharedLock({ path, pid: 111, now: NOW, scan: none, env, alive: () => true });
  assert.equal(a.ok, true);
  assert.deepEqual(JSON.parse(readFileSync(path, 'utf8')).pid, 111);
  assert.equal(JSON.parse(readFileSync(path, 'utf8')).startedAt, '2026-12-04T03:00:00.000Z');
  assert.equal(env[LOCK_ENV], '111', 'children started by the holder inherit the lock');
  const b = takeSharedLock({ path, pid: 222, scan: none, env: {}, alive: () => true });
  assert.deepEqual([b.ok, b.holder.pid, b.holder.since], [false, 111, '2026-12-04T03:00:00.000Z']);
  assert.equal(
    blockedLine(b.holder),
    'skipped: another run holds the lock (pid 111, since 2026-12-04T03:00:00.000Z)',
  );
  a.release();
  assert.equal(existsSync(path), false);
  assert.equal(env[LOCK_ENV], undefined);
});

test('a lock whose pid is gone is stale and taken over', (t) => {
  const { path } = sandbox(t);
  takeSharedLock({ path, pid: 111, scan: none, env: {} });
  const b = takeSharedLock({ path, pid: 333, scan: none, env: {}, alive: () => false });
  assert.equal(b.ok, true);
  assert.equal(JSON.parse(readFileSync(path, 'utf8')).pid, 333);
});

test('a lock whose pid now belongs to another program or to a later node process is stale', () => {
  const holder = { pid: process.pid, startedAt: '2026-12-04T03:00:00.000Z' };
  const running = (since) => () => [{ pid: process.pid, since, cmd: 'node x.mjs' }];
  assert.equal(
    holderAlive(process.pid, holder, running('2026-12-04T02:59:59.000Z')),
    true,
    'the process that wrote it',
  );
  assert.equal(
    holderAlive(process.pid, holder, running('2026-12-05T09:00:00.000Z')),
    false,
    'a node process started a day later',
  );
  assert.equal(
    holderAlive(process.pid, holder, () => []),
    false,
    'the number is no node process',
  );
  assert.equal(
    holderAlive(process.pid, holder, () => {
      throw new Error('no powershell');
    }),
    true,
    'a list that fails never takes a lock over',
  );
});

test('a child runner whose parent holds the lock inherits it and leaves the file in place', (t) => {
  const { path } = sandbox(t);
  const env = {};
  takeSharedLock({ path, pid: process.pid, scan: none, env });
  const child = takeSharedLock({
    path,
    pid: 444,
    scan: () => {
      throw new Error('a child never scans');
    },
    env: { ...env },
  });
  assert.deepEqual([child.ok, child.inherited], [true, true]);
  child.release();
  assert.equal(
    JSON.parse(readFileSync(path, 'utf8')).pid,
    process.pid,
    'the child release leaves the parent lock',
  );
});

test('a running scrape process that never took the lock holds it too', (t) => {
  const { path } = sandbox(t);
  const scrape = {
    pid: 9000,
    since: '2026-12-03T22:00:00.000Z',
    cmd: 'node workspace\\tauracle\\tools\\forever\\tooltips.mjs',
  };
  const r = takeSharedLock({ path, pid: 111, scan: () => [scrape], env: {} });
  assert.deepEqual([r.ok, r.holder.pid, r.holder.since], [false, 9000, '2026-12-03T22:00:00.000Z']);
  assert.equal(existsSync(path), false, 'nothing is written while refused');
});

test('the scan matches node runs of tools/forever/, tools/forever.mjs and tools/consensus.mjs, not itself or other tools', () => {
  const list = () => [
    { pid: 1, cmd: 'node C:/r/tools/forever/lists.mjs --type npc' },
    { pid: 2, cmd: '"node.exe" D:\\r\\tools\\consensus.mjs --all' },
    { pid: 3, cmd: 'node tools/forever.mjs --run' },
    { pid: 4, cmd: 'node tools/route.mjs' },
    { pid: 5, cmd: 'node --test tests/forever-lists.test.mjs' },
    { pid: 6, cmd: 'node tools/forever/tooltips.mjs' },
  ];
  assert.deepEqual(
    scanRunners({ pid: 6, list }).map((p) => p.pid),
    [1, 2, 3],
  );
  assert.equal(RUNNER.test('node tools/consensus-all.mjs'), false);
});

test('withRunLock logs the skip line and resolves 0 without running the body while blocked', async (t) => {
  const { path } = sandbox(t);
  takeSharedLock({ path, pid: 111, now: NOW, scan: none, env: {} });
  const lines = [];
  let ran = false;
  const code = await withRunLock(
    async () => {
      ran = true;
      return 1;
    },
    { path, pid: 222, scan: none, env: {}, alive: () => true, log: (l) => lines.push(l) },
  );
  assert.deepEqual(
    [code, ran, lines],
    [0, false, ['skipped: another run holds the lock (pid 111, since 2026-12-04T03:00:00.000Z)']],
  );
  rmSync(path);
  const ok = await withRunLock(async () => 5, {
    path,
    pid: 222,
    scan: none,
    env: {},
    log: () => {},
  });
  assert.equal(ok, 5);
  assert.equal(existsSync(path), false, 'released after the body');
});
