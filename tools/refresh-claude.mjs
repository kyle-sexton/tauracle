import { basename, join } from "node:path";

import { NO_PROMPTS } from "./process.mjs";
import { RESEARCH_COMMANDS } from "./refresh-guard.mjs";
import { slug } from "./web.mjs";

const slashes = (path) => path.replaceAll("\\", "/");

const hasEffort = (extra) => extra.some((a) => a === "--effort" || a.startsWith("--effort="));

const session = ({ promptPath, tools, allow = [], deny = [], extra = [], effort }) => [
  "-p",
  `Read ${slashes(promptPath)} and follow its instructions exactly.`,
  "--permission-mode",
  "dontAsk",
  "--permission-prompts",
  "none",
  "--restricted",
  "--strict-mcp-config",
  "--output-format",
  "stream-json",
  "--verbose",
  ...(effort && !hasEffort(extra) ? ["--effort", effort] : []),
  "--tools",
  tools,
  ...(allow.length ? ["--allowedTools", ...allow] : []),
  "--disallowedTools",
  "PowerShell",
  "WebFetch",
  "WebSearch",
  "mcp__*",
  "Read(tauracle.config.json)",
  ...deny,
  ...extra,
];

export function claudeArgs(promptPath, extra = [], { startedAt, deadlineAt } = {}) {
  const hook = {
    type: "command",
    command: process.execPath,
    args: [
      join(import.meta.dirname, "refresh-guard.mjs"),
      ...(startedAt && deadlineAt ? [startedAt, deadlineAt] : []),
    ],
    timeout: 60,
    onFailure: "block",
  };
  return session({
    promptPath,
    tools: "Read,Edit,Write,Glob,Grep,Bash",
    allow: ["Edit(/data/live/research/*.json)", ...RESEARCH_COMMANDS.map((c) => `Bash(${c})`)],
    deny: ["Read(/.work/**)"],
    extra: [
      "--settings",
      JSON.stringify({
        hooks: { PreToolUse: [{ matcher: "Bash", hooks: [hook] }] },
      }),
      ...extra,
    ],
    effort: "medium",
  });
}

const REPAIRABLE = ["addon/", "data/", "tests/", "tools/"];

const PROTECTED = [
  "tools/commit-tree.mjs",
  "tools/config.mjs",
  "tools/guide-text.mjs",
  "tools/refresh*",
  "tests/refresh*",
  "tools/schedule-refresh.ps1",
  "tools/process.mjs",
  "tools/web.mjs",
  "tools/print.mjs",
  "tools/order.mjs",
  "tools/forever/lib/runlock.mjs",
  "tools/acting-apis.json",
  "tools/addon-scan.mjs",
  "tools/lua51-limits.mjs",
  "tools/lua-spec.mjs",
  "tools/lua.mjs",
  "data/research/*",
];

export const protectedFiles = (files) =>
  files.filter(
    (f) =>
      !REPAIRABLE.some((d) => f.startsWith(d)) ||
      PROTECTED.some((p) => (p.endsWith("*") ? f.startsWith(p.slice(0, -1)) : f === p)) ||
      /(^|\/)(CLAUDE|AGENTS)\.md$/.test(f),
  );

const GUIDE_FACTS = new Set([
  "asOf",
  "class",
  "spec",
  "id",
  "url",
  "talent",
  "tree",
  "stat",
  "type",
  "armor",
  "name",
  "key",
  "role",
  "body",
  "source",
]);
const FACT_LENGTH = 60;

export function withoutPageText(json) {
  const bare = (value, key) => {
    if (Array.isArray(value)) return value.map((v) => bare(v, key));
    if (value && typeof value === "object")
      return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, bare(v, k)]));
    if (typeof value !== "string") return value;
    return GUIDE_FACTS.has(key) && (value.length <= FACT_LENGTH || key === "url" || key === "body")
      ? value
      : "";
  };
  return `${JSON.stringify(bare(JSON.parse(json)), null, 2)}\n`;
}

const LOCAL_GIT = [
  "status",
  "diff",
  "log",
  "show",
  "blame",
  "add",
  "commit",
  "restore",
  "mv",
  "rm",
];

export const repairArgs = (promptPath, extra = []) =>
  session({
    promptPath,
    tools: "Read,Edit,Write,Glob,Grep,Bash",
    allow: [
      ...[...REPAIRABLE, ".work/"].map((d) => `Edit(/${d}**)`),
      "Bash(node *)",
      "Bash(npm test *)",
      ...LOCAL_GIT.map((c) => `Bash(git ${c} *)`),
    ],
    deny: [
      "Bash(git push *)",
      "Bash(gh *)",
      "Bash(git commit *--no-verify*)",
      "Bash(git commit -n *)",
      "Bash(git commit * -n *)",
      "Bash(git commit * -n)",
      ...PROTECTED.map((p) => `Edit(/${p})`),
    ],
    extra,
    effort: "high",
  });

export const reviewArgs = (promptPath, extra = []) =>
  session({
    promptPath,
    tools: "Read,Glob,Grep",
    deny: ["Bash", "Edit", "Write"],
    extra,
    effort: "high",
  });

const SECRET = /TOKEN|SECRET|PASSWORD|PASSWD|CREDENTIAL|API_?KEY|PRIVATE_KEY/i;
const CLAUDE_LOGIN = /^(ANTHROPIC|CLAUDE)_/;
const SHELL_LIMIT_MS = String(25 * 60000);
const NO_LOGIN = {
  GH_TOKEN: "none",
  GIT_CONFIG_COUNT: "2",
  GIT_CONFIG_KEY_0: "credential.helper",
  GIT_CONFIG_VALUE_0: "",
  GIT_CONFIG_KEY_1: "credential.https://github.com.helper",
  GIT_CONFIG_VALUE_1: "",
};

export function claudeEnv(env = process.env) {
  const kept = Object.entries(env).filter(
    ([k]) => k !== "TAURACLE_RUN_LOCK" && (!SECRET.test(k) || CLAUDE_LOGIN.test(k)),
  );
  return {
    ...Object.fromEntries(kept),
    CLAUDE_CODE_SUBPROCESS_ENV_SCRUB: "1",
    CLAUDE_CODE_DISABLE_BACKGROUND_TASKS: "1",
    BASH_DEFAULT_TIMEOUT_MS: SHELL_LIMIT_MS,
    BASH_MAX_TIMEOUT_MS: SHELL_LIMIT_MS,
    ...NO_LOGIN,
  };
}

const SYSTEM_NAMES = new Set(
  [
    "PATH",
    "PATHEXT",
    "SystemRoot",
    "ComSpec",
    "WINDIR",
    "TEMP",
    "TMP",
    "TMPDIR",
    "HOME",
    "USERPROFILE",
    "HOMEDRIVE",
    "HOMEPATH",
    "APPDATA",
    "LOCALAPPDATA",
    "ProgramData",
    "ProgramFiles",
    "ProgramFiles(x86)",
    "CommonProgramFiles",
    "CommonProgramFiles(x86)",
    "NUMBER_OF_PROCESSORS",
    "OS",
    "LANG",
    "LC_ALL",
    "LC_COLLATE",
    "LC_CTYPE",
    "LC_MESSAGES",
    "LC_MONETARY",
    "LC_NUMERIC",
    "LC_TIME",
    "TZ",
    "TERM",
    "NO_COLOR",
    "FORCE_COLOR",
    "CI",
  ].map((name) => name.toUpperCase()),
);

export function untrustedEnv(env = process.env) {
  const kept = Object.entries(env).filter(([k]) => SYSTEM_NAMES.has(k.toUpperCase()));
  return { ...Object.fromEntries(kept), ...NO_PROMPTS, ...NO_LOGIN };
}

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
    if (event?.type === "assistant")
      out.push(
        ...(event.message?.content ?? []).filter((c) => c.type === "text").map((c) => c.text),
      );
    else if (event?.type === "result" && event.is_error)
      out.push(`error: ${event.result ?? event.errors?.join("; ") ?? event.subtype}`);
  }
  return out.join("\n");
}

const values = (text, pattern) => [
  ...new Set([...text.matchAll(pattern)].map((m) => m.slice(1).find(Boolean))),
];
const REPORTED_FILE =
  /(?:^|[\s`*-])(?:un)?changed=(?:"(?:[^"\r\n]*[\\/])?([\w.-]+\.json)"|'(?:[^'\r\n]*[\\/])?([\w.-]+\.json)'|`(?:[^`\r\n]*[\\/])?([\w.-]+\.json)`|(?:[^\s"'`]*[\\/])?([\w.-]+\.json)(?=$|[\s`*"',;)\]]|\.(?:\s|$)))/gm;

export const researchReport = (text) => ({
  files: values(text, REPORTED_FILE),
  unread: values(text, /(?:^|[\s`*-])unread=`?(https?:[^\s`]+)/gm),
});

export function reviewVerdict(text) {
  const lines = [...text.matchAll(/^\W*verdict=(\w+)[ \t]*(.*)$/gm)].map((m) => ({
    verdict: m[1],
    why: m[2].trim(),
  }));
  const against = lines.find((l) => l.verdict !== "sound");
  if (!lines.length) return { sound: false, why: "the review gave no verdict" };
  return against
    ? { sound: false, why: against.why || `verdict=${against.verdict}` }
    : { sound: true, why: lines.at(-1).why };
}

const PROTECTED_LIST = PROTECTED.map((path) => `- \`${path}\``).join("\n");

export function fill(template, given) {
  const known = { protected: PROTECTED_LIST, ...given };
  return template.replace(/\{\{(\w+)\}\}/g, (m, k) =>
    Object.hasOwn(known, k) ? (known[k] ?? m) : m,
  );
}

export function fillAll(template, given) {
  const blank = Object.fromEntries(Object.entries(given).map(([k, v]) => [k, v == null ? v : ""]));
  const open = fill(template, blank).match(/\{\{[^{}]*\}\}/g);
  if (open)
    throw new Error(`the prompt template has no value for ${[...new Set(open)].join(", ")}`);
  return fill(template, given);
}

export function fillPrompt(
  template,
  {
    repo,
    date,
    minutes,
    startedAt,
    deadlineAt,
    pages,
    cacheRoot,
    failures = "none: this is the first start.",
  },
  fillWith = fill,
) {
  const list = pages
    .map((p) => {
      const { host, name } = slug(p.url);
      return `- ${p.url}\n  cached: ${slashes(join(cacheRoot, host, name))}\n  research: ${p.files.map((f) => basename(f)).join(", ")}`;
    })
    .join("\n");
  return fillWith(template, {
    repo: slashes(repo),
    date,
    minutes,
    startedAt,
    deadlineAt,
    pages: list,
    failures,
  });
}
