import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { checkDue, readLedger } from '../tools/refresh.mjs';
import { claudeArgs, fillPrompt, findClaude, reportedBranch, runRefresh, takeRunLock, worktreeOf, writeLog } from '../tools/refresh-run.mjs';

const root = join(import.meta.dirname, '..');
const feral = JSON.parse(readFileSync(join(root, 'data', 'research', 'druid-feral.json'), 'utf8'));
const SPEC = { classId: 11, specId: 2, scaleName: 'Feral (Damage)', research: 'data/research/druid-feral.json', leveling: true, tab: 2, primaryForTab: true };
const URL_A = 'https://www.icy-veins.com/wow-forever/feral-druid-leveling';

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

const BRANCH = 'refresh/2026-12-04';

/** A checkout in a temp folder with stubbed processes; `changed` lists the urls the stub research reports changed.
 *  Steps: a node script's file name, `npm test main|worktree`, `git <args after -C repo>`, or `claude`. `fail` and
 *  `out` map a step prefix to its exit code and stdout. */
function sandbox(t, { game = false, claude = 'C:/bin/claude.exe', claudeCode = 0, changed = [], failStep, fail = {}, out = {}, claudeOut } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-run-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), { ...feral, asOf: '2026-11-17' });
  const worktree = join(dirname(dir), `${basename(dir)}-refresh-2026-12-04`).replaceAll('\\', '/');
  const calls = [];
  const state = {
    game, claude, claudeCode, changed,
    fail: { ...(failStep && { [failStep]: 2 }), ...fail },
    out: {
      'git symbolic-ref': 'feat/wow-forever-addon\n',
      'git status': '',
      'git rev-parse HEAD': 'abc1234\n',
      'git worktree list': `worktree ${dir.replaceAll('\\', '/')}\nHEAD abc1234\nbranch refs/heads/feat/wow-forever-addon\n\nworktree ${worktree}\nHEAD def5678\nbranch refs/heads/${BRANCH}\n`,
      ...out,
    },
    claudeOut: claudeOut ?? `changed=druid-feral.json facts=talents\nbranch=${BRANCH} commit=def5678 worktree=${worktree}\n`,
  };
  const pick = (map, step) => Object.entries(map).find(([k]) => step.startsWith(k))?.[1];
  const ctx = {
    addonsDir: join(dir, 'AddOns'),
    ledgerPath: join(dir, 'data', 'refresh.json'),
    specsPath: join(dir, 'data', 'specs.json'),
    repo: dir,
    liveDir: join(dir, 'data', 'live', 'research'),
    cacheRoot: join(dir, 'data', 'web-cache'),
    now: () => new Date('2026-12-04T05:00:00Z'),
  };
  const deps = {
    ctx,
    repo: dir,
    gameRunning: () => state.game,
    findClaudePath: async () => state.claude,
    claudeExtra: [],
    fetchOptions: () => ({}),
    promptTemplate: () => readFileSync(join(root, 'tools', 'refresh-research-prompt.md'), 'utf8'),
    prepareWorktree: (path, repo) => calls.push({ step: 'prepare', args: [path, repo] }),
    run: async (file, args, opts = {}) => {
      const step = file === process.execPath ? basename(args[0])
        : file === 'npm' ? `npm test ${opts.cwd === dir ? 'main' : 'worktree'}`
          : file === 'git' ? `git ${args.slice(2).join(' ')}` : 'claude';
      calls.push({ step, file, args, cwd: opts.cwd });
      if (file === 'git') assert.deepEqual(args.slice(0, 2), ['-C', dir], 'every git call names the main checkout');
      if (step === 'claude') return { code: state.claudeCode, stdout: state.claudeOut, stderr: '' };
      const code = pick(state.fail, step) ?? 0;
      return { code, stdout: pick(state.out, step) ?? `${step} ok`, stderr: code ? 'boom' : '' };
    },
    research: async () => [
      { url: URL_A, files: [SPEC.research], via: 'firecrawl', changed: state.changed.includes(URL_A) },
      { url: 'https://www.method.gg/x', files: [SPEC.research], via: 'plain', changed: false },
    ],
  };
  return { dir, ctx, deps, calls, state, worktree };
}

/** The forever step and its commit check end every run; refresh-run-consensus.test.mjs covers them. */
const FOREVER_TAIL = ['forever.mjs', 'git status --porcelain -- data/overrides data/spell-supersede.json'];
const steps = (calls) => calls.map((c) => c.step).filter((s) => !FOREVER_TAIL.includes(s));
const MERGE_CHECKS = ['git symbolic-ref --short -q HEAD', 'git status --porcelain'];
const LANDED = (worktree) => [
  'git push origin feat/wow-forever-addon',
  `git worktree remove ${worktree}`,
  `git branch -d ${BRANCH}`,
];
/** The steps after claude up to the merge: find the worktree, test it, check the checkout. */
const VERIFIED = ['git worktree list --porcelain', 'prepare', 'npm test worktree', ...MERGE_CHECKS];
const BUILD = ['vendor.mjs', 'route.mjs', 'plan.mjs'];

test('with the game closed a due source runs vendor, route and plan, then research; no changed page means no claude', async (t) => {
  const { ctx, deps, calls } = sandbox(t);
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls), ['vendor.mjs', 'route.mjs', 'plan.mjs']);
  assert.ok(lines.some((l) => / check due=sources,route,research stale=never$/.test(l)));
  assert.ok(lines.some((l) => / research pages=2 changed=0 errors=0$/.test(l)));
  assert.ok(lines.some((l) => / claude not needed: no guide text changed$/.test(l)));
  assert.deepEqual(checkDue(ctx).due, [], 'record wrote the installed versions and the research attempt');
});

test('while Wow.exe runs vendor, route and plan are skipped with the reason, and sources and route stay due', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { game: true });
  const { lines } = await runRefresh(deps);
  assert.deepEqual(steps(calls), []);
  assert.ok(lines.some((l) => / build skipped: Wow\.exe is running/.test(l)));
  assert.ok(lines.some((l) => / record installed=false$/.test(l)));
  assert.deepEqual(checkDue(ctx).due, ['sources', 'route']);
});

test('a failed build step stops the build, leaves the versions unrecorded and fails the run', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { failStep: 'route.mjs' });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls), ['vendor.mjs', 'route.mjs']);
  assert.ok(lines.includes('  boom'));
  assert.deepEqual(checkDue(ctx).due, ['sources', 'route']);
});

test('a really changed page runs claude once with the filled prompt; the runner tests, merges, pushes and cleans up', async (t) => {
  const { dir, ctx, deps, calls, worktree } = sandbox(t, { changed: [URL_A] });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls), [
    ...BUILD, 'claude', ...VERIFIED, 'git rev-parse HEAD', `git merge --ff-only ${BRANCH}`, 'plan.mjs', 'npm test main', ...LANDED(worktree),
  ]);
  assert.deepEqual(calls.find((c) => c.step === 'prepare').args, [worktree, dir]);
  assert.equal(calls.find((c) => c.step === 'npm test worktree').cwd, worktree);
  assert.ok(lines.some((l) => / merge refresh\/2026-12-04 into feat\/wow-forever-addon \(fast-forward\)$/.test(l)));
  assert.ok(lines.some((l) => / push feat\/wow-forever-addon exit=0$/.test(l)));
  assert.ok(lines.some((l) => / cleanup branch -d refresh\/2026-12-04 exit=0$/.test(l)));
  const ledger = readLedger(ctx.ledgerPath);
  assert.equal(ledger.pendingMerge, undefined);
  assert.equal(ledger.pendingPush, undefined);
  const claude = calls.find((c) => c.step === 'claude');
  assert.equal(claude.file, 'C:/bin/claude.exe');
  assert.equal(claude.args[0], '-p');
  const prompt = readFileSync(join(dir, 'data', 'refresh-prompt.md'), 'utf8');
  assert.ok(claude.args[1].includes(join(dir, 'data', 'refresh-prompt.md').replaceAll('\\', '/')));
  assert.ok(prompt.includes(URL_A));
  assert.ok(prompt.includes('research: druid-feral.json'));
  assert.ok(prompt.includes('refresh/2026-12-04'));
  assert.ok(!prompt.includes('method.gg'), 'an unchanged page is not in the prompt');
  assert.ok(!/\{\{\w+\}\}/.test(prompt), 'every placeholder is filled');
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, []);
});

test('no claude executable: the run logs the skip and the changed page stays pending for the next run', async (t) => {
  const { ctx, deps, calls, state } = sandbox(t, { changed: [URL_A], claude: null });
  const first = await runRefresh(deps);
  assert.ok(first.lines.some((l) => / claude skipped: no claude executable/.test(l)));
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, [{ url: URL_A, files: [SPEC.research] }]);
  Object.assign(state, { claude: 'C:/bin/claude.exe', changed: [] });
  calls.length = 0;
  await runRefresh(deps);
  assert.ok(steps(calls).includes('claude'), 'the pending page reaches claude without a new change');
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, []);
});

test('a failed claude run keeps the pages pending and fails the run', async (t) => {
  const { ctx, deps } = sandbox(t, { changed: [URL_A], claudeCode: 1 });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / claude failed: 1 page\(s\) stay pending/.test(l)));
  assert.equal(readLedger(ctx.ledgerPath).pendingResearch.length, 1);
});

const PENDING_A = [{ url: URL_A, files: [SPEC.research] }];

test('failing tests in the refresh worktree leave the branch unmerged and the pages pending', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], fail: { 'npm test worktree': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls), [...BUILD, 'claude', 'git worktree list --porcelain', 'prepare', 'npm test worktree', 'plan.mjs']);
  assert.ok(lines.some((l) => / verify failed: refresh\/2026-12-04 stays unmerged; 1 page\(s\) stay pending/.test(l)));
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
  assert.equal(readLedger(ctx.ledgerPath).pendingMerge, undefined);
});

for (const [name, opts, why] of [
  ['uncommitted changes in the main checkout', { out: { 'git status': ' M tools/plan.mjs\n' } }, /merge waits: this checkout has uncommitted changes$/],
  ['the main checkout on another branch', { out: { 'git symbolic-ref': 'main\n' } }, /merge waits: this checkout is on main, not feat\/wow-forever-addon$/],
]) {
  test(`${name}: the tested branch waits, and the next run merges it without claude`, async (t) => {
    const { ctx, deps, calls, state, worktree } = sandbox(t, { changed: [URL_A], ...opts });
    const first = await runRefresh(deps);
    assert.equal(first.code, 0);
    assert.ok(first.lines.some((l) => why.test(l)));
    assert.ok(!steps(calls).some((s) => s.startsWith('git merge')));
    const ledger = readLedger(ctx.ledgerPath);
    assert.deepEqual(ledger.pendingMerge, { branch: BRANCH, worktree, pages: PENDING_A });
    assert.deepEqual(ledger.pendingResearch, []);
    state.out = { ...state.out, 'git status': '', 'git symbolic-ref': 'feat/wow-forever-addon\n' };
    calls.length = 0;
    const second = await runRefresh(deps);
    assert.equal(second.code, 0);
    assert.deepEqual(steps(calls), [...MERGE_CHECKS, 'git rev-parse HEAD', `git merge --ff-only ${BRANCH}`, 'plan.mjs', 'npm test main', ...LANDED(worktree)]);
    assert.equal(readLedger(ctx.ledgerPath).pendingMerge, undefined);
  });
}

test('while Wow.exe runs the tested branch waits and claude is not run again for new pages', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], game: true });
  const first = await runRefresh(deps);
  assert.deepEqual(steps(calls), ['claude', ...VERIFIED]);
  assert.ok(first.lines.some((l) => / merge waits: Wow\.exe is running/.test(l)));
  assert.equal(readLedger(ctx.ledgerPath).pendingMerge.branch, BRANCH);
  write(ctx.ledgerPath, { ...readLedger(ctx.ledgerPath), pendingResearch: PENDING_A });
  calls.length = 0;
  const second = await runRefresh(deps);
  assert.deepEqual(steps(calls), MERGE_CHECKS, 'no second claude branch while the first waits');
  assert.ok(second.lines.some((l) => / claude waits: refresh\/2026-12-04 did not merge this run; 1 page\(s\) stay pending/.test(l)));
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
});

test('a branch that does not fast-forward gets a merge commit', async (t) => {
  const { deps, calls, worktree } = sandbox(t, { changed: [URL_A], fail: { 'git merge --ff-only': 128 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(BUILD.length + 1 + VERIFIED.length), [
    'git rev-parse HEAD', `git merge --ff-only ${BRANCH}`, `git merge --no-edit ${BRANCH}`, 'plan.mjs', 'npm test main', ...LANDED(worktree),
  ]);
  assert.ok(lines.some((l) => /\(merge commit\)$/.test(l)));
});

test('a conflict aborts the merge, keeps the branch and puts the pages back to pending', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], fail: { 'git merge --ff-only': 128, 'git merge --no-edit': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls).slice(BUILD.length + 1 + VERIFIED.length), [
    'git rev-parse HEAD', `git merge --ff-only ${BRANCH}`, `git merge --no-edit ${BRANCH}`, 'git merge --abort', 'plan.mjs',
  ]);
  assert.ok(lines.some((l) => / merge failed: refresh\/2026-12-04 conflicts with feat\/wow-forever-addon; merge --abort exit=0/.test(l)));
  const ledger = readLedger(ctx.ledgerPath);
  assert.equal(ledger.pendingMerge, undefined);
  assert.deepEqual(ledger.pendingResearch, PENDING_A);
});

test('failing tests after the merge move the branch back to the head before it and push nothing', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], fail: { 'npm test main': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls).slice(BUILD.length + 1 + VERIFIED.length), [
    'git rev-parse HEAD', `git merge --ff-only ${BRANCH}`, 'plan.mjs', 'npm test main', 'git reset --keep abc1234', 'plan.mjs',
  ]);
  assert.ok(lines.some((l) => / merge failed: tests fail after the merge; reset --keep abc1234 exit=0; refresh\/2026-12-04 stays$/.test(l)));
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
});

test('a failed push keeps the local merge and cleans up; the next run pushes again', async (t) => {
  const { ctx, deps, calls, state, worktree } = sandbox(t, { changed: [URL_A], fail: { 'git push': 1 } });
  const first = await runRefresh(deps);
  assert.equal(first.code, 1);
  assert.ok(steps(calls).includes(`git branch -d ${BRANCH}`), 'the merged branch is cleaned up');
  assert.ok(!steps(calls).includes('git reset --keep abc1234'));
  assert.ok(first.lines.some((l) => / push failed: the merge stays local; the next run pushes again$/.test(l)));
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, true);
  assert.ok(LANDED(worktree).every((s) => steps(calls).includes(s)));
  state.fail = {};
  calls.length = 0;
  const second = await runRefresh(deps);
  assert.equal(second.code, 0);
  assert.deepEqual(steps(calls), ['git push origin feat/wow-forever-addon']);
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, undefined);
});

test('claude reporting branch=none clears the pages; no branch line keeps them pending', async (t) => {
  const none = sandbox(t, { changed: [URL_A], claudeOut: 'unchanged=druid-feral.json\nbranch=none\n' });
  assert.equal((await runRefresh(none.deps)).code, 0);
  assert.deepEqual(readLedger(none.ctx.ledgerPath).pendingResearch, []);
  assert.ok(!steps(none.calls).some((s) => s.startsWith('git')));
  const silent = sandbox(t, { changed: [URL_A], claudeOut: 'done' });
  const { lines, code } = await runRefresh(silent.deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / verify failed: claude named no refresh\/<date> branch/.test(l)));
  assert.deepEqual(readLedger(silent.ctx.ledgerPath).pendingResearch, PENDING_A);
});

test('reportedBranch takes the last branch= line and only refresh/<date> names; worktreeOf finds the branch\'s path', () => {
  assert.equal(reportedBranch('branch=refresh/2026-12-04 commit=a\nbranch=refresh/2026-12-04-2 commit=b worktree=x'), 'refresh/2026-12-04-2');
  assert.equal(reportedBranch('branch=none'), 'none');
  assert.equal(reportedBranch('branch=feat/wow-forever-addon commit=a'), null);
  assert.equal(reportedBranch('no report'), null);
  const porcelain = 'worktree D:/r/t\nHEAD a\nbranch refs/heads/feat/wow-forever-addon\n\nworktree D:/r/t-refresh-2026-12-04\nHEAD b\nbranch refs/heads/refresh/2026-12-04\n';
  assert.equal(worktreeOf(porcelain, 'refresh/2026-12-04'), 'D:/r/t-refresh-2026-12-04');
  assert.equal(worktreeOf(porcelain, 'refresh/2026-12-05'), null);
});

test('a pause file stops the run before any step', async (t) => {
  const { dir, deps, calls } = sandbox(t, { changed: [URL_A] });
  write(join(dir, 'data', 'refresh.pause'), 'editing route.mjs');
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(calls, []);
  assert.ok(lines.some((l) => / paused .*editing route\.mjs/.test(l)));
  assert.equal(existsSync(join(dir, 'data', 'refresh.json')), false);
});

test('the run lock refuses a second run while the holder lives and takes over a dead holder\'s lock', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-lock-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const lock = join(dir, 'refresh-run.lock');
  assert.equal(takeRunLock(lock, { pid: 111 }), true);
  assert.equal(takeRunLock(lock, { pid: 222, alive: () => true }), false);
  assert.equal(readFileSync(lock, 'utf8'), '111');
  assert.equal(takeRunLock(lock, { pid: 333, alive: () => false }), true);
  assert.equal(readFileSync(lock, 'utf8'), '333');
});

test('the log keeps the last 30 runs', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-log-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const log = join(dir, 'refresh-run.log');
  for (let i = 1; i <= 35; i += 1) writeLog(log, [`== run ${i}`, `step ${i}`]);
  const text = readFileSync(log, 'utf8');
  assert.equal(text.match(/^== run /gm).length, 30);
  assert.match(text, /^== run 6\nstep 6\n/);
  assert.match(text, /== run 35\nstep 35\n$/);
});

test('findClaude takes where.exe\'s .exe hit, else the native installer path, else null', async () => {
  const where = (stdout, code = 0) => async () => ({ code, stdout, stderr: '' });
  assert.equal(await findClaude({ run: where('C:\\npm\\claude.cmd\r\nC:\\bin\\claude.exe\r\n') }), 'C:\\bin\\claude.exe');
  assert.equal(await findClaude({ run: where('C:\\npm\\claude.cmd\r\n') }), 'C:\\npm\\claude.cmd');
  assert.equal(await findClaude({ run: where('', 1), home: 'C:/Users/u', exists: () => true }), join('C:/Users/u', '.local', 'bin', 'claude.exe'));
  assert.equal(await findClaude({ run: where('', 1), exists: () => false }), null);
});

test('claude gets edit permission and the prompt path, and git push and web tools are refused', () => {
  const args = claudeArgs('D:\\repo\\data\\refresh-prompt.md', ['--model', 'x']);
  assert.equal(args[1], 'Read D:/repo/data/refresh-prompt.md and follow its instructions exactly.');
  assert.match(args[args.indexOf('--disallowedTools') + 1], /Bash\(git push:\*\)/);
  assert.match(args[args.indexOf('--disallowedTools') + 1], /WebFetch/);
  assert.deepEqual(args.slice(-2), ['--model', 'x']);
});

test('fillPrompt names a sibling worktree and the refresh branch', () => {
  const text = fillPrompt('{{repo}} {{branch}} {{worktree}} {{date}} {{unknown}}', { repo: 'D:/r/tauracle', date: '2026-12-04', pages: [], cacheRoot: 'D:/r/tauracle/data/web-cache' });
  assert.equal(text, 'D:/r/tauracle refresh/2026-12-04 D:/r/tauracle-refresh-2026-12-04 2026-12-04 {{unknown}}');
});
