// The one command the Windows scheduled task tauracle-refresh runs (tools/schedule-refresh.ps1 registers it): plain
// Node, no Claude session. Usage: node tools/refresh-run.mjs
// Steps, one log line each in data/refresh-run.log (git-ignored, the last 30 runs):
//   1. check (refresh.mjs checkDue).
//   2. sources or route due: vendor.mjs, route.mjs, plan.mjs; skipped while Wow.exe runs (they rewrite addon files).
//   3. research due: refreshResearch re-reads the due pages through web.mjs.
//   7. consensus.mjs (plain Node, no claude; skipped without data/quests): quest-data overrides from the game record,
//      Wowhead, QuestieDB and ForeverDB.
//   8. forever.mjs --daily --no-consensus (plain Node, no claude): the Forever store's cheap daily delta
//      (tools/forever/daily.mjs; its weekly consensus --all included, the daily consensus being step 7's).
//      Steps 7 and 8 only write their committed outputs (data/overrides, data/spell-supersede.json; data/forever is ignored).
//   9. game closed: data.mjs (staged), plan.mjs, route.mjs, route.mjs --aggregate; one npm test gates outputs and build;
//      then record and alert, as runRefresh's doc comment details (held branches, pendingPush, the nightly-refresh issue).
// A run takes the shared run lock (tools/forever/lib/runlock.mjs, data/forever/state/run.lock), which a running
// Forever scrape also holds: while it is held the run logs `skipped: another run holds the lock (pid N, since T)` and
// exits 0; the forever step inherits it. While data/refresh.pause exists (a phase is editing vendor.mjs or route.mjs)
// a run logs that and does nothing.
import { execFile } from 'node:child_process';
import { appendFileSync, closeSync, cpSync, existsSync, mkdirSync, openSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, delimiter, dirname, join } from 'node:path';
import { isGameRunning, repoRoot } from './config.mjs';
import { checkDue, liveContext, localConfig, readLedger, record, refreshResearch } from './refresh.mjs';
import { DATA_ADDON } from './data.mjs';
import { pickResearch } from './plan.mjs';
import { FACTIONS } from './route.mjs';
import { liveOptions, slug, withLock } from './web.mjs';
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
export const HOLD_LABEL = 'threat-hold-review';
export const HOLD_TITLE = 'Review the threat holds new data added';
/** More new or more dropped held accepts than this in one run is taken for a threat model or data fault: a dropped hold
 *  sends the player to a quest the threat check kept him off. */
export const HOLD_CHANGE_MAX = 25;

/** The branch the run commits on, merges into and pushes: tauracle.config.json's optional `refreshBranch`, never main. */
export function workBranchOf({ refreshBranch = 'feat/wow-forever-addon' } = {}) {
  if (typeof refreshBranch !== 'string' || !/^\w[\w./-]*$/.test(refreshBranch) || /(^|\/)(main|master)$/.test(refreshBranch)) {
    throw new Error(`refreshBranch in tauracle.config.json must name a branch other than main, not ${JSON.stringify(refreshBranch)}`);
  }
  return refreshBranch;
}

/** { code, stdout, stderr } of a child process; never throws. */
export function runProcess(file, args, { cwd = repoRoot, timeout = 0, shell = false } = {}) {
  const env = { ...process.env, PATH: `${dirname(process.execPath)}${delimiter}${process.env.PATH ?? ''}` };
  return new Promise((resolve) => {
    execFile(file, args, { cwd, timeout, shell, env, maxBuffer: 1 << 26, windowsHide: true }, (error, stdout, stderr) => {
      resolve({ code: error ? (typeof error.code === 'number' ? error.code : 1) : 0, stdout: String(stdout ?? ''), stderr: String(stderr ?? '') || (error && !stderr ? error.message : '') });
    });
  });
}

/** The claude executable: where.exe's first .exe hit, else its first hit, else the native installer's path; null when absent. */
export async function findClaude({ run = runProcess, exists = existsSync, home = homedir() } = {}) {
  const found = await run('where.exe', ['claude']);
  const hits = found.code === 0 ? found.stdout.split(/\r?\n/).map((l) => l.trim()).filter(Boolean) : [];
  const pick = hits.find((p) => /\.exe$/i.test(p)) ?? hits[0];
  if (pick) return pick;
  const native = join(home, '.local', 'bin', 'claude.exe');
  return exists(native) ? native : null;
}

/** Takes the run lock (pid inside); false when a live process holds it. A dead holder's lock is taken over. */
export function takeRunLock(path, { pid = process.pid, alive = pidAlive } = {}) {
  for (let i = 0; i < 2; i += 1) {
    try {
      const fd = openSync(path, 'wx');
      writeFileSync(fd, String(pid));
      closeSync(fd);
      return true;
    } catch (error) {
      if (error.code !== 'EEXIST') throw error;
      const holder = Number(readFileSync(path, 'utf8'));
      if (holder && alive(holder)) return false;
      rmSync(path, { force: true });
    }
  }
  return false;
}

function pidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error.code === 'EPERM';
  }
}

/** Appends this run's lines to the log and keeps only the last KEEP_RUNS runs. */
export function writeLog(path, lines, keep = KEEP_RUNS) {
  appendFileSync(path, `${lines.join('\n')}\n`);
  const runs = readFileSync(path, 'utf8').split(new RegExp(`(?=^${RUN_MARK})`, 'm')).filter((r) => r.startsWith(RUN_MARK));
  if (runs.length > keep) writeFileSync(path, runs.slice(-keep).join(''));
}

const tail = (text, n = TAIL) => text.trim().split(/\r?\n/).filter(Boolean).slice(-n);

/** The pages claude reads: this run's changed pages plus the pending ones, one entry per url. */
function mergePages(pending, changed) {
  const byUrl = new Map(pending.map((p) => [p.url, p]));
  for (const p of changed) byUrl.set(p.url, { url: p.url, files: [...new Set([...(byUrl.get(p.url)?.files ?? []), ...p.files])] });
  return [...byUrl.values()];
}

/** Merges `change` (an object, or a function of the ledger returning one) into the ledger; undefined drops a key. */
async function updateLedger(ctx, change) {
  await withLock(ctx.ledgerPath, async () => {
    const ledger = readLedger(ctx.ledgerPath);
    const next = { ...ledger, ...(typeof change === 'function' ? change(ledger) : change) };
    writeFileSync(ctx.ledgerPath, `${JSON.stringify(next, null, 2)}\n`);
  });
}

const setPending = (ctx, pages) => updateLedger(ctx, { pendingResearch: pages });

/** A fresh sibling worktree has no node_modules (the Lua specs need wasmoon): copy the checkout's. */
function copyModules(worktree, repo) {
  const from = join(repo, 'node_modules');
  const to = join(worktree, 'node_modules');
  if (existsSync(worktree) && existsSync(from) && !existsSync(to)) cpSync(from, to, { recursive: true });
}

/** The prompt file's text with this run's values filled in. */
export function fillPrompt(template, { repo, date, pages, cacheRoot }) {
  const list = pages.map((p) => {
    const { host, name } = slug(p.url);
    return `- ${p.url}\n  cached: ${join(cacheRoot, host, name).replaceAll('\\', '/')}\n  research: ${p.files.map((f) => basename(f)).join(', ')}`;
  }).join('\n');
  const values = { repo: repo.replaceAll('\\', '/'), date, pages: list };
  return template.replace(/\{\{(\w+)\}\}/g, (m, k) => values[k] ?? m);
}

/** The argument list claude gets: the filled prompt's path and the file tools, with edits in data/live/research alone. It
 *  reads pages other people write, so it gets no shell, web or MCP tool, and not the config, which holds an API key. */
export function claudeArgs(promptPath, extra = []) {
  return [
    '-p', `Read ${promptPath.replaceAll('\\', '/')} and follow its instructions exactly.`,
    '--permission-mode', 'dontAsk',
    '--tools', 'Read,Edit,Write,Glob,Grep',
    '--strict-mcp-config',
    '--allowedTools', 'Edit(/data/live/research/**)',
    '--disallowedTools', 'Bash,PowerShell,WebFetch,WebSearch,mcp__*,Read(tauracle.config.json)',
    ...extra,
  ];
}

/** The names node --test's spec reporter marks failed, once each. */
export function failingTestNames(text) {
  const names = new Set();
  for (const m of text.matchAll(/^\s*✖ (.+?)(?: \([\d.]+m?s\))?(?: # .*)?\s*$/gm)) if (m[1] !== 'failing tests:') names.add(m[1]);
  return [...names];
}

/** Tests that may skip on the built checkout: their data comes from a play session (the in-game dump, the journal) or no
 *  longer exists (the vendored copies Tauracle_Data replaced). */
const MAY_SKIP = /^(pin on real data: |the headless dump matches the in-game dump |bar replay: )/;

/** "<name> (skipped: <reason>)" of each test node --test's spec reporter marks skipped, but for MAY_SKIP. */
function skippedTests(text) {
  return [...text.matchAll(/^\s*﹣ (.+?)(?: \([\d.]+m?s\))?(?: # (.*))?\s*$/gm)].filter((m) => !MAY_SKIP.test(m[1])).map((m) => `${m[1]} (skipped: ${m[2] ?? 'no reason given'})`);
}

/** `text` with the checkout's path made repo-relative, any other absolute path replaced by <path> (the game folder's too,
 *  whose default has spaces), and no account or character folder. */
export function scrubPaths(text, repo) {
  let out = text;
  for (const r of new Set([repo, repo.replaceAll('\\', '/'), repo.replaceAll('/', '\\')])) out = out.split(r).join('.');
  return out.replace(/file:\/\/\/(?=\.)/g, '')
    .replace(/WTF[\\/]+Account[\\/]+[^'"`\r\n]*/g, 'WTF/Account/<account>')
    .replace(/\b[A-Za-z]:[\\/][^'"`\r\n]*?[\\/]_forever_[^\s'"`)]*/g, '<path>')
    .replace(/\b[A-Za-z]:[\\/][^\s'"`)]*/g, '<path>');
}

/** The issue body of a failed or held run: repo-relative paths only. */
export function alertBody({ date, steps, tests, held, logTail, repo }) {
  const list = (items) => items.map((i) => `- \`${i}\``).join('\n');
  return scrubPaths([
    `The nightly refresh (\`node tools/refresh-run.mjs\`) of ${date} needs attention.`,
    '',
    `**Failed steps:** ${steps.length ? steps.join(', ') : 'none named'}`,
    ...(held.length ? ['', `**Held local branches** (in the main checkout; the next run recomputes from scratch):`, list(held)] : []),
    ...(tests.length ? ['', '**Failing tests:**', list(tests.slice(0, 30))] : []),
    '',
    '**Log tail** (`data/refresh-run.log`):',
    '',
    '```text',
    ...logTail,
    '```',
  ].join('\n'), repo);
}

/** Opens, or comments on, the one open ALERT_LABEL issue after a failed run (`ok` false); comments on and closes it
 *  after a clean one. A gh failure is logged and never fails the run. */
export async function alert({ run, repo, issueRepo = ALERT_REPO, log, ok, date, steps = [], tests = [], held = [], logTail = [] }) {
  const gh = async (args) => {
    const r = await run('gh', [...args, '--repo', issueRepo], { cwd: repo });
    if (r.code) log('alert', `failed: gh ${args.slice(0, 2).join(' ')} exit=${r.code} ${tail(scrubPaths(r.stderr || r.stdout, repo), 1)[0] ?? ''}`.trim());
    return r;
  };
  const list = await gh(['issue', 'list', '--label', ALERT_LABEL, '--state', 'open', '--json', 'number', '--limit', '1']);
  if (list.code) return;
  let open;
  try {
    open = JSON.parse(list.stdout || '[]')[0]?.number;
  } catch {
    log('alert', 'failed: gh issue list printed no JSON');
    return;
  }
  if (ok) {
    if (!open) return;
    const closed = await gh(['issue', 'close', String(open), '--comment', `The nightly refresh of ${date} ran clean; closing.`]);
    if (!closed.code) log('alert', `closed #${open}`);
    return;
  }
  const body = alertBody({ date, steps, tests, held, logTail, repo });
  if (open) {
    const commented = await gh(['issue', 'comment', String(open), '--body', body]);
    if (!commented.code) log('alert', `commented on #${open}`);
    return;
  }
  await gh(['label', 'create', ALERT_LABEL, '--color', 'D93F0B', '--description', 'A nightly refresh run failed or held its outputs', '--force']);
  const created = await gh(['issue', 'create', '--title', ALERT_TITLE, '--label', ALERT_LABEL, '--label', 'bug', '--body', body]);
  if (!created.code) log('alert', `opened ${created.stdout.trim()}`);
}

/** Lists the held accepts a clean run added to the known lists on the one open HOLD_LABEL issue (opened when none is
 *  open); a gh failure is logged and never fails the run. */
export async function reviewHolds({ run, repo, issueRepo = ALERT_REPO, log, date, keys }) {
  const gh = async (args) => {
    const r = await run('gh', [...args, '--repo', issueRepo], { cwd: repo });
    if (r.code) log('holds', `failed: gh ${args.slice(0, 2).join(' ')} exit=${r.code} ${tail(scrubPaths(r.stderr || r.stdout, repo), 1)[0] ?? ''}`.trim());
    return r;
  };
  const body = [
    `The nightly refresh of ${date} landed new data whose route audit holds these accepts it did not hold before, and added them to \`${KNOWN_DIR}\`:`,
    '',
    ...keys.map((k) => k.replace(/^(\S+) (.*)$/, '- $1: `$2`')),
    '',
    'Check each hold\'s pull (`node tools/route-audit.mjs`); fix a wrong one in the threat model or the data, then `node tools/route-audit.mjs --known-holds`.',
  ].join('\n');
  const list = await gh(['issue', 'list', '--label', HOLD_LABEL, '--state', 'open', '--json', 'number', '--limit', '1']);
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
  await gh(['label', 'create', HOLD_LABEL, '--color', 'FBCA04', '--description', 'Threat holds new nightly data added to the route audit', '--force']);
  const created = await gh(['issue', 'create', '--title', HOLD_TITLE, '--label', HOLD_LABEL, '--body', body]);
  if (!created.code) log('holds', `opened ${created.stdout.trim()}`);
}

/** One refresh run; every dependency is injectable. Returns { lines, code }.
 *  Steps 4 to 6, when a page's guide text really changed or an earlier change is pending: headless `claude -p` once, with
 *  tools/refresh-research-prompt.md, edits data/live/research and nothing else. The runner commits those edits on a
 *  refresh/<date> branch in a separate worktree, runs npm test there, and merges it into workBranch in this checkout (only
 *  on that branch, clean, game closed; else it waits for a later run), then plan.mjs and npm test, and pushes. Edits a step
 *  refuses leave data/live/research and Plan.lua, and their pages stay pending.
 *  The end of a run: consensus and forever write their outputs; with data/forever/store and the game closed, data.mjs
 *  builds into a staging folder swapped in for Tauracle_Data, then plan.mjs, route.mjs and route.mjs --aggregate run,
 *  the build they replace kept in data/forever/last-good; one npm test runs when that built or the outputs changed.
 *  A pass keeps the build and commits the changed outputs on workBranch and pushes (on another branch they wait
 *  uncommitted). A failure puts the last good build back and commits the outputs on a local refresh/<date>-data branch
 *  instead, so workBranch keeps its last tested outputs; the next run recomputes from scratch. Then record: the
 *  installed versions only when step 2 ran clean.
 *  A refused push leaves pendingPush; the next run pushes once more, and if that is refused too it moves the unpushed
 *  commits to a local refresh/<date>-push branch and workBranch back to its upstream.
 *  Last, alert: a failed or held run opens (or comments on) the one open ALERT_LABEL issue with the failed steps, held
 *  branches, failing tests and log tail; the next clean run comments and closes it; a gh failure is only logged. */
export async function runRefresh(deps = {}) {
  const {
    ctx = liveContext(),
    repo = repoRoot,
    run = runProcess,
    gameRunning = isGameRunning,
    findClaudePath = findClaude,
    research = refreshResearch,
    fetchOptions = () => liveOptions(localConfig()),
    promptTemplate = () => readFileSync(join(repoRoot, 'tools', 'refresh-research-prompt.md'), 'utf8'),
    promptPath = join(repo, 'data', 'refresh-prompt.md'),
    pausePath = join(repo, 'data', 'refresh.pause'),
    claudeExtra = localConfig().refreshClaudeArgs ?? [],
    workBranch = workBranchOf(localConfig()),
    claudeTimeout = 3600000,
    testTimeout = 900000,
    foreverTimeout = 8 * 3600000,
    prepareWorktree = copyModules,
    issueRepo = ALERT_REPO,
  } = deps;
  const now = ctx.now;
  const lines = [`${RUN_MARK}${now().toISOString()} pid=${process.pid}`];
  const log = (step, detail) => lines.push(`${now().toISOString()} ${step} ${detail}`);
  const node = async (step, script, ...args) => {
    const r = await run(process.execPath, [join(repo, 'tools', script), ...args], { cwd: repo });
    log(step, `exit=${r.code}`);
    for (const l of tail(r.code ? `${r.stdout}\n${r.stderr}` : r.stdout, r.code ? TAIL : 5)) lines.push(`  ${l}`);
    return r.code === 0;
  };
  const git = (args) => run('git', ['-C', repo, ...args], { cwd: repo });
  const failTail = (r) => { for (const l of tail(`${r.stdout}\n${r.stderr}`)) lines.push(`  ${l}`); };
  let code = 0;
  const failedSteps = new Set();
  const failingTests = new Set();
  const heldBranches = [];
  const fail = (step) => { code = 1; failedSteps.add(step); };
  /** npm test in `cwd`: true on a pass. In this checkout, which holds the game data, a test skipped for missing data fails it. */
  const npmTest = async (step, cwd) => {
    const r = await run('npm', ['test'], { cwd, timeout: testTimeout, shell: process.platform === 'win32' });
    log(step, `npm test exit=${r.code}`);
    if (r.code) failTail(r);
    for (const name of failingTestNames(`${r.stdout}\n${r.stderr}`)) failingTests.add(name);
    const skipped = cwd === repo ? skippedTests(r.stdout) : [];
    if (skipped.length) log(step, `failed: ${skipped.length} test(s) skipped for missing data`);
    for (const name of skipped) { lines.push(`  ${name}`); failingTests.add(name); }
    return r.code === 0 && !skipped.length;
  };
  const day = () => now().toISOString().slice(0, 10);
  const headBranch = async () => (await git(['symbolic-ref', '--short', '-q', 'HEAD'])).stdout.trim();

  const kept = join(dirname(ctx.liveDir), 'before-claude');
  const planFile = join(repo, 'addon', 'Tauracle', 'Generated', 'Plan.lua');
  /** Keeps the live research and Plan.lua while claude's edits are neither landed nor refused. */
  const keepResearch = () => {
    rmSync(kept, { recursive: true, force: true });
    mkdirSync(ctx.liveDir, { recursive: true });
    cpSync(ctx.liveDir, join(kept, 'research'), { recursive: true });
    if (existsSync(planFile)) cpSync(planFile, join(kept, 'Plan.lua'));
  };
  /** Puts the kept live research back; `plan` also the kept Plan.lua, since plan.mjs refuses research older than the plan on disk. */
  const restoreResearch = ({ plan = false } = {}) => {
    if (!existsSync(kept)) return;
    rmSync(ctx.liveDir, { recursive: true, force: true });
    cpSync(join(kept, 'research'), ctx.liveDir, { recursive: true });
    if (plan && existsSync(join(kept, 'Plan.lua'))) cpSync(join(kept, 'Plan.lua'), planFile);
    rmSync(kept, { recursive: true, force: true });
    log('research', "claude's edits are out; the live research before them is back");
  };

  /** Merges a tested refresh branch into workBranch here: 'waiting' (not now), 'merged', or 'failed' (left as is). */
  const merge = async ({ branch }) => {
    const head = (await git(['symbolic-ref', '--short', '-q', 'HEAD'])).stdout.trim();
    if (head !== workBranch) { log('merge', `waits: this checkout is on ${head || 'a detached HEAD'}, not ${workBranch}`); return 'waiting'; }
    const status = await git(['status', '--porcelain']);
    if (status.code || status.stdout.trim()) { log('merge', 'waits: this checkout has uncommitted changes'); failTail(status); return 'waiting'; }
    if (gameRunning()) { log('merge', 'waits: Wow.exe is running (the game loads this checkout)'); return 'waiting'; }
    const diff = await git(['diff', '--name-only', `${workBranch}...${branch}`]);
    const outside = diff.stdout.split(/\r?\n/).filter((f) => f && !f.startsWith(RESEARCH_DIR));
    if (diff.code || outside.length) {
      if (diff.code) failTail(diff);
      log('merge', `failed: ${branch} ${diff.code ? `not compared with ${workBranch} (exit=${diff.code})` : `changes ${outside.join(', ')}, outside ${RESEARCH_DIR}`}; the branch stays`);
      return 'failed';
    }
    const before = (await git(['rev-parse', 'HEAD'])).stdout.trim();
    let how = 'fast-forward';
    let m = await git(['merge', '--ff-only', branch]);
    if (m.code) { how = 'merge commit'; m = await git(['merge', '--no-edit', branch]); }
    if (m.code) {
      failTail(m);
      const abort = await git(['merge', '--abort']);
      log('merge', `failed: ${branch} conflicts with ${workBranch}; merge --abort exit=${abort.code}; the branch stays`);
      return 'failed';
    }
    log('merge', `${branch} into ${workBranch} (${how})`);
    if ((await node('plan', 'plan.mjs')) && (await npmTest('merge', repo))) return 'merged';
    const back = await git(['reset', '--keep', before]);
    log('merge', `failed: tests fail after the merge; reset --keep ${before} exit=${back.code}; ${branch} stays`);
    if (back.code) failTail(back);
    return 'failed';
  };

  /** Moves workBranch's unpushed commits to refresh/<date>-push and workBranch back to its upstream. */
  const holdPush = async () => {
    const branch = `refresh/${day()}-push`;
    const upstream = `origin/${workBranch}`;
    await updateLedger(ctx, { pendingPush: undefined });
    const branched = await git(['branch', '-f', branch, workBranch]);
    if (branched.code) { failTail(branched); log('hold', `failed: branch ${branch} exit=${branched.code}; the unpushed commits stay on ${workBranch}`); fail('hold'); return; }
    const moved = (await headBranch()) === workBranch ? await git(['reset', '--keep', upstream]) : await git(['branch', '-f', workBranch, upstream]);
    if (moved.code) { failTail(moved); log('hold', `failed: ${workBranch} not moved back to ${upstream} (exit=${moved.code}); its unpushed commits are also on ${branch}`); fail('hold'); return; }
    heldBranches.push(branch);
    log('hold', `${workBranch}'s unpushed commits are on ${branch}; ${workBranch} is back at ${upstream}`);
  };

  /** Pushes workBranch; a refused push waits for one more try next run (`last` false) or is held (`last` true). */
  const push = async ({ last = false } = {}) => {
    const r = await git(['push', 'origin', workBranch]);
    log('push', `${workBranch} exit=${r.code}`);
    if (!r.code) { await updateLedger(ctx, { pendingPush: undefined }); return true; }
    failTail(r);
    fail('push');
    if (last) await holdPush();
    else { log('push', 'failed: the commits stay local; the next run pushes once more, then holds them'); await updateLedger(ctx, { pendingPush: true }); }
    return false;
  };

  /** Merges, pushes and cleans up one refresh; returns the merge outcome. */
  const land = async (entry) => {
    const outcome = await merge(entry);
    if (outcome === 'waiting') return outcome;
    if (outcome === 'failed') {
      fail('merge');
      await updateLedger(ctx, (l) => ({ pendingMerge: undefined, pendingResearch: mergePages(l.pendingResearch ?? [], entry.pages) }));
      log('merge', `${entry.pages.length} page(s) back to pending for the next run`);
      restoreResearch({ plan: true });
      await node('plan', 'plan.mjs');
      return outcome;
    }
    await updateLedger(ctx, { pendingMerge: undefined });
    rmSync(kept, { recursive: true, force: true });
    await push();
    const removed = await git(['worktree', 'remove', entry.worktree]);
    log('cleanup', `worktree remove ${entry.worktree} exit=${removed.code}`);
    if (removed.code) failTail(removed);
    const deleted = await git(['branch', '-d', entry.branch]);
    log('cleanup', `branch -d ${entry.branch} exit=${deleted.code}`);
    if (deleted.code) failTail(deleted);
    return outcome;
  };

  const outputsMessage = (paths) => (paths.length === 1 && paths[0] === 'data/overrides' ? `chore(consensus): quest overrides ${day()}` : `chore(forever): ${paths.map((p) => basename(p)).join(' and ')} ${day()}`);

  /** consensus.mjs (no claude), then the forever daily pipeline; the COMMITTED paths they changed, null when git status fails. */
  const writeOutputs = async () => {
    if (!existsSync(join(repo, 'data', 'quests'))) log('consensus', 'skipped: no data/quests (node tools/questie.mjs)');
    else if (!(await node('consensus', 'consensus.mjs'))) fail('consensus');
    const forever = await run(process.execPath, [join(repo, 'tools', 'forever.mjs'), '--daily', '--no-consensus'], { cwd: repo, timeout: foreverTimeout });
    log('forever', `exit=${forever.code}`);
    for (const l of tail(forever.code ? `${forever.stdout}\n${forever.stderr}` : forever.stdout, forever.code ? TAIL : 15)) lines.push(`  ${l}`);
    if (forever.code) fail('forever');
    const status = await git(['status', '--porcelain', '--', ...COMMITTED]);
    if (status.code) { log('consensus', `failed: git status exit=${status.code}`); failTail(status); fail('consensus'); return null; }
    const paths = COMMITTED.filter((p) => status.stdout.split(/\r?\n/).some((l) => l.slice(3).replace(/^"|"$/g, '').startsWith(p)));
    log('consensus', paths.length ? `changed ${paths.join(' and ')}` : 'overrides unchanged');
    return paths;
  };

  const lastGood = join(repo, 'data', 'forever', 'last-good');
  const built = [DATA_ADDON, ...FACTIONS.map((f) => `Tauracle_Route${f}`), join('Tauracle', 'Generated')];
  const restoreBuild = () => {
    for (const p of built) {
      const live = join(repo, 'addon', p);
      rmSync(live, { recursive: true, force: true });
      if (!existsSync(join(lastGood, p))) continue;
      mkdirSync(dirname(live), { recursive: true });
      renameSync(join(lastGood, p), live);
    }
    rmSync(lastGood, { recursive: true, force: true });
  };

  /** data.mjs into a staging folder swapped in for addon/Tauracle_Data, then plan.mjs, route.mjs and route.mjs --aggregate,
   *  the build they replace kept in lastGood: 'skipped', 'built', or 'failed' with the last good build back. */
  const rebuild = async () => {
    if (!existsSync(join(repo, 'data', 'forever', 'store'))) { log('data', 'skipped: no data/forever/store'); return 'skipped'; }
    if (gameRunning()) { log('data', `skipped: Wow.exe is running; ${DATA_ADDON}, plan and routes wait for a run with the game closed`); return 'skipped'; }
    const stage = join(repo, 'data', 'forever', 'release');
    const live = join(repo, 'addon', DATA_ADDON);
    rmSync(stage, { recursive: true, force: true });
    if (existsSync(live)) cpSync(live, join(stage, DATA_ADDON), { recursive: true });
    const r = await run(process.execPath, [join(repo, 'tools', 'data.mjs'), '--out', stage], { cwd: repo });
    log('data', `compile exit=${r.code}`);
    for (const l of tail(r.stderr, r.code ? TAIL : 12)) lines.push(`  ${l}`);
    if (r.code || !existsSync(join(stage, DATA_ADDON))) { log('data', `failed: the last good ${DATA_ADDON} stays`); fail('data'); return 'failed'; }
    rmSync(lastGood, { recursive: true, force: true });
    for (const p of built) if (existsSync(join(repo, 'addon', p))) cpSync(join(repo, 'addon', p), join(lastGood, p), { recursive: true });
    rmSync(live, { recursive: true, force: true });
    mkdirSync(dirname(live), { recursive: true });
    renameSync(join(stage, DATA_ADDON), live);
    if ((await node('plan', 'plan.mjs')) && (await node('route', 'route.mjs')) && (await node('aggregate', 'route.mjs', '--aggregate'))) return 'built';
    restoreBuild();
    log('data', 'failed: the build chain stopped; the last good build is back');
    fail('data');
    return 'failed';
  };

  const commitOutputs = async (paths) => {
    const head = await headBranch();
    if (head !== workBranch) { log('consensus', `waits: this checkout is on ${head || 'a detached HEAD'}, not ${workBranch}; ${paths.join(' and ')} stays uncommitted`); return false; }
    const added = await git(['add', '--', ...paths]);
    const committed = added.code ? added : await git(['commit', '-m', outputsMessage(paths), '--', ...paths]);
    if (committed.code) { log('consensus', `failed: commit exit=${committed.code}`); failTail(committed); fail('consensus'); return false; }
    log('consensus', `committed ${paths.join(' and ')} on ${workBranch}`);
    await push();
    return true;
  };

  /** Commits failing outputs on refresh/<date>-data instead of workBranch, which gets its own back. */
  const holdOutputs = async (paths) => {
    const head = await headBranch();
    if (head !== workBranch) { log('hold', `skipped: this checkout is on ${head || 'a detached HEAD'}, not ${workBranch}; ${paths.join(' and ')} stays uncommitted`); return; }
    const branch = `refresh/${day()}-data`;
    let committed = await git(['switch', '-C', branch]);
    if (!committed.code) {
      const added = await git(['add', '--', ...paths]);
      committed = added.code ? added : await git(['commit', '-m', outputsMessage(paths), '--', ...paths]);
      const back = await git(['switch', workBranch]);
      if (back.code) { failTail(back); log('hold', `failed: switch ${workBranch} exit=${back.code}; this checkout stays on ${branch}`); fail('hold'); return; }
    }
    if (committed.code) {
      failTail(committed);
      const restored = await git(['restore', '--source=HEAD', '--staged', '--worktree', '--', ...paths]);
      log('hold', `failed: ${paths.join(' and ')} not committed on ${branch} (exit=${committed.code}); restore exit=${restored.code} puts back ${workBranch}'s`);
      fail('hold');
      return;
    }
    heldBranches.push(branch);
    log('hold', `${paths.join(' and ')} committed on ${branch}; ${workBranch} keeps its last tested outputs`);
  };

  /** route-audit.mjs --known-holds on the new build: the known lists' held accepts { added, removed }, null when it fails. */
  const knownHolds = async () => {
    const r = await run(process.execPath, [join(repo, 'tools', 'route-audit.mjs'), '--known-holds', '--json'], { cwd: repo, timeout: testTimeout });
    log('audit', `known-holds exit=${r.code}`);
    if (r.code) { failTail(r); return null; }
    const out = r.stdout.split(/\r?\n/).filter((l) => /^held-(added|removed) /.test(l));
    for (const l of out) lines.push(`  ${l}`);
    const keys = (kind) => out.filter((l) => l.startsWith(`held-${kind} `)).map((l) => l.slice(`held-${kind} `.length));
    return { added: keys('added'), removed: keys('removed') };
  };

  /** Outputs, the whole build, the known lists' held accepts set to the new build's, then one npm test: a pass commits
   *  the outputs on workBranch, keeps the build and lists any added hold on a HOLD_LABEL issue; a failure, a failed
   *  audit or more than HOLD_CHANGE_MAX new or dropped holds holds the outputs and puts the last good build back. */
  const settle = async () => {
    const outputs = (await writeOutputs()) ?? [];
    const build = await rebuild();
    const holds = build === 'built' ? await knownHolds() : { added: [], removed: [] };
    const jump = [['new', holds?.added], ['dropped', holds?.removed]].find(([, keys]) => keys?.length > HOLD_CHANGE_MAX);
    if (!holds) {
      const restored = await git(['restore', '--source=HEAD', '--staged', '--worktree', '--', KNOWN_DIR]);
      log('audit', `failed: the new build is not released; restore exit=${restored.code} puts back ${KNOWN_DIR}`);
      fail('audit');
    } else if (jump) {
      log('audit', `failed: ${jump[1].length} ${jump[0]} held accepts, more than ${HOLD_CHANGE_MAX}; the new build is not released`);
      fail('audit');
    }
    const audited = holds && !jump;
    if (holds?.added.length || holds?.removed.length) outputs.push(KNOWN_DIR);
    const heldAdded = holds?.added ?? [];
    const tested = audited && (build === 'built' || (build === 'skipped' && outputs.length));
    const passed = tested ? await npmTest('test', repo) : audited && build === 'skipped';
    if (tested && !passed) fail('test');
    if (build === 'built' && passed) { rmSync(lastGood, { recursive: true, force: true }); log('data', `released ${DATA_ADDON}, plan and routes`); }
    if (build === 'built' && !passed) { restoreBuild(); log('data', 'failed: tests fail on the new build; the last good build is back'); }
    if (!outputs.length) return;
    if (passed) {
      if ((await commitOutputs(outputs)) && heldAdded.length) await reviewHolds({ run, repo, issueRepo, log, date: day(), keys: heldAdded });
    } else await holdOutputs(outputs);
  };

  const notify = () => alert({
    run, repo, issueRepo, log, ok: code === 0, date: day(),
    steps: [...failedSteps], tests: [...failingTests], held: heldBranches, logTail: lines.slice(-ALERT_TAIL),
  });

  if (existsSync(pausePath)) {
    log('paused', `${pausePath} exists (${readFileSync(pausePath, 'utf8').trim() || 'no reason given'}); delete it to resume`);
    return { lines, code: 0 };
  }

  let check;
  try {
    if (!readLedger(ctx.ledgerPath).pendingMerge) restoreResearch();
    check = checkDue(ctx);
  } catch (error) {
    log('check', `failed: ${error.message}`);
    fail('check');
    await notify();
    return { lines, code };
  }
  log('check', `due=${check.due.join(',') || 'none'} stale=${check.stale ?? 'never'}`);
  for (const l of check.lines) lines.push(`  ${l}`);

  const game = gameRunning();
  let installed = true;
  if (check.due.includes('sources') || check.due.includes('route')) {
    if (game) {
      installed = false;
      log('build', 'skipped: Wow.exe is running; vendor.mjs, route.mjs and plan.mjs wait for a run with the game closed');
    } else {
      installed = (await node('vendor', 'vendor.mjs')) && (await node('route', 'route.mjs')) && (await node('plan', 'plan.mjs'));
      if (!installed) { log('build', 'failed: the installed versions are not recorded, so the next run tries again'); fail('build'); }
    }
  }

  let changed = [];
  if (check.due.includes('research')) {
    const results = await research(ctx, { fetchOptions: fetchOptions() });
    for (const r of results) lines.push(`  url=${r.url} via=${r.via} changed=${r.changed ?? '-'}${r.error ? ` error=${r.error}` : ''}`);
    changed = results.filter((r) => r.changed).map((r) => ({ url: r.url, files: r.files }));
    log('research', `pages=${results.length} changed=${changed.length} errors=${results.filter((r) => r.error).length}`);
  }

  /** The research files the pages name whose live copy plan.mjs uses and the tracked one lacks; throws when claude changed
   *  any other file or left one that does not parse. */
  const editedResearch = (pages) => {
    const named = [...new Set(pages.flatMap((p) => p.files.map((f) => basename(f))))].sort();
    const text = (dir, f) => (existsSync(join(dir, f)) ? readFileSync(join(dir, f), 'utf8') : null);
    const strays = readdirSync(ctx.liveDir).filter((f) => !named.includes(f) && text(ctx.liveDir, f) !== text(join(kept, 'research'), f));
    if (strays.length) throw new Error(`claude changed ${strays.join(', ')}, which its pages do not name`);
    return named.filter((f) => {
      const picked = pickResearch({ research: `${RESEARCH_DIR}${f}` }, ctx);
      return picked.from === 'live' && text(ctx.liveDir, f) !== text(join(repo, RESEARCH_DIR), f);
    });
  };

  /** Commits the live copies of `names` on a new refresh/<date> branch in a sibling worktree: { branch, worktree, code }. */
  const commitResearch = async (names) => {
    const taken = (await git(['branch', '--list', '--format=%(refname:short)', `refresh/${day()}*`])).stdout.split(/\r?\n/);
    const beside = `${repo.replaceAll('\\', '/')}-refresh-`;
    let name = day();
    for (let n = 2; taken.includes(`refresh/${name}`) || existsSync(`${beside}${name}`); n += 1) name = `${day()}-${n}`;
    const [branch, worktree] = [`refresh/${name}`, `${beside}${name}`];
    let r = await git(['worktree', 'add', '-b', branch, worktree, workBranch]);
    if (!r.code) {
      for (const f of names) cpSync(join(ctx.liveDir, f), join(worktree, RESEARCH_DIR, f));
      const subject = `chore(research): refresh ${names.length > 3 ? `${names.length} files` : names.join(', ')} ${day()}`;
      const trailers = `Co-Authored-By: Claude <noreply@anthropic.com>\nClaude-Session: headless tauracle-refresh ${day()}`;
      r = await run('git', ['-C', worktree, 'commit', '-m', subject, '-m', trailers, '--', ...names.map((f) => `${RESEARCH_DIR}${f}`)], { cwd: worktree });
    }
    if (r.code) failTail(r);
    return { branch, worktree, code: r.code };
  };

  /** After claude exits 0: commit its edits on a branch, test it in its worktree, then land it. */
  const verifyAndLand = async (pages, report) => {
    const refuse = (why) => { log('verify', `failed: ${why}; ${pages.length} page(s) stay pending for the next run`); fail('verify'); };
    let names;
    try {
      names = editedResearch(pages);
    } catch (error) {
      refuse(error.message);
      return;
    }
    const unread = names.length ? [] : [...new Set(pages.flatMap((p) => p.files.map((f) => basename(f))))]
      .filter((f) => !report.split(/\r?\n/).some((l) => l.includes('unchanged=') && l.includes(f)));
    if (unread.length) { refuse(`claude changed nothing and did not report unchanged= for ${unread.join(', ')}`); return; }
    if (!names.length) { log('verify', 'nothing to merge: no research file changed'); await setPending(ctx, []); return; }
    const { branch, worktree, code: failed } = await commitResearch(names);
    if (failed) { refuse(`${branch} not committed (exit=${failed})`); return; }
    prepareWorktree(worktree, repo);
    if (!(await npmTest('verify', worktree))) { refuse(`${branch} stays unmerged`); return; }
    const entry = { branch, worktree, pages };
    await updateLedger(ctx, { pendingResearch: [], pendingMerge: entry });
    if ((await land(entry)) !== 'waiting') return;
    log('merge', `${branch} waits for the next run`);
    if (!gameRunning()) await node('plan', 'plan.mjs');
  };

  const earlier = readLedger(ctx.ledgerPath);
  if (earlier.pendingPush) await push({ last: true });
  const held = earlier.pendingMerge ? await land(earlier.pendingMerge) : 'merged';
  const pages = mergePages(readLedger(ctx.ledgerPath).pendingResearch ?? [], changed);
  if (pages.length) {
    await setPending(ctx, pages);
    const claude = held === 'merged' ? await findClaudePath() : null;
    if (held !== 'merged') {
      log('claude', `waits: ${earlier.pendingMerge.branch} did not merge this run; ${pages.length} page(s) stay pending`);
    } else if (!claude) {
      log('claude', `skipped: no claude executable (where.exe claude found none); ${pages.length} page(s) stay pending`);
    } else {
      const date = now().toISOString().slice(0, 10);
      writeFileSync(promptPath, fillPrompt(promptTemplate(), { repo, date, pages, cacheRoot: ctx.cacheRoot }));
      keepResearch();
      log('claude', `start ${claude} pages=${pages.length}`);
      const r = await run(claude, claudeArgs(promptPath, claudeExtra), { cwd: repo, timeout: claudeTimeout, shell: /\.(cmd|bat)$/i.test(claude) });
      log('claude', `exit=${r.code}`);
      for (const l of tail(`${r.stdout}\n${r.stderr}`)) lines.push(`  ${l}`);
      if (r.code === 0) await verifyAndLand(pages, r.stdout);
      else { log('claude', `failed: ${pages.length} page(s) stay pending for the next run`); fail('claude'); }
      if (!readLedger(ctx.ledgerPath).pendingMerge) restoreResearch();
    }
  } else {
    log('claude', 'not needed: no guide text changed');
  }

  await settle();

  try {
    await record(ctx, { installed });
    log('record', `installed=${installed}`);
  } catch (error) {
    log('record', `failed: ${error.message}`);
    fail('record');
  }
  await notify();
  log('done', `code=${code}`);
  return { lines, code };
}

if (import.meta.main) {
  const logPath = join(repoRoot, 'data', 'refresh-run.log');
  const lock = takeSharedLock({ log: (line) => console.log(line) });
  if (!lock.ok) {
    writeLog(logPath, [`${RUN_MARK}${new Date().toISOString()} pid=${process.pid}`, `${new Date().toISOString()} ${blockedLine(lock.holder)}`]);
    process.exitCode = 0;
  } else {
    try {
      const { lines, code } = await runRefresh();
      writeLog(logPath, lines);
      console.log(lines.join('\n'));
      process.exitCode = code;
    } catch (error) {
      const crashed = [`${RUN_MARK}${new Date().toISOString()} pid=${process.pid}`, `${new Date().toISOString()} crashed: ${error.stack}`];
      const log = (step, detail) => crashed.push(`${new Date().toISOString()} ${step} ${detail}`);
      await alert({ run: runProcess, repo: repoRoot, log, ok: false, date: new Date().toISOString().slice(0, 10), steps: ['crash'], logTail: tail(crashed.join('\n')) });
      writeLog(logPath, crashed);
      process.exitCode = 1;
    } finally {
      lock.release();
    }
  }
}
