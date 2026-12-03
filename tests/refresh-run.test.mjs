import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { checkDue, readLedger } from '../tools/refresh.mjs';
import { claudeArgs, fillPrompt, findClaude, runRefresh, takeRunLock, writeLog } from '../tools/refresh-run.mjs';

const root = join(import.meta.dirname, '..');
const feral = JSON.parse(readFileSync(join(root, 'data', 'research', 'druid-feral.json'), 'utf8'));
const SPEC = { classId: 11, specId: 2, scaleName: 'Feral (Damage)', research: 'data/research/druid-feral.json', leveling: true, tab: 2, primaryForTab: true };
const URL_A = 'https://www.icy-veins.com/wow-forever/feral-druid-leveling';

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

/** A checkout in a temp folder with stubbed processes; `changed` lists the urls the stub research reports changed. */
function sandbox(t, { game = false, claude = 'C:/bin/claude.exe', claudeCode = 0, changed = [], failStep } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-run-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(join(root, 'tests', 'fixtures', 'addons'), join(dir, 'AddOns'), { recursive: true });
  write(join(dir, 'data', 'specs.json'), { specs: [SPEC] });
  write(join(dir, SPEC.research), { ...feral, asOf: '2026-11-17' });
  const calls = [];
  const state = { game, claude, claudeCode, changed };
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
    run: async (file, args) => {
      const step = file === process.execPath ? basename(args[0]) : 'claude';
      calls.push({ step, file, args });
      if (step === 'claude') return { code: state.claudeCode, stdout: 'changed=druid-feral.json', stderr: '' };
      return { code: step === failStep ? 2 : 0, stdout: `${step} ok`, stderr: step === failStep ? 'boom' : '' };
    },
    research: async () => [
      { url: URL_A, files: [SPEC.research], via: 'firecrawl', changed: state.changed.includes(URL_A) },
      { url: 'https://www.method.gg/x', files: [SPEC.research], via: 'plain', changed: false },
    ],
  };
  return { dir, ctx, deps, calls, state };
}

const steps = (calls) => calls.map((c) => c.step);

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

test('a really changed page runs claude once with the filled prompt, clears the pending pages and rebuilds the plan', async (t) => {
  const { dir, ctx, deps, calls } = sandbox(t, { changed: [URL_A] });
  const { code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls), ['vendor.mjs', 'route.mjs', 'plan.mjs', 'claude', 'plan.mjs']);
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
