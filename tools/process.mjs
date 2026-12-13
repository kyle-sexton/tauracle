import { execFile, spawnSync } from 'node:child_process';
import { delimiter, dirname } from 'node:path';
import { repoRoot } from './config.mjs';

const MINUTE = 60000;
const QUIET = { GIT_TERMINAL_PROMPT: '0', GCM_INTERACTIVE: 'never', GH_PROMPT_DISABLED: '1' };

/** Ends a process and all it started: killing the process alone leaves the others running and holding its output open. */
function endTree(child) {
  if (process.platform === 'win32') spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { windowsHide: true, timeout: MINUTE });
  else child.kill('SIGKILL');
  child.stdout.destroy();
  child.stderr.destroy();
}

/** { code, stdout, stderr, started } of a child process that gets an ended input and no login prompt; never throws. At `timeout` (ms) it ends with all it started, and
 *  what it printed so far comes back with a code other than 0. `started` is false when the program could not run. */
export function runProcess(file, args, { cwd = repoRoot, timeout = 30 * MINUTE, shell = false, env = process.env } = {}) {
  const inherited = Object.keys(env).find((k) => k.toUpperCase() === 'PATH');
  const PATH = `${dirname(process.execPath)}${delimiter}${env[inherited] ?? ''}`;
  return new Promise((resolve) => {
    let late = '';
    const child = execFile(file, args, { cwd, shell, env: { ...env, ...QUIET, PATH }, maxBuffer: 1 << 28, windowsHide: true }, (error, stdout, stderr) => {
      clearTimeout(timer);
      const said = String(stderr ?? '');
      resolve({
        code: late ? 1 : error ? (typeof error.code === 'number' ? error.code : 1) : 0,
        stdout: String(stdout ?? ''),
        stderr: late ? `${said}\n${late}`.trim() : said || (error?.message ?? ''),
        started: typeof error?.code !== 'string' || error.code.startsWith('ERR_CHILD_PROCESS_STDIO'),
      });
    });
    const timer = setTimeout(() => {
      late = `stopped after its time limit of ${timeout < MINUTE ? `${timeout / 1000} s` : `${Math.round(timeout / MINUTE)} min`}`;
      if (child.pid) endTree(child);
    }, timeout);
    child.stdin?.on('error', () => {});
    child.stdin?.end();
  });
}
