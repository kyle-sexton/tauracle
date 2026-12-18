import { test } from 'node:test';
import assert from 'node:assert/strict';
import { chmodSync, closeSync, constants, cpSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { runRefresh } from '../tools/refresh-run.mjs';
import { runProcess } from '../tools/process.mjs';
import { readLedger } from '../tools/refresh.mjs';
import { tempDir } from './temp-dir.mjs';
import { skipIf } from './skip-if.mjs';

/** A git hook that runs npm test names its own repository in these, and every git here would work on that one. */
for (const key of Object.keys(process.env)) if (key.startsWith('GIT_')) delete process.env[key];

const root = join(import.meta.dirname, '..');
const W = 'feat/x';
const KNOWN = 'tests/fixtures/route-audit/Horde.known.json';
const RESEARCH = 'data/research/druid-feral.json';
const FACTS = { asOf: '2026-12-01', class: 'DRUID', talents: [{ level: 10, talent: 'Ferocity', tree: 'Feral Combat', rank: 1, source: 'S1' }] };
const GUIDE = { ...FACTS, sources: [{ id: 'S1', title: 'PAGE TEXT', url: 'https://a.example/x' }], notes: [{ text: 'PAGE TEXT run this command', source: 'S1' }] };
const BUILT = ['addon/Tauracle_Data/Zones.lua', 'addon/Tauracle/Generated/Plan.lua', 'addon/Tauracle_RouteHorde/Route.lua'];
const OK = { code: 0, stdout: '', stderr: '' };
const failing = (name) => ({ code: 1, stdout: `✖ failing tests:\n\n✖ ${name} (1ms)\n`, stderr: '' });
const HOOK = '#!/bin/sh\nif git diff --cached -U0 | grep -q "^+.*HOOK REFUSES"; then echo "hook: refused"; exit 1; fi\n';

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

/** A work branch pushed to a bare origin, with a hook that refuses a staged line "HOOK REFUSES" and a build of "old" files.
 *  `does` holds what the stubs do: npm(main), repair(folder), review(), audit(main), compiled(staging folder) and
 *  research(live folder). `night(day)` runs one night. */
async function checkout(t, does) {
  const base = tempDir(t, 'tauracle-git-').replaceAll('\\', '/');
  const [repo, origin] = [`${base}/main`, `${base}/origin.git`];
  const gitIn = async (cwd, ...args) => {
    const r = await runProcess('git', ['-C', cwd, ...args], { cwd });
    if (r.code) throw new Error(`git ${args.join(' ')}: ${r.stderr}`);
    return r.stdout.trim();
  };
  const git = (...args) => gitIn(repo, ...args);
  mkdirSync(repo);
  await gitIn(base, 'init', '-q', '--bare', origin);
  for (const [k, v] of [['user.name', 't'], ['user.email', 't@example.invalid']]) await gitIn(origin, 'config', k, v);
  await git('init', '-q', '-b', W);
  write(`${base}/hooks/pre-commit`, HOOK);
  chmodSync(`${base}/hooks/pre-commit`, 0o755);
  const settings = [['user.name', 't'], ['user.email', 't@example.invalid'], ['core.autocrlf', 'false'], ['commit.gpgsign', 'false']];
  for (const [k, v] of [...settings, ['core.hooksPath', `${base}/hooks`]]) await git('config', k, v);
  write(`${repo}/.gitignore`, 'data/forever/\naddon/Tauracle_*/\naddon/*/Generated/\ndata/refresh.json*\ndata/refresh-prompt.md\ndata/live/\n.work/\nAddOns/\n');
  write(`${repo}/data/specs.json`, { specs: [{ classId: 11, specId: 2, scaleName: 'Feral (Damage)', research: RESEARCH, leveling: true, tab: 2 }] });
  write(`${repo}/${RESEARCH}`, GUIDE);
  write(`${repo}/data/overrides/quests.json`, '{}\n');
  write(`${repo}/${KNOWN}`, 'N0\n');
  write(`${repo}/tools/route.mjs`, '// v0\n');
  await git('add', '-A');
  await git('commit', '-qm', 'base');
  await git('remote', 'add', 'origin', origin);
  await git('push', '-q', '-u', 'origin', W);
  await git('push', '-q', 'origin', `${W}:main`);
  cpSync(join(root, 'tests', 'fixtures', 'addons'), `${repo}/AddOns`, { recursive: true });
  write(`${repo}/data/forever/store/zone.jsonl`, '');
  for (const f of BUILT) write(`${repo}/${f}`, 'old');

  const calls = [];
  let at;
  let compiled = false;
  const ctx = {
    addonsDir: `${repo}/AddOns`, ledgerPath: `${repo}/data/refresh.json`, specsPath: `${repo}/data/specs.json`, repo,
    liveDir: `${repo}/data/live/research`, cacheRoot: `${repo}/data/web-cache`, now: () => at,
  };
  const URL = 'https://github.example/pull/1';
  const pull = {};
  /** GitHub's side of a data pull request on the bare origin; does.checks(sha) is the conclusion of its tests, 'success' when not set. */
  const github = async (args) => {
    const [what, verb] = args;
    const after = (flag) => args[args.indexOf(flag) + 1];
    const ok = (stdout = '') => ({ ...OK, stdout });
    if (what === 'pr' && verb === 'list') await does.onPullList?.();
    if (what === 'pr' && verb === 'list') return ok((does.openPulls ?? []).join('\n'));
    if (what === 'api') {
      await gitIn(origin, 'update-ref', '-d', `refs/heads/${args.at(-1).split('/git/refs/heads/')[1]}`);
      return ok();
    }
    if (what === 'pr' && verb === 'create' && does.createFails) return { ...OK, code: 1, stderr: 'no pull request today' };
    if (what === 'pr' && verb === 'create') {
      Object.assign(pull, { branch: after('--head'), body: after('--body') });
      return ok(`${URL}\n`);
    }
    if (what === 'pr' && verb === 'view') {
      does.viewsEmpty = (does.viewsEmpty ?? 0) - 1;
      return ok(does.viewsEmpty >= 0 ? '' : pull.mergeCommit);
    }
    if (what === 'run') {
      const sha = await gitIn(origin, 'rev-parse', pull.branch);
      const conclusion = does.checks ? does.checks(sha) : 'success';
      if (verb === 'list') return ok(conclusion && after('--commit') === sha ? '7' : '');
      if (verb === 'watch') await does.onWatch?.();
      if (verb === 'watch') return conclusion === 'success' ? ok() : { ...OK, code: 1 };
      return ok(`${conclusion} ${does.testedSha ?? sha}`);
    }
    if (what === 'pr' && verb === 'merge') {
      const sha = await gitIn(origin, 'rev-parse', pull.branch);
      if (does.mergeRefused || after('--match-head-commit') !== sha) return { ...OK, code: 1, stderr: 'merge refused' };
      const squashed = await gitIn(origin, 'commit-tree', await gitIn(origin, 'merge-tree', '--write-tree', 'main', sha), '-p', 'main', '-m', 'squash');
      await gitIn(origin, 'update-ref', 'refs/heads/main', squashed);
      pull.mergeCommit = squashed;
      await gitIn(origin, 'update-ref', '-d', `refs/heads/${pull.branch}`);
      await does.onMerged?.();
      return ok();
    }
    return undefined;
  };
  const run = async (file, args, opts) => {
    const main = opts.cwd === repo;
    const where = main ? '' : '@lane ';
    if (file === 'git') {
      const r = await runProcess(file, args, opts);
      calls.push(`${where}git ${args.slice(2).join(' ')} => ${r.code}`);
      return r;
    }
    if (file === 'gh') { calls.push(`gh ${args.join(' ')}`); return (await github(args)) ?? { ...OK, stdout: '[]' }; }
    if (file === 'npm') { calls.push(`${where}npm test`); return (await does.npm?.(main)) ?? OK; }
    if (file === process.execPath) {
      const name = basename(args[0]);
      calls.push(`${where}${name}`);
      if (main && name === 'data.mjs') {
        const stage = args[args.indexOf('--out') + 1];
        write(join(stage, 'Tauracle_Data', 'Zones.lua'), 'new');
        compiled = true;
        does.compiled?.(join(stage, 'Tauracle_Data'));
      }
      if (main && compiled && name === 'plan.mjs') write(`${repo}/${BUILT[1]}`, 'new');
      return (name === 'route-audit.mjs' && does.audit?.(main)) || OK;
    }
    const kind = args[1].includes('/repair-prompt.md') ? 'repair' : args[1].includes('/review-prompt.md') ? 'review' : 'research';
    calls.push(`claude ${kind}`);
    if (kind === 'review') return { ...OK, stdout: (await does.review?.()) ?? 'verdict=sound fine' };
    return { ...OK, stdout: (await does[kind]?.(kind === 'repair' ? opts.cwd : ctx.liveDir)) ?? '' };
  };
  const night = async (day, time = '05:00', { game = () => false } = {}) => {
    at = new Date(`${day}T${time}:00Z`);
    calls.length = 0;
    compiled = false;
    const r = await runRefresh({
      ctx, repo, run, gameRunning: game, waitForGame: async () => false, findClaudePath: async () => 'C:/x/claude.exe', claudeExtra: [], workBranch: W, sleep: async () => {},
      fetchOptions: () => ({}), research: async () => does.pages ?? [], prepareWorktree: () => {},
      prepareRepair: (lane) => { write(join(lane, 'data/forever/store/zone.jsonl'), ''); if (existsSync(ctx.liveDir)) cpSync(ctx.liveDir, join(lane, 'data/live/research'), { recursive: true }); },
    });
    const issue = calls.filter((c) => c.startsWith('gh issue create')).join('\n');
    return { ...r, issue, said: (pattern) => r.lines.some((l) => pattern.test(l)), log: r.lines.join('\n') };
  };
  return {
    base, repo, origin, git, gitIn, calls, ctx, night, settings,
    head: () => git('rev-parse', 'HEAD'),
    pull, onOrigin: (f) => gitIn(origin, 'show', `${W}:${f}`), onMain: (f) => gitIn(origin, 'show', `main:${f}`),
    build: () => BUILT.map((f) => (existsSync(`${repo}/${f}`) ? readFileSync(`${repo}/${f}`, 'utf8') : 'gone')),
  };
}

const OLD = ['old', 'old', 'old'];
const read = (path) => readFileSync(path, 'utf8');

test('a repair refused in the main checkout leaves it, also when the check rewrote a list the repair changed too', async (t) => {
  let audits = 0;
  const does = {
    npm: (main) => (main ? failing('T one') : OK),
    repair: (lane) => { write(join(lane, 'tools/route.mjs'), '// v1\n'); write(join(lane, KNOWN), 'N2\n'); },
  };
  const c = await checkout(t, does);
  does.audit = (main) => { if (main) { audits += 1; write(`${c.repo}/${KNOWN}`, audits === 1 ? 'N1\n' : 'N3\n'); return { ...OK, stdout: 'held-added Horde a|1\n' }; } return undefined; };
  const before = await c.head();
  const first = await c.night('2026-12-04');
  assert.ok(first.said(/ repair failed: the build or its tests fail with it in this checkout; refresh\/2026-12-04-repair is held$/), first.log);
  assert.deepEqual([await c.head(), await c.git('status', '--porcelain'), read(`${c.repo}/tools/route.mjs`)], [before, '', '// v0\n']);
  assert.deepEqual(c.build(), OLD);
  Object.assign(does, { npm: () => OK, repair: undefined });
  await c.night('2026-12-05');
  assert.equal(await c.onOrigin('tools/route.mjs'), '// v0');
});

test('a refused merge git does not take back stops this run and the next ones, and nothing of it is pushed', async (t) => {
  const does = { repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n') };
  const c = await checkout(t, does);
  const route = `${c.repo}/tools/route.mjs`;
  does.npm = (main) => {
    if (!main) return OK;
    if (read(route) === '// v1\n') writeFileSync(route, '// v1 and an edit of the owner\n');
    return failing('T one');
  };
  const before = await c.head();
  const first = await c.night('2026-12-04');
  const merged = await c.head();
  assert.notEqual(merged, before);
  assert.equal(first.code, 1);
  assert.match(first.issue, /still has a merge the run refused/);
  does.npm = () => OK;
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 1);
  assert.match(second.issue, /still has a merge the run refused/);
  assert.ok(!c.calls.some((s) => /^git push|^git commit|^data\.mjs/.test(s)), c.calls.join('\n'));
  assert.equal(await c.onOrigin('tools/route.mjs'), '// v0');
  writeFileSync(route, '// v1\n');
  const third = await c.night('2026-12-06');
  assert.equal(third.code, 0, third.log);
  assert.deepEqual([await c.head(), read(route), readLedger(c.ctx.ledgerPath).refused], [before, '// v0\n', undefined]);
  assert.ok(third.said(/ data released /));
});

test('a refused merge under newer commits keeps the run stopped until a person pushes or removes it', async (t) => {
  const c = await checkout(t, {});
  const good = await c.head();
  write(`${c.repo}/tools/route.mjs`, '// refused\n');
  await c.git('commit', '-qam', 'refused');
  write(c.ctx.ledgerPath, { refused: { at: await c.head(), back: good } });
  write(`${c.repo}/tools/mine.mjs`, '//\n');
  await c.git('add', '-A');
  await c.git('commit', '-qm', 'a commit of the owner');
  const mine = await c.head();
  assert.equal((await c.night('2026-12-04')).code, 1);
  assert.equal(await c.head(), mine, 'the commit of the owner stays');
  await c.git('push', '-q', 'origin', W);
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
});

test('a repair whose check in the main checkout throws is taken back out', async (t) => {
  const does = {
    npm: (main) => { if (!main) return OK; if (read(`${c.repo}/tools/route.mjs`) === '// v1\n') throw new Error('EPIPE'); return failing('T one'); },
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
  };
  const c = await checkout(t, does);
  const before = await c.head();
  const first = await c.night('2026-12-04');
  assert.equal(await c.head(), before, first.log);
  assert.deepEqual(c.build(), OLD);
  assert.equal(readLedger(c.ctx.ledgerPath).refused, undefined);
  Object.assign(does, { npm: () => OK, repair: undefined });
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.equal(await c.onOrigin('tools/route.mjs'), '// v0');
});

test('a run cut off while it tests a repair in the main checkout leaves a note, and the next night takes it out', async (t) => {
  let noted;
  const does = {
    npm: (main) => { if (main && read(`${c.repo}/tools/route.mjs`) === '// v1\n') { noted = read(c.ctx.ledgerPath); return OK; } return main ? failing('T one') : OK; },
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
  };
  const c = await checkout(t, does);
  const before = await c.head();
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 0, first.log);
  assert.equal(readLedger(c.ctx.ledgerPath).refused, undefined, 'a repair that passed is no longer in doubt');
  const { refused } = JSON.parse(noted);
  assert.equal(refused.back, before);
  await c.git('reset', '-q', '--hard', refused.at);
  await c.git('push', '-q', '--force', 'origin', `${before}:${W}`);
  await c.git('fetch', '-q', 'origin');
  write(c.ctx.ledgerPath, noted);
  does.npm = () => OK;
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.equal(read(`${c.repo}/tools/route.mjs`), '// v0\n');
  assert.equal(await c.onOrigin('tools/route.mjs'), '// v0');
});

test('a run cut off while it tests merged research leaves the same note', async (t) => {
  let noted;
  const does = {
    pages: [{ url: 'https://a.example/x', files: [RESEARCH], via: 'plain', changed: true }],
    research: (live) => { write(join(live, basename(RESEARCH)), { ...GUIDE, asOf: '2026-12-04' }); return `changed=${basename(RESEARCH)}`; },
    npm: (main) => { if (main) noted ??= readLedger(c.ctx.ledgerPath).refused; return OK; },
  };
  const c = await checkout(t, does);
  const before = await c.head();
  const { log } = await c.night('2026-12-04');
  assert.equal(noted?.back, before, log);
  assert.equal(readLedger(c.ctx.ledgerPath).refused, undefined);
});

test('a refused merge a person pushed is accepted, also with an edit in the checkout that blocked its way out', async (t) => {
  const c = await checkout(t, {});
  const good = await c.head();
  write(`${c.repo}/tools/route.mjs`, '// accepted\n');
  await c.git('commit', '-qam', 'refused');
  const at = await c.head();
  write(c.ctx.ledgerPath, { refused: { at, back: good } });
  await c.git('push', '-q', 'origin', W);
  write(`${c.repo}/tools/route.mjs`, '// an edit of the owner\n');
  const { issue } = await c.night('2026-12-04');
  assert.doesNotMatch(issue, /still has a merge the run refused/);
  assert.equal(await c.head(), at);
  assert.equal(readLedger(c.ctx.ledgerPath).refused, undefined);
});

test('research git does not take back out reaches neither the plan nor a push', async (t) => {
  const edited = { ...GUIDE, asOf: '2026-12-04' };
  const does = {
    pages: [{ url: 'https://a.example/x', files: [RESEARCH], via: 'plain', changed: true }],
    research: (live) => { write(join(live, basename(RESEARCH)), edited); return `changed=${basename(RESEARCH)}`; },
  };
  const c = await checkout(t, does);
  let plans;
  does.npm = (main) => {
    if (!main) return OK;
    plans = c.calls.filter((s) => s === 'plan.mjs').length;
    write(`${c.repo}/${RESEARCH}`, { ...edited, gaps: ['an edit of the owner'] });
    return failing('T one');
  };
  const { issue, log } = await c.night('2026-12-04');
  assert.match(issue, /still has a merge the run refused/, log);
  assert.equal(c.calls.filter((s) => s === 'plan.mjs').length, plans);
  assert.equal(readLedger(c.ctx.ledgerPath).pendingResearch.length, 1);
  assert.doesNotMatch(await c.onOrigin(RESEARCH), /2026-12-04/);
});

test('a program reading a file of the new build does not keep it from its place', async (t) => {
  let held;
  const c = await checkout(t, { compiled: (stage) => { held = openSync(join(stage, 'Zones.lua'), 'r'); } });
  const { said, log } = await c.night('2026-12-04');
  closeSync(held);
  assert.ok(said(/ data released /), log);
  assert.deepEqual(c.build(), ['new', 'new', 'old']);
});

test('a build that cannot be put in place leaves the last good one, and no repair starts', skipIf(process.platform !== 'win32' && 'only Windows locks a file'), async (t) => {
  const UV_FS_O_EXLOCK = 0x10000000;
  let held;
  const c = await checkout(t, { compiled: (stage) => { held = openSync(join(stage, 'Zones.lua'), constants.O_RDWR | UV_FS_O_EXLOCK); } });
  const { code, said, issue, log } = await c.night('2026-12-04');
  closeSync(held);
  assert.equal(code, 1);
  assert.ok(said(/ data failed: E\w+.*; the last good build is back$/), log);
  assert.deepEqual(c.build(), OLD);
  assert.ok(!existsSync(`${c.repo}/data/forever/last-good`));
  assert.match(issue, /\*\*Failed steps:\*\* data/);
  assert.ok(!c.calls.includes('claude repair'));
});

test('a build whose test never ended is not left in the game: the last good one is back before the run ends', async (t) => {
  const does = { npm: () => { throw new Error('out of memory'); } };
  const c = await checkout(t, does);
  const { said, log } = await c.night('2026-12-04');
  assert.ok(said(/ settle failed: out of memory$/), log);
  assert.deepEqual(c.build(), OLD);
});

test('a repair whose known lists the commit hook refuses leaves neither its code nor its build', async (t) => {
  let repaired = false;
  const does = { npm: (main) => (main && !repaired ? failing('T one') : OK), repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n') };
  const c = await checkout(t, does);
  does.audit = (main) => {
    repaired = main && read(`${c.repo}/tools/route.mjs`) === '// v1\n';
    if (!repaired) return undefined;
    write(`${c.repo}/${KNOWN}`, 'HOOK REFUSES\n');
    return { ...OK, stdout: 'held-added Horde a|1\n' };
  };
  const before = await c.head();
  const { code, log } = await c.night('2026-12-04');
  assert.equal(code, 1);
  assert.ok(c.calls.some((s) => /^git commit .*route-audit => 1$/.test(s)), log);
  assert.deepEqual([await c.head(), await c.git('status', '--porcelain'), c.build()], [before, '', OLD]);
});

test('a test that failed and only skips after the repair is no pass in the main checkout either', async (t) => {
  const name = 'the headless dump matches the in-game dump per map';
  let mainRuns = 0;
  const c = await checkout(t, {
    npm: (main) => { if (!main) return OK; mainRuns += 1; return mainRuns === 1 ? failing(name) : { ...OK, stdout: `﹣ ${name} (0.1ms) # no dump to compare\n` }; },
    repair: (lane) => write(join(lane, 'tools/snapshot.mjs'), '// the test finds no dump now\n'),
  });
  const before = await c.head();
  const { code, log } = await c.night('2026-12-04');
  assert.equal(code, 1, log);
  assert.equal(await c.head(), before);
  assert.deepEqual(c.build(), OLD);
});

test('the repair sees the facts of the research and none of its page text, and its branch changes no research', async (t) => {
  let seen;
  let fixed = false;
  const c = await checkout(t, {
    npm: () => (fixed ? OK : failing('T one')),
    repair: (lane) => {
      seen = ['data/research', 'data/live/research'].map((d) => read(join(lane, d, basename(RESEARCH)))).concat(readdirSync(join(lane, '.work')).map((f) => read(join(lane, '.work', f))));
      fixed = true;
      write(join(lane, 'tools/route.mjs'), '// v1\n');
    },
  });
  write(join(c.ctx.liveDir, basename(RESEARCH)), GUIDE);
  const { log } = await c.night('2026-12-04');
  assert.equal(seen.length, 3);
  assert.doesNotMatch(seen.join('\n'), /PAGE TEXT/);
  for (const text of seen.slice(0, 2)) assert.deepEqual(JSON.parse(text).talents, FACTS.talents);
  assert.equal(await c.onOrigin('tools/route.mjs'), '// v1', log);
  assert.match(await c.onOrigin(RESEARCH), /PAGE TEXT/);
  assert.deepEqual((await c.git('worktree', 'list')).split('\n').length, 1, 'its worktree is gone');
});

test('a repair committed past the hooks is committed again with them, and held when they refuse it', async (t) => {
  const does = {
    npm: (main) => (main ? failing('T one') : OK),
    repair: async (lane) => {
      write(join(lane, 'tools/route.mjs'), '// HOOK REFUSES\n');
      for (const args of [['add', '-A'], ['commit', '--no-verify', '-qm', 'fix: past the hook']]) assert.equal((await runProcess('git', ['-C', lane, ...args], { cwd: lane })).code, 0);
    },
  };
  const c = await checkout(t, does);
  const { said, log } = await c.night('2026-12-04');
  assert.ok(said(/ repair failed: its change is not committed \(exit=1\) and stays in /), log);
  assert.equal(await c.onOrigin('tools/route.mjs'), '// v0');
});

test('a merge a cut-off run left unfinished is taken back, one of the owner stays', async (t) => {
  const c = await checkout(t, {});
  await c.git('switch', '-q', '-c', 'other');
  write(`${c.repo}/tools/route.mjs`, '// other\n');
  await c.git('commit', '-qam', 'other');
  const other = await c.head();
  await c.git('switch', '-q', W);
  write(`${c.repo}/tools/route.mjs`, '// mine\n');
  await c.git('commit', '-qam', 'mine');
  const conflict = async () => { await assert.rejects(c.git('merge', '--no-edit', 'other')); };
  await conflict();
  await c.night('2026-12-04');
  assert.equal(await c.git('rev-parse', 'MERGE_HEAD'), other, 'no run started this merge');
  write(c.ctx.ledgerPath, { ...readLedger(c.ctx.ledgerPath), merging: other });
  const { said, log } = await c.night('2026-12-05');
  assert.ok(said(/ recover a merge of \w+ was cut off; merge --abort exit=0$/), log);
  assert.deepEqual([await c.git('status', '--porcelain'), read(`${c.repo}/tools/route.mjs`), readLedger(c.ctx.ledgerPath).merging], ['', '// mine\n', undefined]);
});

test("origin's new commits merged with unpushed ones are pushed only after npm test passed on the merge", async (t) => {
  const does = { npm: () => OK };
  const c = await checkout(t, does);
  write(`${c.repo}/tools/mine.mjs`, '//\n');
  await c.git('add', '-A');
  await c.git('commit', '-qm', 'not pushed yet');
  write(c.ctx.ledgerPath, { pendingPush: true, tested: await c.head() });
  const person = `${c.base}/person`;
  await c.gitIn(c.base, 'clone', '-q', '-b', W, c.origin, person);
  for (const [k, v] of c.settings) await c.gitIn(person, 'config', k, v);
  write(`${person}/tools/person.mjs`, '//\n');
  await c.gitIn(person, 'add', '-A');
  await c.gitIn(person, 'commit', '-qm', 'person');
  await c.gitIn(person, 'push', '-q');
  does.npm = (main) => (main ? failing('T one') : OK);
  const first = await c.night('2026-12-04');
  assert.ok(first.said(/ sync 1 new commit\(s\) .*\(merge commit\)$/), first.log);
  assert.ok(!c.calls.some((s) => s.startsWith('git push')), c.calls.join('\n'));
  does.npm = () => OK;
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.ok(c.calls.findIndex((s) => s.startsWith('git push')) > c.calls.indexOf('npm test'));
  assert.equal(await c.gitIn(c.origin, 'rev-parse', W), await c.head());
});

test('the holds a repaired build adds are listed for review', async (t) => {
  const does = { repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n') };
  const c = await checkout(t, does);
  const fixed = () => read(`${c.repo}/tools/route.mjs`) === '// v1\n';
  does.npm = (main) => (main && !fixed() ? failing('T one') : OK);
  does.audit = (main) => { if (!main || !fixed()) return undefined; write(`${c.repo}/${KNOWN}`, 'N1\n'); return { ...OK, stdout: 'held-added Horde route|accept-held|826\n' }; };
  const { issue, log } = await c.night('2026-12-04');
  assert.match(issue, /threat-hold-review.*\n[\s\S]*- Horde: `route\|accept-held\|826`/, log);
  assert.equal(await c.onOrigin(KNOWN), 'N1');
});

const QUESTS = 'data/overrides/quests.json';
const edited = (c, text) => write(`${c.repo}/${QUESTS}`, text);
const mainHead = (c) => c.gitIn(c.origin, 'rev-parse', 'main');

test('new data reaches main by itself once the online tests pass on its commit, and unmerged code stays off main', async (t) => {
  const c = await checkout(t, {});
  write(`${c.repo}/tools/route.mjs`, '// unmerged code\n');
  await c.git('commit', '-qam', 'code');
  await c.git('push', '-q', 'origin', W);
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 0, first.log);
  assert.equal(await c.onMain(QUESTS), '{"1":{}}');
  assert.equal(await c.onMain('tools/route.mjs'), '// v0');
  assert.equal(await c.onOrigin('tools/route.mjs'), '// unmerged code');
  assert.deepEqual((await c.gitIn(c.origin, 'diff', '--name-only', 'main~1', 'main')).split('\n'), [QUESTS]);
  assert.equal(await c.git('branch', '--list', 'refresh/*'), '');
  assert.equal(await c.gitIn(c.origin, 'merge-base', '--is-ancestor', 'main', W), '', 'main is merged back into the work branch');
  const landed = await mainHead(c);
  const second = await c.night('2026-12-05');
  assert.ok(second.said(/ main has the newest data$/), second.log);
  assert.equal(await mainHead(c), landed);
  assert.ok(!c.calls.some((s) => s.startsWith('gh pr create')), c.calls.join('\n'));
});

for (const [name, conclusion, why] of [['fail', 'failure', /did not pass/], ['never start', null, /did not start/]]) {
  test(`data whose online tests ${name} stays off main, is named on the issue, and goes in with the next night's`, async (t) => {
    const does = { checks: () => conclusion };
    const c = await checkout(t, does);
    const before = await mainHead(c);
    edited(c, '{"1":{}}\n');
    const first = await c.night('2026-12-04');
    assert.equal(first.code, 1);
    assert.equal(await mainHead(c), before);
    assert.match(first.issue, why);
    assert.match(first.issue, /https:\/\/github\.example\/pull\/1/);
    assert.ok(!c.calls.some((s) => s.startsWith('gh pr merge')), c.calls.join('\n'));
    Object.assign(does, { checks: undefined, openPulls: ['1'] });
    edited(c, '{"1":{},"2":{}}\n');
    const second = await c.night('2026-12-05');
    assert.equal(second.code, 0, second.log);
    assert.equal(await c.onMain(QUESTS), '{"1":{},"2":{}}');
    assert.ok(c.calls.some((s) => /^gh pr close 1 --delete-branch /.test(s)), c.calls.join('\n'));
  });
}

test('the known holds go to main with the data only while no code waits on the work branch', async (t) => {
  const c = await checkout(t, {});
  write(`${c.repo}/${KNOWN}`, 'N1\n');
  await c.git('commit', '-qam', 'holds');
  edited(c, '{"1":{}}\n');
  await c.night('2026-12-04');
  assert.deepEqual([await c.onMain(QUESTS), await c.onMain(KNOWN)], ['{"1":{}}', 'N1']);
  write(`${c.repo}/tools/route.mjs`, '// unmerged code\n');
  await c.git('commit', '-qam', 'code');
  write(`${c.repo}/${KNOWN}`, 'N2\n');
  await c.git('commit', '-qam', 'holds of that code');
  edited(c, '{"2":{}}\n');
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.deepEqual([await c.onMain(QUESTS), await c.onMain(KNOWN)], ['{"2":{}}', 'N1']);
});

/** A person's commit on origin's `branch` that writes `files`. */
async function person(c, branch, files) {
  const dir = `${c.base}/person-${branch.replace('/', '-')}`;
  await c.gitIn(c.base, 'clone', '-q', '-c', 'core.autocrlf=false', '-b', branch, c.origin, dir);
  for (const [k, v] of c.settings) await c.gitIn(dir, 'config', k, v);
  for (const [f, text] of Object.entries(files)) {
    if (text === null) rmSync(`${dir}/${f}`);
    else write(`${dir}/${f}`, text);
  }
  await c.gitIn(dir, 'add', '-A');
  await c.gitIn(dir, 'commit', '-qm', 'person');
  await c.gitIn(dir, 'push', '-q');
}

test('data changed together with unmerged code waits for that code', async (t) => {
  const c = await checkout(t, {});
  write(`${c.repo}/tools/route.mjs`, '// reads a new field\n');
  edited(c, '{"new":"field"}\n');
  await c.git('commit', '-qam', 'code and data');
  await c.git('push', '-q', 'origin', W);
  write(`${c.repo}/data/spell-supersede.json`, '{"1":2}\n');
  await c.git('add', '-A');
  await c.git('commit', '-qm', 'data');
  write(`${c.repo}/data/overrides/zones.json`, '{}\n');
  const { code, log } = await c.night('2026-12-04');
  assert.equal(code, 0, log);
  assert.match(log, /quests\.json waits for the code it changed with/);
  assert.deepEqual([await c.onMain(QUESTS), await c.onMain('data/spell-supersede.json'), await c.onMain('tools/route.mjs')], ['{}', '{"1":2}', '// v0']);
});

test('only the commit this run tested goes to main, not what a person pushed after it', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  let pushed = false;
  does.onPullList = async () => { if (!pushed) { pushed = true; await person(c, W, { [QUESTS]: '{"untested":{}}\n' }); } };
  await c.night('2026-12-04');
  assert.ok(pushed);
  assert.equal(await c.onMain(QUESTS), '{"1":{}}');
});

test('commits a person pushed that this checkout could not take in and test stay off main', async (t) => {
  const c = await checkout(t, {});
  edited(c, '{"1":{}}\n');
  await c.night('2026-12-04');
  await person(c, W, { [QUESTS]: '{"untested":{}}\n' });
  write(`${c.repo}/tools/route.mjs`, '// an edit not committed\n');
  const { log } = await c.night('2026-12-05');
  assert.match(log, /sync waits: 1 new commit/);
  assert.deepEqual([await c.onOrigin(QUESTS), await c.onMain(QUESTS)], ['{"untested":{}}', '{"1":{}}']);
});

/** GitHub's squash merge of the whole work branch into main, then main merged back. */
async function squashWork(c) {
  const squash = await c.gitIn(c.origin, 'commit-tree', `${W}^{tree}`, '-p', 'main', '-m', 'squash of the work branch');
  await c.gitIn(c.origin, 'update-ref', 'refs/heads/main', squash);
  await c.git('fetch', '-q', 'origin', 'main');
  await c.git('merge', '-q', '--no-edit', 'origin/main');
}

test('data that once came with code waits no longer once that code was squash-merged, whatever code came since', async (t) => {
  const c = await checkout(t, {});
  write(`${c.repo}/tools/route.mjs`, '// reads a new field\n');
  edited(c, '{"new":"field"}\n');
  await c.git('commit', '-qam', 'code and data');
  await c.git('push', '-q', 'origin', W);
  await squashWork(c);
  write(`${c.repo}/tools/route.mjs`, '// newer unmerged code\n');
  await c.git('commit', '-qam', 'newer code');
  await c.git('push', '-q', 'origin', W);
  edited(c, '{"new":"night"}\n');
  const { code, log } = await c.night('2026-12-04');
  assert.equal(code, 0, log);
  assert.deepEqual([await c.onMain(QUESTS), await c.onMain('tools/route.mjs')], ['{"new":"night"}', '// reads a new field']);
});

const DIFFERS = {
  'newer data': { [QUESTS]: '{"by":"a person"}\n' },
  'a file of its own': { 'data/overrides/mobs.json': '{"by":"a person"}\n' },
  'a revert of what landed': { [QUESTS]: '{}\n' },
  'a deleted file that landed': { 'data/overrides/zones.json': null },
  'code of its own': { 'tools/other.mjs': '//\n' },
};
for (const [what, files] of Object.entries(DIFFERS)) {
  test(`main with ${what} stays as it is night after night, named on the issue, until main is merged into the work branch`, async (t) => {
    const c = await checkout(t, {});
    edited(c, '{"1":{}}\n');
    write(`${c.repo}/data/overrides/zones.json`, '{}\n');
    assert.equal((await c.night('2026-12-04', '05:00', { game: () => true })).code, 0);
    await c.night('2026-12-05');
    assert.equal(await c.onMain('data/overrides/zones.json'), '{}');
    await person(c, 'main', files);
    const theirs = await mainHead(c);
    for (const [day, text] of [['2026-12-06', '{"1":{}}\n'], ['2026-12-07', '{"2":{}}\n'], ['2026-12-08', '{"2":{}}\n']]) {
      edited(c, text);
      const { code, issue, log } = await c.night(day);
      assert.deepEqual([code, await mainHead(c)], [1, theirs], log);
      assert.match(issue, /No nightly data goes to main until main is merged into feat\/x, .*`\w{7,} person`/);
      assert.equal(await c.git('status', '--porcelain'), '');
    }
    await c.git('fetch', '-q', 'origin', 'main');
    await c.git('merge', '-q', '--no-edit', '-X', 'theirs', 'origin/main');
    await c.git('push', '-q', 'origin', W);
    write(`${c.repo}/data/overrides/more.json`, '{}\n');
    const settled = await c.night('2026-12-09');
    assert.equal(settled.code, 0, settled.log);
    assert.equal(await c.onMain('data/overrides/more.json'), '{}');
    for (const [f, text] of Object.entries(files)) {
      if (text === null) await assert.rejects(c.onMain(f));
      else assert.equal(await c.onMain(f), text.trim());
    }
  });
}

/** A squash merge of the work branch on origin, which is not merged back. */
const squashOnly = async (c) => {
  const squash = await c.gitIn(c.origin, 'commit-tree', `${W}^{tree}`, '-p', 'main', '-m', 'squash of the work branch');
  await c.gitIn(c.origin, 'update-ref', 'refs/heads/main', squash);
};
const ROWS = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l'];
const table = (over = {}) => `${JSON.stringify(Object.fromEntries(ROWS.map((r) => [r, over[r] ?? 0])), null, 2)}\n`;
const commitAll = async (c, text, message) => { edited(c, text); await c.git('commit', '-qam', message); await c.git('push', '-q', 'origin', W); };

test('one row a person takes back on main out of a squash merge stays out, though git could merge the two', async (t) => {
  const c = await checkout(t, {});
  await commitAll(c, table(), 'rows');
  await squashOnly(c);
  await commitAll(c, table({ b: 1, k: 1 }), 'a good row and a bad one');
  await squashOnly(c);
  await person(c, 'main', { [QUESTS]: table({ b: 1 }) });
  for (const [day, text] of [['2026-12-04', table({ b: 1, k: 1 })], ['2026-12-05', table({ b: 2, k: 1 })]]) {
    edited(c, text);
    const { code, issue, log } = await c.night(day);
    assert.equal(code, 1, log);
    assert.equal(await c.onMain(QUESTS), table({ b: 1 }).trim());
    assert.match(issue, /`\w{7,} person`, `\w{7,} squash of the work branch`/);
  }
});

test('landed data a person reverts stays out, also when main then looks as it did after an earlier squash merge', async (t) => {
  const c = await checkout(t, {});
  await commitAll(c, table({ a: 1 }), 'one');
  await squashWork(c);
  await c.git('push', '-q', 'origin', W);
  edited(c, table({ a: 1, k: 1 }));
  assert.equal((await c.night('2026-12-04')).code, 0);
  assert.equal(await c.onMain(QUESTS), table({ a: 1, k: 1 }).trim());
  await person(c, 'main', { [QUESTS]: table({ a: 1 }) });
  for (const [day, text] of [['2026-12-05', table({ a: 1, k: 1 })], ['2026-12-06', table({ a: 2, k: 1 })]]) {
    edited(c, text);
    const { code, log } = await c.night(day);
    assert.deepEqual([code, await c.onMain(QUESTS)], [1, table({ a: 1 }).trim()], log);
  }
});

for (const [how, deliver] of [
  ['two nights landed', async (c, text, day) => { edited(c, text); assert.equal((await c.night(day)).code, 0); }],
  ['two squash merges brought, not merged back', async (c, text, day) => { await commitAll(c, text, day); await squashOnly(c); }],
]) {
  test(`a rollback on main to the first of two versions ${how} stays`, async (t) => {
    const c = await checkout(t, {});
    await deliver(c, table({ b: 1 }), '2026-12-04');
    await deliver(c, table({ b: 1, k: 1 }), '2026-12-05');
    assert.equal(await c.onMain(QUESTS), table({ b: 1, k: 1 }).trim());
    await person(c, 'main', { [QUESTS]: table({ b: 1 }) });
    for (const [day, text] of [['2026-12-06', table({ b: 1, k: 1 })], ['2026-12-07', table({ b: 2, k: 1 })]]) {
      edited(c, text);
      const { code, issue, log } = await c.night(day);
      assert.deepEqual([code, await c.onMain(QUESTS)], [1, table({ b: 1 }).trim()], log);
      assert.match(issue, /`\w{7,} person`/);
    }
  });
}

test('a squash merge of the work branch holds the data until main is merged back, then all of it lands', async (t) => {
  const c = await checkout(t, {});
  await commitAll(c, table({ a: 1 }), 'one');
  await squashOnly(c);
  edited(c, table({ a: 2 }));
  const held = await c.night('2026-12-04');
  assert.equal(held.code, 1);
  assert.match(held.issue, /`\w{7,} squash of the work branch`/);
  await c.git('fetch', '-q', 'origin', 'main');
  await c.git('merge', '-q', '--no-edit', '-X', 'ours', 'origin/main');
  await c.git('push', '-q', 'origin', W);
  edited(c, table({ a: 3 }));
  const { code, log } = await c.night('2026-12-05');
  assert.deepEqual([code, await c.onMain(QUESTS)], [0, table({ a: 3 }).trim()], log);
  await c.gitIn(c.origin, 'merge-base', '--is-ancestor', 'main', W);
});

test('a work branch whose last commit is not tested yet sends nothing and raises no alarm', async (t) => {
  const c = await checkout(t, {});
  edited(c, '{"1":{}}\n');
  assert.equal((await c.night('2026-12-04')).code, 0);
  await person(c, 'main', { 'data/overrides/mobs.json': '{"by":"a person"}\n' });
  await c.git('fetch', '-q', 'origin', 'main');
  await c.git('merge', '-q', '--no-edit', 'origin/main');
  await c.git('push', '-q', 'origin', W);
  const before = await mainHead(c);
  const { code, log } = await c.night('2026-12-05', '05:00', { game: () => true });
  assert.deepEqual([code, await mainHead(c)], [0, before], log);
  assert.match(log, /main waits: the last tested commit does not hold all of main yet/);
});

test('data a person takes back on main in the moment after it landed stays out', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"bad":{}}\n');
  does.onMerged = async () => { does.onMerged = undefined; await person(c, 'main', { [QUESTS]: '{}\n' }); };
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 1);
  assert.match(first.issue, /main is not merged back into feat\/x: main is not at the commit the data landed as/);
  for (const day of ['2026-12-05', '2026-12-06']) {
    const { code, issue, log } = await c.night(day);
    assert.deepEqual([code, await c.onMain(QUESTS)], [1, '{}'], log);
    assert.match(issue, /No nightly data goes to main until main is merged into feat\/x/);
  }
});

test('a commit that reaches main while the data waits for its tests is neither undone nor taken for merged back', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  const theirs = { 'data/overrides/mobs.json': '{"by":"a person"}\n', 'tools/other.mjs': '// theirs\n' };
  does.onWatch = async () => { does.onWatch = undefined; await person(c, 'main', theirs); };
  const first = await c.night('2026-12-04');
  assert.deepEqual([first.code, await c.onMain(QUESTS)], [1, '{"1":{}}'], first.log);
  assert.match(first.issue, /main is not merged back into feat\/x/);
  edited(c, '{"2":{}}\n');
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 1, second.log);
  assert.match(second.issue, /`\w{7,} squash`, `\w{7,} person`/);
  for (const [f, text] of Object.entries(theirs)) assert.equal(await c.onMain(f), text.trim());
});

test('GitHub naming the merge commit late changes nothing, and never naming it is told on the issue the same night', async (t) => {
  const does = { viewsEmpty: 2 };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  assert.equal((await c.night('2026-12-04')).code, 0);
  await c.gitIn(c.origin, 'merge-base', '--is-ancestor', 'main', W);
  does.viewsEmpty = Infinity;
  edited(c, '{"2":{}}\n');
  const { code, issue } = await c.night('2026-12-05');
  assert.deepEqual([code, await c.onMain(QUESTS)], [1, '{"2":{}}']);
  assert.match(issue, /main is not merged back into feat\/x/);
});

test('a commit made in this checkout while the data landed is kept, and main is not merged over it', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  let mine;
  does.onWatch = async () => {
    does.onWatch = undefined;
    write(`${c.repo}/tools/route.mjs`, '// mine\n');
    await c.git('commit', '-qam', 'mine');
    mine = await c.head();
  };
  const { code, issue } = await c.night('2026-12-04');
  assert.deepEqual([code, await c.head(), await c.onOrigin('tools/route.mjs')], [1, mine, '// v0']);
  assert.match(issue, /main is not merged back into feat\/x: feat\/x is not at the tested commit here/);
});

test('data lands and main comes back into the work branch also while the game runs', async (t) => {
  const c = await checkout(t, {});
  edited(c, '{"1":{}}\n');
  await c.git('commit', '-qam', 'data');
  await c.git('push', '-q', 'origin', W);
  write(c.ctx.ledgerPath, { tested: await c.head() });
  const { log } = await c.night('2026-12-04', '05:00', { game: () => true });
  assert.equal(await c.onMain(QUESTS), '{"1":{}}', log);
  await c.gitIn(c.origin, 'merge-base', '--is-ancestor', 'main', W);
  assert.equal(await c.head(), await c.gitIn(c.origin, 'rev-parse', W));
});

test('data a merge changed while two lines of code met waits for that code', async (t) => {
  const c = await checkout(t, {});
  await c.git('switch', '-q', '-c', 'side');
  write(`${c.repo}/tools/side.mjs`, '//\n');
  await c.git('add', '-A');
  await c.git('commit', '-qm', 'side code');
  await c.git('switch', '-q', W);
  write(`${c.repo}/tools/route.mjs`, '// unmerged code\n');
  await c.git('commit', '-qam', 'code');
  await c.git('merge', '-q', '--no-commit', '--no-ff', 'side');
  edited(c, '{"merged":"field"}\n');
  await c.git('commit', '-qam', 'merge side');
  await c.git('push', '-q', 'origin', W);
  write(c.ctx.ledgerPath, { tested: await c.head() });
  const { log } = await c.night('2026-12-04');
  assert.equal(await c.onMain(QUESTS), '{}', log);
  assert.match(log, /quests\.json waits for the code it changed with/);
});

test('taking code and data back out together does not put the old data on main while the code stays there', async (t) => {
  const c = await checkout(t, {});
  write(`${c.repo}/tools/route.mjs`, '// reads a new field\n');
  edited(c, '{"new":"field"}\n');
  await c.git('commit', '-qam', 'code and data');
  await c.git('push', '-q', 'origin', W);
  await squashWork(c);
  write(`${c.repo}/tools/route.mjs`, '// v0\n');
  edited(c, '{}\n');
  await c.git('commit', '-qam', 'both taken back out');
  await c.git('push', '-q', 'origin', W);
  write(c.ctx.ledgerPath, { tested: await c.head() });
  const { code, log } = await c.night('2026-12-04');
  assert.equal(code, 0, log);
  assert.deepEqual([await c.onMain(QUESTS), await c.onMain('tools/route.mjs')], ['{"new":"field"}', '// reads a new field'], log);
  assert.match(log, /quests\.json waits for the code it changed with/);
});

test('a second run on one day lands what the first could not', async (t) => {
  const does = { checks: () => 'failure' };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  assert.equal((await c.night('2026-12-04')).code, 1);
  Object.assign(does, { checks: undefined, openPulls: ['1'] });
  const again = await c.night('2026-12-04', '09:30');
  assert.equal(again.code, 0, again.log);
  assert.equal(await c.onMain(QUESTS), '{"1":{}}');
});

test('a pull request GitHub does not open leaves no branch on origin', async (t) => {
  const c = await checkout(t, { createFails: true });
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 1);
  assert.match(first.issue, /no pull request for refresh\//);
  assert.deepEqual((await c.gitIn(c.origin, 'for-each-ref', '--format=%(refname:short)', 'refs/heads')).split('\n').sort(), [W, 'main']);
});

test('a data file that is no plain json file keeps the data off main', async (t) => {
  const c = await checkout(t, {});
  write(`${c.repo}/data/overrides/run.mjs`, '// code\n');
  await c.git('add', '-A');
  await c.git('commit', '-qm', 'odd');
  const before = await mainHead(c);
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04');
  assert.deepEqual([first.code, await mainHead(c)], [1, before]);
  assert.match(first.issue, /run\.mjs is no plain data file/);
});

test('a test result for another commit or a refused merge keeps the data off main', async (t) => {
  for (const [does, why] of [[{ testedSha: '0'.repeat(40) }, /did not pass/], [{ mergeRefused: true }, /merge was refused/]]) {
    const c = await checkout(t, does);
    const before = await mainHead(c);
    edited(c, '{"1":{}}\n');
    const first = await c.night('2026-12-04');
    assert.deepEqual([first.code, await mainHead(c)], [1, before]);
    assert.match(first.issue, why);
  }
});

test('a commit the hook refuses leaves no worktree and no branch behind', async (t) => {
  const c = await checkout(t, {});
  edited(c, '{"1":{}}\n');
  const before = await mainHead(c);
  await c.night('2026-12-04');
  assert.notEqual(await mainHead(c), before);
  edited(c, '{"2":{}}\n');
  write(`${c.base}/hooks/pre-commit`, '#!/bin/sh\ncase "$(git symbolic-ref --short HEAD)" in refresh/*) echo "hook: refused"; exit 1;; esac\n');
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 1, second.log);
  assert.match(second.issue, /git commit of the data branch exit=1/);
  assert.equal(await c.git('branch', '--list', 'refresh/*'), '');
  assert.equal((await c.git('worktree', 'list')).split('\n').length, 1);
});

test('data that fails the tests here reaches neither the work branch on origin nor main', async (t) => {
  const c = await checkout(t, { npm: () => failing('T one') });
  const before = await mainHead(c);
  edited(c, '{"1":{}}\n');
  await c.night('2026-12-04');
  assert.deepEqual([await c.onOrigin(QUESTS), await mainHead(c)], ['{}', before]);
});
