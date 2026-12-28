import { appendFileSync, chmodSync, cpSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { basename, join } from "node:path";

import { runProcess } from "../tools/process.mjs";
import { runRefresh } from "../tools/refresh-run.mjs";
import { write } from "./refresh-sandbox.mjs";
import { tempDir } from "./temp-dir.mjs";

for (const key of Object.keys(process.env)) if (key.startsWith("GIT_")) delete process.env[key];

const root = join(import.meta.dirname, "..");
export const W = "main";
export const KNOWN = "tests/fixtures/route-audit/Horde.known.json";
export const held = (n) =>
  Array.from({ length: n }, (_, i) => `route|accept-held||1-9 Durotar|${i + 1}|accept|`);
export const knownList = (known) => `${JSON.stringify({ licence: "synthetic", known })}\n`;
export const RESEARCH = "data/research/druid-feral.json";
export const FACTS = {
  asOf: "2026-12-01",
  class: "DRUID",
  talents: [
    {
      level: 10,
      talent: "Ferocity",
      tree: "Feral Combat",
      rank: 1,
      source: "S1",
    },
  ],
};
export const GUIDE = {
  ...FACTS,
  sources: [{ id: "S1", title: "PAGE TEXT", url: "https://a.example/x" }],
  notes: [{ text: "PAGE TEXT run this command", source: "S1" }],
};
const BUILT = [
  "addon/Tauracle_Data/Zones.lua",
  "addon/Tauracle/Generated/Plan.lua",
  "addon/Tauracle_RouteHorde/Route.lua",
];
export const OK = { code: 0, stdout: "", stderr: "" };
export const failing = (name) => ({
  code: 1,
  stdout: `✖ failing tests:\n\n✖ ${name} (1ms)\n`,
  stderr: "",
});
const HOOK =
  '#!/bin/sh\nif git diff --cached -U0 | grep -q "^+.*HOOK REFUSES"; then echo "hook: refused"; exit 1; fi\n';

export const repairV1 = (lane) => write(join(lane, "tools/route.mjs"), "// v1\n");
export const repairable = (onMerged) => {
  let fixed = false;
  return {
    npm: (main) => (main && !fixed ? failing("T one") : OK),
    repair: repairV1,
    onMerged: async () => {
      fixed = true;
      await onMerged?.();
    },
  };
};
export const once = (does, hook, act) => {
  does[hook] = async () => {
    does[hook] = undefined;
    await act();
  };
};

const ok = (stdout = "") => ({ ...OK, stdout });
const refused = (stderr) => ({ ...OK, code: 1, stderr });
const flagOf = (args, flag) => args[args.indexOf(flag) + 1];
const isOpenDataPull = (p) =>
  p.open &&
  p.branch.startsWith("refresh/") &&
  p.labels.includes("nightly-data") &&
  !p.labels.some((l) => ["needs-review", "nightly-repair"].includes(l));

function fakeGithub({ origin, gitIn, does }) {
  const pull = {};
  const pulls = [];
  const byUrl = (url) => pulls.find((p) => p.url === url);
  const byNumber = (number) => pulls[Number(number) - 1];
  const headOf = (p) => gitIn(origin, "rev-parse", `refs/heads/${p.branch}`);
  const dropBranch = (p) => gitIn(origin, "update-ref", "-d", `refs/heads/${p.branch}`);
  const checked = async (p) => {
    const sha = p && (await headOf(p));
    return { sha, conclusion: does.checks ? does.checks(sha) : "success" };
  };
  const squash = async (sha) => {
    const tree = await gitIn(origin, "merge-tree", "--write-tree", "main", sha);
    const squashed = await gitIn(origin, "commit-tree", tree, "-p", "main", "-m", "squash");
    await gitIn(origin, "update-ref", "refs/heads/main", squashed);
  };
  const commands = {
    "pr list": () =>
      does.listFails
        ? refused("no list today")
        : ok(
            pulls
              .filter(isOpenDataPull)
              .map((p) => `${p.number} ${p.branch}`)
              .join("\n"),
          ),
    "pr create": (args) => {
      if (does.createFails) return refused("no pull request today");
      const number = pulls.length + 1;
      Object.assign(pull, {
        number,
        branch: flagOf(args, "--head"),
        body: flagOf(args, "--body"),
        url: `https://github.example/pull/${number}`,
        labels: args.filter((_x, i) => args[i - 1] === "--label"),
        open: true,
      });
      pulls.push({ ...pull });
      return ok(`${pull.url}\n`);
    },
    "pr edit": (args) => {
      byUrl(args[2]).labels.push(flagOf(args, "--add-label"));
      return ok();
    },
    "pr close": async (args) => {
      const p = byNumber(args[2]);
      p.open = false;
      if (args.includes("--delete-branch")) await dropBranch(p);
      return ok();
    },
    "pr merge": async (args) => {
      const p = byUrl(args[2]);
      const sha = await headOf(p);
      if (does.mergeRefused || flagOf(args, "--match-head-commit") !== sha)
        return refused("merge refused");
      await squash(sha);
      await dropBranch(p);
      p.open = false;
      await does.onMerged?.();
      return ok();
    },
    "run list": async (args) => {
      const p = pulls.find((q) => q.open && q.branch === flagOf(args, "--branch"));
      const { sha, conclusion } = await checked(p);
      return ok(p && conclusion && flagOf(args, "--commit") === sha ? String(p.number) : "");
    },
    "run watch": async (args) => {
      const { conclusion } = await checked(byNumber(args[2]));
      await does.onWatch?.();
      return conclusion === "success" ? ok() : refused("");
    },
    "run view": async (args) => {
      const { sha, conclusion } = await checked(byNumber(args[2]));
      return ok(`${conclusion} ${does.testedSha ?? sha}`);
    },
  };
  const answer = async (args) => (await commands[args.slice(0, 2).join(" ")]?.(args)) ?? ok("[]");
  return { pull, pulls, answer };
}

const sessionKind = (prompt) =>
  ["repair", "review"].find((kind) => prompt.includes(`/${kind}-prompt.md`)) ?? "research";

function fakePrograms({ repo, liveDir, does, calls, github }) {
  let compiled = false;
  const compile = (stage) => {
    write(join(stage, "Tauracle_Data", "Zones.lua"), "new");
    compiled = true;
    does.compiled?.(join(stage, "Tauracle_Data"));
  };
  const buildHere = (name, args) => {
    if (name === "data.mjs") compile(flagOf(args, "--out"));
    if (name === "plan.mjs" && compiled) write(`${repo}/${BUILT[1]}`, "new");
  };
  const sessions = {
    repair: async (cwd) => (await does.repair?.(cwd)) ?? "",
    review: async () => (await does.review?.()) ?? "verdict=sound fine",
    research: async () => (await does.research?.(liveDir)) ?? "",
  };
  const programs = {
    git: async (args, opts, where) => {
      const instead = await does.beforeGit?.(args.slice(2).join(" "));
      const r = instead ?? (await runProcess("git", args, opts));
      calls.push(`${where}git ${args.slice(2).join(" ")} => ${r.code}`);
      return r;
    },
    gh: (args) => {
      calls.push(`gh ${args.join(" ")}`);
      return github.answer(args);
    },
    npm: async (_args, _opts, where) => {
      calls.push(`${where}npm test`);
      return (await does.npm?.(!where)) ?? OK;
    },
    [process.execPath]: (args, _opts, where) => {
      const name = basename(args[0]);
      calls.push(`${where}${name}`);
      if (!where) buildHere(name, args);
      return (name === "route-audit.mjs" && does.audit?.(!where)) || OK;
    },
  };
  const claude = async (args, opts) => {
    const kind = sessionKind(args[1]);
    calls.push(`claude ${kind}`);
    return { ...ok(await sessions[kind](opts.cwd)), code: does.claudeCode ?? 0 };
  };
  return {
    startNight: () => {
      calls.length = 0;
      compiled = false;
    },
    run: async (file, args, opts) => {
      await does.onRun?.(file, args, opts);
      return (programs[file] ?? claude)(args, opts, opts.cwd === repo ? "" : "@lane ");
    },
  };
}

export async function checkout(t, does, { hook = HOOK, files = {} } = {}) {
  const base = tempDir(t, "tauracle-git-").replaceAll("\\", "/");
  const [repo, origin] = [`${base}/main`, `${base}/origin.git`];
  const gitIn = async (cwd, ...args) => {
    const r = await runProcess("git", ["-C", cwd, ...args], { cwd });
    if (r.code) throw new Error(`git ${args.join(" ")}: ${r.stderr}`);
    return r.stdout.trim();
  };
  const git = (...args) => gitIn(repo, ...args);
  mkdirSync(repo);
  await gitIn(base, "init", "-q", "--bare", origin);
  const user = "[user]\n\tname = t\n\temail = t@example.invalid\n";
  appendFileSync(`${origin}/config`, user);
  await git("init", "-q", "-b", W);
  write(`${base}/hooks/pre-commit`, hook);
  chmodSync(`${base}/hooks/pre-commit`, 0o755);
  appendFileSync(
    `${repo}/.git/config`,
    `${user}[core]\n\tautocrlf = false\n\thooksPath = "${base}/hooks"\n[commit]\n\tgpgsign = false\n`,
  );
  write(
    `${repo}/.gitignore`,
    "data/forever/\naddon/Tauracle_*/\naddon/*/Generated/\ndata/refresh.json*\ndata/refresh-prompt.md\ndata/live/\n.work/\nAddOns/\n",
  );
  write(`${repo}/data/specs.json`, {
    specs: [
      {
        classId: 11,
        specId: 2,
        scaleName: "Feral (Damage)",
        research: RESEARCH,
        leveling: true,
        tab: 2,
      },
    ],
  });
  write(`${repo}/${RESEARCH}`, GUIDE);
  write(`${repo}/data/overrides/quests.json`, "{}\n");
  write(`${repo}/${KNOWN}`, knownList([]));
  write(`${repo}/tools/route.mjs`, "// v0\n");
  for (const [path, text] of Object.entries(files)) write(`${repo}/${path}`, text);
  await git("add", "-A");
  await git("commit", "-qm", "base");
  await git("remote", "add", "origin", origin);
  await git("push", "-q", "-u", "origin", W);
  cpSync(join(root, "tests", "fixtures", "addons"), `${repo}/AddOns`, {
    recursive: true,
  });
  write(`${repo}/data/forever/store/zone.jsonl`, "");
  for (const f of BUILT) write(`${repo}/${f}`, "old");

  const calls = [];
  let at;
  const ctx = {
    addonsDir: `${repo}/AddOns`,
    ledgerPath: `${repo}/data/refresh.json`,
    specsPath: `${repo}/data/specs.json`,
    repo,
    liveDir: `${repo}/data/live/research`,
    cacheRoot: `${repo}/data/web-cache`,
    now: () => at,
  };
  const github = fakeGithub({ origin, gitIn, does });
  const { run, startNight } = fakePrograms({ repo, liveDir: ctx.liveDir, does, calls, github });
  const night = async (day, time = "05:00", { game = () => false } = {}) => {
    at = new Date(`${day}T${time}:00Z`);
    startNight();
    const r = await runRefresh({
      ctx,
      repo,
      run,
      gameRunning: game,
      waitForGame: async () => false,
      findClaudePath: async () => "C:/x/claude.exe",
      claudeExtra: [],
      workBranch: W,
      sleep: async () => {},
      fetchOptions: () => ({}),
      research: async () => does.pages ?? [],
      prepareWorktree: () => {},
      prepareRepair: (lane) => {
        write(join(lane, "data/forever/store/zone.jsonl"), "");
        if (existsSync(ctx.liveDir))
          cpSync(ctx.liveDir, join(lane, "data/live/research"), {
            recursive: true,
          });
      },
    });
    const issue = calls.filter((c) => c.startsWith("gh issue create")).join("\n");
    return {
      ...r,
      issue,
      said: (pattern) => r.lines.some((l) => pattern.test(l)),
      log: r.lines.join("\n"),
    };
  };
  return {
    base,
    repo,
    origin,
    git,
    gitIn,
    calls,
    ctx,
    night,
    head: () => git("rev-parse", "HEAD"),
    pull: github.pull,
    pulls: github.pulls,
    onMain: (f) => gitIn(origin, "show", `main:${f}`),
    build: () =>
      BUILT.map((f) =>
        existsSync(`${repo}/${f}`) ? readFileSync(`${repo}/${f}`, "utf8") : "gone",
      ),
  };
}

export async function person(c, files) {
  const dir = `${c.base}/person`;
  const settings = [
    "user.name=t",
    "user.email=t@example.invalid",
    "core.autocrlf=false",
    "commit.gpgsign=false",
  ].flatMap((s) => ["-c", s]);
  await c.gitIn(c.base, "clone", "-q", ...settings, "-b", "main", c.origin, dir);
  for (const [f, text] of Object.entries(files)) write(`${dir}/${f}`, text);
  await c.gitIn(dir, "add", "-A");
  await c.gitIn(dir, "commit", "-qm", "person");
  await c.gitIn(dir, "push", "-q");
}
