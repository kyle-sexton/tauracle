import assert from "node:assert/strict";
import { join } from "node:path";
import { test } from "node:test";

import { runRefresh } from "../tools/refresh-run.mjs";
import {
  BOTH_CHANGED,
  baseDeps,
  committedSteps,
  exactly,
  INDEX,
  movedSteps,
  pick,
  QUESTS_CHANGED,
  refreshCheckout,
  SPELLS_CHANGED,
  stepName,
  withoutKnownSnapshot,
  write,
} from "./refresh-sandbox.mjs";

function sandbox(t, { quests = true, out = {}, fail = {} } = {}) {
  const { dir, ctx } = refreshCheckout(t, "tauracle-runc-");
  if (quests) write(join(dir, "data", "quests", "1450.json"), { uiMapId: 1450, quests: [] });
  const calls = [];
  const outs = {
    "git rev-parse": "abc1234\n",
    "git rev-parse -q --verify MERGE_HEAD": "",
    "git rev-parse --git-path index": INDEX,
    "git symbolic-ref": "main\n",
    "git branch --list": "",
    "git status": "",
    "gh issue list": "[]",
    "git diff --name-only": "data/overrides/quests.json\n",
    "git diff --raw": `:100644 100644 ${"0".repeat(40)} ${"1".repeat(40)} M\0data/overrides/quests.json\0`,
    "gh pr list": "",
    "gh pr create": "https://github.example/pull/9\n",
    "gh run list": "7\n",
    "gh run view": "success abc1234\n",
    ...out,
  };
  const deps = {
    ...baseDeps(ctx),
    findClaudePath: async () => "C:/bin/claude.exe",
    run: async (file, args, opts = {}) => {
      const step = stepName(file, args);
      calls.push({ step, file, args, cwd: opts.cwd });
      const code = pick(fail, step) ?? 0;
      return { code, stdout: pick(outs, step) ?? `${step} ok`, stderr: code ? "boom" : "" };
    },
  };
  return { dir, deps, calls };
}

const steps = (calls) =>
  withoutKnownSnapshot(
    calls.slice(calls.findIndex((c) => c.step === "vendor.mjs")).map((c) => c.step),
  ).filter(
    (s) =>
      !s.startsWith("gh ") &&
      !s.startsWith("git branch --list --format=%(refname:short) refresh/*-push*"),
  );
const STATUS = "git status --porcelain -- data/overrides data/spell-supersede.json";
const CONSENSUS = ["consensus.mjs", "forever.mjs", STATUS];
const BUILD = [
  "vendor.mjs",
  "route.mjs",
  "plan.mjs",
  "route.mjs",
  "git symbolic-ref --short -q HEAD",
];
const COMMITTED = (dir, message, paths, files) => {
  const branch = "refresh/2026-12-04-outputs";
  const worktree = `${dir.replaceAll("\\", "/")}-refresh-2026-12-04-outputs`;
  return committedSteps({ branch, worktree, message, paths, files });
};
const PUBLISH = [
  "git rev-parse -q --verify main",
  "git symbolic-ref --short -q HEAD",
  "git fetch origin main",
  "git rev-list --count origin/main..abc1234",
  "git diff --name-only --no-renames origin/main abc1234",
  "git diff --raw -z --no-abbrev --no-renames origin/main...abc1234",
  "git symbolic-ref --short -q HEAD",
  "git push origin abc1234:refs/heads/refresh/2026-12-04-0500",
  "git fetch origin main",
  "git symbolic-ref --short -q HEAD",
  "git rev-parse HEAD",
  "git merge-base --is-ancestor abc1234 abc1234",
  "git rev-parse -q --verify origin/main",
  "git rev-parse -q --verify abc1234^{tree}",
  "git rev-parse -q --verify abc1234^{tree}",
  ...movedSteps("abc1234", "abc1234"),
];

test("consensus runs as plain node after the build, with no claude, and unchanged overrides commit nothing", async (t) => {
  const { dir, deps, calls } = sandbox(t);
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls), [...BUILD, ...CONSENSUS]);
  assert.deepEqual(calls.find((c) => c.step === "consensus.mjs").args, [
    join(dir, "tools", "consensus.mjs"),
  ]);
  assert.deepEqual(calls.find((c) => c.step === "forever.mjs").args, [
    join(dir, "tools", "forever.mjs"),
    "--daily",
    "--no-consensus",
  ]);
  assert.ok(!steps(calls).includes("claude"));
  assert.ok(lines.some((l) => / consensus exit=0$/.test(l)));
  assert.ok(lines.some((l) => / consensus overrides unchanged$/.test(l)));
});

test("changed overrides pass npm test, then the runner commits them on the work branch and publishes them", async (t) => {
  const { dir, deps, calls } = sandbox(t, {
    out: {
      "git status --porcelain -- data/overrides": " M data/overrides/quests.json\n",
      ...QUESTS_CHANGED,
    },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(BUILD.length), [
    ...CONSENSUS,
    ...COMMITTED(dir, "chore(consensus): quest overrides 2026-12-04", "data/overrides"),
    ...PUBLISH,
  ]);
  assert.ok(lines.some((l) => / consensus committed data\/overrides on main$/.test(l)));
});

test("on another branch the changed overrides wait, uncommitted, with the reason logged", async (t) => {
  const { deps, calls } = sandbox(t, {
    out: {
      "git status --porcelain -- data/overrides": " M data/overrides/quests.json\n",
      "git symbolic-ref": "p28b\n",
      ...QUESTS_CHANGED,
    },
  });
  const { lines } = await runRefresh(deps);
  assert.ok(!steps(calls).some((s) => s.startsWith("git commit")));
  assert.ok(
    lines.some((l) =>
      / consensus waits: this checkout is on p28b, not main; data\/overrides stays uncommitted$/.test(
        l,
      ),
    ),
  );
});

test("a failed consensus run fails the refresh run and shows its output", async (t) => {
  const { deps } = sandbox(t, {
    fail: { "consensus.mjs": 1 },
    out: { "consensus.mjs": 'quest=30 failed reason="not a Wowhead quest page"' },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / consensus exit=1$/.test(l)));
  assert.ok(lines.includes('  quest=30 failed reason="not a Wowhead quest page"'));
});

test("without data/quests (no QuestieDB dump yet) consensus is skipped with the reason", async (t) => {
  const { deps, calls } = sandbox(t, { quests: false });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.ok(!steps(calls).includes("consensus.mjs"));
  assert.ok(lines.some((l) => / consensus skipped: no data\/quests/.test(l)));
  assert.deepEqual(steps(calls).slice(-2), ["forever.mjs", STATUS], "the forever step still runs");
});

test("a changed spell supersede map is committed with the overrides, and nothing under data/forever", async (t) => {
  const { dir, deps, calls } = sandbox(t, {
    out: {
      [STATUS]: " M data/overrides/quests.json\n M data/spell-supersede.json\n",
      ...BOTH_CHANGED,
    },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 0);
  assert.deepEqual(steps(calls).slice(BUILD.length), [
    ...CONSENSUS,
    ...COMMITTED(
      dir,
      "chore(forever): overrides and spell-supersede.json 2026-12-04",
      "data/overrides data/spell-supersede.json",
      ["data/overrides/quests.json", "data/spell-supersede.json"],
    ),
    ...PUBLISH,
  ]);
  assert.ok(
    lines.some((l) =>
      / consensus committed data\/overrides and data\/spell-supersede\.json on main$/.test(l),
    ),
  );
});

test("a failed forever step fails the run but its committed outputs are still committed", async (t) => {
  const { deps, calls } = sandbox(t, {
    fail: { "forever.mjs": 1 },
    out: { [STATUS]: " M data/spell-supersede.json\n", ...SPELLS_CHANGED },
  });
  const { lines, code } = await runRefresh(deps);
  assert.equal(code, 1);
  assert.ok(lines.some((l) => / forever exit=1$/.test(l)));
  assert.ok(steps(calls).includes(`git add -- ${exactly("data/spell-supersede.json")}`));
});
