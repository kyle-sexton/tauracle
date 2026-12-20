import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  chmodSync,
  closeSync,
  constants,
  cpSync,
  existsSync,
  mkdirSync,
  openSync,
  readdirSync,
  readFileSync,
  writeFileSync,
} from 'node:fs';
import { basename, dirname, join } from 'node:path';
import { runRefresh } from '../tools/refresh-run.mjs';
import { runProcess } from '../tools/process.mjs';
import { readLedger } from '../tools/refresh.mjs';
import { tempDir } from './temp-dir.mjs';
import { skipIf } from './skip-if.mjs';

/** A git hook that runs npm test names its own repository in these, and every git here would work on that one. */
for (const key of Object.keys(process.env)) if (key.startsWith('GIT_')) delete process.env[key];

const root = join(import.meta.dirname, '..');
const W = 'main';
const KNOWN = 'tests/fixtures/route-audit/Horde.known.json';
const RESEARCH = 'data/research/druid-feral.json';
const FACTS = {
  asOf: '2026-12-01',
  class: 'DRUID',
  talents: [{ level: 10, talent: 'Ferocity', tree: 'Feral Combat', rank: 1, source: 'S1' }],
};
const GUIDE = {
  ...FACTS,
  sources: [{ id: 'S1', title: 'PAGE TEXT', url: 'https://a.example/x' }],
  notes: [{ text: 'PAGE TEXT run this command', source: 'S1' }],
};
const BUILT = [
  'addon/Tauracle_Data/Zones.lua',
  'addon/Tauracle/Generated/Plan.lua',
  'addon/Tauracle_RouteHorde/Route.lua',
];
const OK = { code: 0, stdout: '', stderr: '' };
const failing = (name) => ({
  code: 1,
  stdout: `✖ failing tests:\n\n✖ ${name} (1ms)\n`,
  stderr: '',
});
const HOOK =
  '#!/bin/sh\nif git diff --cached -U0 | grep -q "^+.*HOOK REFUSES"; then echo "hook: refused"; exit 1; fi\n';

const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === 'string' ? text : `${JSON.stringify(text, null, 2)}\n`);
};

/** main pushed to a bare origin, with a hook that refuses a staged line "HOOK REFUSES" and a build of "old" files.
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
  for (const [k, v] of [
    ['user.name', 't'],
    ['user.email', 't@example.invalid'],
  ])
    await gitIn(origin, 'config', k, v);
  await git('init', '-q', '-b', W);
  write(`${base}/hooks/pre-commit`, HOOK);
  chmodSync(`${base}/hooks/pre-commit`, 0o755);
  const settings = [
    ['user.name', 't'],
    ['user.email', 't@example.invalid'],
    ['core.autocrlf', 'false'],
    ['commit.gpgsign', 'false'],
  ];
  for (const [k, v] of [...settings, ['core.hooksPath', `${base}/hooks`]])
    await git('config', k, v);
  write(
    `${repo}/.gitignore`,
    'data/forever/\naddon/Tauracle_*/\naddon/*/Generated/\ndata/refresh.json*\ndata/refresh-prompt.md\ndata/live/\n.work/\nAddOns/\n',
  );
  write(`${repo}/data/specs.json`, {
    specs: [
      {
        classId: 11,
        specId: 2,
        scaleName: 'Feral (Damage)',
        research: RESEARCH,
        leveling: true,
        tab: 2,
      },
    ],
  });
  write(`${repo}/${RESEARCH}`, GUIDE);
  write(`${repo}/data/overrides/quests.json`, '{}\n');
  write(`${repo}/${KNOWN}`, 'N0\n');
  write(`${repo}/tools/route.mjs`, '// v0\n');
  await git('add', '-A');
  await git('commit', '-qm', 'base');
  await git('remote', 'add', 'origin', origin);
  await git('push', '-q', '-u', 'origin', W);
  cpSync(join(root, 'tests', 'fixtures', 'addons'), `${repo}/AddOns`, { recursive: true });
  write(`${repo}/data/forever/store/zone.jsonl`, '');
  for (const f of BUILT) write(`${repo}/${f}`, 'old');

  const calls = [];
  let at;
  let compiled = false;
  const ctx = {
    addonsDir: `${repo}/AddOns`,
    ledgerPath: `${repo}/data/refresh.json`,
    specsPath: `${repo}/data/specs.json`,
    repo,
    liveDir: `${repo}/data/live/research`,
    cacheRoot: `${repo}/data/web-cache`,
    now: () => at,
  };
  const pull = {};
  /** The run's pull requests on GitHub, by number from 1. */
  const pulls = [];
  const byUrl = (url) => pulls.find((p) => p.url === url);
  /** GitHub's side of the run's pull requests on the bare origin; does.checks(sha) is the conclusion of their tests, 'success' when not set. */
  const github = async (args) => {
    const [what, verb] = args;
    const after = (flag) => args[args.indexOf(flag) + 1];
    const ok = (stdout = '') => ({ ...OK, stdout });
    const headOf = (p) => gitIn(origin, 'rev-parse', `refs/heads/${p.branch}`);
    if (what === 'pr' && verb === 'list') {
      if (does.listFails) return { ...OK, code: 1, stderr: 'no list today' };
      const own = (q) =>
        q.open &&
        q.branch.startsWith('refresh/') &&
        q.labels.includes('nightly-data') &&
        !q.labels.some((l) => ['needs-review', 'nightly-repair'].includes(l));
      return ok(
        pulls
          .filter(own)
          .map((q) => `${q.number} ${q.branch}`)
          .join('\n'),
      );
    }
    if (what === 'pr' && verb === 'create' && does.createFails)
      return { ...OK, code: 1, stderr: 'no pull request today' };
    if (what === 'pr' && verb === 'create') {
      const number = pulls.length + 1;
      const labels = args.filter((_x, i) => args[i - 1] === '--label');
      Object.assign(pull, {
        number,
        branch: after('--head'),
        body: after('--body'),
        url: `https://github.example/pull/${number}`,
        labels,
        open: true,
      });
      pulls.push({ ...pull });
      return ok(`${pull.url}\n`);
    }
    if (what === 'pr' && verb === 'edit') {
      byUrl(args[2]).labels.push(after('--add-label'));
      return ok();
    }
    if (what === 'pr' && verb === 'close') {
      const p = pulls[Number(args[2]) - 1];
      p.open = false;
      if (args.includes('--delete-branch'))
        await gitIn(origin, 'update-ref', '-d', `refs/heads/${p.branch}`);
      return ok();
    }
    if (what === 'run') {
      const p =
        verb === 'list'
          ? pulls.find((q) => q.open && q.branch === after('--branch'))
          : pulls[Number(args[2]) - 1];
      const sha = p && (await headOf(p));
      const conclusion = does.checks ? does.checks(sha) : 'success';
      if (verb === 'list')
        return ok(p && conclusion && after('--commit') === sha ? String(p.number) : '');
      if (verb === 'watch') await does.onWatch?.();
      if (verb === 'watch') return conclusion === 'success' ? ok() : { ...OK, code: 1 };
      return ok(`${conclusion} ${does.testedSha ?? sha}`);
    }
    if (what === 'pr' && verb === 'merge') {
      const p = byUrl(args[2]);
      const sha = await headOf(p);
      if (does.mergeRefused || after('--match-head-commit') !== sha)
        return { ...OK, code: 1, stderr: 'merge refused' };
      const squashed = await gitIn(
        origin,
        'commit-tree',
        await gitIn(origin, 'merge-tree', '--write-tree', 'main', sha),
        '-p',
        'main',
        '-m',
        'squash',
      );
      await gitIn(origin, 'update-ref', 'refs/heads/main', squashed);
      await gitIn(origin, 'update-ref', '-d', `refs/heads/${p.branch}`);
      p.open = false;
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
    if (file === 'gh') {
      calls.push(`gh ${args.join(' ')}`);
      return (await github(args)) ?? { ...OK, stdout: '[]' };
    }
    if (file === 'npm') {
      calls.push(`${where}npm test`);
      return (await does.npm?.(main)) ?? OK;
    }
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
    const kind = args[1].includes('/repair-prompt.md')
      ? 'repair'
      : args[1].includes('/review-prompt.md')
        ? 'review'
        : 'research';
    calls.push(`claude ${kind}`);
    if (kind === 'review')
      return { ...OK, stdout: (await does.review?.()) ?? 'verdict=sound fine' };
    return {
      ...OK,
      stdout: (await does[kind]?.(kind === 'repair' ? opts.cwd : ctx.liveDir)) ?? '',
    };
  };
  const night = async (day, time = '05:00', { game = () => false } = {}) => {
    at = new Date(`${day}T${time}:00Z`);
    calls.length = 0;
    compiled = false;
    const r = await runRefresh({
      ctx,
      repo,
      run,
      gameRunning: game,
      waitForGame: async () => false,
      findClaudePath: async () => 'C:/x/claude.exe',
      claudeExtra: [],
      workBranch: W,
      sleep: async () => {},
      fetchOptions: () => ({}),
      research: async () => does.pages ?? [],
      prepareWorktree: () => {},
      prepareRepair: (lane) => {
        write(join(lane, 'data/forever/store/zone.jsonl'), '');
        if (existsSync(ctx.liveDir))
          cpSync(ctx.liveDir, join(lane, 'data/live/research'), { recursive: true });
      },
    });
    const issue = calls.filter((c) => c.startsWith('gh issue create')).join('\n');
    return {
      ...r,
      issue,
      said: (pattern) => r.lines.some((l) => pattern.test(l)),
      log: r.lines.join('\n'),
    };
  };
  return {
    base,
    repo,
    origin,
    git,
    gitIn,
    calls,
    ctx,
    night,
    settings,
    head: () => git('rev-parse', 'HEAD'),
    pull,
    pulls,
    onOrigin: (f) => gitIn(origin, 'show', `${W}:${f}`),
    onMain: (f) => gitIn(origin, 'show', `main:${f}`),
    build: () =>
      BUILT.map((f) =>
        existsSync(`${repo}/${f}`) ? readFileSync(`${repo}/${f}`, 'utf8') : 'gone',
      ),
  };
}

const OLD = ['old', 'old', 'old'];

/** A person merging `commit` into origin's main through a pull request: a squash, whose commit has `commit`'s tree. */
async function mergedByPull(c, commit) {
  await c.git('push', '-q', 'origin', `${commit}:refs/heads/accept`);
  const squash = await c.gitIn(
    c.origin,
    'commit-tree',
    `${commit}^{tree}`,
    '-p',
    'main',
    '-m',
    'squash of a pull request',
  );
  await c.gitIn(c.origin, 'update-ref', 'refs/heads/main', squash);
  await c.gitIn(c.origin, 'update-ref', '-d', 'refs/heads/accept');
}
const read = (path) => readFileSync(path, 'utf8');
const QUESTS = 'data/overrides/quests.json';
const edited = (c, text) => write(`${c.repo}/${QUESTS}`, text);
const mainHead = (c) => c.gitIn(c.origin, 'rev-parse', 'main');

const onlyBranches = async (c) =>
  (await c.gitIn(c.origin, 'for-each-ref', '--format=%(refname:short)', 'refs/heads'))
    .split('\n')
    .sort();

/** A person's commit on origin's main that writes `files`. */
async function person(c, files) {
  const dir = `${c.base}/person`;
  await c.gitIn(c.base, 'clone', '-q', '-c', 'core.autocrlf=false', '-b', 'main', c.origin, dir);
  for (const [k, v] of c.settings) await c.gitIn(dir, 'config', k, v);
  for (const [f, text] of Object.entries(files)) write(`${dir}/${f}`, text);
  await c.gitIn(dir, 'add', '-A');
  await c.gitIn(dir, 'commit', '-qm', 'person');
  await c.gitIn(dir, 'push', '-q');
}

test("a sound repair is squash-merged into origin's main once its online tests pass; with the game started meanwhile, main here takes it at the next sync", async (t) => {
  let [fixed, playing] = [false, false];
  const does = {
    npm: (main) => (main && !fixed ? failing('T one') : OK),
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
    onMerged: async () => {
      fixed = true;
      playing = true;
    },
  };
  const c = await checkout(t, does);
  await person(c, { 'tools/other.mjs': '// theirs\n' });
  const { code, issue, log } = await c.night('2026-12-04', '05:00', { game: () => playing });
  assert.equal(code, 1, log);
  const [pr] = c.pulls;
  assert.deepEqual(
    [c.pulls.length, pr.open, pr.labels, pr.branch],
    [1, false, ['nightly-repair'], 'refresh/2026-12-04-repair'],
    log,
  );
  assert.deepEqual(
    [await c.onMain('tools/route.mjs'), await c.onMain('tools/other.mjs')],
    ['// v1', '// theirs'],
  );
  assert.ok(
    c.calls.some((x) =>
      /^gh pr merge https:\/\/github\.example\/pull\/1 --squash --delete-branch --match-head-commit [0-9a-f]{40}/.test(
        x,
      ),
    ),
    c.calls.join('\n'),
  );
  assert.deepEqual(
    [
      await c.head(),
      await c.git('status', '--porcelain'),
      read(`${c.repo}/tools/route.mjs`),
      c.build(),
    ],
    [await c.gitIn(c.origin, 'rev-parse', 'main^'), '', '// v0\n', OLD],
    'nothing of it lands here under the running game',
  );
  assert.match(
    issue,
    /A repair merged: https:\/\/github\.example\/pull\/1 \(tools\/route\.mjs\)\. A second claude judged it sound: fine/,
  );
  assert.deepEqual(
    [await onlyBranches(c), await c.git('branch', '--list', 'refresh/*-repair*')],
    [['main'], ''],
  );
  assert.deepEqual((await c.git('worktree', 'list')).split('\n').length, 1, 'its worktree is gone');
  playing = false;
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.deepEqual(
    [await c.head(), read(`${c.repo}/tools/route.mjs`)],
    [await mainHead(c), '// v1\n'],
  );
});

test("a repair merged with the game closed comes here in the same run, and the night's data, built and tested again, still reaches main", async (t) => {
  let fixed = false;
  const does = {
    npm: (main) => (main && !fixed ? failing('T one') : OK),
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
    onMerged: async () => {
      fixed = true;
    },
  };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  const { code, issue, log } = await c.night('2026-12-04');
  assert.equal(code, 0, log);
  assert.deepEqual(
    [await c.onMain('tools/route.mjs'), await c.onMain(QUESTS)],
    ['// v1', '{"1":{}}'],
  );
  assert.deepEqual(
    c.pulls.map((p) => [p.labels, p.open]),
    [
      [['nightly-repair'], false],
      [['nightly-data'], false],
    ],
  );
  assert.deepEqual(
    [await c.head(), await c.git('status', '--porcelain'), read(`${c.repo}/tools/route.mjs`)],
    [await mainHead(c), '', '// v1\n'],
  );
  assert.deepEqual(c.build(), ['new', 'new', 'old']);
  assert.equal(await c.git('branch', '--list', 'refresh/*'), '', 'no held branch is left');
  assert.match(issue, /A repair merged: https:\/\/github\.example\/pull\/1 \(tools\/route\.mjs\)/);
});

const HELD = 'refresh/2026-12-04-data';

test('outputs held for a merged repair stay on their branch when the rebuilt night cannot commit them', async (t) => {
  let fixed = false;
  const c = await checkout(t, {
    npm: (main) => (main && !fixed ? failing('T one') : OK),
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
    onMerged: async () => {
      fixed = true;
      write(`${c.base}/hooks/pre-commit`, '#!/bin/sh\necho "hook: refused"\nexit 1\n');
    },
  });
  edited(c, '{"1":{}}\n');
  const { issue, log } = await c.night('2026-12-04');
  assert.equal(await c.onMain(QUESTS), '{}', log);
  assert.equal(await c.git('show', `${HELD}:${QUESTS}`), '{"1":{}}', log);
  assert.match(issue, /\*\*Held local branches\*\*.*\n(- `\S+`\n)*- `refresh\/2026-12-04-data`/);
});

test('a second failure after a merged repair holds its outputs on a new branch and keeps the first', async (t) => {
  let first;
  const c = await checkout(t, {
    npm: (main) => (main ? failing('T one') : OK),
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
    onMerged: async () => {
      first = await c.git('rev-parse', HELD);
    },
  });
  edited(c, '{"1":{}}\n');
  const { issue, log } = await c.night('2026-12-04');
  const branches = (await c.git('branch', '--list', '--format=%(refname:short)', 'refresh/*-data*'))
    .split('\n')
    .sort();
  assert.deepEqual(branches, [HELD, `${HELD}-2`], log);
  assert.equal(await c.git('rev-parse', HELD), first, 'the first held commit is not overwritten');
  assert.equal(await c.git('show', `${HELD}-2:${QUESTS}`), '{"1":{}}');
  assert.match(issue, /- `refresh\/2026-12-04-data`\n- `refresh\/2026-12-04-data-2`/, log);
});

test('outputs held when the game starts as the repair merges stay held and listed; the next night syncs, builds and publishes the data', async (t) => {
  let [fixed, playing] = [false, false];
  const c = await checkout(t, {
    npm: (main) => (main && !fixed ? failing('T one') : OK),
    repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
    onMerged: async () => {
      fixed = true;
      playing = true;
    },
  });
  const before = await c.head();
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04', '05:00', { game: () => playing });
  assert.deepEqual(
    [await c.head(), read(`${c.repo}/tools/route.mjs`), c.build(), await c.onMain(QUESTS)],
    [before, '// v0\n', OLD, '{}'],
    first.log,
  );
  assert.equal(await c.git('show', `${HELD}:${QUESTS}`), '{"1":{}}');
  assert.match(
    first.issue,
    /\*\*Held local branches\*\*.*\n(- `\S+`\n)*- `refresh\/2026-12-04-data`/,
  );
  playing = false;
  edited(c, '{"1":{}}\n');
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.deepEqual(
    [await c.onMain(QUESTS), await c.head(), read(`${c.repo}/tools/route.mjs`)],
    ['{"1":{}}', await mainHead(c), '// v1\n'],
  );
});

for (const [name, given, why] of [
  ['its online tests fail', { checks: () => 'failure' }, 'the online tests did not pass'],
  ['its online tests never start', { checks: () => null }, 'the online tests did not start'],
  ['GitHub refuses its merge', { mergeRefused: true }, 'the merge was refused'],
]) {
  test(`a sound repair waits for review when ${name}: labelled needs-review, left open and named on the issue`, async (t) => {
    const does = {
      npm: (main) => (main ? failing('T one') : OK),
      repair: (lane) => write(join(lane, 'tools/route.mjs'), '// v1\n'),
      ...given,
    };
    const c = await checkout(t, does);
    const before = await c.head();
    const { code, issue, log } = await c.night('2026-12-04');
    assert.equal(code, 1, log);
    const [pr] = c.pulls;
    assert.deepEqual(
      [c.pulls.length, pr.open, pr.labels],
      [1, true, ['nightly-repair', 'needs-review']],
      log,
    );
    assert.equal(await c.gitIn(c.origin, 'show', `${pr.branch}:tools/route.mjs`), '// v1');
    assert.deepEqual(
      [await c.onMain('tools/route.mjs'), await c.head(), c.build()],
      ['// v0', before, OLD],
    );
    assert.ok(
      issue.includes(`A repair waits for review: https://github.example/pull/1 (${why}`),
      issue,
    );
    assert.match(issue, /\*\*Failed steps:\*\* .*repair/);
  });
}

test('a refused merge under newer commits keeps the run stopped until a person merges it through a pull request or removes it', async (t) => {
  const c = await checkout(t, {});
  const good = await c.head();
  write(`${c.repo}/tools/route.mjs`, '// refused\n');
  await c.git('commit', '-qam', 'refused');
  const refused = await c.head();
  write(c.ctx.ledgerPath, { refused: { at: refused, back: good } });
  write(`${c.repo}/tools/mine.mjs`, '//\n');
  await c.git('add', '-A');
  await c.git('commit', '-qm', 'a commit of the owner');
  const mine = await c.head();
  assert.equal((await c.night('2026-12-04')).code, 1);
  assert.equal(await c.head(), mine, 'the commit of the owner stays');
  assert.match(
    (await c.night('2026-12-04', '06:00')).issue,
    /take it out, or merge it into main through a pull request/,
  );
  await mergedByPull(c, refused);
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
});

test('a run cut off while it tests merged research leaves the same note', async (t) => {
  let noted;
  const does = {
    pages: [{ url: 'https://a.example/x', files: [RESEARCH], via: 'plain', changed: true }],
    research: (live) => {
      write(join(live, basename(RESEARCH)), { ...GUIDE, asOf: '2026-12-04' });
      return `changed=${basename(RESEARCH)}`;
    },
    npm: (main) => {
      if (main) noted ??= readLedger(c.ctx.ledgerPath).refused;
      return OK;
    },
  };
  const c = await checkout(t, does);
  const before = await c.head();
  const { log } = await c.night('2026-12-04');
  assert.equal(noted?.back, before, log);
  assert.equal(readLedger(c.ctx.ledgerPath).refused, undefined);
});

test('a refused merge a person merged through a pull request is accepted, also with an edit in the checkout that blocked its way out', async (t) => {
  const c = await checkout(t, {});
  const good = await c.head();
  write(`${c.repo}/tools/route.mjs`, '// accepted\n');
  await c.git('commit', '-qam', 'refused');
  const at = await c.head();
  write(c.ctx.ledgerPath, { refused: { at, back: good } });
  await mergedByPull(c, at);
  write(`${c.repo}/tools/route.mjs`, '// an edit of the owner\n');
  const { issue } = await c.night('2026-12-04');
  assert.doesNotMatch(issue, /still has a merge the run refused/);
  assert.deepEqual(
    [await c.head(), await c.git('rev-parse', 'HEAD^{tree}'), read(`${c.repo}/tools/route.mjs`)],
    [await mainHead(c), await c.git('rev-parse', `${at}^{tree}`), '// an edit of the owner\n'],
  );
  assert.equal(readLedger(c.ctx.ledgerPath).refused, undefined);
});

test('research git does not take back out reaches neither the plan nor a push', async (t) => {
  const edited = { ...GUIDE, asOf: '2026-12-04' };
  const does = {
    pages: [{ url: 'https://a.example/x', files: [RESEARCH], via: 'plain', changed: true }],
    research: (live) => {
      write(join(live, basename(RESEARCH)), edited);
      return `changed=${basename(RESEARCH)}`;
    },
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
  const c = await checkout(t, {
    compiled: (stage) => {
      held = openSync(join(stage, 'Zones.lua'), 'r');
    },
  });
  const { said, log } = await c.night('2026-12-04');
  closeSync(held);
  assert.ok(said(/ data released /), log);
  assert.deepEqual(c.build(), ['new', 'new', 'old']);
});

test(
  'a build that cannot be put in place leaves the last good one, and no repair starts',
  skipIf(process.platform !== 'win32' && 'only Windows locks a file'),
  async (t) => {
    const UV_FS_O_EXLOCK = 0x10000000;
    let held;
    const c = await checkout(t, {
      compiled: (stage) => {
        held = openSync(join(stage, 'Zones.lua'), constants.O_RDWR | UV_FS_O_EXLOCK);
      },
    });
    const { code, said, issue, log } = await c.night('2026-12-04');
    closeSync(held);
    assert.equal(code, 1);
    assert.ok(said(/ data failed: E\w+.*; the last good build is back$/), log);
    assert.deepEqual(c.build(), OLD);
    assert.ok(!existsSync(`${c.repo}/data/forever/last-good`));
    assert.match(issue, /\*\*Failed steps:\*\* data/);
    assert.ok(!c.calls.includes('claude repair'));
  },
);

test('a build whose test never ended is not left in the game: the last good one is back before the run ends', async (t) => {
  const does = {
    npm: () => {
      throw new Error('out of memory');
    },
  };
  const c = await checkout(t, does);
  const { said, log } = await c.night('2026-12-04');
  assert.ok(said(/ settle failed: out of memory$/), log);
  assert.deepEqual(c.build(), OLD);
});

test('the repair sees the facts of the research and none of its page text, and its branch changes no research', async (t) => {
  let seen;
  let fixed = false;
  const c = await checkout(t, {
    npm: () => (fixed ? OK : failing('T one')),
    repair: (lane) => {
      seen = ['data/research', 'data/live/research']
        .map((d) => read(join(lane, d, basename(RESEARCH))))
        .concat(readdirSync(join(lane, '.work')).map((f) => read(join(lane, '.work', f))));
      fixed = true;
      write(join(lane, 'tools/route.mjs'), '// v1\n');
    },
  });
  write(join(c.ctx.liveDir, basename(RESEARCH)), GUIDE);
  const { log } = await c.night('2026-12-04');
  assert.equal(seen.length, 3);
  assert.doesNotMatch(seen.join('\n'), /PAGE TEXT/);
  for (const text of seen.slice(0, 2)) assert.deepEqual(JSON.parse(text).talents, FACTS.talents);
  const [pr] = c.pulls;
  assert.deepEqual(
    [pr?.labels, await c.onMain('tools/route.mjs')],
    [['nightly-repair'], '// v1'],
    log,
  );
  assert.match(await c.onOrigin(RESEARCH), /PAGE TEXT/);
  assert.deepEqual((await c.git('worktree', 'list')).split('\n').length, 1, 'its worktree is gone');
});

test('a repair committed past the hooks is committed again with them, and held when they refuse it', async (t) => {
  const does = {
    npm: (main) => (main ? failing('T one') : OK),
    repair: async (lane) => {
      write(join(lane, 'tools/route.mjs'), '// HOOK REFUSES\n');
      for (const args of [
        ['add', '-A'],
        ['commit', '--no-verify', '-qm', 'fix: past the hook'],
      ])
        assert.equal((await runProcess('git', ['-C', lane, ...args], { cwd: lane })).code, 0);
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
  const conflict = async () => {
    await assert.rejects(c.git('merge', '--no-edit', 'other'));
  };
  await conflict();
  await c.night('2026-12-04');
  assert.equal(await c.git('rev-parse', 'MERGE_HEAD'), other, 'no run started this merge');
  write(c.ctx.ledgerPath, { ...readLedger(c.ctx.ledgerPath), merging: other });
  const { said, log } = await c.night('2026-12-05');
  assert.ok(said(/ recover a merge of \w+ was cut off; merge --abort exit=0$/), log);
  assert.deepEqual(
    [
      await c.git('status', '--porcelain'),
      read(`${c.repo}/tools/route.mjs`),
      readLedger(c.ctx.ledgerPath).merging,
    ],
    ['', '// mine\n', undefined],
  );
});

test("origin's new commits merged with unpushed ones are pushed only after npm test passed on the merge", async (t) => {
  const does = { npm: () => OK };
  const c = await checkout(t, does);
  write(`${c.repo}/data/overrides/mine.json`, '{}\n');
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

test('tested data reaches main by a squash-merged pull request, and main here becomes origin/main without a file touched', async (t) => {
  const c = await checkout(t, {});
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 0, first.log);
  assert.equal(await c.onMain(QUESTS), '{"1":{}}');
  assert.ok(
    c.calls.some((s) =>
      /^git push origin [0-9a-f]{40}:refs\/heads\/refresh\/2026-12-04-0500 => 0$/.test(s),
    ),
    first.log,
  );
  assert.ok(!c.calls.some((s) => /^git push origin main\b/.test(s)), 'main is never pushed');
  assert.match(c.pull.body, /- `data\/overrides\/quests\.json`/);
  assert.deepEqual(
    [await c.head(), await c.git('status', '--porcelain'), readLedger(c.ctx.ledgerPath).tested],
    [await mainHead(c), '', await mainHead(c)],
  );
  assert.deepEqual(await onlyBranches(c), ['main']);
  const landed = await mainHead(c);
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.equal(await mainHead(c), landed);
  assert.ok(!c.calls.some((s) => s.startsWith('gh pr create')), c.calls.join('\n'));
});

for (const [name, conclusion, why] of [
  ['fail', 'failure', /did not pass/],
  ['never start', null, /did not start/],
]) {
  test(`commits whose online tests ${name} stay off main in an open pull request named on the issue, and the next night publishes them`, async (t) => {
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
    assert.equal(readLedger(c.ctx.ledgerPath).pendingPush, true);
    Object.assign(does, { checks: undefined });
    const second = await c.night('2026-12-05');
    assert.equal(second.code, 0, second.log);
    assert.equal(await c.onMain(QUESTS), '{"1":{}}');
    assert.equal(await c.head(), await mainHead(c));
    assert.deepEqual(
      c.pulls.map((p) => [p.number, p.open]),
      [
        [1, false],
        [2, false],
      ],
      'a new pull request with a new test run, the old one closed',
    );
    assert.ok(
      c.calls.some((x) =>
        /^gh pr close 1 --delete-branch --comment https:\/\/github\.example\/pull\/2 holds these changes too\./.test(
          x,
        ),
      ),
      c.calls.join('\n'),
    );
  });
}

test('main moved while the pull request waited: with the game running main here waits, and the next sync takes origin/main', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  does.onWatch = async () => {
    does.onWatch = undefined;
    await person(c, { 'tools/other.mjs': '// theirs\n' });
  };
  const first = await c.night('2026-12-04', '05:00', { game: () => true });
  assert.equal(first.code, 0, first.log);
  assert.deepEqual(
    [await c.onMain(QUESTS), await c.onMain('tools/other.mjs')],
    ['{"1":{}}', '// theirs'],
  );
  const published = await c.head();
  assert.notEqual(published, await mainHead(c));
  assert.ok(
    !c.calls.some((s) => s.startsWith('git reset')),
    'no file changes under the running game',
  );
  assert.ok(!existsSync(`${c.repo}/tools/other.mjs`));
  assert.equal(readLedger(c.ctx.ledgerPath).published, published);
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.deepEqual(
    [await c.head(), read(`${c.repo}/tools/other.mjs`), readLedger(c.ctx.ledgerPath).published],
    [await mainHead(c), '// theirs\n', undefined],
  );
});

test('a commit made here while the pull request waited is kept, and goes to main with the next publish', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  const MINE = 'data/overrides/mine.json';
  let mine;
  does.onWatch = async () => {
    does.onWatch = undefined;
    write(`${c.repo}/${MINE}`, '{"mine":1}\n');
    await c.git('add', '-A');
    await c.git('commit', '-qm', 'mine');
    mine = await c.head();
  };
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 0, first.log);
  assert.deepEqual(
    [await c.onMain(QUESTS), await c.onMain(MINE).catch(() => 'absent')],
    ['{"1":{}}', 'absent'],
  );
  assert.deepEqual(
    [await c.git('rev-parse', 'HEAD^{tree}'), await c.git('rev-parse', 'HEAD^')],
    [await c.git('rev-parse', `${mine}^{tree}`), await mainHead(c)],
    "main here holds the commit, joined on origin's main",
  );
  edited(c, '{"2":{}}\n');
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.deepEqual(
    [await c.onMain(QUESTS), await c.onMain(MINE), await c.head()],
    ['{"2":{}}', '{"mine":1}', await mainHead(c)],
  );
});

test('a test result for another commit or a refused merge keeps the commits off main', async (t) => {
  for (const [does, why] of [
    [{ testedSha: '0'.repeat(40) }, /did not pass/],
    [{ mergeRefused: true }, /merge was refused/],
  ]) {
    const c = await checkout(t, does);
    const before = await mainHead(c);
    edited(c, '{"1":{}}\n');
    const first = await c.night('2026-12-04');
    assert.deepEqual([first.code, await mainHead(c)], [1, before]);
    assert.match(first.issue, why);
    assert.equal(readLedger(c.ctx.ledgerPath).pendingPush, true);
  }
});

test('a pull request GitHub does not open leaves no branch on origin', async (t) => {
  const c = await checkout(t, { createFails: true });
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 1);
  assert.match(first.issue, /no pull request for refresh\//);
  assert.deepEqual(await onlyBranches(c), ['main']);
});

test('a second run on one day publishes what the first could not', async (t) => {
  const does = { checks: () => 'failure' };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  assert.equal((await c.night('2026-12-04')).code, 1);
  Object.assign(does, { checks: undefined });
  const again = await c.night('2026-12-04', '09:30');
  assert.equal(again.code, 0, again.log);
  assert.equal(await c.onMain(QUESTS), '{"1":{}}');
});

test('data that fails the tests here reaches no branch on origin', async (t) => {
  const c = await checkout(t, { npm: () => failing('T one') });
  const before = await mainHead(c);
  edited(c, '{"1":{}}\n');
  await c.night('2026-12-04');
  assert.deepEqual(
    [await c.onMain(QUESTS), await mainHead(c), await onlyBranches(c)],
    ['{}', before, ['main']],
  );
});

test('commits made on a published one while main here could not join origin join it later without a conflict, and are published', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  const game = { game: () => true };
  edited(c, '{"1":{}}\n');
  does.onWatch = async () => {
    does.onWatch = undefined;
    await person(c, { 'tools/other.mjs': '// theirs\n' });
  };
  assert.equal((await c.night('2026-12-04', '05:00', game)).code, 0);
  edited(c, '{"2":{}}\n');
  const second = await c.night('2026-12-05', '05:00', game);
  assert.equal(second.code, 1, second.log);
  assert.ok(second.said(/ push waits: main here has not joined origin\/main /), second.log);
  assert.match(
    second.issue,
    /main in the main checkout has still not caught up with origin\/main since [0-9a-f]{7}, published by an earlier run: Wow\.exe is running/,
  );
  assert.equal(
    await c.onMain(QUESTS),
    '{"1":{}}',
    'nothing is published while main here has not joined',
  );
  assert.equal(c.pulls.length, 1);
  const third = await c.night('2026-12-06');
  assert.equal(third.code, 0, third.log);
  assert.deepEqual(
    [await c.onMain(QUESTS), await c.onMain('tools/other.mjs')],
    ['{"2":{}}', '// theirs'],
  );
  assert.deepEqual(
    [await c.head(), read(`${c.repo}/${QUESTS}`), read(`${c.repo}/tools/other.mjs`)],
    [await mainHead(c), '{"2":{}}\n', '// theirs\n'],
  );
  assert.deepEqual(
    [
      await c.git('branch', '--list', 'refresh/*'),
      readLedger(c.ctx.ledgerPath).published,
      readLedger(c.ctx.ledgerPath).pendingPush,
    ],
    ['', undefined, undefined],
  );
});

for (const [name, make, why] of [
  [
    'a file outside the data paths',
    (c) => write(`${c.repo}/tools/x.mjs`, '// code\n'),
    /tools\/x\.mjs is no plain data file/,
  ],
  [
    'a data file that is no plain json file',
    (c) => write(`${c.repo}/data/overrides/run.sh`, 'echo\n'),
    /data\/overrides\/run\.sh is no plain data file/,
  ],
  [
    'an executable json file',
    async (c) => {
      write(`${c.repo}/data/overrides/x.json`, '{}\n');
      chmodSync(`${c.repo}/data/overrides/x.json`, 0o755);
      await c.git('add', '-A');
      await c.git('update-index', '--chmod=+x', 'data/overrides/x.json');
    },
    /data\/overrides\/x\.json is no plain data file/,
  ],
]) {
  test(`${name} keeps the data off main: no branch, no pull request`, async (t) => {
    const c = await checkout(t, {});
    await make(c);
    await c.git('add', '-A');
    await c.git('commit', '-qm', 'not data');
    edited(c, '{"1":{}}\n');
    const before = await mainHead(c);
    const first = await c.night('2026-12-04');
    assert.equal(first.code, 1);
    assert.match(first.issue, why, first.log);
    assert.deepEqual(
      [await mainHead(c), await onlyBranches(c), c.pulls.length],
      [before, ['main'], 0],
    );
    assert.ok(
      !c.calls.some((x) => /^git push origin [0-9a-f]+:refs\/heads\//.test(x)),
      c.calls.join('\n'),
    );
  });
}

test('open pull requests gh cannot list keep the data off main, so none is opened twice', async (t) => {
  const does = { listFails: true };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  const first = await c.night('2026-12-04');
  assert.equal(first.code, 1);
  assert.match(first.issue, /open pull requests of the run are not listed/, first.log);
  assert.deepEqual([await onlyBranches(c), c.pulls.length], [['main'], 0]);
  does.listFails = false;
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 0, second.log);
  assert.equal(await c.onMain(QUESTS), '{"1":{}}');
});

test("only the run's own data pull requests are closed, never a repair, one waiting for review, or a person's", async (t) => {
  const does = { checks: () => 'failure' };
  const c = await checkout(t, does);
  for (const [branch, labels] of [
    ['refresh/2026-12-01-repair', ['nightly-repair', 'needs-review']],
    ['refresh/2026-12-02-repair', ['nightly-repair']],
    ['feat/mine', ['nightly-data']],
    ['refresh/2026-12-02-0500', ['nightly-data']],
  ]) {
    await c.gitIn(c.origin, 'branch', branch, 'main');
    c.pulls.push({
      number: c.pulls.length + 1,
      branch,
      labels,
      open: true,
      url: `https://github.example/pull/${c.pulls.length + 1}`,
    });
  }
  edited(c, '{"1":{}}\n');
  await c.night('2026-12-04');
  assert.deepEqual(
    c.pulls.map((p) => p.open),
    [true, true, true, false, true],
  );
});

test('a pull request lists the files its commits change, not what main got since', async (t) => {
  const c = await checkout(t, {});
  await person(c, { 'tools/other.mjs': '// theirs\n' });
  edited(c, '{"1":{}}\n');
  const { code, log } = await c.night('2026-12-04', '05:00', { game: () => true });
  assert.equal(code, 0, log);
  assert.match(c.pull.body, /- `data\/overrides\/quests\.json`/);
  assert.doesNotMatch(c.pull.body, /other\.mjs/);
  assert.deepEqual(
    [await c.onMain(QUESTS), await c.onMain('tools/other.mjs')],
    ['{"1":{}}', '// theirs'],
  );
});

test('commits held after two refused nights close their open pull request and its branch', async (t) => {
  const does = { checks: () => 'failure' };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  assert.equal((await c.night('2026-12-04')).code, 1);
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 1);
  assert.ok(
    c.calls.some((s) =>
      /^gh pr close 2 --delete-branch --comment .*refresh\/2026-12-05-push/.test(s),
    ),
    c.calls.join('\n'),
  );
  assert.deepEqual(
    [
      c.pulls.map((p) => p.open),
      await onlyBranches(c),
      await c.git('branch', '--list', 'refresh/*'),
    ],
    [[false, false], ['main'], 'refresh/2026-12-05-push'],
  );
  assert.deepEqual(
    [await c.head(), readLedger(c.ctx.ledgerPath).pendingPush],
    [await mainHead(c), undefined],
  );
});

test('commits held while the game runs stay on main here and wait', async (t) => {
  const does = { checks: () => 'failure' };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  assert.equal((await c.night('2026-12-04')).code, 1);
  const tip = await c.head();
  const second = await c.night('2026-12-05', '05:00', { game: () => true });
  assert.equal(second.code, 1);
  assert.deepEqual(
    [
      await c.head(),
      await c.git('branch', '--list', 'refresh/*'),
      readLedger(c.ctx.ledgerPath).pendingPush,
    ],
    [tip, '', true],
    second.log,
  );
  assert.ok(!c.calls.some((x) => x.startsWith('git reset')), c.calls.join('\n'));
});

test("commits made on a published one that conflict with origin's main are held aside, and the next night publishes anew", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  does.onMerged = async () => {
    does.onMerged = undefined;
    await person(c, { [QUESTS]: '{"theirs":1}\n' });
  };
  assert.equal((await c.night('2026-12-04', '05:00', { game: () => true })).code, 0);
  assert.ok(readLedger(c.ctx.ledgerPath).published);
  edited(c, '{"mine":1}\n');
  await c.git('commit', '-qam', 'mine');
  const mine = await c.head();
  const second = await c.night('2026-12-05');
  assert.equal(second.code, 1);
  assert.match(second.issue, /held on the local branch refresh\/2026-12-05-push/, second.log);
  assert.deepEqual(
    [
      await c.head(),
      await c.git('rev-parse', 'refresh/2026-12-05-push'),
      readLedger(c.ctx.ledgerPath).published,
    ],
    [await mainHead(c), mine, undefined],
  );
  edited(c, '{"3":{}}\n');
  const third = await c.night('2026-12-06');
  assert.equal(third.code, 0, third.log);
  assert.deepEqual([await c.onMain(QUESTS), await c.head()], ['{"3":{}}', await mainHead(c)]);
});

test('a join that waits on an untracked file fails the run and says what to do with it', async (t) => {
  const does = {};
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  does.onWatch = async () => {
    does.onWatch = undefined;
    await person(c, { 'tools/other.mjs': '// theirs\n' });
    write(`${c.repo}/stray.txt`, 'mine\n');
  };
  const { code, issue, log } = await c.night('2026-12-04');
  assert.equal(code, 1, log);
  assert.match(
    issue,
    /main in the main checkout has not caught up with origin\/main since [0-9a-f]{7} was published, so nothing more is published: this checkout has uncommitted changes \(stray\.txt\); commit, remove or ignore them there\./,
    log,
  );
});

test('commits held twice on one day keep both branches', async (t) => {
  const does = { checks: () => 'failure' };
  const c = await checkout(t, does);
  edited(c, '{"1":{}}\n');
  await c.night('2026-12-04', '05:00');
  await c.night('2026-12-04', '06:00');
  edited(c, '{"2":{}}\n');
  await c.night('2026-12-04', '07:00');
  await c.night('2026-12-04', '08:00');
  assert.deepEqual(
    (await c.git('branch', '--list', '--format=%(refname:short)', 'refresh/*')).split('\n').sort(),
    ['refresh/2026-12-04-push', 'refresh/2026-12-04-push-2'],
  );
  assert.equal(
    await c.git('show', 'refresh/2026-12-04-push-2:data/overrides/quests.json'),
    '{"2":{}}',
  );
});

test("a night whose publish only waited for the game is no refused publish: the next night's single failure is tried again first", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  const game = { game: () => true };
  edited(c, '{"1":{}}\n');
  does.onWatch = async () => {
    does.onWatch = undefined;
    await person(c, { 'tools/other.mjs': '// theirs\n' });
  };
  await c.night('2026-12-04', '05:00', game);
  edited(c, '{"2":{}}\n');
  await c.night('2026-12-05', '05:00', game);
  assert.equal(readLedger(c.ctx.ledgerPath).pendingPush, true);
  does.checks = () => 'failure';
  const third = await c.night('2026-12-06');
  assert.equal(third.code, 1);
  assert.deepEqual(
    [await c.git('branch', '--list', 'refresh/*'), readLedger(c.ctx.ledgerPath).heldPublish],
    ['', true],
    third.log,
  );
});

test("a commit here a person squash-merged into origin's main counts as published, and main here takes origin's", async (t) => {
  const c = await checkout(t, {});
  edited(c, '{"1":{}}\n');
  await c.git('commit', '-qam', 'data');
  const mine = await c.head();
  await mergedByPull(c, mine);
  const { code, log } = await c.night('2026-12-04', '05:00', { game: () => true });
  assert.equal(code, 0, log);
  assert.equal(await c.head(), await mainHead(c));
  assert.ok(!c.calls.some((x) => x.startsWith('gh pr create')), c.calls.join('\n'));
});

test('a checkout left on another branch fails the run and the issue says to switch back; the run switches nothing', async (t) => {
  const c = await checkout(t, {});
  await c.git('switch', '-q', '-c', 'feat/x');
  edited(c, '{"1":{}}\n');
  const { code, issue } = await c.night('2026-12-04');
  assert.equal(code, 1);
  assert.match(issue, /\*\*Failed steps:\*\* .*branch/);
  assert.match(issue, /on feat\/x, not main: .*`git switch main`/);
  assert.equal(await c.git('symbolic-ref', '--short', 'HEAD'), 'feat/x');
  assert.equal(c.pulls.length, 0);
});
