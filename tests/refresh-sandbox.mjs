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

export const liveFeral = (ctx) => join(ctx.liveDir, "druid-feral.json");

export function refreshCheckout(
  t,
  prefix,
  { specs = [SPEC], asOf = "2026-11-17", now = () => new Date("2026-12-04T05:00:00Z") } = {},
) {
  const dir = tempDir(t, prefix);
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

export const carriedSteps = ({ lane = "git", branch, worktree, message, paths }) => {
  const status = "status --porcelain -z --untracked-files=all --no-renames";
  const here = [
    "git symbolic-ref --short -q HEAD",
    "git rev-parse -q --verify HEAD",
    `git ${status} -- ${paths}`,
  ];
  return [
    ...here,
    "git branch --list --format=%(refname:short) refresh/2026-12-04*",
    "git rev-parse -q --verify main",
    `git worktree add -b ${branch} ${worktree} main`,
    `${lane} add -- ${paths}`,
    `${lane} commit -m ${message} -- ${paths}`,
    `git rev-parse -q --verify refs/heads/${branch}`,
    `${lane} ${status} --ignored -- ${paths}`,
    ...here,
    `git restore --source=abc1234 --staged -- ${paths}`,
    "git update-index -q --refresh",
  ];
};
