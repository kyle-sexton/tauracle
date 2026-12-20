import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { runRefresh } from '../tools/refresh-run.mjs';

const root = join(import.meta.dirname, '..');
const SPEC = {
  classId: 11,
  specId: 2,
  scaleName: 'Feral (Damage)',
  research: 'data/research/druid-feral.json',
  leveling: true,
  tab: 2,
  primaryForTab: true,
};

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

function sandbox(
  t,
  { store = true, game = false, compileFails = false, testFails = false, old = true } = {},
) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-rund-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), {
    ...JSON.parse(readFileSync(join(root, SPEC.research), 'utf8')),
    asOf: '2026-11-17',
  });
  if (store) write(join(dir, 'data', 'forever', 'store', 'zone.jsonl'), '');
  if (old) write(join(dir, 'addon', 'Tauracle_Data', 'Zones.lua'), 'old');
  if (old) write(join(dir, 'addon', 'Tauracle_Data', 'Quests.lua'), 'kept');
  const calls = [];
  const deps = {
    ctx: {
      addonsDir: join(dir, 'AddOns'),
      ledgerPath: join(dir, 'data', 'refresh.json'),
      specsPath: join(dir, 'data', 'specs.json'),
      repo: dir,
      liveDir: join(dir, 'data', 'live', 'research'),
      cacheRoot: join(dir, 'data', 'web-cache'),
      now: () => new Date('2026-12-04T05:00:00Z'),
    },
    repo: dir,
    gameRunning: () => game,
    waitForGame: async () => false,
    findClaudePath: async () => null,
    claudeExtra: [],
    workBranch: 'main',
    fetchOptions: () => ({}),
    sleep: async () => {},
    prepareWorktree: () => {},
    research: async () => [],
    run: async (file, args, opts = {}) => {
      const step =
        file === process.execPath
          ? basename(args[0])
          : file === 'git'
            ? `git ${args.slice(2).join(' ')}`
            : file === 'npm'
              ? 'npm test'
              : file === 'gh'
                ? `gh ${args.join(' ')}`
                : 'other';
      calls.push({ step, args, cwd: opts.cwd });
      if (step === 'data.mjs') {
        if (compileFails) return { code: 1, stdout: '', stderr: '[data] failed boom' };
        write(join(args[args.indexOf('--out') + 1], 'Tauracle_Data', 'Zones.lua'), 'new');
        return { code: 0, stdout: '', stderr: '[data] done Tauracle_Data bytes=3' };
      }
      if (step === 'npm test' && opts.cwd === dir && testFails) {
        return {
          code: 1,
          stdout: '',
          stderr: readFileSync(join(dir, 'addon', 'Tauracle_Data', 'Zones.lua'), 'utf8'),
        };
      }
      return {
        code: 0,
        stdout: step.startsWith('git symbolic-ref')
          ? 'main\n'
          : step.startsWith('gh issue list')
            ? '[]'
            : '',
        stderr: '',
      };
    },
  };
  return { dir, deps, calls };
}

const zones = (dir) => readFileSync(join(dir, 'addon', 'Tauracle_Data', 'Zones.lua'), 'utf8');

test('a clean compile and test release the new build, keep the files the compile left as they were, and leave no previous copy', async (t) => {
  const { dir, deps, calls } = sandbox(t);
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  const data = calls.find((c) => c.step === 'data.mjs');
  assert.deepEqual(data.args, [
    join(dir, 'tools', 'data.mjs'),
    '--out',
    join(dir, 'data', 'forever', 'release'),
  ]);
  assert.equal(calls.indexOf(data), calls.findIndex((c) => c.step === 'forever.mjs') + 2);
  const aggregate = calls.findIndex(
    (c, i) => i > calls.indexOf(data) && c.step === 'route.mjs' && c.args.includes('--aggregate'),
  );
  assert.ok(
    aggregate > calls.indexOf(data) && aggregate < calls.findIndex((c) => c.step === 'npm test'),
    "Aggregate.lua is rebuilt from the day's quest data before the release is tested",
  );
  assert.equal(zones(dir), 'new');
  assert.equal(readFileSync(join(dir, 'addon', 'Tauracle_Data', 'Quests.lua'), 'utf8'), 'kept');
  assert.ok(!existsSync(join(dir, 'addon', 'Tauracle_Data.prev')));
  assert.ok(!existsSync(join(dir, 'data', 'forever', 'last-good')));
  assert.ok(lines.some((l) => / data released Tauracle_Data, plan and routes$/.test(l)));
  assert.ok(lines.includes('  [data] done Tauracle_Data bytes=3'));
});

test('tests failing on the new build put the last good build back', async (t) => {
  const { dir, deps } = sandbox(t, { testFails: true });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.equal(zones(dir), 'old');
  assert.ok(!existsSync(join(dir, 'addon', 'Tauracle_Data.prev')));
  assert.ok(
    lines.some((l) =>
      / data failed: tests fail on the new build; the last good build is back$/.test(l),
    ),
  );
});

test('a failed compile leaves the live build untouched', async (t) => {
  const { dir, deps, calls } = sandbox(t, { compileFails: true });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.equal(zones(dir), 'old');
  assert.ok(!calls.some((c) => c.step === 'npm test'));
  assert.ok(lines.some((l) => / data failed: the last good Tauracle_Data stays$/.test(l)));
});

test('the first release, with no earlier build, still lands', async (t) => {
  const { dir, deps } = sandbox(t, { old: false });
  assert.equal((await runRefresh(deps)).code, 0);
  assert.equal(zones(dir), 'new');
});

test('no store or a running game skips the step', async (t) => {
  for (const [opts, why] of [
    [{ store: false }, /data skipped: no data\/forever\/store$/],
    [{ game: true }, /data skipped: Wow\.exe is running/],
  ]) {
    const { dir, deps, calls } = sandbox(t, opts);
    const { lines } = await runRefresh(deps);
    assert.ok(!calls.some((c) => c.step === 'data.mjs'));
    assert.equal(zones(dir), 'old');
    assert.ok(lines.some((l) => why.test(l)));
  }
});
