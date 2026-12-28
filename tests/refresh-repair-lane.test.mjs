import assert from "node:assert/strict";
import { test } from "node:test";

import { byCodeUnit } from "../tools/order.mjs";
import { runProcess } from "../tools/process.mjs";
import { commitRepair, commitUnfinished, untrustedLane } from "../tools/refresh/repair-lane.mjs";
import { checkout } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

const BRANCH = "refresh/2026-12-03-repair";
const ODD_NAMES = ["tests/é ü.test.mjs", "tests/two  spaces .mjs", "tools/ route.mjs"];
const ADDS_SETTINGS = '#!/bin/sh\necho "{}" > lefthook.yml\ngit add lefthook.yml\n';
const REFUSES = '#!/bin/sh\necho "hook: refused" >&2\nexit 1\n';

async function sandbox(t, { hook, fails = () => false } = {}) {
  const c = await checkout(t, {});
  if (hook) write(`${c.base}/hooks/pre-commit`, hook);
  const worktree = `${c.repo}-refresh-2026-12-03-repair`;
  await c.git("worktree", "add", "-q", "-b", BRANCH, worktree);
  const gitIn = async (cwd, args, env) =>
    fails(args)
      ? { code: 128, stdout: "", stderr: "fatal: broken" }
      : runProcess("git", ["-C", cwd, ...args], { cwd, env });
  return {
    ...c,
    worktree,
    base: await c.head(),
    lane: untrustedLane(gitIn, worktree).lane,
    keep: () => commitUnfinished({ gitIn, worktree, workBranch: "main" }),
    tip: () => c.git("rev-parse", BRANCH),
    status: () => c.gitIn(worktree, "status", "--porcelain"),
  };
}
const repairOf = ({ lane, worktree, base }) =>
  commitRepair({ lane, worktree, base, what: "a test", trailers: "T: x" });

test("the files a repair changes are listed by their real names", async (t) => {
  const c = await sandbox(t);
  for (const name of ODD_NAMES) write(`${c.worktree}/${name}`, "//\n");
  const { why, changed } = await repairOf(c);
  assert.equal(why, null);
  assert.deepEqual(changed.sort(byCodeUnit), [...ODD_NAMES].sort(byCodeUnit));
});

test("a protected file is refused by its real name", async (t) => {
  const c = await sandbox(t);
  write(`${c.worktree}/data/research/é.json`, "{}\n");
  assert.match(
    (await repairOf(c)).why,
    /^it changes data\/research\/é\.json, which no repair may; /,
  );
  assert.equal((await c.keep()).why, "it changes data/research/é.json, which no repair may");
  assert.equal(await c.tip(), c.base);
});

for (const [name, options, why] of [
  [
    "whose status git does not tell",
    { fails: ([command]) => command === "status" },
    "its changes cannot be listed (exit=128)",
  ],
  ["the hooks refuse", { hook: REFUSES }, "its changes are not committed (exit=1)"],
  [
    "whose commit cannot be listed",
    { fails: (args) => args[0] === "diff" && !args.includes("--cached") },
    "its changes cannot be listed (exit=128)",
  ],
])
  test(`unfinished work ${name} is a failure, and stays uncommitted`, async (t) => {
    const c = await sandbox(t, options);
    write(`${c.worktree}/tools/route.mjs`, "// v1\n");
    const kept = await c.keep();
    assert.equal(kept.why, why);
    assert.ok(kept.failed.code);
    assert.equal(await c.tip(), c.base);
    assert.match(await c.status(), /tools\/route\.mjs$/);
  });

test("a protected file a hook adds to unfinished work is refused on every run, and its worktree stays", async (t) => {
  const c = await sandbox(t, { hook: ADDS_SETTINGS });
  write(`${c.worktree}/tools/route.mjs`, "// v1\n");
  for (const day of ["2026-12-04", "2026-12-05"]) {
    const { code, issue, said, log } = await c.night(day);
    assert.equal(code, 1);
    const why =
      / recover failed: \S+-repair stays uncommitted: it changes lefthook\.yml, which no repair may$/;
    assert.ok(said(why), log);
    assert.match(issue, /has unfinished work the run does not commit: it changes lefthook\.yml/);
    assert.equal(await c.tip(), c.base);
    assert.match(await c.status(), /lefthook\.yml/);
  }
});

test("unfinished work git cannot commit fails the run and keeps its worktree", async (t) => {
  const c = await sandbox(t, { hook: REFUSES });
  write(`${c.worktree}/tools/route.mjs`, "// v1\n");
  const { code, said, issue, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.ok(
    said(/ recover failed: \S+-repair stays uncommitted: its changes are not committed/),
    log,
  );
  assert.ok(said(/^ {2}hook: refused$/), log);
  assert.match(issue, /its changes are not committed \(exit=1\); look at it/);
  assert.match(await c.status(), /tools\/route\.mjs$/);
});
