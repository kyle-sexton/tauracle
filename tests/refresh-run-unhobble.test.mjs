import assert from "node:assert/strict";
import { cpSync, existsSync, readFileSync, rmSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { test } from "node:test";

import {
  ALERT_SENTINEL,
  clearAlertFallback,
  sendWindowsToast,
} from "../tools/refresh/alert-fallback.mjs";
import { alert, REVIEW_MS, runRefresh } from "../tools/refresh-run.mjs";
import {
  baseDeps,
  feral,
  liveFeral,
  pick,
  refreshCheckout,
  SPEC,
  write,
} from "./refresh-sandbox.mjs";
import { tempDir } from "./temp-dir.mjs";

const URL_A = "https://www.icy-veins.com/wow-forever/feral-druid-leveling";
const EDITED = { ...feral, asOf: "2026-12-04" };
const valueAfter = (args, flag) => args[args.indexOf(flag) + 1];
const BUILT_FILES = [
  "addon/Tauracle_Data/Zones.lua",
  "addon/Tauracle/Generated/Plan.lua",
  "addon/Tauracle_RouteHorde/Route.lua",
  "addon/Tauracle_RouteHorde/Aggregate.lua",
];

function seedStore(dir) {
  write(join(dir, "data", "forever", "store", "zone.jsonl"), "");
  for (const f of BUILT_FILES) write(join(dir, f), "old");
}

function checkoutTag(path, worktree, repairDir) {
  if (path === repairDir) return "@repair";
  if (path === worktree) return "@worktree";
  return "";
}

function classifyStep(file, args, cwd, worktree, repairDir) {
  if (file === process.execPath) return basename(args[0]);
  if (file === "npm") return `npm test ${checkoutTag(cwd, worktree, repairDir).slice(1) || "main"}`;
  if (file === "git")
    return `git${checkoutTag(args[1], worktree, repairDir)} ${args.slice(2).join(" ")}`;
  if (file === "gh") return `gh ${args.join(" ")}`;
  if (args[1].includes("/repair-prompt.md")) return "repair claude";
  if (args[1].includes("/review-prompt.md")) return "review claude";
  return "claude";
}

function copyWorktreeData(step, dir) {
  const added = /^git worktree add -b \S+ (\S+) /.exec(step);
  if (!added) return;
  for (const f of ["research", "specs.json"])
    cpSync(join(dir, "data", f), join(added[1], "data", f), { recursive: true });
}

function makeHarness({ dir, ctx, worktree, repairDir, calls, out }) {
  let mainFailed = false;
  return async (file, args, opts = {}) => {
    const step = classifyStep(file, args, opts.cwd, worktree, repairDir);
    calls.push({ step, args, cwd: opts.cwd, timeout: opts.timeout });
    copyWorktreeData(step, dir);
    if (step === "data.mjs" && opts.cwd === dir)
      write(join(args[args.indexOf("--out") + 1], "Tauracle_Data", "Zones.lua"), "new");
    if (step === "claude") {
      write(liveFeral(ctx), EDITED);
      return { code: 0, stdout: "changed=druid-feral.json facts=asOf\n", stderr: "" };
    }
    if (step === "npm test main" && calls.some((c) => c.step === "data.mjs") && !mainFailed) {
      mainFailed = true;
      return { code: 1, stdout: out["npm test main"], stderr: "" };
    }
    return { code: 0, stdout: pick(out, step, opts.cwd) ?? "", stderr: "" };
  };
}

test("REVIEW_MS is 20 minutes and refresh sessions pass startedAt, deadlineAt, and per-workload effort", async (t) => {
  assert.equal(REVIEW_MS, 20 * 60000);
  const { dir, ctx } = refreshCheckout(t, "tauracle-unhobble-");
  seedStore(dir);
  const worktree = join(dirname(dir), `${basename(dir)}-refresh-2026-12-04`).replaceAll("\\", "/");
  const repairDir = `${worktree}-repair`;
  t.after(() => {
    for (const d of [worktree, repairDir]) rmSync(d, { recursive: true, force: true });
  });
  const calls = [];
  const out = {
    "git symbolic-ref": "main\n",
    "git status": "",
    "git rev-parse": "abc1234\n",
    "gh issue list": "[]\n",
    "git branch --list": "",
    "git diff --name-only": `${SPEC.research}\n`,
    "git diff --raw": `:100644 100644 ${"0".repeat(40)} ${"1".repeat(40)} M\0${SPEC.research}\0`,
    "git@repair status": "",
    "git@repair rev-parse HEAD": "def5678\n",
    "git@repair diff --name-only": "tools/route.mjs\n",
    "git@repair diff def5678": "-a\n+b\n",
    "git@repair log": "fix(route): repair\n",
    "git merge-tree": "ttt0000\n",
    "git commit-tree": "ccc0000\n",
    "review claude": "verdict=sound looks good",
    "gh pr list": "",
    "gh pr create": "https://github.example/pull/9\n",
    "gh run list": "7\n",
    "gh run view": "success ccc0000\n",
    "npm test main": "✖ broken route test (1ms)\n",
  };
  const run = makeHarness({ dir, ctx, worktree, repairDir, calls, out });
  await runRefresh({
    ...baseDeps(ctx),
    run,
    findClaudePath: async () => "C:/bin/claude.exe",
    research: async () => [{ url: URL_A, files: [SPEC.research], via: "fetch", changed: true }],
    prepareRepair: () => {},
  });

  const research = calls.find((c) => c.step === "claude");
  const repair = calls.find((c) => c.step === "repair claude");
  const review = calls.find((c) => c.step === "review claude");
  assert.ok(research && repair && review, "all three claude sessions ran");
  assert.equal(valueAfter(research.args, "--effort"), "medium");
  assert.equal(valueAfter(repair.args, "--effort"), "high");
  assert.equal(valueAfter(review.args, "--effort"), "high");
  assert.equal(review.timeout, 20 * 60000);

  const startedAt = "2026-12-04T05:00:00.000Z";
  const researchDeadline = "2026-12-04T06:00:00.000Z";
  const reviewDeadline = "2026-12-04T05:20:00.000Z";

  const researchPrompt = readFileSync(join(dir, "data", "refresh-prompt.md"), "utf8");
  assert.ok(researchPrompt.includes(startedAt) && researchPrompt.includes(researchDeadline));
  const [hook] = JSON.parse(valueAfter(research.args, "--settings")).hooks.PreToolUse;
  assert.deepEqual(hook.hooks[0].args.slice(-2), [startedAt, researchDeadline]);

  const repairPrompt = readFileSync(join(repairDir, ".work", "repair-prompt.md"), "utf8");
  assert.ok(repairPrompt.includes(startedAt) && repairPrompt.includes(researchDeadline));

  const reviewPrompt = readFileSync(join(repairDir, ".work", "review-prompt.md"), "utf8");
  assert.ok(reviewPrompt.includes(startedAt) && reviewPrompt.includes(reviewDeadline));
});

test("when gh fails inside alert(), a scrubbed local sentinel is written and cleared on the next clean alert", async (t) => {
  const repo = tempDir(t, "tauracle-alert-");
  write(join(repo, "data", ".keep"), "");
  const sentinelPath = join(repo, ALERT_SENTINEL);

  await alert({
    run: async () => ({ code: 1, stdout: "", stderr: "auth expired" }),
    repo,
    log: () => {},
    ok: false,
    date: "2026-12-04",
    steps: ["route"],
    tests: [`${repo}/tests/route.test.mjs failed`],
    notes: [`saw ${repo}/data/refresh-run.log`],
    now: () => new Date("2026-12-04T05:30:00.000Z"),
  });

  assert.ok(existsSync(sentinelPath), "data/alert-failed.json is written on gh failure");
  const saved = JSON.parse(readFileSync(sentinelPath, "utf8"));
  assert.equal(saved.date, "2026-12-04");
  assert.equal(saved.ok, false);
  assert.equal(saved.reason, "gh issue list exit=1");
  assert.deepEqual(saved.steps, ["route"]);
  assert.equal(saved.recordedAt, "2026-12-04T05:30:00.000Z");
  assert.ok(!JSON.stringify(saved).includes(repo), "repo path is scrubbed from sentinel");

  await alert({
    run: async (_file, args) => {
      if (args[1] === "list") return { code: 0, stdout: "[]\n", stderr: "" };
      if (args[1] === "create" && args[0] === "issue")
        return { code: 1, stdout: "", stderr: "502 bad gateway" };
      return { code: 0, stdout: "", stderr: "" };
    },
    repo,
    log: () => {},
    ok: false,
    date: "2026-12-05",
    steps: ["verify"],
    now: () => new Date("2026-12-05T05:30:00.000Z"),
  });
  const afterCreateFail = JSON.parse(readFileSync(sentinelPath, "utf8"));
  assert.equal(afterCreateFail.reason, "gh issue create exit=1");

  await alert({
    run: async () => ({ code: 0, stdout: "[]\n", stderr: "" }),
    repo,
    log: () => {},
    ok: true,
    date: "2026-12-06",
  });
  assert.ok(!existsSync(sentinelPath), "sentinel is cleared once gh alert succeeds cleanly");
  assert.equal(clearAlertFallback(repo), false);
});

test("sendWindowsToast runs powershell with env-passed title and body on win32 and is a no-op elsewhere", () => {
  const spawned = [];
  assert.equal(
    sendWindowsToast("Title", "Body", {
      platform: "linux",
      spawn: (...a) => spawned.push(a),
    }),
    false,
  );
  assert.equal(spawned.length, 0);

  let unreffed = false;
  const ok = sendWindowsToast("Tauracle", 'failed "$(whoami)"', {
    platform: "win32",
    spawn: (cmd, args, opts) => {
      spawned.push({ cmd, args, opts });
      return {
        on: () => {},
        unref: () => {
          unreffed = true;
        },
      };
    },
  });
  assert.equal(ok, true);
  assert.equal(unreffed, true);
  assert.equal(spawned[0].cmd, "powershell.exe");
  assert.equal(spawned[0].opts.env.TAURACLE_TOAST_TITLE, "Tauracle");
  assert.equal(spawned[0].opts.env.TAURACLE_TOAST_BODY, 'failed "$(whoami)"');
  assert.ok(!spawned[0].args.join(" ").includes("whoami"));
});
