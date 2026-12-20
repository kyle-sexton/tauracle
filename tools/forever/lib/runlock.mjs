// The one run lock every long Forever runner shares (refresh-run.mjs, forever.mjs --run/--daily, consensus.mjs --all,
// forever/pages.mjs, forever/lists.mjs, forever/tooltips.mjs), so a daily refresh never runs over a manual or
// scheduled scrape. The lock file (default data/forever/state/run.lock) holds { pid, startedAt, argv }; it is stale,
// and taken over, once that pid is gone or is another process (holderAlive).
//
// A runner that takes the lock exports TAURACLE_RUN_LOCK=<its pid>, so the runners it starts (forever.mjs --daily's
// steps, refresh-run's pipeline step) inherit it instead of refusing. A runner that takes the lock fresh also scans
// the machine for node processes whose command line runs tools/forever/, tools/forever.mjs or tools/consensus.mjs
// (RUNNER): scrapes started before this lock existed do not take it, so such a process holds the lock as well. A scan
// that fails is logged and the lock is taken.
//
// A blocked runner logs `skipped: another run holds the lock (pid N, since T)` and exits 0 (blockedLine).
import { execFileSync } from 'node:child_process';
import {
  closeSync,
  existsSync,
  mkdirSync,
  openSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { dirname, join } from 'node:path';
import { repoRoot } from '../../config.mjs';

export const LOCK_ENV = 'TAURACLE_RUN_LOCK';
export const LOCK_PATH = join(repoRoot, 'data', 'forever', 'state', 'run.lock');
/** A command line that runs one of the long Forever runners. */
export const RUNNER = /tools[\\/](?:forever[\\/]|forever\.mjs\b|consensus\.mjs\b)/i;

export function pidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error.code === 'EPERM';
  }
}

/** Every node process: [{ pid, since (ISO or null), cmd }]. */
export function listNodeProcesses() {
  if (process.platform === 'win32') {
    const ps =
      "Get-CimInstance Win32_Process -Filter \"Name='node.exe'\" | ForEach-Object { '{0}|{1}|{2}' -f $_.ProcessId, $(if ($_.CreationDate) { $_.CreationDate.ToUniversalTime().ToString('o') } else { '' }), $_.CommandLine }";
    const out = execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], {
      encoding: 'utf8',
      timeout: 60000,
      windowsHide: true,
    });
    return out
      .split(/\r?\n/)
      .filter(Boolean)
      .map((line) => {
        const [pid, since, ...cmd] = line.split('|');
        return { pid: Number(pid), since: since || null, cmd: cmd.join('|') };
      });
  }
  const out = execFileSync('ps', ['-eo', 'pid=,args='], { encoding: 'utf8', timeout: 60000 });
  return out
    .split('\n')
    .map((l) => /^\s*(\d+)\s+(.*)$/.exec(l))
    .filter(Boolean)
    .filter((m) => /\bnode\b/.test(m[2]))
    .map((m) => ({ pid: Number(m[1]), since: null, cmd: m[2] }));
}

/** True while the process that wrote the lock lives: its pid runs, as a node process no younger than the lock. Windows
 *  reuses a dead process's number, so after a crash the pid alone can be some other program. */
export function holderAlive(pid, holder, list = listNodeProcesses) {
  if (!pidAlive(pid)) return false;
  let found;
  try {
    found = list().find((p) => p.pid === pid);
  } catch {
    return true;
  }
  if (!found) return false;
  return !(
    found.since &&
    holder?.startedAt &&
    Date.parse(found.since) > Date.parse(holder.startedAt) + 5000
  );
}

/** The running runner processes other than `pid`, from list(). */
export const scanRunners = ({ pid = process.pid, list = listNodeProcesses } = {}) =>
  list().filter((p) => p.pid !== pid && RUNNER.test(p.cmd ?? ''));

const readHolder = (path) => {
  try {
    const text = readFileSync(path, 'utf8').trim();
    if (/^\d+$/.test(text)) return { pid: Number(text), startedAt: null };
    return JSON.parse(text);
  } catch {
    return null;
  }
};

/**
 * Takes the run lock -> { ok: true, inherited, release() } or { ok: false, holder: { pid, since, cmd? } }. deps:
 * path, pid, now, alive(pid, holder), scan() -> runner processes, env (TAURACLE_RUN_LOCK is set on success), argv, log.
 */
export function takeSharedLock(options = {}) {
  const {
    path = LOCK_PATH,
    pid = process.pid,
    now = () => new Date(),
    alive = holderAlive,
    scan = () => scanRunners({ pid }),
    env = process.env,
    argv = process.argv.slice(1),
    log = () => {},
  } = options;
  const inheritedFrom = Number(env[LOCK_ENV]);
  if (inheritedFrom) {
    const holder = existsSync(path) ? readHolder(path) : null;
    if (holder?.pid === inheritedFrom && pidAlive(inheritedFrom))
      return { ok: true, inherited: true, holder, release: () => {} };
  }
  mkdirSync(dirname(path), { recursive: true });
  for (let i = 0; i < 2; i += 1) {
    if (existsSync(path)) {
      const holder = readHolder(path);
      if (holder?.pid && holder.pid !== pid && alive(holder.pid, holder))
        return {
          ok: false,
          holder: { pid: holder.pid, since: holder.startedAt ?? null, cmd: holder.argv?.join(' ') },
        };
      rmSync(path, { force: true });
    }
    let runners;
    try {
      runners = scan();
    } catch (error) {
      log(`lock scan failed reason="${error.message}"; taking the lock without it`);
      runners = [];
    }
    if (runners.length)
      return {
        ok: false,
        holder: { pid: runners[0].pid, since: runners[0].since, cmd: runners[0].cmd },
      };
    try {
      const fd = openSync(path, 'wx');
      writeFileSync(fd, `${JSON.stringify({ pid, startedAt: now().toISOString(), argv })}\n`);
      closeSync(fd);
    } catch (error) {
      if (error.code === 'EEXIST') continue;
      throw error;
    }
    env[LOCK_ENV] = String(pid);
    return {
      ok: true,
      inherited: false,
      release: () => {
        if (readHolder(path)?.pid === pid) rmSync(path, { force: true });
        if (env[LOCK_ENV] === String(pid)) delete env[LOCK_ENV];
      },
    };
  }
  const holder = readHolder(path);
  return { ok: false, holder: { pid: holder?.pid ?? null, since: holder?.startedAt ?? null } };
}

/** The line a blocked runner logs. */
export const blockedLine = (holder) =>
  `skipped: another run holds the lock (pid ${holder.pid ?? 'unknown'}, since ${holder.since ?? 'unknown'})`;

/**
 * Runs body() under the lock, or logs blockedLine and resolves 0 without running it. Resolves body's result.
 */
export async function withRunLock(body, { log = console.log, ...opts } = {}) {
  const lock = takeSharedLock({ log, ...opts });
  if (!lock.ok) {
    log(blockedLine(lock.holder));
    return 0;
  }
  try {
    return await body();
  } finally {
    lock.release();
  }
}
