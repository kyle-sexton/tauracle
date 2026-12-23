// The one command the Windows scheduled task tauracle-refresh runs (tools/schedule-refresh.ps1 registers it): plain
// Node, no Claude session. Usage: node tools/refresh-run.mjs
import { spawn } from 'node:child_process';
import {
  appendFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { isGameRunning, repoRoot } from './config.mjs';
import {
  checkDue,
  liveContext,
  localConfig,
  readLedger,
  record,
  refreshResearch,
} from './refresh.mjs';
import { DATA_ADDON } from './data.mjs';
import { pickResearch } from './plan.mjs';
import { FACTIONS } from './route.mjs';
import {
  claudeArgs,
  claudeEnv,
  claudeText,
  fill,
  fillPrompt,
  protectedFiles,
  repairArgs,
  researchReport,
  reviewArgs,
  reviewVerdict,
  withoutPageText,
} from './refresh-claude.mjs';
import { closePulls, openPulls, proposeRepair, publish } from './refresh-main.mjs';
import { runProcess } from './process.mjs';
import { liveOptions, retryBusy, withLock, writeAtomic } from './web.mjs';
import { blockedLine, takeSharedLock } from './forever/lib/runlock.mjs';

const KEEP_RUNS = 30;
const RUN_MARK = '== run ';
const TAIL = 40;
const RESEARCH_DIR = 'data/research/';
/** The committed outputs the consensus and forever steps write. */
export const COMMITTED = ['data/overrides', 'data/spell-supersede.json'];
export const ALERT_REPO = 'kyle-sexton/tauracle';
export const ALERT_LABEL = 'nightly-refresh';
export const ALERT_TITLE = 'Fix the failing nightly refresh';
const ALERT_TAIL = 25;
/** The route audit's known lists; the nightly sets their held accepts to the new build's (route-audit.mjs --known-holds). */
export const KNOWN_DIR = 'tests/fixtures/route-audit';
/** What the run commits itself; a pull request changing only these merges without a person. */
const DATA_PATHS = [RESEARCH_DIR, ...COMMITTED, KNOWN_DIR];
export const HOLD_LABEL = 'threat-hold-review';
export const HOLD_TITLE = 'Review the threat holds new data added';
/** More new or more dropped held accepts than this in one run is taken for a threat model or data fault: a dropped hold
 *  sends the player to a quest the threat check kept him off. */
export const HOLD_CHANGE_MAX = 25;
const MINUTE = 60000;
const HOUR = 60 * MINUTE;
/** A time limit as a prompt states it, never more than the runner gives. */
const wholeMinutes = (ms) => Math.floor(ms / MINUTE);
/** A run ends itself before the scheduled task's 12 hours do (tools/schedule-refresh.ps1). */
const RUN_MS = 11.5 * HOUR;
export const LOCK_WAIT_MS = 3 * HOUR;
/** npm test on the built checkout took 10.6 to 11.8 minutes in every run of 2026-12-15 to 2026-12-22. */
const TEST_MS = 25 * MINUTE;
const RESEARCH_MS = HOUR;
/** Room for the fixes and two of those test runs. */
const RETRY_MS = 40 * MINUTE;
const REPAIR_MS = HOUR;
const REVIEW_MS = 10 * MINUTE;
/** The research claude starts once, then at most twice more with the tests its edits fail. */
export const RESEARCH_STARTS = 3;
/** The most npm test runs one night spends on finding the research files that pass. */
export const RESEARCH_TESTS_MAX = 12;
export const REPAIRS_MAX = 2;
const FAILURE_LINES = 200;
/** How long a folder move or copy of the build waits for a program that holds a file in it. */
const BUSY_MS = 5000;
/** What follows data.mjs in a build, as [log step, script, ...arguments]. */
const BUILD_CHAIN = [
  ['plan', 'plan.mjs'],
  ['route', 'route.mjs'],
  ['aggregate', 'route.mjs', '--aggregate'],
];

/** The branch the run commits on, merges into and publishes to: tauracle.config.json's optional `refreshBranch`, main by default. */
export function workBranchOf({ refreshBranch = 'main' } = {}) {
  if (typeof refreshBranch !== 'string' || !/^\w[\w./-]*$/.test(refreshBranch)) {
    throw new Error(
      `refreshBranch in tauracle.config.json must name a branch, not ${JSON.stringify(refreshBranch)}`,
    );
  }
  return refreshBranch;
}

/** The claude executable: where.exe's first .exe hit, else its first hit, else the native installer's path; null when absent. */
export async function findClaude({ run = runProcess, exists = existsSync, home = homedir() } = {}) {
  const found = await run('where.exe', ['claude']);
  const hits =
    found.code === 0
      ? found.stdout
          .split(/\r?\n/)
          .map((l) => l.trim())
          .filter(Boolean)
      : [];
  const pick = hits.find((p) => /\.exe$/i.test(p)) ?? hits[0];
  if (pick) return pick;
  const native = join(home, '.local', 'bin', 'claude.exe');
  return exists(native) ? native : null;
}

/** Keeps only the last `keep` runs of the log. */
export function trimLog(path, keep = KEEP_RUNS) {
  const runs = readFileSync(path, 'utf8')
    .split(new RegExp(`(?=^${RUN_MARK})`, 'm'))
    .filter((r) => r.startsWith(RUN_MARK));
  if (runs.length > keep) writeAtomic(path, runs.slice(-keep).join(''));
}

const pause = (ms) => new Promise((done) => setTimeout(done, ms));

/** Takes the shared run lock (tools/forever/lib/runlock.mjs), which a running Forever scrape also holds, trying again
 *  every 5 minutes for LOCK_WAIT_MS; `waits(holder)` is called once, before the first wait. */
export async function waitForLock(waits, { take = takeSharedLock, sleep = pause } = {}) {
  for (let left = LOCK_WAIT_MS; ; left -= 5 * MINUTE) {
    const lock = take();
    if (lock.ok || left <= 0) return lock;
    if (left === LOCK_WAIT_MS) waits(lock.holder);
    await sleep(5 * MINUTE);
  }
}

/** True once Wow.exe has been closed for a minute (a relog closes it for less), false when it still runs at `until`. */
export async function gameCloses(
  until,
  { running = isGameRunning, now = Date.now, sleep = pause } = {},
) {
  for (let closed = 0; ; ) {
    closed = running() ? 0 : closed + 1;
    if (closed > 1) return true;
    if (now() >= until) return false;
    await sleep(MINUTE);
  }
}

/** Keeps Windows awake until this process ends or the returned function is called: a computer the task woke goes back to
 *  sleep after two idle minutes otherwise. */
function stayAwake() {
  if (process.platform !== 'win32') return () => {};
  const script = `$power = Add-Type -PassThru -Name Power -Namespace Tauracle -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'; [void]$power::SetThreadExecutionState([uint32]'0x80000001'); Wait-Process -Id ${process.pid}`;
  const child = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script], {
    stdio: 'ignore',
    windowsHide: true,
  });
  child.on('error', () => {});
  child.unref();
  return () => child.kill();
}

const tail = (text, n = TAIL) => text.trim().split(/\r?\n/).filter(Boolean).slice(-n);

/** The pages claude reads: this run's changed pages plus the pending ones, one entry per url. */
function mergePages(pending, changed) {
  const byUrl = new Map(pending.map((p) => [p.url, p]));
  for (const p of changed)
    byUrl.set(p.url, {
      url: p.url,
      files: [...new Set([...(byUrl.get(p.url)?.files ?? []), ...p.files])],
    });
  return [...byUrl.values()];
}

/** Merges `change` (an object, or a function of the ledger returning one) into the ledger; undefined drops a key. */
async function updateLedger(ctx, change) {
  await withLock(ctx.ledgerPath, async () => {
    const ledger = readLedger(ctx.ledgerPath);
    const next = { ...ledger, ...(typeof change === 'function' ? change(ledger) : change) };
    writeAtomic(ctx.ledgerPath, `${JSON.stringify(next, null, 2)}\n`);
  });
}

const setPending = (ctx, pages) => updateLedger(ctx, { pendingResearch: pages });

/** A fresh sibling worktree has no node_modules (the Lua specs need wasmoon): copy the checkout's. */
function copyModules(worktree, repo) {
  const from = join(repo, 'node_modules');
  const to = join(worktree, 'node_modules');
  if (existsSync(worktree) && existsSync(from) && !existsSync(to))
    cpSync(from, to, { recursive: true });
}

/** What a build and its tests read that git does not carry. No web page is among it, nor Plan.lua, which quotes the guides'
 *  titles: a repair runs code, so it is shown no text a stranger wrote (hideResearch empties the research). */
const BUILD_INPUTS = [
  'node_modules',
  'addon/Tauracle/Vendor',
  'data/quests',
  'data/live/research',
  'data/forever/store',
  'data/forever/out',
  'data/forever/state',
  'data/web-cache/.raw/wago.tools',
  '.work/questie-dump-reference',
];

/** Copies the build, its data and, of tauracle.config.json, the game folder alone (no key) into a repair's worktree. */
export function copyBuildInputs(worktree, repo) {
  const addons = readdirSync(join(repo, 'addon'))
    .filter((d) => d.startsWith('Tauracle_'))
    .map((d) => `addon/${d}`);
  for (const p of [...BUILD_INPUTS, ...addons])
    if (existsSync(join(repo, p)))
      cpSync(join(repo, p), join(worktree, p), { recursive: true, dereference: true });
  const config = join(repo, 'tauracle.config.json');
  if (existsSync(config))
    writeFileSync(
      join(worktree, 'tauracle.config.json'),
      JSON.stringify({ wowRoot: JSON.parse(readFileSync(config, 'utf8')).wowRoot }),
    );
}

/** Replaces each spec's research in a repair's worktree, tracked and live, by its facts alone; git there takes the tracked
 *  files for unchanged. */
export async function hideResearch(worktree, git) {
  const files = JSON.parse(readFileSync(join(worktree, 'data', 'specs.json'), 'utf8')).specs.map(
    (s) => s.research,
  );
  const hidden = await git(['update-index', '--skip-worktree', '--', ...files]);
  if (hidden.code) throw new Error(`git update-index exit=${hidden.code} ${hidden.stderr}`);
  for (const f of files.flatMap((p) => [p, `data/live/research/${basename(p)}`])) {
    const path = join(worktree, f);
    if (existsSync(path)) writeFileSync(path, withoutPageText(readFileSync(path, 'utf8')));
  }
}

const promptFile = (name) => readFileSync(join(import.meta.dirname, name), 'utf8');
const textOf = (path) => (existsSync(path) ? readFileSync(path, 'utf8') : null);

/** Removes a folder, waiting a little for a program that holds a file in it. */
const remove = (path) =>
  rmSync(path, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });

/** Has `write(folder)` fill a folder beside `to`, then puts it there, so a folder at `to` is always a whole one. */
function copyWhole(to, write) {
  const part = `${to}.part`;
  remove(part);
  mkdirSync(part, { recursive: true });
  write(part);
  remove(to);
  retryBusy(() => renameSync(part, to), BUSY_MS);
}

/** The names node --test's spec reporter marks failed, once each. */
export function failingTestNames(text) {
  const names = new Set();
  for (const m of text.matchAll(/^\s*✖ (.+?)(?: \([\d.]+m?s\))?(?: # .*)?\s*$/gm))
    if (m[1] !== 'failing tests:') names.add(m[1]);
  return [...names];
}

/** What node --test's spec reporter says at its end about the failed tests; the output's last lines when it says nothing. */
export function failureText(text) {
  const end = text.lastIndexOf('✖ failing tests:');
  return end < 0
    ? tail(text, FAILURE_LINES).join('\n')
    : text.slice(end).split(/\r?\n/).slice(0, FAILURE_LINES).join('\n');
}

/** The repository files a failure's output names, with their lines: all of it that a repair is shown, since a test's message
 *  can quote the research. */
export const failurePlaces = (text) =>
  [
    ...new Set(
      [...text.matchAll(/\b(?:tests|tools|addon)[\\/][\w.\\/-]+\.(?:mjs|lua)(?::\d+)?/g)].map((m) =>
        m[0].replaceAll('\\', '/'),
      ),
    ),
  ].slice(0, 40);

/** Tests that may skip on the built checkout: their data comes from a play session (the in-game dump, the journal) or no
 *  longer exists (the vendored copies Tauracle_Data replaced). */
const MAY_SKIP = /^(pin on real data: |the headless dump matches the in-game dump |bar replay: )/;

/** Each test node --test's spec reporter marks skipped: { name, why }, `why` "<name> (skipped: <reason>)". */
function skippedTests(text) {
  return [...text.matchAll(/^\s*﹣ (.+?)(?: \([\d.]+m?s\))?(?: # (.*))?\s*$/gm)].map((m) => ({
    name: m[1],
    why: `${m[1]} (skipped: ${m[2] ?? 'no reason given'})`,
  }));
}

/** `text` with the checkout's path made repo-relative, any other absolute path replaced by <path> (the game folder's too,
 *  whose default has spaces), and no account or character folder. */
export function scrubPaths(text, repo) {
  let out = text;
  for (const r of new Set([repo, repo.replaceAll('\\', '/'), repo.replaceAll('/', '\\')]))
    out = out.split(r).join('.');
  return out
    .replace(/file:\/\/\/(?=\.)/g, '')
    .replace(/WTF[\\/]+Account[\\/]+[^'"`\r\n]*/g, 'WTF/Account/<account>')
    .replace(/\b[A-Za-z]:[\\/][^'"`\r\n]*?[\\/]_forever_[^\s'"`)]*/g, '<path>')
    .replace(/\b[A-Za-z]:[\\/][^\s'"`)]*/g, '<path>');
}

/** The issue body of a run that failed, held something or has `notes` for a person: repo-relative paths only. */
export function alertBody({ ok = false, date, steps, tests, held, notes = [], logTail, repo }) {
  const list = (items) => items.map((i) => `- \`${i}\``).join('\n');
  return scrubPaths(
    [
      `The nightly refresh (\`node tools/refresh-run.mjs\`) of ${date} ${ok ? 'ended well; please read the notes' : 'needs attention'}.`,
      '',
      `**Failed steps:** ${steps.length ? steps.join(', ') : ok ? 'none' : 'none named'}`,
      ...(notes.length ? ['', '**Notes:**', ...notes.map((n) => `- ${n}`)] : []),
      ...(held.length
        ? [
            '',
            `**Held local branches** (in the main checkout; the next run recomputes from scratch):`,
            list(held),
          ]
        : []),
      ...(tests.length ? ['', '**Failing tests:**', list(tests.slice(0, 30))] : []),
      '',
      '**Log tail** (`data/refresh-run.log`):',
      '',
      '```text',
      ...logTail,
      '```',
    ].join('\n'),
    repo,
  );
}

/** When each run in `logText` started that never reached an end (a closed window, a crash, a power cut) and that no
 *  later run reported, oldest first. A waiting run logs no line while the run holding the lock writes, so an end line
 *  without a pid is the holder's, and a waiting run still inside its wait at `now` may yet take the lock. Pids are
 *  reused, so a later header with a waiting run's pid is that run taking the lock only while it could still be waiting. */
export function cutOffRun(logText, now = Date.now()) {
  const runs = [];
  const latest = new Map();
  let holder = null;
  const mayWait = (r, at) => r.waits && at - Date.parse(r.start) < LOCK_WAIT_MS + HOUR;
  for (const text of logText
    .split(new RegExp(`(?=^${RUN_MARK})`, 'm'))
    .filter((r) => r.startsWith(RUN_MARK))) {
    const [head, ...lines] = text.split('\n');
    const start = head.slice(RUN_MARK.length).split(' ')[0];
    const id = / pid=(\d+)\s*$/.exec(head)?.[1] ?? null;
    const waits = lines.some((l) => /^\S+ lock waits/.test(l));
    let run = id === null ? null : latest.get(id);
    if (waits || !run?.waits || run.ended || !mayWait(run, Date.parse(start))) {
      run = { start, waits, ended: false, reported: false, saw: [] };
      runs.push(run);
      if (id !== null) latest.set(id, run);
    } else run.waits = false;
    if (!waits) {
      holder = run;
      run.saw = runs.filter((r) => r !== run && !r.ended && !mayWait(r, Date.parse(start)));
    }
    for (const line of lines) {
      const end = /^\S+ (done code=|paused |crashed: |lock (?!waits))(?:pid=(\d+) )?/.exec(line);
      const by = !end
        ? null
        : end[2]
          ? latest.get(end[2])
          : end[1] === 'lock '
            ? runs.find((r) => r.waits && !r.ended)
            : holder;
      if (!by) continue;
      by.ended = true;
      if (end[1] === 'done code=') for (const r of by.saw) r.reported = true;
    }
  }
  return runs.filter((r) => !r.ended && !r.reported && !mayWait(r, now)).map((r) => r.start);
}

/** Opens, or comments on, the one open ALERT_LABEL issue after a run that failed (`ok` false) or has `notes`; comments on
 *  and closes it after a clean one. A gh failure is logged and never fails the run. */
export async function alert({
  run,
  repo,
  issueRepo = ALERT_REPO,
  log,
  ok,
  date,
  steps = [],
  tests = [],
  held = [],
  notes = [],
  logTail = [],
}) {
  const gh = async (args) => {
    const r = await run('gh', [...args, '--repo', issueRepo], { cwd: repo });
    if (r.code)
      log(
        'alert',
        `failed: gh ${args.slice(0, 2).join(' ')} exit=${r.code} ${tail(scrubPaths(r.stderr || r.stdout, repo), 1)[0] ?? ''}`.trim(),
      );
    return r;
  };
  const list = await gh([
    'issue',
    'list',
    '--label',
    ALERT_LABEL,
    '--state',
    'open',
    '--json',
    'number',
    '--limit',
    '1',
  ]);
  if (list.code) return;
  let open;
  try {
    open = JSON.parse(list.stdout || '[]')[0]?.number;
  } catch {
    log('alert', 'failed: gh issue list printed no JSON');
    return;
  }
  if (ok && !notes.length) {
    if (!open) return;
    const closed = await gh([
      'issue',
      'close',
      String(open),
      '--comment',
      `The nightly refresh of ${date} ran clean; closing.`,
    ]);
    if (!closed.code) log('alert', `closed #${open}`);
    return;
  }
  const body = alertBody({ ok, date, steps, tests, held, notes, logTail, repo });
  if (open) {
    const commented = await gh(['issue', 'comment', String(open), '--body', body]);
    if (!commented.code) log('alert', `commented on #${open}`);
    return;
  }
  await gh([
    'label',
    'create',
    ALERT_LABEL,
    '--color',
    'D93F0B',
    '--description',
    'A nightly refresh run failed or held its outputs',
    '--force',
  ]);
  const created = await gh([
    'issue',
    'create',
    '--title',
    ALERT_TITLE,
    '--label',
    ALERT_LABEL,
    '--label',
    'bug',
    '--body',
    body,
  ]);
  if (!created.code) log('alert', `opened ${created.stdout.trim()}`);
}

/** Lists the held accepts a clean run added to the known lists on the one open HOLD_LABEL issue (opened when none is
 *  open); a gh failure is logged and never fails the run. */
export async function reviewHolds({ run, repo, issueRepo = ALERT_REPO, log, date, keys }) {
  const gh = async (args) => {
    const r = await run('gh', [...args, '--repo', issueRepo], { cwd: repo });
    if (r.code)
      log(
        'holds',
        `failed: gh ${args.slice(0, 2).join(' ')} exit=${r.code} ${tail(scrubPaths(r.stderr || r.stdout, repo), 1)[0] ?? ''}`.trim(),
      );
    return r;
  };
  const body = [
    `The nightly refresh of ${date} landed new data whose route audit holds these accepts it did not hold before, and added them to \`${KNOWN_DIR}\`:`,
    '',
    ...keys.map((k) => k.replace(/^(\S+) (.*)$/, '- $1: `$2`')),
    '',
    "Check each hold's pull (`node tools/route-audit.mjs`); fix a wrong one in the threat model or the data, then `node tools/route-audit.mjs --known-holds`.",
  ].join('\n');
  const list = await gh([
    'issue',
    'list',
    '--label',
    HOLD_LABEL,
    '--state',
    'open',
    '--json',
    'number',
    '--limit',
    '1',
  ]);
  if (list.code) return;
  let open;
  try {
    open = JSON.parse(list.stdout || '[]')[0]?.number;
  } catch {
    log('holds', 'failed: gh issue list printed no JSON');
    return;
  }
  if (open) {
    const commented = await gh(['issue', 'comment', String(open), '--body', body]);
    if (!commented.code) log('holds', `commented on #${open}`);
    return;
  }
  await gh([
    'label',
    'create',
    HOLD_LABEL,
    '--color',
    'FBCA04',
    '--description',
    'Threat holds new nightly data added to the route audit',
    '--force',
  ]);
  const created = await gh([
    'issue',
    'create',
    '--title',
    HOLD_TITLE,
    '--label',
    HOLD_LABEL,
    '--body',
    body,
  ]);
  if (!created.code) log('holds', `opened ${created.stdout.trim()}`);
}

/** One refresh run; every dependency is injectable. Returns { lines, code }. A part that fails or throws is logged and
 *  named on the issue, and the run goes on with the rest. Each line is logged as it happens in data/refresh-run.log
 *  (git-ignored, the last 30 runs). While data/refresh.pause exists (a phase is editing vendor.mjs or route.mjs) a run logs
 *  that and does nothing. The parts, in order:
 *  Recover what a run that was cut off left behind, take origin's new commits, and check what is due (refresh.mjs checkDue).
 *  Sources or route due: vendor.mjs, route.mjs, plan.mjs, route.mjs --aggregate. Research due: refreshResearch re-reads the due pages.
 *  Research, when a page's guide text really changed or an earlier change is pending: headless `claude -p` with
 *  tools/refresh-research-prompt.md edits data/live/research and nothing else. The runner tests those edits in a worktree
 *  on a refresh/<date> branch; when npm test fails it starts claude again with the failing tests, at most twice, then
 *  lands the files that pass and puts the others back, whose pages stay pending. The branch merges into workBranch in
 *  this checkout (only on that branch, clean, game closed; else it waits for a later run), then plan.mjs and npm test,
 *  and it pushes.
 *  The end of a run: consensus and forever write their outputs; with data/forever/store and the game closed, data.mjs
 *  builds into a staging folder swapped in for Tauracle_Data, then plan.mjs, route.mjs and route.mjs --aggregate run,
 *  the build they replace kept in data/forever/last-good; one npm test runs when that built or the outputs changed.
 *  A pass keeps the build and commits the changed outputs on workBranch and pushes (on another branch they wait
 *  uncommitted). A failure puts the last good build back and commits the outputs on a local refresh/<date>-data branch.
 *  A build whose tests fail goes to `repair` below: a second claude, shown no page text, fixes the repository on a branch
 *  of its own, and what the runner's npm test passes and a third claude judges sound goes to a nightly-repair pull request
 *  on origin, squash-merged once the online tests pass on it; else it is labelled needs-review and stays open for a
 *  person. This checkout gets a merged repair only from origin, by a sync: at once when a merge could run, after which
 *  the held outputs are put back and settled once more, else at a later sync. The held branches are named on the issue
 *  and the next run recomputes from scratch. A research merge gets no repair: its pages go back to pending, or the branch
 *  waits for the build's repair when the same tests fail without it.
 *  With the game running, whatever needs it closed waits until it is, as long as the run has time left.
 *  Record writes the installed versions only when vendor.mjs, route.mjs, plan.mjs and route.mjs --aggregate ran clean.
 *  workBranch is main unless tauracle.config.json's `refreshBranch` names another. A push here is a publish, never a push
 *  of workBranch itself: only a commit npm test passed on in this checkout (the ledger's `tested`) whose changes are all
 *  plain JSON data files under DATA_PATHS goes to a new refresh/<date>-<HHMM> branch and pull request into workBranch,
 *  squash-merged once the online tests pass on that very commit (refresh-main.mjs); older open pull requests of the run
 *  are closed. After a merge workBranch here joins origin's (the ledger's `published`, also found by sync when origin
 *  holds a commit of this checkout's files under another id): at once when the files are the same, else by a reset
 *  --keep when a merge could run, else at a later sync; commits made on it meanwhile are joined from it, and nothing is
 *  published until then. A join that conflicts holds those commits aside as below. A join that waits on files a person
 *  left in the checkout fails the run and names them; one still not done from an earlier run fails it too, also when only
 *  the game kept it waiting.
 *  A checkout on another branch than workBranch fails the run, which names `git switch` on the issue.
 *  A publish held while origin's workBranch got new commits takes them in, tests and publishes again. Any other held
 *  publish leaves pendingPush and its pull request open; the next run publishes once more, and if that is held too it
 *  moves the unpublished commits to a free local refresh/<date>-push[-N] branch, workBranch back to its upstream (only
 *  when a merge could run; else they wait), and closes their pull requests. Only a held publish (`heldPublish`) counts
 *  as that first try, not a night that only waited to join. Local held branches still here are named on the issue.
 *  A refused merge is never taken out, nor a refresh branch left, while the game runs; a later run does it.
 *  When git does not take a refused merge back, the run ends there and later ones do nothing until it is out (`refused`).
 *  Last, alert: a failed or held run opens (or comments on) the one open ALERT_LABEL issue with the failed steps, held
 *  branches, repairs merged or waiting for review, failing tests and log tail; the next clean run comments and closes it; a gh failure is only
 *  logged. */
export async function runRefresh(deps = {}) {
  const {
    ctx = liveContext(),
    repo = repoRoot,
    run = runProcess,
    gameRunning = isGameRunning,
    waitForGame = gameCloses,
    findClaudePath = findClaude,
    research = refreshResearch,
    fetchOptions = () => liveOptions(localConfig()),
    promptPath = join(repo, 'data', 'refresh-prompt.md'),
    pausePath = join(repo, 'data', 'refresh.pause'),
    claudeExtra = localConfig().refreshClaudeArgs ?? [],
    workBranch = workBranchOf(localConfig()),
    deadline = ctx.now().getTime() + RUN_MS,
    prepareWorktree = copyModules,
    prepareRepair = copyBuildInputs,
    issueRepo = ALERT_REPO,
    sleep = pause,
    emit = () => {},
  } = deps;
  const now = ctx.now;
  const lines = [];
  const say = (line) => {
    lines.push(line);
    emit(line);
  };
  say(`${RUN_MARK}${now().toISOString()} pid=${process.pid}`);
  const log = (step, detail) => say(`${now().toISOString()} ${step} ${detail}`);
  /** At most `ms`, and no more than what is left of the run's time less `reserve` for what must follow. */
  const within = (ms, reserve = 0) =>
    Math.max(MINUTE, Math.min(ms, deadline - now().getTime() - reserve));
  const tool = async (cwd, step, script, args = [], { timeout = HOUR, show = 5 } = {}) => {
    const r = await run(process.execPath, [join(cwd, 'tools', script), ...args], {
      cwd,
      timeout: within(timeout),
    });
    log(step, `exit=${r.code}`);
    for (const l of tail(r.code ? `${r.stdout}\n${r.stderr}` : r.stdout, r.code ? TAIL : show))
      say(`  ${l}`);
    return r;
  };
  const node = async (step, script, ...args) => (await tool(repo, step, script, args)).code === 0;
  const gitIn = (cwd, args) => run('git', ['-C', cwd, ...args], { cwd });
  const git = (args) => gitIn(repo, args);
  const failTail = (r) => {
    for (const l of tail(`${r.stdout}\n${r.stderr}`)) say(`  ${l}`);
  };
  let code = 0;
  const failedSteps = new Set();
  const failingTests = new Set();
  const heldBranches = [];
  const cutOff = deps.cutOff ?? [];
  const notes =
    cutOff.length === 1
      ? [
          `An earlier run, started ${cutOff[0]}, stopped before its end, so its remaining steps never ran.`,
        ]
      : cutOff.length
        ? [
            `Earlier runs, started ${cutOff.slice(0, -1).join(', ')} and ${cutOff.at(-1)}, stopped before their end, so their remaining steps never ran.`,
          ]
        : [];
  const fail = (step, tests = []) => {
    code = 1;
    failedSteps.add(step);
    for (const t of tests) failingTests.add(t);
  };
  const noteOnce = (text) => {
    if (!notes.includes(text)) notes.push(text);
  };
  /** Why this checkout holds what no build, merge or push may use, or null. */
  let stuck = null;
  const halt = (why) => {
    stuck = why;
    log('stuck', `failed: ${why}`);
    fail('stuck');
    notes.push(why);
  };
  const WHEN_STUCK = ['record', 'mend'];
  /** Runs one part of the run; what it throws is logged and fails that part alone. */
  const part = async (step, body) => {
    if (stuck && !WHEN_STUCK.includes(step)) {
      log(step, 'skipped: this checkout is stuck');
      return undefined;
    }
    try {
      return await body();
    } catch (error) {
      log(step, `failed: ${error.message}`);
      for (const l of tail(error.stack ?? '', 6)) say(`  ${l}`);
      fail(step);
      return undefined;
    }
  };
  /** npm test in `cwd`: { ok, names, text }, `text` what a claude needs to fix a failure. A skipped test fails it when it is
   *  one of `mustRun` (tests that failed before a repair), or in this checkout, which holds the game data. */
  const npmTest = async (step, cwd, mustRun = []) => {
    const r = await run('npm', ['test'], {
      cwd,
      timeout: within(TEST_MS),
      shell: process.platform === 'win32',
    });
    log(step, `npm test exit=${r.code}`);
    if (r.code) failTail(r);
    const failedBefore = (s) =>
      mustRun.some((n) => n === s.name || n.startsWith(`${s.name} (skipped: `));
    const missing = skippedTests(r.stdout)
      .filter((s) => failedBefore(s) || (cwd === repo && !MAY_SKIP.test(s.name)))
      .map((s) => s.why);
    if (missing.length) log(step, `failed: ${missing.length} test(s) skipped for missing data`);
    for (const name of missing) say(`  ${name}`);
    const out = `${r.stdout}\n${r.stderr}`;
    return {
      ok: r.code === 0 && !missing.length,
      names: [...failingTestNames(out), ...missing],
      text: [...missing, failureText(out)].join('\n'),
    };
  };
  const day = () => now().toISOString().slice(0, 10);
  const trailers = () =>
    `Co-Authored-By: Claude <noreply@anthropic.com>\nClaude-Session: headless tauracle-refresh ${day()}`;
  const headBranch = async () =>
    (await git(['symbolic-ref', '--short', '-q', 'HEAD'])).stdout.trim();
  const commitOf = async (rev) => (await git(['rev-parse', '-q', '--verify', rev])).stdout.trim();
  const headCommit = async (cwd = repo) => (await gitIn(cwd, ['rev-parse', 'HEAD'])).stdout.trim();
  /** Notes that npm test passed on this checkout as it is committed. */
  const passed = async () => updateLedger(ctx, { tested: await headCommit(), refused: undefined });
  /** One claude session: { code, text }. */
  const session = async (step, claude, args, { cwd, timeout }) => {
    log(step, `start ${claude}`);
    const r = await run(claude, args, {
      cwd,
      timeout,
      shell: /\.(cmd|bat)$/i.test(claude),
      env: claudeEnv(),
    });
    const text = claudeText(r.stdout);
    log(step, `exit=${r.code}`);
    for (const l of tail(`${text}\n${r.stderr}`)) say(`  ${l}`);
    return { code: r.code, text };
  };
  let gameWaits = false;
  const waitsForGame = (step, detail) => {
    gameWaits = true;
    log(step, `skipped: Wow.exe is running; ${detail} it to close`);
  };

  /** A new refresh/<date><suffix> branch at `from` in a sibling worktree: { branch, worktree, code }. */
  const openLane = async (suffix, from) => {
    const taken = (
      await git(['branch', '--list', '--format=%(refname:short)', `refresh/${day()}*`])
    ).stdout.split(/\r?\n/);
    const beside = `${repo.replaceAll('\\', '/')}-refresh-`;
    let name = `${day()}${suffix}`;
    for (let n = 2; taken.includes(`refresh/${name}`) || existsSync(`${beside}${name}`); n += 1)
      name = `${day()}${suffix}-${n}`;
    const [branch, worktree] = [`refresh/${name}`, `${beside}${name}`];
    const r = await git(['worktree', 'add', '-b', branch, worktree, from]);
    if (r.code) failTail(r);
    return { branch, worktree, code: r.code };
  };
  const dropWorktree = async (worktree) => {
    const removed = await git(['worktree', 'remove', worktree]);
    log('cleanup', `worktree remove ${worktree} exit=${removed.code}`);
    if (removed.code) failTail(removed);
  };
  const dropBranch = async (branch) => {
    const deleted = await git(['branch', '-d', branch]);
    log('cleanup', `branch -d ${branch} exit=${deleted.code}`);
    if (deleted.code) failTail(deleted);
  };

  const kept = join(dirname(ctx.liveDir), 'before-claude');
  const keptFile = (f) => join(kept, 'research', f);
  const planFile = join(repo, 'addon', 'Tauracle', 'Generated', 'Plan.lua');
  /** Keeps the live research and Plan.lua while claude's edits are neither landed nor refused. */
  const keepResearch = () => {
    mkdirSync(ctx.liveDir, { recursive: true });
    copyWhole(kept, (to) => {
      cpSync(ctx.liveDir, join(to, 'research'), { recursive: true });
      if (existsSync(planFile)) cpSync(planFile, join(to, 'Plan.lua'));
    });
  };
  /** The live research files that are not as they were before claude. */
  const touchedResearch = () =>
    [
      ...new Set(
        [ctx.liveDir, join(kept, 'research')].flatMap((d) => (existsSync(d) ? readdirSync(d) : [])),
      ),
    ].filter((f) => textOf(join(ctx.liveDir, f)) !== textOf(keptFile(f)));
  const undoResearch = (f) => {
    if (existsSync(keptFile(f))) cpSync(keptFile(f), join(ctx.liveDir, f));
    else rmSync(join(ctx.liveDir, f), { force: true });
  };
  /** Puts the kept live research back; `plan` also the kept Plan.lua, since plan.mjs refuses research older than the plan on disk. */
  const restoreResearch = ({ plan = false } = {}) => {
    if (!existsSync(kept)) return;
    mkdirSync(ctx.liveDir, { recursive: true });
    const touched = touchedResearch();
    touched.forEach(undoResearch);
    if (plan && existsSync(join(kept, 'Plan.lua'))) cpSync(join(kept, 'Plan.lua'), planFile);
    rmSync(kept, { recursive: true, force: true });
    if (touched.length)
      log('research', "claude's edits are out; the live research before them is back");
  };

  /** Merges `branch` into the checked out branch: how, or null after a conflict, with the merge taken back. */
  const mergeBranch = async (branch) => {
    if (!(await git(['merge', '--ff-only', branch])).code) return 'fast-forward';
    await updateLedger(ctx, { merging: await commitOf(branch) });
    const m = await git(['merge', '--no-edit', branch]);
    if (m.code) {
      failTail(m);
      const abort = await git(['merge', '--abort']);
      log(
        'merge',
        `failed: ${branch} conflicts with ${workBranch}; merge --abort exit=${abort.code}`,
      );
      if (abort.code) {
        failTail(abort);
        halt(
          `A merge of ${branch} in the main checkout is neither done nor taken back: \`git merge --abort\` there.`,
        );
        return null;
      }
    }
    await updateLedger(ctx, { merging: undefined });
    return m.code ? null : 'merge commit';
  };
  /** Notes that the merge just made counts as refused until `passed`, so a run cut off while it tests takes it out. */
  const doubt = async (back) => updateLedger(ctx, { refused: { at: await headCommit(), back } });
  /** `step()`, or null when it throws, so a merge it was testing is still taken back. */
  const attempt = async (name, step) => {
    try {
      return await step();
    } catch (error) {
      log(name, `failed: ${error.message}`);
      return null;
    }
  };
  /** Takes a merge the run refuses back out: workBranch here at `commit` again. The known lists a check of the build
   *  rewrote go first, since git keeps a changed file by refusing the reset. When HEAD is not there after all, the run
   *  stops, and `refused` in the ledger stops the next ones. */
  const backTo = async (commit) => {
    if (gameRunning()) {
      gameWaits = true;
      const at = await headCommit();
      await updateLedger(ctx, { refused: { at, back: commit } });
      halt(
        `${workBranch} in the main checkout has a merge the run refused (${at.slice(0, 7)}); Wow.exe is running, so it stays until a run with the game closed takes it out.`,
      );
      return `reset --keep ${commit} waits for the game to close`;
    }
    await git(['restore', '--source=HEAD', '--staged', '--worktree', '--', KNOWN_DIR]);
    await git(['update-index', '-q', '--refresh']);
    const back = await git(['reset', '--keep', commit]);
    const at = await headCommit();
    if (back.code || at !== commit) {
      failTail(back);
      await updateLedger(ctx, { refused: { at, back: commit } });
      halt(
        `${workBranch} in the main checkout still has a merge the run refused (${at.slice(0, 7)}); nothing is built, merged or published until it is out: take it out with \`git reset --keep ${commit.slice(0, 7)}\` there, or merge it into ${workBranch} through a pull request to accept it.`,
      );
    } else await updateLedger(ctx, { refused: undefined });
    return `reset --keep ${commit} exit=${back.code}`;
  };
  let offBranch = false;
  /** Why the checkout on `head`, not workBranch, waits: a failed step and a note the first time, since nothing is
   *  committed, merged or published until a person switches it back. */
  const offWork = (head) => {
    const on = head || 'a detached HEAD';
    if (!offBranch) {
      offBranch = true;
      fail('branch');
      notes.push(
        `The main checkout is on ${on}, not ${workBranch}: nothing is committed, merged or published until \`git switch ${workBranch}\` there.`,
      );
    }
    return `this checkout is on ${on}, not ${workBranch}`;
  };
  const DIRTY = 'this checkout has uncommitted changes';
  const GAME_WAIT = 'Wow.exe is running (the game loads this checkout)';
  /** Why workBranch here last did not join origin's after a publish. */
  let joinWhy = null;
  /** A join that waits on something a person has to clear fails the run and says what to do; the game closing clears itself. */
  const joinWaits = (published, why) => {
    joinWhy = why;
    if (why === GAME_WAIT) return;
    fail('publish');
    noteOnce(
      `${workBranch} in the main checkout has not caught up with origin/${workBranch} since ${published.slice(0, 7)} was published, so nothing more is published: ${why}${why.startsWith(DIRTY) ? '; commit, remove or ignore them there' : ''}.`,
    );
  };
  /** Why this checkout can take no merge now, or null. Changed outputs this runner writes itself do not count. */
  const mergeWaits = async () => {
    const head = await headBranch();
    if (head !== workBranch) return offWork(head);
    const status = await git(['status', '--porcelain']);
    const mine = (l) =>
      [...COMMITTED, KNOWN_DIR].some((p) => l.slice(3).replace(/^"/, '').startsWith(p));
    const dirty = status.stdout
      .split(/\r?\n/)
      .filter((l) => l.trim() && !mine(l))
      .map((l) => l.slice(3));
    if (status.code) {
      failTail(status);
      return `${DIRTY} (git status exit=${status.code})`;
    }
    if (dirty.length)
      return `${DIRTY} (${dirty.slice(0, 10).join(', ')}${dirty.length > 10 ? ', ...' : ''})`;
    if (gameRunning()) {
      gameWaits = true;
      return GAME_WAIT;
    }
    return null;
  };

  /** Joins workBranch here with origin's after the ledger's `published` (the last commit here whose changes origin
   *  has, squash-merged under a new id) and whatever was committed on it since: the merge of origin's and HEAD from
   *  `published`, committed on origin's. Its files the same as HEAD's: a soft reset, which touches none, also while the
   *  game runs; else a reset --keep only when a merge could run now, after which the push tests again. A conflict holds
   *  the commits made since aside (holdPush) when a merge could run, and waits otherwise. True when nothing waits to be
   *  joined. */
  const joinPublished = async () => {
    const { published } = readLedger(ctx.ledgerPath);
    if (!published) return true;
    const upstream = `origin/${workBranch}`;
    const branch = await headBranch();
    if (branch !== workBranch) {
      joinWhy = offWork(branch);
      log('publish', `waits: ${joinWhy}`);
      return false;
    }
    const head = await headCommit();
    if ((await git(['merge-base', '--is-ancestor', published, head])).code) {
      await updateLedger(ctx, { published: undefined });
      log(
        'publish',
        `${workBranch} here no longer holds ${published.slice(0, 7)}; the next sync merges ${upstream}`,
      );
      return true;
    }
    let target = await commitOf(upstream);
    if (head !== published) {
      const joined = await git([
        'merge-tree',
        '--write-tree',
        `--merge-base=${published}`,
        upstream,
        head,
      ]);
      if (joined.code) {
        failTail(joined);
        log(
          'publish',
          `failed: what was committed here since ${published.slice(0, 7)} conflicts with ${upstream}`,
        );
        fail('publish');
        const held = await holdPush();
        if (held)
          notes.push(
            `What the main checkout committed since ${published.slice(0, 7)} conflicts with ${upstream}, so it is held on the local branch ${held}; ${workBranch} there is ${upstream} again.`,
          );
        return held !== null;
      }
      const made = await git([
        'commit-tree',
        joined.stdout.split(/\r?\n/)[0].trim(),
        '-p',
        upstream,
        '-m',
        `chore(refresh): nightly work since ${published.slice(0, 7)}`,
        '-m',
        trailers(),
      ]);
      if (made.code) {
        failTail(made);
        log('publish', `failed: commit-tree exit=${made.code}`);
        fail('publish');
        return false;
      }
      target = made.stdout.trim();
    }
    const same = (await commitOf(`${target}^{tree}`)) === (await commitOf(`${head}^{tree}`));
    const wait = same ? null : await mergeWaits();
    if (wait) {
      log('publish', `waits: ${workBranch} here joins ${upstream} at a later sync; ${wait}`);
      joinWaits(published, wait);
      return false;
    }
    const r = await git(['reset', same ? '--soft' : '--keep', target]);
    if (r.code) {
      failTail(r);
      log(
        'publish',
        `failed: reset to ${target.slice(0, 7)} exit=${r.code}; the next sync tries again`,
      );
      fail('publish');
      return false;
    }
    const joinedAt = await headCommit();
    await updateLedger(ctx, (l) => ({
      published: undefined,
      tested: same && l.tested === head ? joinedAt : same ? l.tested : undefined,
    }));
    log(
      'publish',
      `${workBranch} here joined ${upstream} (${same ? 'same files' : 'reset --keep'})`,
    );
    return true;
  };

  /** Takes origin's newer commits of workBranch into this checkout; true when there were some. */
  const sync = async () => {
    const fetched = await git(['fetch', 'origin', workBranch]);
    if (fetched.code) {
      failTail(fetched);
      log('sync', `failed: fetch exit=${fetched.code}; the run goes on with what is here`);
      return false;
    }
    if (!(await joinPublished())) return false;
    const upstream = `origin/${workBranch}`;
    const count = async () =>
      Number((await git(['rev-list', '--count', `${workBranch}..${upstream}`])).stdout);
    let behind = await count();
    if (behind > 0) {
      const theirs = new Set(
        (await git(['log', '--first-parent', '--format=%T', `${workBranch}..${upstream}`])).stdout
          .split(/\r?\n/)
          .filter(Boolean),
      );
      const mine = (await git(['log', '--format=%H %T', `${upstream}..${workBranch}`])).stdout
        .split(/\r?\n/)
        .filter(Boolean)
        .map((l) => l.split(' '));
      const squashed = mine.find(([, tree]) => theirs.has(tree))?.[0];
      if (squashed) {
        await updateLedger(ctx, { published: squashed });
        log(
          'sync',
          `${upstream} holds ${squashed.slice(0, 7)} under another id, so it counts as published`,
        );
        if (!(await joinPublished())) return false;
        behind = await count();
      }
    }
    if (!(behind > 0)) return false;
    const wait = await mergeWaits();
    if (wait) {
      log('sync', `waits: ${behind} new commit(s) on origin/${workBranch}; ${wait}`);
      return false;
    }
    const how = await mergeBranch(`origin/${workBranch}`);
    if (!how) {
      fail('sync');
      return false;
    }
    log('sync', `${behind} new commit(s) of origin/${workBranch} (${how})`);
    return true;
  };

  /** Clears what a run that was cut off (a crash, a power cut, the task's time limit) left behind. */
  const recover = async () => {
    const gitLock = join(repo, '.git', 'index.lock');
    if (existsSync(gitLock) && now().getTime() - statSync(gitLock).mtimeMs > HOUR) {
      rmSync(gitLock, { force: true });
      log('recover', 'removed a .git/index.lock over an hour old');
    }
    const { merging, refused } = readLedger(ctx.ledgerPath);
    if (merging) {
      if ((await commitOf('MERGE_HEAD')) === merging) {
        const abort = await git(['merge', '--abort']);
        log(
          'recover',
          `a merge of ${merging.slice(0, 7)} was cut off; merge --abort exit=${abort.code}`,
        );
        if (abort.code) {
          failTail(abort);
          halt(
            'A merge in the main checkout was cut off and cannot be taken back: `git merge --abort` there.',
          );
          return;
        }
      }
      await updateLedger(ctx, { merging: undefined });
    }
    if (refused) {
      await git(['fetch', 'origin', workBranch]);
      const isIn = async (branch) =>
        !(await git(['merge-base', '--is-ancestor', refused.at, branch])).code;
      const onOrigin =
        (await isIn(`origin/${workBranch}`)) ||
        (await commitOf(`origin/${workBranch}^{tree}`)) ===
          (await commitOf(`${refused.at}^{tree}`));
      if (onOrigin)
        log(
          'recover',
          `the refused merge ${refused.at.slice(0, 7)} is on origin now, so it is accepted`,
        );
      else if ((await headBranch()) === workBranch && (await headCommit()) === refused.at)
        log('recover', `a refused merge is still in; ${await backTo(refused.back)}`);
      else if (await isIn(workBranch))
        halt(
          `${workBranch} still has the refused merge ${refused.at.slice(0, 7)} under newer commits; take it out, or merge it into ${workBranch} through a pull request to accept it.`,
        );
      if (stuck) return;
      await updateLedger(ctx, { refused: undefined });
    }
    const head = await headBranch();
    if (head.startsWith('refresh/') && gameRunning()) {
      log(
        'recover',
        `waits: this checkout was left on ${head}; ${GAME_WAIT}, so a run with the game closed switches back to ${workBranch}`,
      );
      fail('recover');
    } else if (head.startsWith('refresh/')) {
      const back = await git(['switch', workBranch]);
      log('recover', `this checkout was left on ${head}; switch ${workBranch} exit=${back.code}`);
      if (back.code) {
        failTail(back);
        fail('recover');
      }
    }
    await git(['worktree', 'prune']);
    const waiting = readLedger(ctx.ledgerPath).pendingMerge?.worktree;
    const beside = `${repo.replaceAll('\\', '/')}-refresh-`.toLowerCase();
    for (const [, path] of (await git(['worktree', 'list', '--porcelain'])).stdout.matchAll(
      /^worktree (.+)$/gm,
    )) {
      if (
        path === waiting ||
        !path.toLowerCase().startsWith(beside) ||
        !/^\d{4}-\d\d-\d\d(-\w+)*$/.test(path.slice(beside.length))
      )
        continue;
      log('recover', `${path} is left from an earlier run`);
      if ((await gitIn(path, ['status', '--porcelain'])).stdout.trim()) {
        await gitIn(path, ['add', '--all']);
        await gitIn(path, [
          'commit',
          '-m',
          'chore(refresh): unfinished work of a run that was cut off',
        ]);
      }
      await dropWorktree(path);
    }
  };

  /** Merges a tested refresh branch into workBranch here: { outcome: 'waiting' (not now, `why`), 'merged' or 'failed'
   *  (left as it was) }, with `tests`, the failing tests' names, when they fail after the merge. No repair starts from it:
   *  the research is text from strangers' pages, and a repair runs code. */
  const merge = async ({ branch }) => {
    const why = await mergeWaits();
    if (why) {
      log('merge', `waits: ${why}`);
      return { outcome: 'waiting', why };
    }
    const diff = await git(['diff', '--name-only', `${workBranch}...${branch}`]);
    const outside = diff.stdout.split(/\r?\n/).filter((f) => f && !f.startsWith(RESEARCH_DIR));
    if (diff.code || outside.length) {
      if (diff.code) failTail(diff);
      log(
        'merge',
        `failed: ${branch} ${diff.code ? `not compared with ${workBranch} (exit=${diff.code})` : `changes ${outside.join(', ')}, outside ${RESEARCH_DIR}`}; the branch stays`,
      );
      return { outcome: 'failed' };
    }
    const before = await headCommit();
    const how = await mergeBranch(branch);
    if (!how) return { outcome: 'failed' };
    await doubt(before);
    log('merge', `${branch} into ${workBranch} (${how})`);
    const tested = await attempt('merge', async () =>
      (await node('plan', 'plan.mjs')) ? npmTest('merge', repo) : null,
    );
    if (tested?.ok) {
      await passed();
      return { outcome: 'merged' };
    }
    log(
      'merge',
      `failed: ${tested ? 'tests fail' : 'plan.mjs fails'} after the merge; ${await backTo(before)}; ${branch} stays`,
    );
    return { outcome: 'failed', tests: tested?.names };
  };

  /** Moves workBranch's unpublished commits to refresh/<date>-push (or -push-N, a free one), workBranch back to its
   *  upstream, and closes their pull requests: that branch, or null. Only when a merge could run now; else the commits
   *  wait (pendingPush). */
  const holdPush = async () => {
    const wait = await mergeWaits();
    if (wait) {
      log('hold', `waits: ${wait}; the unpublished commits stay on ${workBranch}`);
      await updateLedger(ctx, { pendingPush: true });
      return null;
    }
    const taken = (
      await git(['branch', '--list', '--format=%(refname:short)', `refresh/${day()}-push*`])
    ).stdout.split(/\r?\n/);
    let branch = `refresh/${day()}-push`;
    for (let n = 2; taken.includes(branch); n += 1) branch = `refresh/${day()}-push-${n}`;
    const upstream = `origin/${workBranch}`;
    await updateLedger(ctx, { pendingPush: undefined, heldPublish: undefined });
    const branched = await git(['branch', branch, workBranch]);
    if (branched.code) {
      failTail(branched);
      log(
        'hold',
        `failed: branch ${branch} exit=${branched.code}; the unpushed commits stay on ${workBranch}`,
      );
      fail('hold');
      return null;
    }
    const moved = await git(['reset', '--keep', upstream]);
    if (moved.code) {
      failTail(moved);
      log(
        'hold',
        `failed: ${workBranch} not moved back to ${upstream} (exit=${moved.code}); its unpushed commits are also on ${branch}`,
      );
      fail('hold');
      return null;
    }
    await updateLedger(ctx, { published: undefined });
    heldBranches.push(branch);
    log(
      'hold',
      `${workBranch}'s unpushed commits are on ${branch}; ${workBranch} is back at ${upstream}`,
    );
    const open = await openPulls({ gh, base: workBranch });
    if (open)
      await closePulls({
        gh,
        pulls: open,
        comment: `The run held these commits on the local branch ${branch} of the main checkout; a later run publishes anew.`,
      });
    return branch;
  };

  const isTested = async () => {
    const tip = await commitOf(workBranch);
    return tip !== '' && tip === readLedger(ctx.ledgerPath).tested;
  };
  /** plan.mjs and npm test on this checkout's commits, as a push needs them. */
  const testHead = async () => {
    const tested = (await node('plan', 'plan.mjs'))
      ? await npmTest('push', repo)
      : { ok: false, names: [] };
    if (tested.ok) await passed();
    return tested;
  };

  const gh = (args, { timeout = HOUR } = {}) =>
    run('gh', [...args, '--repo', issueRepo], { cwd: repo, timeout: within(timeout) });
  /** Publishes workBranch's tested tip through a pull request (refresh-main.mjs), then makes workBranch here origin's. */
  const publishTip = async () => {
    const sha = await commitOf(workBranch);
    const time = now().toISOString().slice(11, 16).replace(':', '');
    const branch = `refresh/${day()}-${time}${pushes > 1 ? `-${pushes}` : ''}`;
    const r = await publish({
      git,
      gh,
      log,
      sleep,
      base: workBranch,
      sha,
      branch,
      date: day(),
      dataPaths: DATA_PATHS,
    });
    if (r.outcome === 'held') return r;
    await updateLedger(ctx, { published: sha });
    const fetched = await git(['fetch', 'origin', workBranch]);
    if (fetched.code) {
      failTail(fetched);
      log(
        'publish',
        `waits: fetch exit=${fetched.code}; the next sync joins ${workBranch} here with origin's`,
      );
      return r;
    }
    await joinPublished();
    return r;
  };

  let pushes = 0;
  /** Publishes workBranch once npm test passed on its last commit. Held while origin has newer commits, it takes them
   *  in, tests and publishes again; else the commits wait for one more try next run, which holds them when that fails
   *  too. A held pull request stays open; the next one closes it. */
  const push = async () => {
    const { published } = readLedger(ctx.ledgerPath);
    if (published && !(await joinPublished())) {
      log(
        'push',
        `waits: ${workBranch} here has not joined origin/${workBranch} since ${published.slice(0, 7)} was published`,
      );
      await updateLedger(ctx, { pendingPush: true });
      return;
    }
    if (!(await isTested())) {
      const wait = await mergeWaits();
      const tested = wait ? null : await testHead();
      if (!tested?.ok) {
        log(
          'push',
          wait
            ? `waits: ${workBranch} is not tested; ${wait}`
            : `failed: tests fail on ${workBranch}; its commits stay local`,
        );
        if (tested) fail('push', tested.names);
        await updateLedger(ctx, { pendingPush: true });
        return;
      }
    }
    const last = readLedger(ctx.ledgerPath).heldPublish && !pushes;
    pushes += 1;
    let r = await publishTip();
    log('push', `${workBranch} ${r.outcome}`);
    if (r.outcome === 'held') {
      const before = await headCommit();
      if (await sync()) {
        const tested = await testHead();
        if (tested.ok) {
          pushes += 1;
          r = await publishTip();
          log('push', `${workBranch} with origin's new commits ${r.outcome}`);
        } else {
          log('push', `failed: tests fail with origin's new commits; ${await backTo(before)}`);
          fail('push', tested.names);
          if (stuck) return;
        }
      }
    }
    if (r.outcome !== 'held') {
      await updateLedger(ctx, { pendingPush: undefined, heldPublish: undefined });
      return;
    }
    fail('push');
    if (r.url) notes.push(`The tested commits are not on ${workBranch} yet: ${r.why} (${r.url}).`);
    if (last) await holdPush();
    else {
      log(
        'push',
        'failed: the commits stay local; the next run publishes once more, then holds them',
      );
      await updateLedger(ctx, { pendingPush: true, heldPublish: true });
    }
  };

  /** Merges, pushes and cleans up one refresh; returns merge's result. */
  const land = async (entry) => {
    const merged = await merge(entry);
    if (merged.outcome === 'waiting') return merged;
    if (merged.outcome === 'failed') {
      fail('merge', merged.tests);
      heldBranches.push(entry.branch);
      await updateLedger(ctx, (l) => ({
        pendingMerge: undefined,
        pendingResearch: mergePages(l.pendingResearch ?? [], entry.pages),
      }));
      log('merge', `${entry.pages.length} page(s) back to pending for the next run`);
      restoreResearch({ plan: true });
      if (!stuck) await node('plan', 'plan.mjs');
      return merged;
    }
    await updateLedger(ctx, { pendingMerge: undefined });
    rmSync(kept, { recursive: true, force: true });
    await push();
    await dropWorktree(entry.worktree);
    await dropBranch(entry.branch);
    return merged;
  };

  const outputsMessage = (paths) =>
    paths.length === 1 && paths[0] === 'data/overrides'
      ? `chore(consensus): quest overrides ${day()}`
      : `chore(forever): ${paths.map((p) => basename(p)).join(' and ')} ${day()}`;

  /** consensus.mjs (no claude), then the forever daily pipeline; the COMMITTED paths they changed, none when git status fails. */
  const writeOutputs = async () => {
    if (!existsSync(join(repo, 'data', 'quests')))
      log('consensus', 'skipped: no data/quests (node tools/questie.mjs)');
    else if (!(await node('consensus', 'consensus.mjs'))) fail('consensus');
    const forever = await tool(repo, 'forever', 'forever.mjs', ['--daily', '--no-consensus'], {
      timeout: within(8 * HOUR, 2 * HOUR),
      show: 15,
    });
    if (forever.code) fail('forever');
    const status = await git(['status', '--porcelain', '--', ...COMMITTED]);
    if (status.code) {
      log('consensus', `failed: git status exit=${status.code}`);
      failTail(status);
      fail('consensus');
      return [];
    }
    const paths = COMMITTED.filter((p) =>
      status.stdout.split(/\r?\n/).some((l) => l.slice(3).replace(/^"|"$/g, '').startsWith(p)),
    );
    log('consensus', paths.length ? `changed ${paths.join(' and ')}` : 'overrides unchanged');
    return paths;
  };

  const lastGood = join(repo, 'data', 'forever', 'last-good');
  const hasStore = (cwd) => existsSync(join(cwd, 'data', 'forever', 'store'));
  const built = [
    DATA_ADDON,
    ...FACTIONS.map((f) => `Tauracle_Route${f}`),
    join('Tauracle', 'Generated'),
  ];
  const copyFolder = (from, to) => retryBusy(() => cpSync(from, to, { recursive: true }), BUSY_MS);
  /** Drops the last good build: moved away as a whole first, since a half removed one would be put back as the build. */
  const dropLastGood = () => {
    const gone = `${lastGood}.gone`;
    remove(gone);
    retryBusy(() => renameSync(lastGood, gone), BUSY_MS);
    try {
      remove(gone);
    } catch (error) {
      log('data', `${basename(gone)} stays: ${error.message}`);
    }
  };
  /** Puts the last good build back. A file of the new one that cannot be removed is written over or left beside it, where no
   *  .toc names it; when a copy fails, the last good build stays kept for the next try. */
  const restoreBuild = () => {
    for (const p of built) {
      const live = join(repo, 'addon', p);
      try {
        remove(live);
      } catch (error) {
        log('data', `${p} is not removed: ${error.message}`);
      }
      if (existsSync(join(lastGood, p))) copyFolder(join(lastGood, p), live);
    }
    dropLastGood();
  };
  /** A last good build still kept means the one that replaced it did not pass its test: it goes back. */
  const mendBuild = () => {
    if (!existsSync(lastGood)) return;
    restoreBuild();
    log('data', 'a build was left before its test was done; the last good build is back');
  };
  const broken = (what, r) => ({
    what,
    names: [],
    text: tail(`${r.stdout}\n${r.stderr}`, FAILURE_LINES).join('\n'),
  });

  /** data.mjs into a staging folder swapped in for addon/Tauracle_Data, then BUILD_CHAIN, the build they replace kept in
   *  lastGood: { state: 'skipped' | 'built' }, or { state: 'failed' } with the last good build back and, when a script
   *  failed, `broke` for a repair. */
  const rebuild = async () => {
    if (!hasStore(repo)) {
      log('data', 'skipped: no data/forever/store');
      return { state: 'skipped' };
    }
    if (gameRunning()) {
      waitsForGame('data', `${DATA_ADDON}, plan and routes wait for`);
      return { state: 'skipped' };
    }
    mendBuild();
    try {
      return await makeBuild();
    } catch (error) {
      const swapped = existsSync(lastGood);
      if (swapped) restoreBuild();
      log('data', `failed: ${error.message}; the last good build ${swapped ? 'is back' : 'stays'}`);
      return { state: 'failed' };
    }
  };
  const makeBuild = async () => {
    const stage = join(repo, 'data', 'forever', 'release');
    const live = join(repo, 'addon', DATA_ADDON);
    remove(stage);
    if (existsSync(live)) copyFolder(live, join(stage, DATA_ADDON));
    const r = await run(process.execPath, [join(repo, 'tools', 'data.mjs'), '--out', stage], {
      cwd: repo,
      timeout: within(HOUR),
    });
    log('data', `compile exit=${r.code}`);
    for (const l of tail(r.stderr, r.code ? TAIL : 12)) say(`  ${l}`);
    if (r.code || !existsSync(join(stage, DATA_ADDON))) {
      log('data', `failed: the last good ${DATA_ADDON} stays`);
      return { state: 'failed', broke: broken('node tools/data.mjs', r) };
    }
    copyWhole(lastGood, (to) => {
      for (const p of built)
        if (existsSync(join(repo, 'addon', p))) copyFolder(join(repo, 'addon', p), join(to, p));
    });
    remove(live);
    copyFolder(join(stage, DATA_ADDON), live);
    for (const [step, ...command] of BUILD_CHAIN) {
      const made = await tool(repo, step, command[0], command.slice(1));
      if (!made.code) continue;
      restoreBuild();
      log('data', 'failed: the build chain stopped; the last good build is back');
      return { state: 'failed', broke: broken(`node tools/${command.join(' ')}`, made) };
    }
    return { state: 'built' };
  };

  /** Commits `paths` on workBranch; false when this checkout is on another branch or the commit fails. */
  const commitOutputs = async (paths) => {
    const head = await headBranch();
    if (head !== workBranch) {
      log('consensus', `waits: ${offWork(head)}; ${paths.join(' and ')} stays uncommitted`);
      return false;
    }
    const added = await git(['add', '--', ...paths]);
    const committed = added.code
      ? added
      : await git(['commit', '-m', outputsMessage(paths), '--', ...paths]);
    if (committed.code) {
      log('consensus', `failed: commit exit=${committed.code}`);
      failTail(committed);
      fail('consensus');
      return false;
    }
    log('consensus', `committed ${paths.join(' and ')} on ${workBranch}`);
    return true;
  };

  /** Commits failing outputs on refresh/<date>-data (-data-N when this run held that one already) instead of workBranch,
   *  which gets its own back: that branch, or null. */
  const holdOutputs = async (paths) => {
    const head = await headBranch();
    if (head !== workBranch) {
      if (paths.includes(KNOWN_DIR))
        await git(['restore', '--source=HEAD', '--staged', '--worktree', '--', KNOWN_DIR]);
      log(
        'hold',
        `skipped: ${offWork(head)}; ${paths.filter((p) => p !== KNOWN_DIR).join(' and ') || 'nothing'} stays uncommitted`,
      );
      return null;
    }
    let branch = `refresh/${day()}-data`;
    for (let n = 2; heldBranches.includes(branch); n += 1) branch = `refresh/${day()}-data-${n}`;
    let committed = await git(['switch', '-C', branch]);
    if (!committed.code) {
      const added = await git(['add', '--', ...paths]);
      committed = added.code
        ? added
        : await git(['commit', '-m', outputsMessage(paths), '--', ...paths]);
      const back = await git(['switch', workBranch]);
      if (back.code) {
        failTail(back);
        log(
          'hold',
          `failed: switch ${workBranch} exit=${back.code}; this checkout stays on ${branch}`,
        );
        fail('hold');
        return null;
      }
    }
    if (committed.code) {
      failTail(committed);
      const restored = await git([
        'restore',
        '--source=HEAD',
        '--staged',
        '--worktree',
        '--',
        ...paths,
      ]);
      log(
        'hold',
        `failed: ${paths.join(' and ')} not committed on ${branch} (exit=${committed.code}); restore exit=${restored.code} puts back ${workBranch}'s`,
      );
      fail('hold');
      return null;
    }
    heldBranches.push(branch);
    log(
      'hold',
      `${paths.join(' and ')} committed on ${branch}; ${workBranch} keeps its last tested outputs`,
    );
    return branch;
  };

  /** route-audit.mjs --known-holds on the new build: the known lists' held accepts { added, removed }, or { broke } when it fails. */
  const knownHolds = async () => {
    const r = await run(
      process.execPath,
      [join(repo, 'tools', 'route-audit.mjs'), '--known-holds', '--json'],
      { cwd: repo, timeout: within(TEST_MS) },
    );
    log('audit', `known-holds exit=${r.code}`);
    if (r.code) {
      failTail(r);
      return { broke: broken('node tools/route-audit.mjs --known-holds', r) };
    }
    const out = r.stdout.split(/\r?\n/).filter((l) => /^held-(added|removed) /.test(l));
    for (const l of out) say(`  ${l}`);
    const keys = (kind) =>
      out.filter((l) => l.startsWith(`held-${kind} `)).map((l) => l.slice(`held-${kind} `.length));
    return { added: keys('added'), removed: keys('removed') };
  };

  /** The whole build with `outputs` in place, the known lists' held accepts set to the new build's, then one npm test:
   *  { ok, outputs, added, committed }. A pass commits the outputs and keeps the build. Else the last good build is
   *  back, `step` names what failed and `broke` is
   *  what a repair needs; more than HOLD_CHANGE_MAX new or dropped holds have none, a person looks at those. */
  const release = async (outputs) => {
    const build = await rebuild();
    if (build.state === 'failed')
      return { ok: false, outputs, added: [], step: 'data', broke: build.broke };
    const holds = build.state === 'built' ? await knownHolds() : { added: [], removed: [] };
    const jump = [
      ['new', holds.added],
      ['dropped', holds.removed],
    ].find(([, keys]) => keys?.length > HOLD_CHANGE_MAX);
    const all = holds.added?.length || holds.removed?.length ? [...outputs, KNOWN_DIR] : outputs;
    const refuse = (step, broke) => {
      if (build.state === 'built') {
        restoreBuild();
        log(
          'data',
          `failed: ${step === 'test' ? 'tests fail on the new build' : 'the new build is not released'}; the last good build is back`,
        );
      }
      return { ok: false, outputs: all, added: holds.added ?? [], step, broke };
    };
    if (holds.broke) {
      const restored = await git([
        'restore',
        '--source=HEAD',
        '--staged',
        '--worktree',
        '--',
        KNOWN_DIR,
      ]);
      log('audit', `failed: restore exit=${restored.code} puts back ${KNOWN_DIR}`);
      return refuse('audit', holds.broke);
    }
    if (jump) {
      log(
        'audit',
        `failed: ${jump[1].length} ${jump[0]} held accepts, more than ${HOLD_CHANGE_MAX}; the new build is not released`,
      );
      return refuse('audit');
    }
    const testable = build.state === 'built' || all.length > 0;
    if (testable) {
      const tested = await npmTest('test', repo);
      if (!tested.ok) return refuse('test', { what: 'npm test on the new data', ...tested });
    }
    const committed = !all.length || (await commitOutputs(all));
    if (testable && committed) await passed();
    if (build.state === 'built') {
      dropLastGood();
      log('data', `released ${DATA_ADDON}, plan and routes`);
    }
    return { ok: true, outputs: all, added: holds.added, committed };
  };

  let repairs = 0;
  const triedTests = new Set();
  /** Has a claude fix what keeps `from` (a branch or commit) from passing, in a worktree of its own with a copy of the
   *  build and its data but no page text. When the runner's own npm test passes there and a second claude judges the
   *  change sound, the fix, carried onto origin's workBranch, goes to a pull request (refresh-main.mjs proposeRepair)
   *  squash-merged once the online tests pass: 'merged'. One that does not merge stays open for a person and fails the
   *  run. Nothing of it lands here but through origin, which keeps the last good build. Else the branch is named on the
   *  issue. `names` and `text` are the failing tests and their output. */
  const repair = async ({ from, what, names, text }) => {
    const skip = (why) => {
      log('repair', `skipped: ${why}`);
    };
    if (repairs >= REPAIRS_MAX) return skip(`${REPAIRS_MAX} repairs ran already`);
    if (names.length && names.every((n) => triedTests.has(n)))
      return skip('a repair already failed on these tests');
    if (deadline - now().getTime() < REPAIR_MS + HOUR) return skip('too little of the run is left');
    const claude = await findClaudePath();
    if (!claude) return skip('no claude executable');
    repairs += 1;
    for (const n of names) triedTests.add(n);
    const { branch, worktree, code: failed } = await openLane('-repair', from);
    if (failed) return skip(`${branch} has no worktree (exit=${failed})`);
    const lane = (args) => gitIn(worktree, args);
    const base = await headCommit(worktree);
    const hold = async (why) => {
      log('repair', `failed: ${why}; ${branch} is held`);
      heldBranches.push(branch);
      await dropWorktree(worktree);
    };
    try {
      await prepareRepair(worktree, repo);
      await hideResearch(worktree, lane);
    } catch (error) {
      return hold(`its worktree is not ready: ${error.message}`);
    }
    const brief = (name, body) => {
      const path = join(worktree, '.work', name);
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(path, body);
      return path;
    };
    const tests = names.map((n) => `- ${n}`).join('\n') || '- none: the command itself fails';
    log('repair', `${branch} for ${what}, ${names.length} failing test(s)`);
    const repairTime = within(REPAIR_MS, HOUR);
    const worked = await session(
      'repair',
      claude,
      repairArgs(
        brief(
          'repair-prompt.md',
          fill(promptFile('refresh-repair-prompt.md'), {
            what,
            minutes: wholeMinutes(repairTime),
            tests,
            places:
              failurePlaces(text)
                .map((p) => `- ${p}`)
                .join('\n') || '- none named',
          }),
        ),
        claudeExtra,
      ),
      { cwd: worktree, timeout: repairTime },
    );
    /** The runner makes the one commit, so the hooks check all of it whatever claude committed and how. */
    const said = (await lane(['log', '--format=%B', `${base}..HEAD`])).stdout.trim().slice(0, 4000);
    const opened = await lane(['reset', '--soft', base]);
    const added = opened.code ? opened : await lane(['add', '--all']);
    const committed =
      added.code || !(await lane(['status', '--porcelain'])).stdout.trim()
        ? added
        : await lane([
            'commit',
            '-m',
            `fix: repair ${what}`,
            '-m',
            said || 'No commit message was left.',
            '-m',
            trailers(),
          ]);
    if (committed.code) {
      failTail(committed);
      return hold(`its change is not committed (exit=${committed.code}) and stays in ${worktree}`);
    }
    const diff = await lane(['diff', '--name-only', '--no-renames', base, 'HEAD']);
    if (diff.code) {
      failTail(diff);
      return hold(`its changes cannot be listed (exit=${diff.code})`);
    }
    const changed = diff.stdout.split(/\r?\n/).filter(Boolean);
    if (!changed.length) {
      log('repair', `failed: claude (exit=${worked.code}) changed nothing`);
      await dropWorktree(worktree);
      await git(['update-ref', '-d', `refs/heads/${branch}`, base]);
      return undefined;
    }
    const refused = protectedFiles(changed);
    if (refused.length) return hold(`it changes ${refused.join(', ')}, which no repair may`);
    if (hasStore(worktree)) {
      for (const [step, ...command] of [['data', 'data.mjs'], ...BUILD_CHAIN]) {
        if ((await tool(worktree, `repair-${step}`, command[0], command.slice(1))).code)
          return hold(`node tools/${command.join(' ')} fails on it`);
      }
    }
    if (!(await npmTest('repair', worktree, names)).ok) return hold('npm test fails on it');
    const patch = await lane(['diff', base, 'HEAD']);
    if (patch.code) return hold(`its changes cannot be shown (exit=${patch.code})`);
    brief('repair.diff', patch.stdout);
    const reviewTime = within(REVIEW_MS, HOUR);
    const prompt = brief(
      'review-prompt.md',
      fill(promptFile('refresh-review-prompt.md'), {
        what,
        minutes: wholeMinutes(reviewTime),
        tests,
        files: changed.map((f) => `- ${f}`).join('\n'),
      }),
    );
    const judged = await session('review', claude, reviewArgs(prompt, claudeExtra), {
      cwd: worktree,
      timeout: reviewTime,
    });
    const verdict = judged.code
      ? { sound: false, why: `the review ended with exit=${judged.code}` }
      : reviewVerdict(judged.text);
    if (!verdict.sound) return hold(`it is not judged sound: ${verdict.why}`);
    const upstream = `origin/${workBranch}`;
    const fetched = await git(['fetch', 'origin', workBranch]);
    if (fetched.code) {
      failTail(fetched);
      return hold(`${upstream} is not fetched (exit=${fetched.code})`);
    }
    const onto = await git([
      'merge-tree',
      '--write-tree',
      `--merge-base=${base}`,
      upstream,
      await headCommit(worktree),
    ]);
    if (onto.code) {
      failTail(onto);
      return hold(`it does not apply to ${upstream}`);
    }
    const message =
      (await lane(['log', '-1', '--format=%B'])).stdout.trim() || `fix: repair ${what}`;
    const made = await git([
      'commit-tree',
      onto.stdout.split(/\r?\n/)[0].trim(),
      '-p',
      upstream,
      '-m',
      message,
    ]);
    if (made.code) {
      failTail(made);
      return hold(`it is not committed onto ${upstream} (exit=${made.code})`);
    }
    const pushed = await git(['push', 'origin', `${made.stdout.trim()}:refs/heads/${branch}`]);
    if (pushed.code) {
      failTail(pushed);
      return hold(`git push of ${branch} exit=${pushed.code}`);
    }
    const changedTests = changed.filter((f) => f.startsWith('tests/'));
    const body = [
      '## Summary',
      '',
      `A repair of ${what}, which a headless claude wrote in the nightly refresh of ${day()}. It changes:`,
      '',
      ...changed.map((f) => `- \`${f}\``),
      '',
      `The tests it fixes:`,
      '',
      tests,
      '',
      '## Evidence',
      '',
      `The full tests passed with it in the runner's worktree, and a second claude, shown the diff, judged it sound: ${verdict.why}`,
      ...(changedTests.length
        ? ['', `It changes tests; look at them: ${changedTests.join(', ')}.`]
        : []),
      '',
      'Refs #31',
    ].join('\n');
    const pr = await proposeRepair({
      gh,
      log,
      sleep,
      base: workBranch,
      branch,
      sha: made.stdout.trim(),
      title: `fix(refresh): repair ${what}`,
      body,
    });
    if (!pr.url) {
      const dropped = await git(['push', 'origin', '--delete', branch]);
      return hold(`${pr.why}; its branch on origin is deleted (exit=${dropped.code})`);
    }
    const judgedSound = `A second claude judged it sound: ${verdict.why}${changedTests.length ? ` It changes tests; look at them: ${changedTests.join(', ')}.` : ''}`;
    const tip = await headCommit(worktree);
    await dropWorktree(worktree);
    if (!pr.merged) {
      log('repair', `failed: ${pr.why}; ${branch} waits for review in ${pr.url}`);
      fail('repair');
      const unlabelled = pr.labelled
        ? ''
        : ` The needs-review label is not on it (gh pr edit exit=${pr.labelCode}); add it there.`;
      notes.push(
        `A repair waits for review: ${pr.url} (${pr.why}). It changes ${changed.join(', ')}. ${judgedSound}${unlabelled}`,
      );
      return undefined;
    }
    log('repair', `${branch} merged in ${pr.url}`);
    notes.push(`A repair merged: ${pr.url} (${changed.join(', ')}). ${judgedSound}`);
    await git(['update-ref', '-d', `refs/heads/${branch}`, tip]);
    return 'merged';
  };

  let rebuiltAfterRepair = false;
  /** After a merged repair: with a merge possible now, takes it in from origin, puts the night's held outputs back and
   *  settles once more, so the night's data can still be published; settle's result, or null when that is left to a
   *  later sync. */
  const settleRepaired = async (held, outputs) => {
    if (rebuiltAfterRepair) return null;
    rebuiltAfterRepair = true;
    const wait = await mergeWaits();
    if (wait) {
      log('repair', `waits: ${workBranch} here takes the repair in at a later sync; ${wait}`);
      return null;
    }
    if (!(await sync())) {
      log('repair', `waits: ${workBranch} here takes the repair in at a later sync`);
      return null;
    }
    if (held) {
      const heldAt = await commitOf(held);
      const back = await git(['restore', `--source=${held}`, '--worktree', '--', ...outputs]);
      if (back.code) {
        failTail(back);
        log(
          'repair',
          `failed: ${held}'s outputs are not put back (exit=${back.code}); they wait there`,
        );
        return null;
      }
      const again = await settle(outputs);
      const landed =
        again.fixed && !(await git(['diff', '--quiet', heldAt, 'HEAD', '--', ...outputs])).code;
      if (landed && !(await git(['update-ref', '-d', `refs/heads/${held}`, heldAt])).code)
        heldBranches.splice(heldBranches.indexOf(held), 1);
      return again;
    }
    return settle([]);
  };

  /** The build and its one npm test with `outputs` in place: a pass commits the outputs on workBranch, pushes and lists
   *  any added hold on a HOLD_LABEL issue; a failure holds them and tries a repair. { tests, fixed }: the tests that
   *  failed at first, and whether all is well now. */
  const settle = async (outputs) => {
    const r = await release(outputs);
    const tests = r.broke?.names ?? [];
    if (!r.ok) {
      const held = r.outputs.length ? await holdOutputs(r.outputs) : null;
      const repaired =
        r.broke && (held || !r.outputs.length)
          ? await repair({ from: held ?? workBranch, ...r.broke })
          : undefined;
      if (repaired === 'merged' && (await settleRepaired(held, r.outputs))?.fixed)
        return { tests, fixed: true };
      fail(r.step, tests);
      return { tests, fixed: false };
    }
    if (!r.outputs.length || !r.committed) return { tests, fixed: true };
    await push();
    if (r.added.length)
      await reviewHolds({ run, repo, issueRepo, log, date: day(), keys: r.added });
    return { tests, fixed: true };
  };

  const startPublished = readLedger(ctx.ledgerPath).published;
  const notify = async () => {
    const still = readLedger(ctx.ledgerPath).published;
    if (still && still === startPublished && (!joinWhy || joinWhy === GAME_WAIT)) {
      fail('publish');
      noteOnce(
        `${workBranch} in the main checkout has still not caught up with origin/${workBranch} since ${still.slice(0, 7)}, published by an earlier run: ${joinWhy ?? 'no sync reached it'}; nothing more is published until it has.`,
      );
    }
    const listed = await git([
      'branch',
      '--list',
      '--format=%(refname:short)',
      'refresh/*-push*',
      'refresh/*-data*',
    ]);
    const earlier = listed.code
      ? []
      : listed.stdout
          .split(/\r?\n/)
          .map((b) => b.trim())
          .filter((b) => b && !heldBranches.includes(b));
    if (earlier.length)
      noteOnce(
        `Local branches an earlier run held are still in the main checkout: ${earlier.map((b) => `\`${b}\``).join(', ')}; delete each once looked at.`,
      );
    return alert({
      run,
      repo,
      issueRepo,
      log,
      ok: code === 0,
      date: day(),
      notes,
      steps: [...failedSteps],
      tests: [...failingTests],
      held: heldBranches,
      logTail: lines.slice(-ALERT_TAIL),
    });
  };

  /** vendor.mjs, route.mjs, plan.mjs and route.mjs --aggregate after an installed addon changed, since the aggregate is
   *  built from the vendored QuestieDB's zones and quest XP; false while they still have to run. */
  const install = async () => {
    if (gameRunning()) {
      waitsForGame('build', 'vendor.mjs, route.mjs, plan.mjs and route.mjs --aggregate wait for');
      return false;
    }
    const done =
      (await node('vendor', 'vendor.mjs')) &&
      (await node('route', 'route.mjs')) &&
      (await node('plan', 'plan.mjs')) &&
      (await node('aggregate', 'route.mjs', '--aggregate'));
    if (!done) {
      log('build', 'failed: the installed versions are not recorded, so the next run tries again');
      fail('build');
    }
    return done;
  };

  /** The files of `named` whose live copy plan.mjs uses and the tracked one lacks, after putting back every edit of
   *  claude's that is no finished one, added to `refused`. `finished` is the set of files claude reported done, null when
   *  it ended by itself. */
  const vetResearch = (named, finished, refused) => {
    const live = (f) => pickResearch({ research: `${RESEARCH_DIR}${f}` }, ctx).from === 'live';
    for (const f of touchedResearch()) {
      let why = null;
      if (!named.includes(f)) why = 'no page of this run names it';
      else if (finished && !finished.has(f)) why = 'claude stopped before it was done with it';
      else {
        try {
          if (textOf(join(ctx.liveDir, f)) !== null && !live(f))
            why = "its asOf is older than the tracked file's";
        } catch (error) {
          why = error.message;
        }
      }
      if (!why) continue;
      undoResearch(f);
      refused.add(f);
      log('verify', `failed: claude's ${f} is put back: ${why}`);
      fail('verify');
    }
    return named.filter(
      (f) =>
        !refused.has(f) &&
        ![null, textOf(join(repo, RESEARCH_DIR, f))].includes(textOf(join(ctx.liveDir, f))) &&
        live(f),
    );
  };

  /** Has claude compare `pages` with the research, tests its edits in a worktree and lands the files that pass. The pages
   *  of the others stay pending. Returns { entry, tests } when the merge failed on tests, so settle can tell whose fault
   *  they are. */
  const readPages = async (claude, pages) => {
    const named = [...new Set(pages.flatMap((p) => p.files.map((f) => basename(f))))].sort();
    const [done, unread, refused] = [new Set(), new Set(), new Set()];
    let lane = null;
    let runs = 0;
    const tracked = new Map();
    /** Puts the live copies of `group` in the lane, and the tracked text of every other file. */
    const place = (group) => {
      for (const f of group)
        if (!tracked.has(f)) tracked.set(f, textOf(join(lane.worktree, RESEARCH_DIR, f)));
      for (const [f, text] of tracked) {
        const to = join(lane.worktree, RESEARCH_DIR, f);
        if (group.includes(f)) cpSync(join(ctx.liveDir, f), to);
        else if (text === null) rmSync(to, { force: true });
        else writeFileSync(to, text);
      }
    };
    const tryFiles = (group) => {
      runs += 1;
      place(group);
      return npmTest('verify', lane.worktree);
    };
    /** The tests without claude's edits: what fails there too is not its fault, and the merge's repair gets it. */
    let baseline = null;
    const passes = (r) =>
      r.ok ||
      (baseline?.ok === false &&
        r.names.length > 0 &&
        r.names.every((n) => baseline.names.includes(n)));
    let names = [];
    let good = [];
    let last = null;
    for (let start = 1; start <= RESEARCH_STARTS && !good.length; start += 1) {
      mkdirSync(dirname(promptPath), { recursive: true });
      const researchTime = within(last ? RETRY_MS : RESEARCH_MS, 2 * HOUR);
      writeFileSync(
        promptPath,
        fillPrompt(promptFile('refresh-research-prompt.md'), {
          repo,
          date: day(),
          minutes: wholeMinutes(researchTime),
          pages,
          cacheRoot: ctx.cacheRoot,
          failures: last?.text,
        }),
      );
      log(
        'claude',
        `pages=${pages.length}${last ? ` start=${start}, with the failing tests` : ''}`,
      );
      const r = await session('claude', claude, claudeArgs(promptPath, claudeExtra), {
        cwd: repo,
        timeout: researchTime,
      });
      const report = researchReport(r.text);
      for (const f of report.files) done.add(f);
      for (const url of report.unread) unread.add(url);
      if (r.code) fail('claude');
      names = vetResearch(named, r.code ? done : null, refused);
      if (!names.length) break;
      if (!lane) {
        lane = await openLane('', workBranch);
        if (!lane.code) prepareWorktree(lane.worktree, repo);
      }
      if (lane.code) break;
      last = await tryFiles(names);
      if (!passes(last)) baseline ??= await tryFiles([]);
      if (passes(last)) good = names;
      else if (r.code) break;
    }
    if (names.length && !good.length && !lane.code) {
      fail('verify', last.names);
      const halves = (group) =>
        group.length < 2
          ? []
          : [group.slice(0, Math.ceil(group.length / 2)), group.slice(Math.ceil(group.length / 2))];
      const blamed = names.filter((f) => last.text.includes(f));
      const rest = names.filter((f) => !blamed.includes(f));
      const queue = blamed.length && rest.length ? [rest] : halves(names);
      while (queue.length && runs < RESEARCH_TESTS_MAX) {
        const group = queue.shift();
        if (passes(await tryFiles([...good, ...group]))) good = [...good, ...group];
        else queue.unshift(...halves(group));
      }
    }
    for (const f of names) {
      if (good.includes(f)) continue;
      undoResearch(f);
      refused.add(f);
      log(
        'verify',
        `failed: ${lane.code ? 'no worktree to test' : 'npm test fails with'} claude's ${f}; it is put back`,
      );
    }
    if (lane && !lane.code) {
      place(good);
      if (good.length) {
        const subject = `chore(research): refresh ${good.length > 3 ? `${good.length} files` : good.join(', ')} ${day()}`;
        const committed = await gitIn(lane.worktree, [
          'commit',
          '-m',
          subject,
          '-m',
          trailers(),
          '--',
          ...good.map((f) => `${RESEARCH_DIR}${f}`),
        ]);
        if (committed.code) {
          failTail(committed);
          log('verify', `failed: ${lane.branch} not committed (exit=${committed.code})`);
          for (const f of good) {
            undoResearch(f);
            refused.add(f);
          }
          good = [];
        }
      } else {
        await dropWorktree(lane.worktree);
        await dropBranch(lane.branch);
      }
    }
    const open = (f) => refused.has(f) || !(good.includes(f) || done.has(f));
    const cut = (keep) =>
      pages
        .map((p) => ({ url: p.url, files: p.files.filter((f) => keep(p, basename(f))) }))
        .filter((p) => p.files.length);
    const left = cut((p, f) => unread.has(p.url) || open(f));
    if (unread.size) log('claude', `could not read ${[...unread].join(', ')}`);
    if (left.length) {
      log('claude', `failed: ${left.length} page(s) stay pending for the next run`);
      fail('claude');
    }
    if (!good.length) {
      if (!left.length) log('verify', 'nothing to merge: no research file changed');
      await setPending(ctx, left);
      return undefined;
    }
    const entry = {
      branch: lane.branch,
      worktree: lane.worktree,
      pages: cut((_p, f) => good.includes(f)),
    };
    await updateLedger(ctx, { pendingResearch: left, pendingMerge: entry });
    const landed = await land(entry);
    if (landed.outcome === 'waiting') {
      log('merge', `${lane.branch} waits for the next run`);
      if (!gameRunning()) await node('plan', 'plan.mjs');
    }
    return landed.tests && { entry, tests: landed.tests };
  };

  const finish = async (installed) => {
    await part('mend', mendBuild);
    await part('record', async () => {
      await record(ctx, { installed });
      log('record', `installed=${installed}`);
    });
    await notify();
  };

  if (existsSync(pausePath)) {
    log(
      'paused',
      `${pausePath} exists (${readFileSync(pausePath, 'utf8').trim() || 'no reason given'}); delete it to resume`,
    );
    return { lines, code: 0 };
  }

  await part('mend', mendBuild);
  await part('recover', recover);
  if (stuck) {
    await finish(false);
    log('done', `code=${code}`);
    return { lines, code };
  }
  await part('sync', sync);

  const check = (await part('check', () => {
    if (!readLedger(ctx.ledgerPath).pendingMerge) restoreResearch();
    return checkDue(ctx);
  })) ?? { due: [], lines: [] };
  log('check', `due=${check.due.join(',') || 'none'} stale=${check.stale ?? 'never'}`);
  for (const l of check.lines) say(`  ${l}`);

  const installDue = check.due.includes('sources') || check.due.includes('route');
  let installed = installDue ? (await part('build', install)) === true : true;

  if (check.due.includes('research')) {
    await part('research', async () => {
      const results = await research(ctx, { fetchOptions: fetchOptions() });
      for (const r of results)
        say(
          `  url=${r.url} via=${r.via} changed=${r.changed ?? '-'}${r.error ? ` error=${r.error}` : ''}`,
        );
      const changed = results.filter((r) => r.changed).map((r) => ({ url: r.url, files: r.files }));
      log(
        'research',
        `pages=${results.length} changed=${changed.length} errors=${results.filter((r) => r.error).length}`,
      );
      if (changed.length)
        await updateLedger(ctx, (l) => ({
          pendingResearch: mergePages(l.pendingResearch ?? [], changed),
        }));
    });
  }

  const earlier = readLedger(ctx.ledgerPath);
  if (earlier.pendingPush && (await isTested())) await part('push', push);
  /** The waiting branch of an earlier run; one that waits again is named on the issue. */
  const landWaiting = async () => {
    const entry = readLedger(ctx.ledgerPath).pendingMerge;
    if (!entry) return { outcome: 'merged' };
    const landed = await land(entry);
    return landed.tests ? { ...landed, suspect: { entry, tests: landed.tests } } : landed;
  };
  const waited = (await part('merge', landWaiting)) ?? { outcome: 'failed' };
  let { suspect } = waited;
  const pages = readLedger(ctx.ledgerPath).pendingResearch ?? [];
  const claude =
    pages.length && waited.outcome === 'merged' ? await part('claude', findClaudePath) : null;
  if (!pages.length) log('claude', 'not needed: no guide text changed');
  else if (stuck)
    log('claude', `waits: this checkout is stuck; ${pages.length} page(s) stay pending`);
  else if (waited.outcome !== 'merged')
    log(
      'claude',
      `waits: ${earlier.pendingMerge?.branch} did not merge this run; ${pages.length} page(s) stay pending`,
    );
  else if (!claude)
    log(
      'claude',
      `skipped: no claude executable (where.exe claude found none); ${pages.length} page(s) stay pending`,
    );
  else {
    suspect = await part('claude', async () => {
      keepResearch();
      return readPages(claude, pages);
    });
    if (!readLedger(ctx.ledgerPath).pendingMerge) await part('research', restoreResearch);
  }

  const settled = await part('settle', async () => settle(await writeOutputs()));
  if (suspect?.tests.length && suspect.tests.every((t) => settled?.tests.includes(t))) {
    await part('merge', async () => {
      const { entry } = suspect;
      const mine = new Set(entry.pages.map((p) => p.url));
      await updateLedger(ctx, (l) => ({
        pendingMerge: entry,
        pendingResearch: (l.pendingResearch ?? []).filter((p) => !mine.has(p.url)),
      }));
      log('merge', `${entry.branch} waits again: the same tests fail without it`);
      if (settled.fixed) await land(entry);
    });
  }
  if (earlier.pendingPush && !pushes && readLedger(ctx.ledgerPath).pendingPush)
    await part('push', push);
  if (
    earlier.pendingMerge &&
    readLedger(ctx.ledgerPath).pendingMerge?.branch === earlier.pendingMerge.branch &&
    !suspect
  ) {
    notes.push(
      `\`${earlier.pendingMerge.branch}\`, tested by an earlier run, still waits: ${waited.why}.`,
    );
  }

  await finish(installed);

  if (gameWaits && (await part('game', () => waitForGame(deadline - HOUR - REPAIR_MS)))) {
    log('game', 'Wow.exe closed; what waited for it runs now');
    notes.length = cutOff.length ? 1 : 0;
    offBranch = false;
    await part('sync', sync);
    if (!installed) installed = (await part('build', install)) === true;
    await part('merge', landWaiting);
    await part('settle', () => settle([]));
    if (readLedger(ctx.ledgerPath).pendingPush) await part('push', push);
    await finish(installed);
  }
  log('done', `code=${code}`);
  return { lines, code };
}

if (import.meta.main) {
  const logPath = join(repoRoot, 'data', 'refresh-run.log');
  const emit = (line) => {
    console.log(line);
    appendFileSync(logPath, `${line}\n`);
  };
  const log = (step, detail) => emit(`${new Date().toISOString()} ${step} ${detail}`);
  const deadline = Date.now() + RUN_MS;
  const alarm = (step) =>
    alert({
      run: runProcess,
      repo: repoRoot,
      log,
      ok: false,
      date: new Date().toISOString().slice(0, 10),
      steps: [step],
      logTail: tail(readFileSync(logPath, 'utf8'), ALERT_TAIL),
    });
  const sleepAgain = stayAwake();
  const lock = await waitForLock((holder) => {
    emit(`${RUN_MARK}${new Date().toISOString()} pid=${process.pid}`);
    log(
      'lock',
      `waits: pid ${holder.pid ?? 'unknown'} holds it since ${holder.since ?? 'unknown'}`,
    );
  });
  try {
    if (!lock.ok) {
      log('lock', `pid=${process.pid} ${blockedLine(lock.holder)}`);
      await alarm('lock');
      process.exitCode = 1;
    } else {
      const cutOff = existsSync(logPath) ? cutOffRun(readFileSync(logPath, 'utf8')) : [];
      process.exitCode = (await runRefresh({ emit, deadline, cutOff })).code;
    }
  } catch (error) {
    log('crashed:', `pid=${process.pid} ${error.stack}`);
    await alarm('crash');
    process.exitCode = 1;
  } finally {
    lock.release?.();
    sleepAgain();
    trimLog(logPath);
  }
}
