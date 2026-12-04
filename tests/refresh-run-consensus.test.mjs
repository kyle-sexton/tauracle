// The consensus step of tools/refresh-run.mjs: plain Node (tools/consensus.mjs), no claude, its overrides committed
// on the work branch by the runner. Processes are stubbed as in refresh-run.test.mjs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { runRefresh } from '../tools/refresh-run.mjs';

const root = join(import.meta.dirname, '..');
const SPEC = { classId: 11, specId: 2, scaleName: 'Feral (Damage)', research: 'data/research/druid-feral.json', leveling: true, tab: 2, primaryForTab: true };

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

/** A checkout in a temp folder; `quests` writes data/quests (the QuestieDB dump consensus needs); `out` and `fail` map a step prefix to stdout and exit code. */
function sandbox(t, { quests = true, out = {}, fail = {}, game = false } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-runc-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), { ...JSON.parse(readFileSync(join(root, SPEC.research), 'utf8')), asOf: '2026-11-17' });
  if (quests) write(join(dir, 'data', 'quests', '1450.json'), { uiMapId: 1450, quests: [] });
  const calls = [];
  const outs = { ...out, 'git symbolic-ref': out['git symbolic-ref'] ?? 'feat/wow-forever-addon\n', 'git status': out['git status'] ?? '' };
  const pick = (map, step) => Object.entries(map).find(([k]) => step.startsWith(k))?.[1];
  const deps = {
    ctx: {
      addonsDir: join(dir, 'AddOns'), ledgerPath: join(dir, 'data', 'refresh.json'), specsPath: join(dir, 'data', 'specs.json'),
      repo: dir, liveDir: join(dir, 'data', 'live', 'research'), cacheRoot: join(dir, 'data', 'web-cache'), now: () => new Date('2026-12-04T05:00:00Z'),
    },
    repo: dir,
    gameRunning: () => game,
    findClaudePath: async () => 'C:/bin/claude.exe',
    claudeExtra: [],
    fetchOptions: () => ({}),
    prepareWorktree: () => {},
    research: async () => [],
    run: async (file, args, opts = {}) => {
      const step = file === process.execPath ? basename(args[0]) : file === 'git' ? `git ${args.slice(2).join(' ')}` : file === 'npm' ? 'npm test' : 'claude';
      calls.push({ step, file, args, cwd: opts.cwd });
      const code = pick(fail, step) ?? 0;
      return { code, stdout: pick(outs, step) ?? `${step} ok`, stderr: code ? 'boom' : '' };
    },
  };
  return { dir, deps, calls };
}

const steps = (calls) => calls.map((c) => c.step);
const CONSENSUS = ['consensus.mjs', 'git status --porcelain -- data/overrides'];

test('consensus runs as plain node after the build, with no claude, and unchanged overrides commit nothing', async (t) => {
  const { dir, deps, calls } = sandbox(t);
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls), ['vendor.mjs', 'route.mjs', 'plan.mjs', ...CONSENSUS]);
  assert.deepEqual(calls.find((c) => c.step === 'consensus.mjs').args, [join(dir, 'tools', 'consensus.mjs')]);
  assert.ok(!steps(calls).includes('claude'));
  assert.ok(lines.some((l) => / consensus exit=0$/.test(l)));
  assert.ok(lines.some((l) => / consensus overrides unchanged$/.test(l)));
});

test('changed overrides are committed on the work branch by the runner and pushed', async (t) => {
  const { deps, calls } = sandbox(t, { out: { 'git status --porcelain -- data/overrides': ' M data/overrides/quests.json\n' } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(3), [
    ...CONSENSUS,
    'git symbolic-ref --short -q HEAD',
    'git add -- data/overrides',
    'git commit -m chore(consensus): quest overrides 2026-12-04 -- data/overrides',
    'git push origin feat/wow-forever-addon',
  ]);
  assert.ok(lines.some((l) => / consensus committed data\/overrides on feat\/wow-forever-addon$/.test(l)));
});

test('on another branch the changed overrides wait, uncommitted, with the reason logged', async (t) => {
  const { deps, calls } = sandbox(t, { out: { 'git status --porcelain -- data/overrides': ' M data/overrides/quests.json\n', 'git symbolic-ref': 'p28b\n' } });
  const { lines } = await runRefresh(deps);
  assert.ok(!steps(calls).some((s) => s.startsWith('git commit')));
  assert.ok(lines.some((l) => / consensus waits: this checkout is on p28b, not feat\/wow-forever-addon; data\/overrides stays uncommitted$/.test(l)));
});

test('a failed consensus run fails the refresh run and shows its output', async (t) => {
  const { deps } = sandbox(t, { fail: { 'consensus.mjs': 1 }, out: { 'consensus.mjs': 'quest=30 failed reason="not a Wowhead quest page"' } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / consensus exit=1$/.test(l)));
  assert.ok(lines.includes('  quest=30 failed reason="not a Wowhead quest page"'));
});

test('without data/quests (no QuestieDB dump yet) consensus is skipped with the reason', async (t) => {
  const { deps, calls } = sandbox(t, { quests: false });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.ok(!steps(calls).includes('consensus.mjs'));
  assert.ok(lines.some((l) => / consensus skipped: no data\/quests/.test(l)));
});
