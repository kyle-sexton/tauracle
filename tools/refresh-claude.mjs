import { basename, join } from 'node:path';
import { RESEARCH_COMMANDS } from './refresh-guard.mjs';
import { slug } from './web.mjs';

const slashes = (path) => path.replaceAll('\\', '/');

/** --restricted keeps this account's settings, hooks and plugins, and with them their allow rules, out of a session. */
const session = (promptPath, tools, allow, deny, extra) => [
  '-p',
  `Read ${slashes(promptPath)} and follow its instructions exactly.`,
  '--permission-mode',
  'dontAsk',
  '--permission-prompts',
  'none',
  '--restricted',
  '--strict-mcp-config',
  '--output-format',
  'stream-json',
  '--verbose',
  '--tools',
  tools,
  ...(allow.length ? ['--allowedTools', ...allow] : []),
  '--disallowedTools',
  'PowerShell',
  'WebFetch',
  'WebSearch',
  'mcp__*',
  'Read(tauracle.config.json)',
  ...deny,
  ...extra,
];

/** The arguments of the research session, which reads saved web pages other people wrote. Nothing in a page may become
 *  code that runs or leave the machine: it edits JSON in data/live/research alone, and the hook refuses every Bash command
 *  but the guard's. */
export function claudeArgs(promptPath, extra = []) {
  const hook = {
    type: 'command',
    command: process.execPath,
    args: [join(import.meta.dirname, 'refresh-guard.mjs')],
    timeout: 60,
    onFailure: 'block',
  };
  return session(
    promptPath,
    'Read,Edit,Write,Glob,Grep,Bash',
    ['Edit(/data/live/research/*.json)', ...RESEARCH_COMMANDS.map((c) => `Bash(${c})`)],
    ['Read(/.work/**)'],
    [
      '--settings',
      JSON.stringify({ hooks: { PreToolUse: [{ matcher: 'Bash', hooks: [hook] }] } }),
      ...extra,
    ],
  );
}

/** The folders a repair may change: not the root, whose files configure npm, git, the hooks and the workflows. */
const REPAIRABLE = ['addon/', 'data/', 'tests/', 'tools/'];

/** What no repair may change in them: the runner with its arguments and prompts, what starts its programs and fetches its
 *  pages, the lock it runs under, the addon scan, the Lua limits and the spec harness with the list of acting game calls,
 *  and the research, whose page text a repair never sees. */
export const PROTECTED = [
  'tools/refresh*',
  'tests/refresh*',
  'tools/schedule-refresh.ps1',
  'tools/process.mjs',
  'tools/web.mjs',
  'tools/forever/lib/runlock.mjs',
  'tools/acting-apis.json',
  'tools/addon-scan.mjs',
  'tools/lua51-limits.mjs',
  'tools/lua-spec.mjs',
  'tools/lua.mjs',
  'data/research/*',
];

/** The `files` (repo-relative, forward slashes) a repair may not change. */
export const protectedFiles = (files) =>
  files.filter(
    (f) =>
      !REPAIRABLE.some((d) => f.startsWith(d)) ||
      PROTECTED.some((p) => (p.endsWith('*') ? f.startsWith(p.slice(0, -1)) : f === p)) ||
      /(^|\/)(CLAUDE|AGENTS)\.md$/.test(f),
  );

const GUIDE_FACTS = new Set([
  'asOf',
  'class',
  'spec',
  'id',
  'url',
  'talent',
  'tree',
  'stat',
  'type',
  'armor',
  'name',
  'key',
  'role',
  'body',
  'source',
]);
const FACT_LENGTH = 60;

/** A research file's JSON text with only the facts the build reads. Titles, notes and quotes, which strangers wrote, are
 *  empty, and so is a fact longer than any real one (a url and a macro body aside). */
export function withoutPageText(json) {
  const bare = (value, key) => {
    if (Array.isArray(value)) return value.map((v) => bare(v, key));
    if (value && typeof value === 'object')
      return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, bare(v, k)]));
    if (typeof value !== 'string') return value;
    return GUIDE_FACTS.has(key) && (value.length <= FACT_LENGTH || key === 'url' || key === 'body')
      ? value
      : '';
  };
  return `${JSON.stringify(bare(JSON.parse(json)), null, 2)}\n`;
}

const LOCAL_GIT = [
  'status',
  'diff',
  'log',
  'show',
  'blame',
  'add',
  'commit',
  'restore',
  'mv',
  'rm',
];

/** The arguments of the repair session, which fixes the repository in a worktree of its own: the REPAIRABLE folders but
 *  PROTECTED, node, npm test and local git. Code it runs could get past these rules, so it is given no page text
 *  (withoutPageText), no login and no key (claudeEnv), and the runner refuses a branch that touches PROTECTED, commits
 *  the change itself with the hooks on, and has another session review it. */
export const repairArgs = (promptPath, extra = []) =>
  session(
    promptPath,
    'Read,Edit,Write,Glob,Grep,Bash',
    [
      ...[...REPAIRABLE, '.work/'].map((d) => `Edit(/${d}**)`),
      'Bash(node *)',
      'Bash(npm test *)',
      ...LOCAL_GIT.map((c) => `Bash(git ${c} *)`),
    ],
    [
      'Bash(git push *)',
      'Bash(gh *)',
      'Bash(git commit *--no-verify*)',
      'Bash(git commit -n *)',
      'Bash(git commit * -n *)',
      'Bash(git commit * -n)',
      ...PROTECTED.map((p) => `Edit(/${p})`),
    ],
    extra,
  );

/** The arguments of the review session, which says from a repair's diff whether it loosened a check or does more than repair: it only reads. */
export const reviewArgs = (promptPath, extra = []) =>
  session(promptPath, 'Read,Glob,Grep', [], ['Bash', 'Edit', 'Write'], extra);

const SECRET = /TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_?KEY|PRIVATE_KEY/i;
const CLAUDE_LOGIN = /^(ANTHROPIC|CLAUDE)_/;
/** npm test takes about 12 minutes on the built checkout; a command at its time limit is stopped, never left running behind. */
const SHELL_LIMIT_MS = String(25 * 60000);

/** The environment of a claude session: this process's without its secrets (claude keeps its own login, its commands do
 *  not get it), with git and gh unable to log in to GitHub: no credential helper, and a token that is none. */
export function claudeEnv(env = process.env) {
  const kept = Object.entries(env).filter(
    ([k]) => k !== 'TAURACLE_RUN_LOCK' && (!SECRET.test(k) || CLAUDE_LOGIN.test(k)),
  );
  return {
    ...Object.fromEntries(kept),
    CLAUDE_CODE_SUBPROCESS_ENV_SCRUB: '1',
    CLAUDE_CODE_DISABLE_BACKGROUND_TASKS: '1',
    BASH_DEFAULT_TIMEOUT_MS: SHELL_LIMIT_MS,
    BASH_MAX_TIMEOUT_MS: SHELL_LIMIT_MS,
    GH_TOKEN: 'none',
    GIT_CONFIG_COUNT: '2',
    GIT_CONFIG_KEY_0: 'credential.helper',
    GIT_CONFIG_VALUE_0: '',
    GIT_CONFIG_KEY_1: 'credential.https://github.com.helper',
    GIT_CONFIG_VALUE_1: '',
  };
}

/** What a session said, from --output-format stream-json: its text in order, and the error a failed one ended on. A line
 *  that is no JSON (a warning, a startup error) is kept, so a session killed at its time limit still shows what it did. */
export function claudeText(stdout) {
  const out = [];
  for (const line of stdout.split(/\r?\n/).filter(Boolean)) {
    let event;
    try {
      event = JSON.parse(line);
    } catch {
      out.push(line);
      continue;
    }
    if (event?.type === 'assistant')
      out.push(
        ...(event.message?.content ?? []).filter((c) => c.type === 'text').map((c) => c.text),
      );
    else if (event?.type === 'result' && event.is_error)
      out.push(`error: ${event.result ?? event.errors?.join('; ') ?? event.subtype}`);
  }
  return out.join('\n');
}

const values = (text, pattern) => [...new Set([...text.matchAll(pattern)].map((m) => m[1]))];

/** { files, unread } of the research session's report lines: the files it compared with their pages (changed= or
 *  unchanged=) and the pages it could not read (unread=). */
export const researchReport = (text) => ({
  files: values(text, /(?:^|[\s`*-])(?:un)?changed=`?(?:[^\s`]*\/)?([\w.-]+\.json)/gm),
  unread: values(text, /(?:^|[\s`*-])unread=`?(https?:[^\s`]+)/gm),
});

/** The review's verdict: { sound, why }; anything but one clear `verdict=sound` is not sound. */
export function reviewVerdict(text) {
  const lines = [...text.matchAll(/^\W*verdict=(\w+)[ \t]*(.*)$/gm)].map((m) => ({
    verdict: m[1],
    why: m[2].trim(),
  }));
  const against = lines.find((l) => l.verdict !== 'sound');
  if (!lines.length) return { sound: false, why: 'the review gave no verdict' };
  return against
    ? { sound: false, why: against.why || `verdict=${against.verdict}` }
    : { sound: true, why: lines.at(-1).why };
}

/** The prompt file's text with the given values filled in; an unknown {{placeholder}} stays. */
export const fill = (template, given) =>
  template.replace(/\{\{(\w+)\}\}/g, (m, k) => given[k] ?? m);

/** The research prompt with this run's values filled in; `failures` is what the runner found wrong in earlier edits. */
export function fillPrompt(
  template,
  { repo, date, minutes, pages, cacheRoot, failures = 'none: this is the first start.' },
) {
  const list = pages
    .map((p) => {
      const { host, name } = slug(p.url);
      return `- ${p.url}\n  cached: ${slashes(join(cacheRoot, host, name))}\n  research: ${p.files.map((f) => basename(f)).join(', ')}`;
    })
    .join('\n');
  return fill(template, { repo: slashes(repo), date, minutes, pages: list, failures });
}
