// The consensus and forever steps of tools/refresh-run.mjs: plain Node (tools/consensus.mjs, then tools/forever.mjs
// --daily --no-consensus), no claude, their committed outputs (data/overrides, data/spell-supersede.json) committed on
// the work branch by the runner. Processes are stubbed as in refresh-run.test.mjs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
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

/** A checkout in a temp folder; `quests` writes data/quests (the QuestieDB dump consensus needs); `out` and `fail` map a step prefix to stdout and exit code. */
function sandbox(t, { quests = true, out = {}, fail = {}, game = false } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-runc-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), {
    ...JSON.parse(readFileSync(join(root, SPEC.research), 'utf8')),
    asOf: '2026-11-17',
  });
  if (quests) write(join(dir, 'data', 'quests', '1450.json'), { uiMapId: 1450, quests: [] });
  const calls = [];
  const outs = {
    ...out,
    'git rev-parse': 'abc1234\n',
    'git symbolic-ref': out['git symbolic-ref'] ?? 'main\n',
    'git status': out['git status'] ?? '',
    'gh issue list': out['gh issue list'] ?? '[]',
    'git diff --name-only': 'data/overrides/quests.json\n',
    'git diff --raw': `:100644 100644 ${'0'.repeat(40)} ${'1'.repeat(40)} M\0data/overrides/quests.json\0`,
    'gh pr list': '',
    'gh pr create': 'https://github.example/pull/9\n',
    'gh run list': '7\n',
    'gh run view': 'success abc1234\n',
  };
  const pick = (map, step) => Object.entries(map).find(([k]) => step.startsWith(k))?.[1];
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
    findClaudePath: async () => 'C:/bin/claude.exe',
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
                : 'claude';
      calls.push({ step, file, args, cwd: opts.cwd });
      const code = pick(fail, step) ?? 0;
      return { code, stdout: pick(outs, step) ?? `${step} ok`, stderr: code ? 'boom' : '' };
    },
  };
  return { dir, deps, calls };
}

/** From the build on; refresh-run.test.mjs covers what a run does before it. */
const steps = (calls) =>
  calls
    .slice(calls.findIndex((c) => c.step === 'vendor.mjs'))
    .map((c) => c.step)
    .filter(
      (s) =>
        !s.startsWith('gh ') &&
        !s.startsWith('git branch --list --format=%(refname:short) refresh/*-push*'),
    );
const STATUS = 'git status --porcelain -- data/overrides data/spell-supersede.json';
const CONSENSUS = ['consensus.mjs', 'forever.mjs', STATUS];
const BUILD = ['vendor.mjs', 'route.mjs', 'plan.mjs', 'route.mjs'];
/** Publishing the tested commit through a pull request (refresh-run.test.mjs covers it), then main here becoming origin/main. */
const PUBLISH = [
  'git rev-parse -q --verify main',
  'git rev-parse -q --verify main',
  'git fetch origin main',
  'git rev-list --count origin/main..abc1234',
  'git diff --name-only --no-renames origin/main abc1234',
  'git diff --raw -z --no-abbrev --no-renames origin/main...abc1234',
  'git push origin abc1234:refs/heads/refresh/2026-12-04-0500',
  'git fetch origin main',
  'git symbolic-ref --short -q HEAD',
  'git rev-parse HEAD',
  'git merge-base --is-ancestor abc1234 abc1234',
  'git rev-parse -q --verify origin/main',
  'git rev-parse -q --verify abc1234^{tree}',
  'git rev-parse -q --verify abc1234^{tree}',
  'git reset --soft abc1234',
  'git rev-parse HEAD',
];

test('consensus runs as plain node after the build, with no claude, and unchanged overrides commit nothing', async (t) => {
  const { dir, deps, calls } = sandbox(t);
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls), [...BUILD, ...CONSENSUS]);
  assert.deepEqual(calls.find((c) => c.step === 'consensus.mjs').args, [
    join(dir, 'tools', 'consensus.mjs'),
  ]);
  assert.deepEqual(calls.find((c) => c.step === 'forever.mjs').args, [
    join(dir, 'tools', 'forever.mjs'),
    '--daily',
    '--no-consensus',
  ]);
  assert.ok(!steps(calls).includes('claude'));
  assert.ok(lines.some((l) => / consensus exit=0$/.test(l)));
  assert.ok(lines.some((l) => / consensus overrides unchanged$/.test(l)));
});

test('changed overrides pass npm test, then the runner commits them on the work branch and publishes them', async (t) => {
  const { deps, calls } = sandbox(t, {
    out: { 'git status --porcelain -- data/overrides': ' M data/overrides/quests.json\n' },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(BUILD.length), [
    ...CONSENSUS,
    'npm test',
    'git symbolic-ref --short -q HEAD',
    'git add -- data/overrides',
    'git commit -m chore(consensus): quest overrides 2026-12-04 -- data/overrides',
    'git rev-parse HEAD',
    ...PUBLISH,
  ]);
  assert.ok(lines.some((l) => / consensus committed data\/overrides on main$/.test(l)));
});

test('on another branch the changed overrides wait, uncommitted, with the reason logged', async (t) => {
  const { deps, calls } = sandbox(t, {
    out: {
      'git status --porcelain -- data/overrides': ' M data/overrides/quests.json\n',
      'git symbolic-ref': 'p28b\n',
    },
  });
  const { lines } = await runRefresh(deps);
  assert.ok(!steps(calls).some((s) => s.startsWith('git commit')));
  assert.ok(
    lines.some((l) =>
      / consensus waits: this checkout is on p28b, not main; data\/overrides stays uncommitted$/.test(
        l,
      ),
    ),
  );
});

test('a failed consensus run fails the refresh run and shows its output', async (t) => {
  const { deps } = sandbox(t, {
    fail: { 'consensus.mjs': 1 },
    out: { 'consensus.mjs': 'quest=30 failed reason="not a Wowhead quest page"' },
  });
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
  assert.deepEqual(steps(calls).slice(-2), ['forever.mjs', STATUS], 'the forever step still runs');
});

test('a changed spell supersede map is committed with the overrides, and nothing under data/forever', async (t) => {
  const { deps, calls } = sandbox(t, {
    out: { [STATUS]: ' M data/overrides/quests.json\n M data/spell-supersede.json\n' },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(BUILD.length), [
    ...CONSENSUS,
    'npm test',
    'git symbolic-ref --short -q HEAD',
    'git add -- data/overrides data/spell-supersede.json',
    'git commit -m chore(forever): overrides and spell-supersede.json 2026-12-04 -- data/overrides data/spell-supersede.json',
    'git rev-parse HEAD',
    ...PUBLISH,
  ]);
  assert.ok(
    lines.some((l) =>
      / consensus committed data\/overrides and data\/spell-supersede\.json on main$/.test(l),
    ),
  );
});

test('a failed forever step fails the run but its committed outputs are still committed', async (t) => {
  const { deps, calls } = sandbox(t, {
    fail: { 'forever.mjs': 1 },
    out: { [STATUS]: ' M data/spell-supersede.json\n' },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / forever exit=1$/.test(l)));
  assert.ok(steps(calls).includes('git add -- data/spell-supersede.json'));
});
