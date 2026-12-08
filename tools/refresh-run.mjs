// The one command the Windows scheduled task tauracle-refresh runs (tools/schedule-refresh.ps1 registers it): plain
// Node, no Claude session. Usage: node tools/refresh-run.mjs
// Steps, one log line each in data/refresh-run.log (git-ignored, the last 30 runs):
//   1. check (refresh.mjs checkDue).
//   2. sources or route due: vendor.mjs, route.mjs, plan.mjs; skipped while Wow.exe runs (they rewrite addon files).
//   3. research due: refreshResearch re-reads the due pages through web.mjs.
//   4. a page's guide text really changed (or an earlier change is still pending): headless `claude -p` once, with
//      tools/refresh-research-prompt.md; it updates data/live/research and commits to a refresh/<date> branch in a
//      separate worktree, never pushing. The pages stay pending until claude exits 0. No claude on PATH: logged, skipped.
//   5. the branch claude names: npm test in its worktree; on a pass this runner (not claude) merges it into
//      feat/wow-forever-addon in this checkout (only on that branch, clean, game closed; else it waits for a later
//      run), runs plan.mjs and npm test, moves the branch back on a failure, pushes, then removes the worktree and
//      the merged branch. A failed test or conflict leaves the refresh branch and puts its pages back to pending.
//   6. plan.mjs again after claude (game closed).
//   7. consensus.mjs (plain Node, no claude; skipped without data/quests): quest-data overrides from the game record,
//      Wowhead, QuestieDB and ForeverDB.
//   8. forever.mjs --daily --no-consensus (plain Node, no claude): the Forever store's cheap daily delta
//      (tools/forever/daily.mjs; its weekly consensus --all included, the daily consensus being step 7's).
//      Changed committed outputs (data/overrides, data/spell-supersede.json) are committed by this runner on
//      feat/wow-forever-addon and pushed; on any other branch they wait uncommitted. data/forever stays git-ignored.
//      Then record: the installed versions only when step 2 ran clean.
// A run takes the shared run lock (tools/forever/lib/runlock.mjs, data/forever/state/run.lock), which a running
// Forever scrape also holds: while it is held the run logs `skipped: another run holds the lock (pid N, since T)` and
// exits 0; the forever step inherits it. While data/refresh.pause exists (a phase is editing vendor.mjs or route.mjs)
// a run logs that and does nothing.
import { execFile } from 'node:child_process';
import { appendFileSync, closeSync, cpSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, delimiter, dirname, join } from 'node:path';
import { isGameRunning, repoRoot } from './config.mjs';
import { checkDue, liveContext, localConfig, readLedger, record, refreshResearch } from './refresh.mjs';
import { DATA_ADDON } from './data.mjs';
import { liveOptions, slug, withLock } from './web.mjs';
import { blockedLine, takeSharedLock } from './forever/lib/runlock.mjs';

const KEEP_RUNS = 30;
const RUN_MARK = '== run ';
const TAIL = 40;
const WORK_BRANCH = 'feat/wow-forever-addon';
const REFRESH_BRANCH = /^refresh\/\d{4}-\d{2}-\d{2}(-\d+)?$/;
/** The committed outputs the consensus and forever steps write. */
export const COMMITTED = ['data/overrides', 'data/spell-supersede.json'];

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

/** The branch claude's final message names: 'none' for `branch=none`, null when no line names a refresh branch. */
export function reportedBranch(text) {
  const name = [...text.matchAll(/^\s*branch=(\S+)/gm)].at(-1)?.[1];
  return name === 'none' || REFRESH_BRANCH.test(name ?? '') ? name : null;
}

/** The path of the worktree that has `branch` checked out, from `git worktree list --porcelain`; null when none. */
export function worktreeOf(porcelain, branch) {
  const block = porcelain.split(/\r?\n\r?\n/).find((b) => b.split(/\r?\n/).includes(`branch refs/heads/${branch}`));
  return block?.match(/^worktree (.+)$/m)?.[1] ?? null;
}

/** A fresh sibling worktree has no node_modules (the Lua specs need wasmoon): copy the checkout's. */
function copyModules(worktree, repo) {
  const from = join(repo, 'node_modules');
  const to = join(worktree, 'node_modules');
  if (existsSync(worktree) && existsSync(from) && !existsSync(to)) cpSync(from, to, { recursive: true });
}

/** The prompt file's text with this run's values filled in. */
export function fillPrompt(template, { repo, date, pages, cacheRoot }) {
  const branch = `refresh/${date}`;
  const list = pages.map((p) => {
    const { host, name } = slug(p.url);
    return `- ${p.url}\n  cached: ${join(cacheRoot, host, name).replaceAll('\\', '/')}\n  research: ${p.files.map((f) => basename(f)).join(', ')}`;
  }).join('\n');
  const worktree = join(dirname(repo), `${basename(repo)}-refresh-${date}`).replaceAll('\\', '/');
  const values = { repo: repo.replaceAll('\\', '/'), date, pages: list, branch, worktree };
  return template.replace(/\{\{(\w+)\}\}/g, (m, k) => values[k] ?? m);
}

/** The argument list claude gets: the filled prompt's path, edits allowed, git push refused. */
export function claudeArgs(promptPath, extra = []) {
  return [
    '-p', `Read ${promptPath.replaceAll('\\', '/')} and follow its instructions exactly.`,
    '--permission-mode', 'acceptEdits',
    '--allowedTools', 'Read,Edit,Write,Glob,Grep,Bash(npm test),Bash(git -C:*),Bash(git worktree:*),Bash(node --test:*)',
    '--disallowedTools', 'Bash(git push:*),Bash(git -C * push:*),WebFetch,WebSearch',
    ...extra,
  ];
}

/** One refresh run; every dependency is injectable. Returns { lines, code }. */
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
    claudeTimeout = 3600000,
    testTimeout = 900000,
    foreverTimeout = 8 * 3600000,
    prepareWorktree = copyModules,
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
  const npmTest = async (step, cwd) => {
    const r = await run('npm', ['test'], { cwd, timeout: testTimeout, shell: process.platform === 'win32' });
    log(step, `npm test exit=${r.code}`);
    if (r.code) failTail(r);
    return r.code === 0;
  };
  let code = 0;
  let planned = false;

  /** Merges a tested refresh branch into WORK_BRANCH here: 'waiting' (not now), 'merged', or 'failed' (left as is). */
  const merge = async ({ branch }) => {
    const head = (await git(['symbolic-ref', '--short', '-q', 'HEAD'])).stdout.trim();
    if (head !== WORK_BRANCH) { log('merge', `waits: this checkout is on ${head || 'a detached HEAD'}, not ${WORK_BRANCH}`); return 'waiting'; }
    const status = await git(['status', '--porcelain']);
    if (status.code || status.stdout.trim()) { log('merge', 'waits: this checkout has uncommitted changes'); failTail(status); return 'waiting'; }
    if (gameRunning()) { log('merge', 'waits: Wow.exe is running (the game loads this checkout)'); return 'waiting'; }
    const before = (await git(['rev-parse', 'HEAD'])).stdout.trim();
    let how = 'fast-forward';
    let m = await git(['merge', '--ff-only', branch]);
    if (m.code) { how = 'merge commit'; m = await git(['merge', '--no-edit', branch]); }
    if (m.code) {
      failTail(m);
      const abort = await git(['merge', '--abort']);
      log('merge', `failed: ${branch} conflicts with ${WORK_BRANCH}; merge --abort exit=${abort.code}; the branch stays`);
      return 'failed';
    }
    log('merge', `${branch} into ${WORK_BRANCH} (${how})`);
    planned = true;
    if ((await node('plan', 'plan.mjs')) && (await npmTest('merge', repo))) return 'merged';
    const back = await git(['reset', '--keep', before]);
    log('merge', `failed: tests fail after the merge; reset --keep ${before} exit=${back.code}; ${branch} stays`);
    if (back.code) failTail(back);
    await node('plan', 'plan.mjs');
    return 'failed';
  };

  const push = async () => {
    const r = await git(['push', 'origin', WORK_BRANCH]);
    log('push', `${WORK_BRANCH} exit=${r.code}`);
    if (r.code) { failTail(r); log('push', 'failed: the merge stays local; the next run pushes again'); code = 1; }
    await updateLedger(ctx, { pendingPush: r.code ? true : undefined });
    return r.code === 0;
  };

  /** Merges, pushes and cleans up one refresh; returns the merge outcome. */
  const land = async (entry) => {
    const outcome = await merge(entry);
    if (outcome === 'waiting') return outcome;
    if (outcome === 'failed') {
      code = 1;
      await updateLedger(ctx, (l) => ({ pendingMerge: undefined, pendingResearch: mergePages(l.pendingResearch ?? [], entry.pages) }));
      log('merge', `${entry.pages.length} page(s) back to pending for the next run`);
      return outcome;
    }
    await updateLedger(ctx, { pendingMerge: undefined });
    await push();
    const removed = await git(['worktree', 'remove', entry.worktree]);
    log('cleanup', `worktree remove ${entry.worktree} exit=${removed.code}`);
    if (removed.code) failTail(removed);
    const deleted = await git(['branch', '-d', entry.branch]);
    log('cleanup', `branch -d ${entry.branch} exit=${deleted.code}`);
    if (deleted.code) failTail(deleted);
    return outcome;
  };

  /** consensus.mjs (no claude), then the forever daily pipeline, then the runner commits their outputs on WORK_BRANCH and pushes. */
  const consensus = async () => {
    if (!existsSync(join(repo, 'data', 'quests'))) log('consensus', 'skipped: no data/quests (node tools/questie.mjs)');
    else if (!(await node('consensus', 'consensus.mjs'))) code = 1;
    const forever = await run(process.execPath, [join(repo, 'tools', 'forever.mjs'), '--daily', '--no-consensus'], { cwd: repo, timeout: foreverTimeout });
    log('forever', `exit=${forever.code}`);
    for (const l of tail(forever.code ? `${forever.stdout}\n${forever.stderr}` : forever.stdout, forever.code ? TAIL : 15)) lines.push(`  ${l}`);
    if (forever.code) code = 1;
    const status = await git(['status', '--porcelain', '--', ...COMMITTED]);
    if (status.code) { log('consensus', `failed: git status exit=${status.code}`); failTail(status); code = 1; return; }
    const changedPaths = COMMITTED.filter((p) => status.stdout.split(/\r?\n/).some((l) => l.slice(3).replace(/^"|"$/g, '').startsWith(p)));
    if (!changedPaths.length) { log('consensus', 'overrides unchanged'); return; }
    const head = (await git(['symbolic-ref', '--short', '-q', 'HEAD'])).stdout.trim();
    if (head !== WORK_BRANCH) { log('consensus', `waits: this checkout is on ${head || 'a detached HEAD'}, not ${WORK_BRANCH}; ${changedPaths.join(' and ')} stays uncommitted`); return; }
    const day = now().toISOString().slice(0, 10);
    const message = changedPaths.length === 1 && changedPaths[0] === 'data/overrides' ? `chore(consensus): quest overrides ${day}` : `chore(forever): ${changedPaths.map((p) => basename(p)).join(' and ')} ${day}`;
    const added = await git(['add', '--', ...changedPaths]);
    const committed = added.code ? added : await git(['commit', '-m', message, '--', ...changedPaths]);
    if (committed.code) { log('consensus', `failed: commit exit=${committed.code}`); failTail(committed); code = 1; return; }
    log('consensus', `committed ${changedPaths.join(' and ')} on ${WORK_BRANCH}`);
    await push();
  };

  /** data.mjs into a staging folder, swapped in for addon/Tauracle_Data, then npm test; a failure puts the last good build back. */
  const releaseData = async () => {
    if (!existsSync(join(repo, 'data', 'forever', 'store'))) { log('data', 'skipped: no data/forever/store'); return; }
    if (gameRunning()) { log('data', `skipped: Wow.exe is running; ${DATA_ADDON} waits for a run with the game closed`); return; }
    const stage = join(repo, 'data', 'forever', 'release');
    const live = join(repo, 'addon', DATA_ADDON);
    const prev = `${live}.prev`;
    rmSync(stage, { recursive: true, force: true });
    if (existsSync(live)) cpSync(live, join(stage, DATA_ADDON), { recursive: true });
    const r = await run(process.execPath, [join(repo, 'tools', 'data.mjs'), '--out', stage], { cwd: repo });
    log('data', `compile exit=${r.code}`);
    for (const l of tail(r.stderr, r.code ? TAIL : 12)) lines.push(`  ${l}`);
    if (r.code || !existsSync(join(stage, DATA_ADDON))) { log('data', `failed: the last good ${DATA_ADDON} stays`); code = 1; return; }
    rmSync(prev, { recursive: true, force: true });
    if (existsSync(live)) renameSync(live, prev);
    else mkdirSync(dirname(live), { recursive: true });
    renameSync(join(stage, DATA_ADDON), live);
    if (!(await node('aggregate', 'route.mjs', '--aggregate'))) code = 1;
    if (await npmTest('data', repo)) {
      rmSync(prev, { recursive: true, force: true });
      log('data', `released ${DATA_ADDON}`);
      return;
    }
    rmSync(live, { recursive: true, force: true });
    if (existsSync(prev)) renameSync(prev, live);
    log('data', `failed: tests fail on the new build; the last good ${DATA_ADDON} is back`);
    code = 1;
  };

  if (existsSync(pausePath)) {
    log('paused', `${pausePath} exists (${readFileSync(pausePath, 'utf8').trim() || 'no reason given'}); delete it to resume`);
    return { lines, code: 0 };
  }

  let check;
  try {
    check = checkDue(ctx);
  } catch (error) {
    log('check', `failed: ${error.message}`);
    return { lines, code: 1 };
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
      if (!installed) { log('build', 'failed: the installed versions are not recorded, so the next run tries again'); code = 1; }
    }
  }

  let changed = [];
  if (check.due.includes('research')) {
    const results = await research(ctx, { fetchOptions: fetchOptions() });
    for (const r of results) lines.push(`  url=${r.url} via=${r.via} changed=${r.changed ?? '-'}${r.error ? ` error=${r.error}` : ''}`);
    changed = results.filter((r) => r.changed).map((r) => ({ url: r.url, files: r.files }));
    log('research', `pages=${results.length} changed=${changed.length} errors=${results.filter((r) => r.error).length}`);
  }

  /** After claude exits 0: test the branch it names in its worktree, then land it. */
  const verifyAndLand = async (branch, pages) => {
    if (branch === 'none') { log('verify', 'nothing to merge: claude reported branch=none'); await setPending(ctx, []); return; }
    const worktree = branch && worktreeOf((await git(['worktree', 'list', '--porcelain'])).stdout, branch);
    if (!worktree) {
      log('verify', `failed: ${branch ? `no worktree has ${branch} checked out` : 'claude named no refresh/<date> branch'}; ${pages.length} page(s) stay pending for the next run`);
      code = 1;
      return;
    }
    prepareWorktree(worktree, repo);
    if (!(await npmTest('verify', worktree))) {
      log('verify', `failed: ${branch} stays unmerged; ${pages.length} page(s) stay pending for the next run`);
      code = 1;
      return;
    }
    const entry = { branch, worktree, pages };
    await updateLedger(ctx, { pendingResearch: [], pendingMerge: entry });
    if ((await land(entry)) === 'waiting') log('merge', `${branch} waits for the next run`);
  };

  const earlier = readLedger(ctx.ledgerPath);
  if (earlier.pendingPush) await push();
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
      log('claude', `start ${claude} pages=${pages.length}`);
      const r = await run(claude, claudeArgs(promptPath, claudeExtra), { cwd: repo, timeout: claudeTimeout, shell: /\.(cmd|bat)$/i.test(claude) });
      log('claude', `exit=${r.code}`);
      for (const l of tail(`${r.stdout}\n${r.stderr}`)) lines.push(`  ${l}`);
      if (r.code === 0) await verifyAndLand(reportedBranch(r.stdout), pages);
      else { log('claude', `failed: ${pages.length} page(s) stay pending for the next run`); code = 1; }
      if (r.code === 0 && !planned && !gameRunning()) await node('plan', 'plan.mjs');
    }
  } else {
    log('claude', 'not needed: no guide text changed');
  }

  await consensus();
  await releaseData();

  try {
    await record(ctx, { installed });
    log('record', `installed=${installed}`);
  } catch (error) {
    log('record', `failed: ${error.message}`);
    code = 1;
  }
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
      writeLog(logPath, [`${RUN_MARK}${new Date().toISOString()} pid=${process.pid}`, `${new Date().toISOString()} crashed: ${error.stack}`]);
      process.exitCode = 1;
    } finally {
      lock.release();
    }
  }
}
