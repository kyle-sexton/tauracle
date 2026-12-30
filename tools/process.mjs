import { execFile, spawnSync } from "node:child_process";
import { delimiter, dirname } from "node:path";

import { repoRoot } from "./config.mjs";

const MINUTE = 60000;
export const GRACE_MS = 15000;
export const NO_PROMPTS = {
  GIT_TERMINAL_PROMPT: "0",
  GCM_INTERACTIVE: "never",
  GH_PROMPT_DISABLED: "1",
};

function startedBy(pid) {
  const { stdout } = spawnSync("ps", ["-A", "-o", "pid=,ppid="], {
    encoding: "utf8",
    timeout: MINUTE,
  });
  const rows = (stdout ?? "")
    .trim()
    .split("\n")
    .map((line) => line.trim().split(/\s+/).map(Number));
  const found = [pid];
  for (const parent of found)
    found.push(...rows.filter(([, ppid]) => ppid === parent).map(([id]) => id));
  return found.slice(1);
}

function signal(pid, name) {
  try {
    process.kill(pid, name);
  } catch (error) {
    if (error.code !== "ESRCH") throw error;
  }
}

function forceTree(child, tracked = []) {
  if (process.platform === "win32")
    spawnSync("taskkill", ["/PID", String(child.pid), "/T", "/F"], {
      windowsHide: true,
      timeout: MINUTE,
    });
  else {
    const pids = new Set([...tracked, ...startedBy(child.pid), child.pid]);
    for (const pid of pids) signal(pid, "SIGKILL");
  }
  child.stdout?.destroy();
  child.stderr?.destroy();
}

function endTree(child, grace = GRACE_MS) {
  if (process.platform === "win32") {
    const gentle = spawnSync("taskkill", ["/PID", String(child.pid), "/T"], {
      windowsHide: true,
      timeout: MINUTE,
    });
    if (gentle.status !== 0 || grace <= 0) {
      forceTree(child);
      return null;
    }
    return setTimeout(() => forceTree(child), grace);
  }
  const tracked = [...startedBy(child.pid), child.pid];
  if (grace <= 0) {
    forceTree(child, tracked);
    return null;
  }
  for (const pid of tracked) signal(pid, "SIGTERM");
  return setTimeout(() => forceTree(child, tracked), grace);
}

function resolveExitCode(late, error) {
  if (late) return 1;
  if (!error) return 0;
  return typeof error.code === "number" ? error.code : 1;
}

function resolveStderr(late, stderr, error) {
  const said = String(stderr ?? "");
  if (late) return `${said}\n${late}`.trim();
  return said || (error?.message ?? "");
}

function formatLimit(timeout) {
  return timeout < MINUTE ? `${timeout / 1000} s` : `${Math.round(timeout / MINUTE)} min`;
}

function buildProcessResult(late, error, stdout, stderr) {
  return {
    code: resolveExitCode(late, error),
    stdout: String(stdout ?? ""),
    stderr: resolveStderr(late, stderr, error),
    started: typeof error?.code !== "string" || error.code.startsWith("ERR_CHILD_PROCESS_STDIO"),
  };
}

export function runProcess(
  file,
  args,
  {
    cwd = repoRoot,
    timeout = 30 * MINUTE,
    grace = GRACE_MS,
    shell = false,
    env = process.env,
  } = {},
) {
  const inherited = Object.keys(env).find((k) => k.toUpperCase() === "PATH");
  const PATH = `${dirname(process.execPath)}${delimiter}${env[inherited] ?? ""}`;
  return new Promise((resolve) => {
    let late = "";
    let killTimer = null;
    const child = execFile(
      file,
      args,
      {
        cwd,
        shell,
        env: { ...env, ...NO_PROMPTS, PATH },
        maxBuffer: 1 << 28,
        windowsHide: true,
      },
      (error, stdout, stderr) => {
        clearTimeout(timer);
        clearTimeout(killTimer);
        resolve(buildProcessResult(late, error, stdout, stderr));
      },
    );
    const timer = setTimeout(() => {
      late = `stopped after its time limit of ${formatLimit(timeout)}`;
      if (child.pid) killTimer = endTree(child, grace);
    }, timeout);
    child.stdin?.on("error", () => {});
    child.stdin?.end();
  });
}
