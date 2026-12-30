import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

import { repoRoot } from "../../config.mjs";
import { printLine } from "../../print.mjs";

export const LOCK_ENV = "TAURACLE_RUN_LOCK";
const LOCK_PATH = join(repoRoot, "data", "forever", "state", "run.lock");
export const RUNNER = /tools[\\/](?:forever[\\/]|forever\.mjs\b|consensus\.mjs\b)/i;

export function pidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    return error.code === "EPERM";
  }
}

function listNodeProcesses() {
  if (process.platform === "win32") {
    const ps =
      "Get-CimInstance Win32_Process -Filter \"Name='node.exe'\" | ForEach-Object { '{0}|{1}|{2}' -f $_.ProcessId, $(if ($_.CreationDate) { $_.CreationDate.ToUniversalTime().ToString('o') } else { '' }), $_.CommandLine }";
    const out = execFileSync("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", ps], {
      encoding: "utf8",
      timeout: 60000,
      windowsHide: true,
    });
    return out
      .split(/\r?\n/)
      .filter(Boolean)
      .map((line) => {
        const [pid, since, ...cmd] = line.split("|");
        return { pid: Number(pid), since: since || null, cmd: cmd.join("|") };
      });
  }
  const out = execFileSync("ps", ["-eo", "pid=,args="], { encoding: "utf8", timeout: 60000 });
  return out
    .split("\n")
    .map((l) => /^\s*(\d+)\s+(.*)$/.exec(l))
    .filter(Boolean)
    .filter((m) => /\bnode\b/.test(m[2]))
    .map((m) => ({ pid: Number(m[1]), since: null, cmd: m[2] }));
}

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

export const scanRunners = ({ pid = process.pid, list = listNodeProcesses } = {}) =>
  list().filter((p) => p.pid !== pid && RUNNER.test(p.cmd ?? ""));

const readHolder = (path) => {
  try {
    const text = readFileSync(path, "utf8").trim();
    if (/^\d+$/.test(text)) return { pid: Number(text), startedAt: null };
    return JSON.parse(text);
  } catch {
    return null;
  }
};

function clearStaleLock(path, pid, alive) {
  if (!existsSync(path)) return null;
  const holder = readHolder(path);
  if (holder?.pid && holder.pid !== pid && alive(holder.pid, holder)) {
    return {
      ok: false,
      holder: { pid: holder.pid, since: holder.startedAt ?? null, cmd: holder.argv?.join(" ") },
    };
  }
  rmSync(path, { force: true });
  return null;
}

function findActiveRunner(scan, log) {
  try {
    const runners = scan();
    if (!runners.length) return null;
    return {
      ok: false,
      holder: { pid: runners[0].pid, since: runners[0].since, cmd: runners[0].cmd },
    };
  } catch (error) {
    log(`lock scan failed reason="${error.message}"; taking the lock without it`);
    return null;
  }
}

function tryAcquireOnce({ path, pid, now, alive, scan, env, argv, log }) {
  const blocked = clearStaleLock(path, pid, alive) ?? findActiveRunner(scan, log);
  if (blocked) return blocked;
  try {
    const text = `${JSON.stringify({ pid, startedAt: now().toISOString(), argv })}\n`;
    writeFileSync(path, text, { flag: "wx" });
  } catch (error) {
    if (error.code === "EEXIST") return null;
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
    const holder = readHolder(path);
    if (holder?.pid === inheritedFrom && pidAlive(inheritedFrom))
      return { ok: true, inherited: true, holder, release: () => {} };
  }
  mkdirSync(dirname(path), { recursive: true });
  for (let i = 0; i < 2; i += 1) {
    const result = tryAcquireOnce({ path, pid, now, alive, scan, env, argv, log });
    if (result) return result;
  }
  const holder = readHolder(path);
  return { ok: false, holder: { pid: holder?.pid ?? null, since: holder?.startedAt ?? null } };
}

export const blockedLine = (holder) =>
  `skipped: another run holds the lock (pid ${holder.pid ?? "unknown"}, since ${holder.since ?? "unknown"})`;

export async function withRunLock(body, { log = printLine, ...opts } = {}) {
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
