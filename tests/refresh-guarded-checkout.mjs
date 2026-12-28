import assert from "node:assert/strict";
import { readFileSync, rmSync } from "node:fs";

import { checkout, failing, OK } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

export const linksNeedNoRight = process.platform !== "win32";
export const GUARD = [
  "#!/bin/sh",
  "git rev-parse --verify --quiet HEAD >/dev/null || exit 0",
  'if [ "$(git symbolic-ref --quiet --short HEAD)" = main ] &&',
  '  [ "$(git rev-parse --path-format=absolute --git-dir)" = "$(git rev-parse --path-format=absolute --git-common-dir)" ]; then',
  '  echo "guardrails: committing on default branch main in main checkout" >&2',
  "  exit 1",
  "fi",
  "",
].join("\n");
export const REFUSE_ALL = '#!/bin/sh\necho "hook: refused" >&2\nexit 1\n';

export const QUESTS = "data/overrides/quests.json";
export const [GONE, ADDED] = ["data/overrides/gone.json", "data/overrides/added.json"];
export const NEW_QUESTS = '{"1":{}}\n';
export const OUTPUTS = "refresh/2026-12-04-outputs";
export const HELD = "refresh/2026-12-04-data";

export const HERE_ONLY = '{"2":{}}\n';

const change = (c) => {
  write(`${c.repo}/${QUESTS}`, NEW_QUESTS);
  write(`${c.repo}/${ADDED}`, "{}\n");
  rmSync(`${c.repo}/${GONE}`);
};

export async function guarded(t, does = {}, files = {}) {
  const c = await checkout(t, does, { hook: GUARD, files: { [GONE]: "{}\n", ...files } });
  change(c);
  await assert.rejects(c.git("commit", "-qam", "on main"), /guardrails: committing on default/);
  await c.git("reset", "-q");
  const status = async () => (await c.git("status", "--porcelain")).split("\n").sort();
  const dirty = await status();
  assert.equal(dirty.length, 3);
  return {
    ...c,
    status,
    dirty,
    setHook: (text) => write(`${c.base}/hooks/pre-commit`, text),
    refreshBranches: () => c.git("branch", "--list", "--format=%(refname:short)", "refresh/*"),
    lanes: async () =>
      (await c.git("worktree", "list", "--porcelain")).match(/^worktree .+$/gm).slice(1),
  };
}
export const filesAt = async (c, cwd, rev) =>
  (await c.gitIn(cwd, "ls-tree", "-r", "--name-only", rev, "data/overrides")).split("\n");
export const inMain = (c, ...commands) =>
  [
    "#!/bin/sh",
    "unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX",
    `cd "${c.repo}"`,
    ...commands,
    "",
  ].join("\n");
export const bothWays = [
  ["tested", {}, OUTPUTS, "consensus"],
  ["failing", { npm: (main) => (main ? failing("T one") : OK) }, HELD, "hold"],
];
export const quests = (c) => readFileSync(`${c.repo}/${QUESTS}`, "utf8");
const PERSON = ["commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "person"];
export const commitOnMain = async (c) =>
  c.git("update-ref", "refs/heads/main", await c.git(...PERSON));
export const before = (does, command, ...acts) => {
  does.beforeGit = async (line) => {
    if (line.startsWith(command)) await acts.shift()?.();
  };
};
export const editsHere = [
  [
    "an edit",
    (c) => write(`${c.repo}/${QUESTS}`, HERE_ONLY),
    /data\/overrides changed here meanwhile/,
  ],
  ["a staged file", (c) => c.git("add", QUESTS), /data\/overrides changed here meanwhile/],
  ["a commit", commitOnMain, /main here has another commit now/],
  ["a branch switch", (c) => c.git("switch", "-q", "-c", "mine"), /on mine, not main/],
];
