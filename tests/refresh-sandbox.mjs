import { cpSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";

import { tempDir } from "./temp-dir.mjs";

const root = join(import.meta.dirname, "..");
export const feral = JSON.parse(
  readFileSync(join(root, "data", "research", "druid-feral.json"), "utf8"),
);
export const SPEC = {
  classId: 11,
  specId: 2,
  scaleName: "Feral (Damage)",
  research: "data/research/druid-feral.json",
  leveling: true,
  tab: 2,
  primaryForTab: true,
};

export const write = (path, text) => {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof text === "string" ? text : `${JSON.stringify(text, null, 2)}\n`);
};

export const INDEX = ".git/index";

export const liveFeral = (ctx) => join(ctx.liveDir, "druid-feral.json");

export function refreshCheckout(
  t,
  prefix,
  { specs = [SPEC], asOf = "2026-11-17", now = () => new Date("2026-12-04T05:00:00Z") } = {},
) {
  const dir = tempDir(t, prefix);
  write(join(dir, INDEX), "");
  cpSync(join(root, "tests", "fixtures", "addons"), join(dir, "AddOns"), { recursive: true });
  write(join(dir, "data", "specs.json"), { specs });
  for (const s of specs) write(join(dir, s.research), { ...feral, asOf });
  const ctx = {
    addonsDir: join(dir, "AddOns"),
    ledgerPath: join(dir, "data", "refresh.json"),
    specsPath: join(dir, "data", "specs.json"),
    repo: dir,
    liveDir: join(dir, "data", "live", "research"),
    cacheRoot: join(dir, "data", "web-cache"),
    now,
  };
  return { dir, ctx };
}

export const baseDeps = (ctx) => ({
  ctx,
  repo: ctx.repo,
  gameRunning: () => false,
  waitForGame: async () => false,
  claudeExtra: [],
  workBranch: "main",
  fetchOptions: () => ({}),
  sleep: async () => {},
  prepareWorktree: () => {},
  research: async () => [],
});

export function stepName(file, args) {
  if (file === process.execPath) return basename(args[0]);
  if (file === "git") return `git ${args.slice(2).join(" ")}`;
  if (file === "npm") return "npm test";
  return file === "gh" ? `gh ${args.join(" ")}` : "claude";
}

export const pick = (map, step, cwd) => {
  const found = Object.entries(map)
    .filter(([k]) => step.startsWith(k))
    .sort((a, b) => b[0].length - a[0].length)[0]?.[1];
  return typeof found === "function" ? found(cwd) : found;
};

const QUESTS = "data/overrides/quests.json";
const SPELLS = "data/spell-supersede.json";
const KNOWN_DIR = "tests/fixtures/route-audit";
const KNOWN = `${KNOWN_DIR}/Alliance.known.json`;
const SNAPSHOT_STATUS = "git status --porcelain -z --untracked-files=all --no-renames";
const BETWEEN = "git diff --name-only -z --no-renames abc1234 abc1234 --";
const START = ["git symbolic-ref --short -q HEAD", "git rev-parse -q --verify HEAD"];

const changedOutputs = (...files) => ({
  [SNAPSHOT_STATUS]: files.map((file) => ` M ${file}\0`).join(""),
  [`${SNAPSHOT_STATUS} --ignored`]: "",
  [BETWEEN]: files.map((file) => `${file}\0`).join(""),
});
export const QUESTS_CHANGED = changedOutputs(QUESTS);
export const SPELLS_CHANGED = changedOutputs(SPELLS);
export const BOTH_CHANGED = changedOutputs(QUESTS, SPELLS);
export const exactly = (...files) => files.map((file) => `:(literal)${file}`).join(" ");
export const WITH_KNOWN = exactly(QUESTS, KNOWN);

export const auditedHolds = ({ added = [], removed = [] }) => ({
  ...changedOutputs(QUESTS, KNOWN),
  [`git status --porcelain -- ${KNOWN_DIR}`]: ` M ${KNOWN}\n`,
  [`git show abc1234:${KNOWN}`]: JSON.stringify({ known: removed }),
  "route-audit.mjs": (repo) => {
    write(join(repo, KNOWN), { known: added });
    const lines = (kind, keys) => keys.map((key) => `held-${kind} Alliance ${key}\n`);
    return [...lines("added", added), ...lines("removed", removed)].join("");
  },
});

const snapshotSteps = (paths) => [
  ...START,
  `${SNAPSHOT_STATUS} -- ${paths}`,
  `git ls-files --stage -z -- ${paths}`,
];

const carriedSteps = ({ lane = "git", branch, worktree, message, paths, files = [QUESTS] }) => [
  ...snapshotSteps(paths),
  "git branch --list --format=%(refname:short) refresh/2026-12-04*",
  "git rev-parse -q --verify main",
  `git worktree add -b ${branch} ${worktree} main`,
  `${lane} add -- ${exactly(...files)}`,
  `${lane} commit -m ${message} -- ${exactly(...files)}`,
  `git rev-parse -q --verify refs/heads/${branch}`,
  `${SNAPSHOT_STATUS.replace("git", lane)} --ignored -- ${exactly(...files)}`,
  BETWEEN,
  "git rev-parse --git-path index",
  ...snapshotSteps(paths),
  `git restore --source=abc1234 --staged -- ${paths}`,
  "git update-index -q --refresh",
];

export const committedSteps = ({ npm = "npm test", ...lane }) => [
  ...snapshotSteps(lane.paths),
  npm,
  ...carriedSteps(lane),
  "git update-ref refs/heads/main abc1234 abc1234",
  "git symbolic-ref --short -q HEAD",
  `git worktree remove ${lane.worktree}`,
  `git update-ref -d refs/heads/${lane.branch} abc1234`,
];

export const heldSteps = ({ npm = "npm test", ...lane }) => [
  ...snapshotSteps(lane.paths),
  npm,
  ...carriedSteps(lane),
  "git read-tree -m -u abc1234 abc1234",
  `git worktree remove ${lane.worktree}`,
];
