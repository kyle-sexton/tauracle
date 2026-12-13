import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { writePlan } from '../tools/plan.mjs';
import { checkDue, readLedger } from '../tools/refresh.mjs';
import { claudeArgs, failingTestNames, fillPrompt, findClaude, HOLD_CHANGE_MAX, runRefresh, scrubPaths, takeRunLock, workBranchOf, writeLog } from '../tools/refresh-run.mjs';

const root = join(import.meta.dirname, '..');
const feral = JSON.parse(readFileSync(join(root, 'data', 'research', 'druid-feral.json'), 'utf8'));
const SPEC = { classId: 11, specId: 2, scaleName: 'Feral (Damage)', research: 'data/research/druid-feral.json', leveling: true, tab: 2, primaryForTab: true };
const URL_A = 'https://www.icy-veins.com/wow-forever/feral-druid-leveling';

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

const BRANCH = 'refresh/2026-12-04';
const liveFeral = (ctx) => join(ctx.liveDir, 'druid-feral.json');
const EDITED = { ...feral, asOf: '2026-12-04' };
const BUILT_FILES = ['addon/Tauracle_Data/Zones.lua', 'addon/Tauracle/Generated/Plan.lua', 'addon/Tauracle_RouteHorde/Route.lua', 'addon/Tauracle_RouteHorde/Aggregate.lua'];

/** A checkout in a temp folder with stubbed processes; `changed` lists the urls the stub research reports changed.
 *  Steps: a node script's file name, `npm test main|worktree`, `git <args after -C repo>` (`git@worktree` for the refresh
 *  worktree), or `claude`. `fail` and
 *  `out` map a step prefix (the longest that matches) to its exit code and stdout. `git switch` moves the branch
 *  `git symbolic-ref` reports; each call records the branch it ran on. `store` adds data/forever/store and a build whose
 *  data.mjs, plan.mjs and route.mjs write "new" over the "old" files. `onClaude` is what claude does, by
 *  default a new asOf in the live research; `realPlan` runs the real writePlan for plan.mjs. */
function sandbox(t, { game = false, claude = 'C:/bin/claude.exe', claudeCode = 0, claudeSays = 'changed=druid-feral.json facts=asOf\n', changed = [], failStep, fail = {}, out = {}, store = false, onClaude = (c) => write(liveFeral(c), EDITED), realPlan = false } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-run-'));
  const worktree = join(dirname(dir), `${basename(dir)}-refresh-2026-12-04`).replaceAll('\\', '/');
  t.after(() => { for (const d of [dir, worktree, `${worktree}-2`]) rmSync(d, { recursive: true, force: true }); });
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), { ...feral, asOf: '2026-11-17' });
  if (store) {
    write(join(dir, 'data', 'forever', 'store', 'zone.jsonl'), '');
    for (const f of BUILT_FILES.filter((f) => !realPlan || basename(f) !== 'Plan.lua')) write(join(dir, f), 'old');
  }
  const calls = [];
  const state = {
    game, claude, claudeCode, claudeSays, changed,
    fail: { ...(failStep && { [failStep]: 2 }), ...fail },
    out: {
      'git symbolic-ref': 'feat/wow-forever-addon\n',
      'git status': '',
      'git rev-parse HEAD': 'abc1234\n',
      'gh issue list': '[]\n',
      'git branch --list': '',
      'git diff --name-only': `${SPEC.research}\n`,
      ...out,
    },
  };
  const pick = (map, step) => Object.entries(map).filter(([k]) => step.startsWith(k)).sort((a, b) => b[0].length - a[0].length)[0]?.[1];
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
    workBranch: 'feat/wow-forever-addon',
    fetchOptions: () => ({}),
    promptTemplate: () => readFileSync(join(root, 'tools', 'refresh-research-prompt.md'), 'utf8'),
    prepareWorktree: (path, repo) => calls.push({ step: 'prepare', args: [path, repo] }),
    run: async (file, args, opts = {}) => {
      const step = file === process.execPath ? basename(args[0])
        : file === 'npm' ? `npm test ${opts.cwd === dir ? 'main' : 'worktree'}`
          : file === 'git' ? `git${args[1] === dir ? '' : '@worktree'} ${args.slice(2).join(' ')}` : file === 'gh' ? `gh ${args.join(' ')}` : 'claude';
      calls.push({ step, file, args, cwd: opts.cwd, head: state.out['git symbolic-ref'].trim() });
      const switched = step.match(/^git switch (?:-C )?(\S+)$/);
      if (switched) state.out['git symbolic-ref'] = `${switched[1]}\n`;
      if (store && step === 'data.mjs') { state.compiled = true; write(join(args[args.indexOf('--out') + 1], 'Tauracle_Data', 'Zones.lua'), 'new'); }
      if (realPlan && step === 'plan.mjs') {
        const { refused } = await writePlan({ specsPath: ctx.specsPath, repo: dir, liveDir: ctx.liveDir, now: ctx.now, dest: join(dir, 'addon', 'Tauracle', 'Generated', 'Plan.lua') });
        return { code: refused.length ? 1 : 0, stdout: '', stderr: refused.join('\n') };
      }
      if (state.compiled && step === 'plan.mjs') write(join(dir, 'addon', 'Tauracle', 'Generated', 'Plan.lua'), 'new');
      if (state.compiled && step === 'route.mjs') write(join(dir, 'addon', 'Tauracle_RouteHorde', args.includes('--aggregate') ? 'Aggregate.lua' : 'Route.lua'), 'new');
      if (file === 'git') assert.ok(args[0] === '-C' && [dir, worktree, `${worktree}-2`].includes(args[1]), 'every git call names its checkout');
      if (step === 'claude') onClaude(ctx);
      if (step === 'claude') return { code: state.claudeCode, stdout: state.claudeSays, stderr: '' };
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
const steps = (calls) => calls.map((c) => c.step).filter((s) => !FOREVER_TAIL.includes(s) && !s.startsWith('gh '));
const MERGE_CHECKS = ['git symbolic-ref --short -q HEAD', 'git status --porcelain'];
const LANDED = (worktree) => [
  'git push origin feat/wow-forever-addon',
  `git worktree remove ${worktree}`,
  `git branch -d ${BRANCH}`,
];
/** The steps after claude up to the merge: commit its edit on a branch in a worktree, test it there, check the checkout. */
const COMMITTED = (worktree) => [
  'git branch --list --format=%(refname:short) refresh/2026-12-04*',
  `git worktree add -b ${BRANCH} ${worktree} feat/wow-forever-addon`,
  `git@worktree commit -m chore(research): refresh druid-feral.json 2026-12-04 -m Co-Authored-By: Claude <noreply@anthropic.com>\nClaude-Session: headless tauracle-refresh 2026-12-04 -- ${SPEC.research}`,
];
const VERIFIED = (worktree) => [...COMMITTED(worktree), 'prepare', 'npm test worktree', ...MERGE_CHECKS];
const MERGE = [`git diff --name-only feat/wow-forever-addon...${BRANCH}`, 'git rev-parse HEAD', `git merge --ff-only ${BRANCH}`];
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
    ...BUILD, 'claude', ...VERIFIED(worktree), ...MERGE, 'plan.mjs', 'npm test main', ...LANDED(worktree),
  ]);
  assert.deepEqual(JSON.parse(readFileSync(join(worktree, SPEC.research), 'utf8')), EDITED, "claude's edit is what the worktree commits");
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
  const { ctx, deps, calls, worktree } = sandbox(t, { changed: [URL_A], fail: { 'npm test worktree': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls), [...BUILD, 'claude', ...COMMITTED(worktree), 'prepare', 'npm test worktree']);
  assert.ok(lines.some((l) => / verify failed: refresh\/2026-12-04 stays unmerged; 1 page\(s\) stay pending/.test(l)));
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
  assert.equal(readLedger(ctx.ledgerPath).pendingMerge, undefined);
});

const REJECTED = { ...feral, asOf: '2026-12-04', talents: [{ ...feral.talents[0], talent: 'Rejected Talent' }] };
const planOf = (dir) => readFileSync(join(dir, 'addon', 'Tauracle', 'Generated', 'Plan.lua'), 'utf8');

for (const [name, opts] of [
  ['tests failing in the refresh worktree', { fail: { 'npm test worktree': 1 } }],
  ['tests failing after the merge', { fail: { 'npm test main': 1 } }],
  ['a merge conflict', { fail: { 'git merge --ff-only': 128, 'git merge --no-edit': 1 } }],
  ['a failed claude run', { claudeCode: 1 }],
]) {
  test(`${name}: the research claude wrote leaves the live copy and the game's Plan.lua`, async (t) => {
    const { dir, ctx, deps } = sandbox(t, { changed: [URL_A], store: true, realPlan: true, onClaude: (c) => write(liveFeral(c), REJECTED), ...opts });
    const before = `${JSON.stringify({ ...feral, asOf: '2026-12-01' })}\n`;
    write(liveFeral(ctx), before);
    assert.equal((await runRefresh(deps)).code, 1);
    assert.ok(!planOf(dir).includes('Rejected Talent'));
    assert.match(planOf(dir), /researchAsOf = "2026-12-01"/);
    assert.equal(readFileSync(liveFeral(ctx), 'utf8'), before);
    assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
  });
}

test('a tested branch that waits a night and then fails takes its research out of the live copy and Plan.lua', async (t) => {
  const { dir, ctx, deps, state } = sandbox(t, {
    changed: [URL_A], realPlan: true, out: { 'git status': ' M tools/plan.mjs\n' }, onClaude: (c) => write(liveFeral(c), REJECTED),
  });
  await runRefresh(deps);
  assert.ok(planOf(dir).includes('Rejected Talent'), 'research whose tests passed is used while its branch waits');
  Object.assign(state, { claude: null, fail: { 'npm test main': 1 } });
  state.out['git status'] = '';
  assert.equal((await runRefresh(deps)).code, 1);
  assert.ok(!planOf(dir).includes('Rejected Talent'));
  assert.ok(!existsSync(liveFeral(ctx)));
});

test('a run that died while claude edited leaves no edit to the next run', async (t) => {
  const { dir, ctx, deps, state } = sandbox(t, { changed: [URL_A], realPlan: true, onClaude: (c) => { write(liveFeral(c), '{ "asOf": '); throw new Error('power cut'); } });
  await assert.rejects(runRefresh(deps), /power cut/);
  state.claude = null;
  assert.equal((await runRefresh(deps)).code, 0);
  assert.ok(!existsSync(liveFeral(ctx)));
  assert.match(planOf(dir), /researchAsOf = "2026-11-17"/);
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
    assert.deepEqual(steps(calls), [...MERGE_CHECKS, ...MERGE, 'plan.mjs', 'npm test main', ...LANDED(worktree)]);
    assert.equal(readLedger(ctx.ledgerPath).pendingMerge, undefined);
  });
}

test('while Wow.exe runs the tested branch waits and claude is not run again for new pages', async (t) => {
  const { ctx, deps, calls, worktree } = sandbox(t, { changed: [URL_A], game: true });
  const first = await runRefresh(deps);
  assert.deepEqual(steps(calls), ['claude', ...VERIFIED(worktree)]);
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
  assert.deepEqual(steps(calls).slice(BUILD.length + 1 + VERIFIED(worktree).length), [
    ...MERGE, `git merge --no-edit ${BRANCH}`, 'plan.mjs', 'npm test main', ...LANDED(worktree),
  ]);
  assert.ok(lines.some((l) => /\(merge commit\)$/.test(l)));
});

test('a conflict aborts the merge, keeps the branch and puts the pages back to pending', async (t) => {
  const { ctx, deps, calls, worktree } = sandbox(t, { changed: [URL_A], fail: { 'git merge --ff-only': 128, 'git merge --no-edit': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls).slice(BUILD.length + 1 + VERIFIED(worktree).length), [
    ...MERGE, `git merge --no-edit ${BRANCH}`, 'git merge --abort', 'plan.mjs',
  ]);
  assert.ok(lines.some((l) => / merge failed: refresh\/2026-12-04 conflicts with feat\/wow-forever-addon; merge --abort exit=0/.test(l)));
  const ledger = readLedger(ctx.ledgerPath);
  assert.equal(ledger.pendingMerge, undefined);
  assert.deepEqual(ledger.pendingResearch, PENDING_A);
});

test('failing tests after the merge move the branch back to the head before it and push nothing', async (t) => {
  const { ctx, deps, calls, worktree } = sandbox(t, { changed: [URL_A], fail: { 'npm test main': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls).slice(BUILD.length + 1 + VERIFIED(worktree).length), [
    ...MERGE, 'plan.mjs', 'npm test main', 'git reset --keep abc1234', 'plan.mjs',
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
  assert.ok(first.lines.some((l) => / push failed: the commits stay local; the next run pushes once more, then holds them$/.test(l)));
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, true);
  assert.ok(LANDED(worktree).every((s) => steps(calls).includes(s)));
  state.fail = {};
  calls.length = 0;
  const second = await runRefresh(deps);
  assert.equal(second.code, 0);
  assert.deepEqual(steps(calls), ['git push origin feat/wow-forever-addon']);
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, undefined);
});

const OUTPUTS_STATUS = 'git status --porcelain -- data/overrides data/spell-supersede.json';
const CHANGED_OVERRIDES = { [OUTPUTS_STATUS]: ' M data/overrides/quests.json\n' };
const COMMIT_OVERRIDES = 'git commit -m chore(consensus): quest overrides 2026-12-04 -- data/overrides';
const ghCalls = (calls) => calls.filter((c) => c.file === 'gh');
const ghArg = (call, flag) => call.args[call.args.indexOf(flag) + 1];

test('tests failing on changed outputs commit them only on a held refresh/<date>-data branch and open one issue', async (t) => {
  const { dir, ctx, deps, calls, state } = sandbox(t, { fail: { 'npm test main': 1 }, out: CHANGED_OVERRIDES });
  const fileUrl = `file:///${dir.replaceAll('\\', '/')}/tests/route-residual.test.mjs:139:107`;
  state.out['npm test main'] = `✖ Desperate Prayer ends at High Priest Rohan (34.6378ms)\n    at TestContext (${fileUrl})\n✖ failing tests:\n\n✖ Desperate Prayer ends at High Priest Rohan (34.6378ms)\n`;
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.deepEqual(steps(calls).slice(BUILD.length), [
    'npm test main', 'git symbolic-ref --short -q HEAD', 'git switch -C refresh/2026-12-04-data', 'git add -- data/overrides', COMMIT_OVERRIDES,
    'git switch feat/wow-forever-addon',
  ]);
  assert.deepEqual(calls.filter((c) => c.step.startsWith('git commit')).map((c) => c.head), ['refresh/2026-12-04-data'], 'no commit lands on the work branch');
  assert.equal(state.out['git symbolic-ref'], 'feat/wow-forever-addon\n', 'the checkout ends on the work branch');
  assert.ok(lines.some((l) => / hold data\/overrides committed on refresh\/2026-12-04-data; feat\/wow-forever-addon keeps its last tested outputs$/.test(l)));
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, undefined, 'nothing waits to be pushed');
  const gh = ghCalls(calls);
  assert.deepEqual(gh.map((c) => c.args.slice(0, 2).join(' ')), ['issue list', 'label create', 'issue create']);
  assert.ok(gh.every((c) => ghArg(c, '--repo') === 'kyle-sexton/tauracle'));
  assert.equal(ghArg(gh[0], '--label'), 'nightly-refresh');
  assert.equal(gh[1].args[2], 'nightly-refresh');
  const create = gh[2];
  assert.equal(ghArg(create, '--title'), 'Fix the failing nightly refresh');
  assert.deepEqual(create.args.filter((a, i) => create.args[i - 1] === '--label'), ['nightly-refresh', 'bug']);
  const body = ghArg(create, '--body');
  assert.ok(body.includes('2026-12-04'));
  assert.ok(body.includes('**Failed steps:** test'));
  assert.ok(body.includes('- `refresh/2026-12-04-data`'));
  assert.ok(body.includes('**Failing tests:**\n- `Desperate Prayer ends at High Priest Rohan`\n\n'), 'each failing test once, without its duration');
  assert.ok(body.includes('./tests/route-residual.test.mjs:139:107'), 'a checkout path is repo-relative');
  assert.ok(!body.includes(dir) && !/\b[A-Za-z]:[\\/]/.test(body), 'no machine path reaches the issue');
});

test('no account, character or game folder name reaches an issue, in a path with spaces and either slash', () => {
  const save = 'C:/Program Files (x86)/World of Warcraft/_forever_/WTF/Account/12345678#1/91/Some-Char/SavedVariables/Tauracle.lua';
  for (const path of [save, save.replaceAll('/', '\\'), save.replaceAll('/', '\\\\'), `D:/Own Games/WoW/${save.slice(save.indexOf('WTF'))}`]) {
    const out = scrubPaths(`Error: no macros-cache.txt beside ${path}\n  path: '${path}' }\nnext line`, 'D:/r/tauracle');
    for (const secret of ['12345678', 'Some-Char', 'Program', 'Warcraft', '_forever_']) assert.ok(!out.includes(secret), `${secret} in ${out}`);
    assert.match(out, /^Error: no macros-cache\.txt beside .*\n {2}path: '.*' }\nnext line$/);
  }
  assert.equal(scrubPaths('missing C:\\Program Files (x86)\\World of Warcraft\\_forever_\\Interface\\AddOns\\Pawn', 'D:/r/tauracle'), 'missing <path>');
});

test('a clean run with changed outputs tests, commits them on the work branch, pushes, and closes the open issue', async (t) => {
  const { deps, calls } = sandbox(t, { out: { ...CHANGED_OVERRIDES, 'gh issue list': '[{"number":41}]\n' } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(BUILD.length), [
    'npm test main', 'git symbolic-ref --short -q HEAD', 'git add -- data/overrides', COMMIT_OVERRIDES, 'git push origin feat/wow-forever-addon',
  ]);
  assert.deepEqual(calls.filter((c) => c.step.startsWith('git commit')).map((c) => c.head), ['feat/wow-forever-addon']);
  const gh = ghCalls(calls);
  assert.deepEqual(gh.map((c) => c.args.slice(0, 3).join(' ')), ['issue list --label', 'issue close 41']);
  assert.match(ghArg(gh[1], '--comment'), /2026-12-04 ran clean/);
  assert.ok(lines.some((l) => / alert closed #41$/.test(l)));
});

test('a clean run with no open issue makes no issue', async (t) => {
  const { calls, deps } = sandbox(t);
  assert.equal((await runRefresh(deps)).code, 0);
  assert.deepEqual(ghCalls(calls).map((c) => c.args.slice(0, 2).join(' ')), ['issue list']);
});

test('a push refused on two runs moves the unpushed commits to refresh/<date>-push, comments on the open issue, and is not retried again', async (t) => {
  const { ctx, deps, calls, state } = sandbox(t, { out: CHANGED_OVERRIDES, fail: { 'git push': 1 } });
  const first = await runRefresh(deps);
  assert.equal(first.code, 1);
  assert.equal(calls.filter((c) => c.step.startsWith('git push')).length, 1);
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, true);
  Object.assign(state.out, { [OUTPUTS_STATUS]: '', 'gh issue list': '[{"number":41}]\n' });
  calls.length = 0;
  const second = await runRefresh(deps);
  assert.equal(second.code, 1);
  assert.deepEqual(steps(calls), [
    'git push origin feat/wow-forever-addon', 'git branch -f refresh/2026-12-04-push feat/wow-forever-addon', 'git symbolic-ref --short -q HEAD',
    'git reset --keep origin/feat/wow-forever-addon',
  ]);
  assert.equal(readLedger(ctx.ledgerPath).pendingPush, undefined);
  assert.ok(second.lines.some((l) => / hold feat\/wow-forever-addon's unpushed commits are on refresh\/2026-12-04-push; feat\/wow-forever-addon is back at origin\/feat\/wow-forever-addon$/.test(l)));
  const gh = ghCalls(calls);
  assert.deepEqual(gh.map((c) => c.args.slice(0, 3).join(' ')), ['issue list --label', 'issue comment 41']);
  assert.match(ghArg(gh[1], '--body'), /\*\*Failed steps:\*\* push\n\n\*\*Held local branches\*\*.*\n- `refresh\/2026-12-04-push`/);
  calls.length = 0;
  const third = await runRefresh(deps);
  assert.ok(!steps(calls).some((s) => s.startsWith('git push')), 'the held push is not tried again');
  assert.equal(third.code, 0);
});

test('a gh failure is logged and leaves the run\'s outcome alone', async (t) => {
  const { deps, state } = sandbox(t, { failStep: 'route.mjs' });
  state.fail['gh issue list'] = 1;
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / alert failed: gh issue list exit=1 boom$/.test(l)));
  assert.equal(lines.at(-1).endsWith(' done code=1'), true);
});

test('a store change rebuilds data, plan, routes and aggregate before the one npm test, and a pass keeps the new build', async (t) => {
  const { dir, deps, calls } = sandbox(t, { store: true });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  const tail = calls.slice(calls.findIndex((c) => c.step === 'data.mjs'));
  assert.deepEqual(tail.filter((c) => c.file !== 'gh').map((c) => [c.step, ...c.args.slice(1)].join(' ')), [
    `data.mjs --out ${join(dir, 'data', 'forever', 'release')}`, 'plan.mjs', 'route.mjs', 'route.mjs --aggregate', 'route-audit.mjs --known-holds --json', 'npm test main',
  ]);
  for (const f of BUILT_FILES) assert.equal(readFileSync(join(dir, f), 'utf8'), 'new', f);
  assert.ok(!existsSync(join(dir, 'data', 'forever', 'last-good')));
  assert.ok(lines.some((l) => / data released Tauracle_Data, plan and routes$/.test(l)));
  assert.deepEqual(ghCalls(calls).map((c) => c.args.slice(0, 2).join(' ')), ['issue list'], 'no hold added, no review issue');
});

const HELD = 'route|accept-held||5-11 Dun Morogh|96390|accept|';
const AUDIT_ADDED = { 'route-audit.mjs': `held-added Alliance ${HELD}\nheld-removed Horde route|accept-held||6-10 Durotar|826|accept|\n` };

test('a new build whose audit holds a new accept commits the known lists with the outputs and lists the hold on a review issue', async (t) => {
  const { deps, calls } = sandbox(t, { store: true, out: { ...CHANGED_OVERRIDES, ...AUDIT_ADDED } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.ok(calls.some((c) => c.step === 'git add -- data/overrides tests/fixtures/route-audit'), 'the known lists are committed with the outputs');
  const create = ghCalls(calls).find((c) => c.args.slice(0, 2).join(' ') === 'issue create' && c.args.includes('threat-hold-review'));
  assert.ok(create, 'a review issue is opened');
  assert.match(ghArg(create, '--body'), new RegExp(`- Alliance: \`${HELD.replaceAll('|', '\\|')}\``));
  assert.doesNotMatch(ghArg(create, '--body'), /826/, 'a dropped hold needs no review');
  assert.ok(lines.some((l) => l.trim() === `held-added Alliance ${HELD}`));
});

test('tests failing on a build whose audit holds a new accept hold the known lists with the outputs and open no review issue', async (t) => {
  const { deps, calls } = sandbox(t, { store: true, out: { ...CHANGED_OVERRIDES, ...AUDIT_ADDED }, fail: { 'npm test main': 1 } });
  assert.equal((await runRefresh(deps)).code, 1);
  const added = calls.find((c) => c.step.startsWith('git add --'));
  assert.equal(added.step, 'git add -- data/overrides tests/fixtures/route-audit');
  assert.equal(added.head, 'refresh/2026-12-04-data');
  assert.ok(!ghCalls(calls).some((c) => c.args.includes('threat-hold-review')));
});

test('a failed audit of the new build restores the known lists, runs no test, puts the last good build back and holds the outputs', async (t) => {
  const { dir, deps, calls } = sandbox(t, { store: true, out: CHANGED_OVERRIDES, fail: { 'route-audit.mjs': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / audit known-holds exit=1$/.test(l)));
  assert.ok(calls.some((c) => c.step === 'git restore --source=HEAD --staged --worktree -- tests/fixtures/route-audit'));
  assert.ok(!calls.some((c) => c.step.startsWith('npm test')));
  for (const f of BUILT_FILES) assert.equal(readFileSync(join(dir, f), 'utf8'), 'old', f);
  assert.equal(calls.find((c) => c.step.startsWith('git add --')).head, 'refresh/2026-12-04-data');
});

const heldLines = (kind, n) => `${Array.from({ length: n }, (_, i) => `held-${kind} Alliance route|accept-held||5-11 Dun Morogh|${i + 1}|accept|`).join('\n')}\n`;

for (const [kind, said] of [['added', 'new'], ['removed', 'dropped']]) {
  test(`more ${said} held accepts than HOLD_CHANGE_MAX keep the last good build, hold the outputs with the known lists and open the alert issue`, async (t) => {
    const { dir, deps, calls } = sandbox(t, { store: true, out: { ...CHANGED_OVERRIDES, 'route-audit.mjs': heldLines(kind, HOLD_CHANGE_MAX + 1) } });
    const { lines, code } = await runRefresh(deps);
    assert.equal(code, 1);
    assert.ok(lines.some((l) => new RegExp(` audit failed: ${HOLD_CHANGE_MAX + 1} ${said} held accepts, more than ${HOLD_CHANGE_MAX}`).test(l)));
    const added = calls.find((c) => c.step.startsWith('git add --'));
    assert.deepEqual([added.step, added.head], ['git add -- data/overrides tests/fixtures/route-audit', 'refresh/2026-12-04-data']);
    for (const f of BUILT_FILES) assert.equal(readFileSync(join(dir, f), 'utf8'), 'old', f);
    const created = ghCalls(calls).filter((c) => c.args.slice(0, 2).join(' ') === 'issue create');
    assert.deepEqual(created.map((c) => ghArg(c, '--label')), ['nightly-refresh']);
  });
}

test('HOLD_CHANGE_MAX dropped held accepts still release the build', async (t) => {
  const { deps } = sandbox(t, { store: true, out: { 'route-audit.mjs': heldLines('removed', HOLD_CHANGE_MAX) } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.ok(lines.some((l) => / data released /.test(l)));
});

test('a new hold whose commit waits (the checkout on another branch) opens no review issue', async (t) => {
  const { deps, calls } = sandbox(t, { store: true, out: { ...CHANGED_OVERRIDES, ...AUDIT_ADDED, 'git symbolic-ref': 'other\n' } });
  await runRefresh(deps);
  assert.ok(!calls.some((c) => c.step.startsWith('git commit')));
  assert.ok(!ghCalls(calls).some((c) => c.args.includes('threat-hold-review')));
});

test('tests failing on a rebuild put back every built file: data, plan, routes and aggregate', async (t) => {
  const { dir, deps } = sandbox(t, { store: true, fail: { 'npm test main': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  for (const f of BUILT_FILES) assert.equal(readFileSync(join(dir, f), 'utf8'), 'old', f);
  assert.ok(!existsSync(join(dir, 'data', 'forever', 'last-good')));
  assert.ok(lines.some((l) => / data failed: tests fail on the new build; the last good build is back$/.test(l)));
});

test('a failed route compile in the rebuild puts the last good build back and runs no test', async (t) => {
  const { dir, deps, calls } = sandbox(t, { store: true, fail: { 'route.mjs': 1 } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(!calls.some((c) => c.step.startsWith('npm test')));
  for (const f of BUILT_FILES) assert.equal(readFileSync(join(dir, f), 'utf8'), 'old', f);
  assert.ok(lines.some((l) => / data failed: the build chain stopped; the last good build is back$/.test(l)));
});

const SKIPPED = '  ﹣ route replay: Horde (0.2ms) # missing D:\\x\\Route.lua\nℹ skipped 1\n';

test('a test skipped for missing data in the main checkout fails the run, names itself on the issue and keeps the last good build', async (t) => {
  const { dir, deps, calls } = sandbox(t, { store: true, out: { 'npm test main': SKIPPED } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / test failed: 1 test\(s\) skipped for missing data$/.test(l)));
  for (const f of BUILT_FILES) assert.equal(readFileSync(join(dir, f), 'utf8'), 'old', f);
  const create = ghCalls(calls).find((c) => c.args.slice(0, 2).join(' ') === 'issue create');
  assert.match(ghArg(create, '--body'), /\*\*Failing tests:\*\*\n- `route replay: Horde \(skipped: missing <path>\)`/);
});

test('a skip in the refresh worktree, which has no game data, and one only a play session can lift fail nothing', async (t) => {
  const main = [
    'pin on real data: Tauracle_Data serves PawnScales as the vendored copy did (0.4ms) # no real data: x',
    'the headless dump matches the in-game dump per map, row and field, each difference with a known cause (0.1ms) # the in-game dump has no adapter copy',
    "bar replay: Turok's real bars and macros (0.8ms) # Turok's journal lacks a bars entry",
  ].map((l) => `﹣ ${l}\n`).join('');
  const { deps, calls } = sandbox(t, { changed: [URL_A], store: true, out: { 'npm test worktree': SKIPPED, 'npm test main': main } });
  assert.equal((await runRefresh(deps)).code, 0);
  assert.ok(steps(calls).includes(`git merge --ff-only ${BRANCH}`));
});

test('failingTestNames lists each failed test once, without its duration', () => {
  const out = '✔ fine (1ms)\n  ✖ a broken thing (3.2ms)\n  ⚠ no pickup (0.8ms) # 1: 17-22\n✖ failing tests:\n\n  ✖ a broken thing (3.2ms)\n  ✖ another (1s)\n';
  assert.deepEqual(failingTestNames(out), ['a broken thing', 'another']);
});

test('claude leaving the live research as the tracked file has it clears the pages and commits nothing', async (t) => {
  const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], onClaude: () => {}, claudeSays: 'unchanged=data/live/research/druid-feral.json\n' });
  assert.equal((await runRefresh(deps)).code, 0);
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, []);
  assert.ok(!steps(calls).some((s) => s.startsWith('git')));
});

test('claude stopping without comparing a file keeps its pages pending and fails the run', async (t) => {
  const { ctx, deps } = sandbox(t, { changed: [URL_A], onClaude: () => {}, claudeSays: 'I could not read the cached page.\n' });
  assert.equal((await runRefresh(deps)).code, 1);
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
});

for (const [name, onClaude, why] of [
  ['a live file its pages do not name', (c) => { write(liveFeral(c), EDITED); write(join(c.liveDir, 'mage-frost.json'), '{}'); }, / verify failed: claude changed mage-frost\.json, which its pages do not name; 1 page\(s\) stay pending/],
  ['a file that is no JSON', (c) => write(liveFeral(c), 'not json'), / verify failed: .*JSON.*; 1 page\(s\) stay pending/],
]) {
  test(`claude writing ${name} is refused: no branch, its edits gone, the pages pending`, async (t) => {
    const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], onClaude });
    const { lines, code } = await runRefresh(deps);
    assert.equal(code, 1);
    assert.ok(lines.some((l) => why.test(l)));
    assert.ok(!steps(calls).some((s) => s.startsWith('git')));
    assert.ok(!existsSync(liveFeral(ctx)) && !existsSync(join(ctx.liveDir, 'mage-frost.json')));
    assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
  });
}

test('the run commits, merges and pushes on the work branch it is given', async (t) => {
  const { deps, calls } = sandbox(t, { changed: [URL_A], out: { ...CHANGED_OVERRIDES, 'git symbolic-ref': 'feat/next\n' } });
  assert.equal((await runRefresh({ ...deps, workBranch: 'feat/next' })).code, 0);
  const ran = steps(calls);
  for (const s of [/^git worktree add .* feat\/next$/, /^git merge --ff-only /, /^git commit .* -- data\/overrides$/, /^git push origin feat\/next$/]) assert.ok(ran.some((x) => s.test(x)), String(s));
  assert.ok(!ran.some((s) => s.includes('feat/wow-forever-addon')));
});

test('refreshBranch names the work branch, the example config\'s value is the default, and main is refused', () => {
  const example = JSON.parse(readFileSync(join(root, 'tauracle.config.example.json'), 'utf8'));
  assert.equal(workBranchOf({}), 'feat/wow-forever-addon');
  assert.equal(workBranchOf(example), workBranchOf({}));
  assert.equal(workBranchOf({ refreshBranch: 'feat/next' }), 'feat/next');
  for (const bad of ['main', 'master', 'refs/heads/main', '', '--mirror', '+feat/x', 'a:main', 3]) {
    assert.throws(() => workBranchOf({ refreshBranch: bad }), /refreshBranch in tauracle\.config\.json/, String(bad));
  }
});

test('a taken refresh branch name gets a suffix, and its worktree too', async (t) => {
  const { deps, calls, worktree } = sandbox(t, { changed: [URL_A], out: { 'git branch --list': `${BRANCH}\n${BRANCH}-data\n` } });
  assert.equal((await runRefresh(deps)).code, 0);
  assert.ok(steps(calls).includes(`git worktree add -b ${BRANCH}-2 ${worktree}-2 feat/wow-forever-addon`));
  assert.ok(steps(calls).includes(`git merge --ff-only ${BRANCH}-2`));
});

test('a worktree or commit that fails leaves the pages pending and tests nothing', async (t) => {
  for (const step of ['git worktree add', 'git@worktree commit']) {
    const { ctx, deps, calls } = sandbox(t, { changed: [URL_A], fail: { [step]: 1 } });
    const { lines, code } = await runRefresh(deps);
    assert.equal(code, 1);
    assert.ok(lines.some((l) => / verify failed: refresh\/2026-12-04 not committed \(exit=1\); 1 page\(s\) stay pending/.test(l)));
    assert.ok(!steps(calls).includes('npm test worktree'));
    assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
  }
});

test('a waiting branch that changes a file outside data/research is never merged', async (t) => {
  const { ctx, deps, calls, worktree } = sandbox(t, { claude: null, out: { 'git diff --name-only': `${SPEC.research}\ntools/plan.mjs\n` } });
  write(ctx.ledgerPath, { pendingMerge: { branch: BRANCH, worktree, pages: PENDING_A } });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(!steps(calls).some((s) => s.startsWith('git merge') || s.startsWith('git push')));
  assert.ok(lines.some((l) => / merge failed: refresh\/2026-12-04 changes tools\/plan\.mjs, outside data\/research\/; the branch stays$/.test(l)));
  assert.deepEqual(readLedger(ctx.ledgerPath).pendingResearch, PENDING_A);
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

test('claude gets the prompt path and file tools only: no shell, web or MCP tool, and edits in data/live/research alone', () => {
  const args = claudeArgs('D:\\repo\\data\\refresh-prompt.md', ['--model', 'x']);
  assert.equal(args[1], 'Read D:/repo/data/refresh-prompt.md and follow its instructions exactly.');
  const value = (flag) => args[args.indexOf(flag) + 1];
  assert.equal(value('--tools'), 'Read,Edit,Write,Glob,Grep');
  assert.equal(value('--allowedTools'), 'Edit(/data/live/research/**)');
  assert.equal(value('--permission-mode'), 'dontAsk', 'acceptEdits would let it edit the whole checkout');
  assert.ok(args.includes('--strict-mcp-config'));
  const refused = value('--disallowedTools').split(',');
  for (const rule of ['Bash', 'PowerShell', 'WebFetch', 'WebSearch', 'mcp__*', 'Read(tauracle.config.json)']) assert.ok(refused.includes(rule), rule);
  assert.deepEqual(args.slice(-2), ['--model', 'x']);
});

test('fillPrompt fills the values it knows and keeps an unknown placeholder', () => {
  const text = fillPrompt('{{repo}} {{date}} {{unknown}}', { repo: 'D:\\r\\tauracle', date: '2026-12-04', pages: [], cacheRoot: 'D:/r/tauracle/data/web-cache' });
  assert.equal(text, 'D:/r/tauracle 2026-12-04 {{unknown}}');
});
