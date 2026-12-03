// The one command the Windows scheduled task tauracle-refresh runs (tools/schedule-refresh.ps1 registers it): plain
// Node, no Claude session. Usage: node tools/refresh-run.mjs
// Steps, one log line each in data/refresh-run.log (git-ignored, the last 30 runs):
//   1. check (refresh.mjs checkDue).
//   2. sources or route due: vendor.mjs, route.mjs, plan.mjs; skipped while Wow.exe runs (they rewrite addon files).
//   3. research due: refreshResearch re-reads the due pages through web.mjs.
//   4. a page's guide text really changed (or an earlier change is still pending): headless `claude -p` once, with
//      tools/refresh-research-prompt.md; it updates data/live/research and commits to a refresh/<date> branch in a
//      separate worktree, never pushing. The pages stay pending until claude exits 0. No claude on PATH: logged, skipped.
//   5. plan.mjs again after claude (game closed), then record: the installed versions only when step 2 ran clean.
// A second run refuses to start while the first holds data/refresh-run.lock (its pid still alive). While
// data/refresh.pause exists (a phase is editing vendor.mjs or route.mjs) a run logs that and does nothing.
import { execFile } from 'node:child_process';
import { appendFileSync, closeSync, existsSync, openSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, delimiter, dirname, join } from 'node:path';
import { isGameRunning, repoRoot } from './config.mjs';
import { checkDue, liveContext, localConfig, readLedger, record, refreshResearch } from './refresh.mjs';
import { liveOptions, slug, withLock } from './web.mjs';

const KEEP_RUNS = 30;
const RUN_MARK = '== run ';
const TAIL = 40;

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

async function setPending(ctx, pages) {
  await withLock(ctx.ledgerPath, async () => {
    const ledger = readLedger(ctx.ledgerPath);
    writeFileSync(ctx.ledgerPath, `${JSON.stringify({ ...ledger, pendingResearch: pages }, null, 2)}\n`);
  });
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
  } = deps;
  const now = ctx.now;
  const lines = [`${RUN_MARK}${now().toISOString()} pid=${process.pid}`];
  const log = (step, detail) => lines.push(`${now().toISOString()} ${step} ${detail}`);
  const node = async (step, script) => {
    const r = await run(process.execPath, [join(repo, 'tools', script)], { cwd: repo });
    log(step, `exit=${r.code}`);
    for (const l of tail(r.code ? `${r.stdout}\n${r.stderr}` : r.stdout, r.code ? TAIL : 5)) lines.push(`  ${l}`);
    return r.code === 0;
  };
  let code = 0;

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

  const pending = readLedger(ctx.ledgerPath).pendingResearch ?? [];
  let changed = [];
  if (check.due.includes('research')) {
    const results = await research(ctx, { fetchOptions: fetchOptions() });
    for (const r of results) lines.push(`  url=${r.url} via=${r.via} changed=${r.changed ?? '-'}${r.error ? ` error=${r.error}` : ''}`);
    changed = results.filter((r) => r.changed).map((r) => ({ url: r.url, files: r.files }));
    log('research', `pages=${results.length} changed=${changed.length} errors=${results.filter((r) => r.error).length}`);
  }
  const pages = mergePages(pending, changed);
  if (pages.length) {
    await setPending(ctx, pages);
    const claude = await findClaudePath();
    if (!claude) {
      log('claude', `skipped: no claude executable (where.exe claude found none); ${pages.length} page(s) stay pending`);
    } else {
      const date = now().toISOString().slice(0, 10);
      writeFileSync(promptPath, fillPrompt(promptTemplate(), { repo, date, pages, cacheRoot: ctx.cacheRoot }));
      log('claude', `start ${claude} pages=${pages.length}`);
      const r = await run(claude, claudeArgs(promptPath, claudeExtra), { cwd: repo, timeout: claudeTimeout, shell: /\.(cmd|bat)$/i.test(claude) });
      log('claude', `exit=${r.code}`);
      for (const l of tail(`${r.stdout}\n${r.stderr}`)) lines.push(`  ${l}`);
      if (r.code === 0) await setPending(ctx, []);
      else { log('claude', `failed: ${pages.length} page(s) stay pending for the next run`); code = 1; }
      if (r.code === 0 && !gameRunning()) await node('plan', 'plan.mjs');
    }
  } else {
    log('claude', 'not needed: no guide text changed');
  }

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
  const lockPath = join(repoRoot, 'data', 'refresh-run.lock');
  if (!takeRunLock(lockPath)) {
    writeLog(logPath, [`${RUN_MARK}${new Date().toISOString()} pid=${process.pid}`, `${new Date().toISOString()} lock refused: a previous run (pid ${readFileSync(lockPath, 'utf8')}) is still going`]);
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
      rmSync(lockPath, { force: true });
    }
  }
}
