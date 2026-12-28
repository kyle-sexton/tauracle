import assert from "node:assert/strict";
import { existsSync } from "node:fs";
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

const BROKEN = { code: 128, stdout: "", stderr: "fatal: broken" };

async function sandbox(t, { hook, fails = () => false, answer = BROKEN } = {}) {
  const c = await checkout(t, {});
  if (hook) write(`${c.base}/hooks/pre-commit`, hook);
  const worktree = `${c.repo}-refresh-2026-12-03-repair`;
  await c.git("worktree", "add", "-q", "-b", BRANCH, worktree);
  const gitIn = async (cwd, args, env) =>
    fails(args) ? answer : runProcess("git", ["-C", cwd, ...args], { cwd, env });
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

for (const [name, answer] of [
  ["fails", { code: 128, stdout: "", stderr: "fatal: broken" }],
  ["names no commit", { code: 0, stdout: "HEAD\n", stderr: "" }],
])
  test(`unfinished work is not committed when the lookup of its commit ${name}`, async (t) => {
    const c = await sandbox(t, { fails: ([command]) => command === "rev-parse", answer });
    write(`${c.worktree}/tools/route.mjs`, "// v1\n");
    const { failed, why } = await c.keep();
    assert.deepEqual([failed, why], [answer, `its commit is not known (exit=${answer.code})`]);
    assert.equal(await c.tip(), c.base);
    assert.match(await c.status(), /tools\/route\.mjs$/);
  });

test("a refused commit that could not be taken apart is refused again by every later run", async (t) => {
  const c = await sandbox(t, { hook: ADDS_SETTINGS, fails: ([command]) => command === "reset" });
  write(`${c.worktree}/tools/route.mjs`, "// v1\n");
  const kept = await c.keep();
  assert.match(kept.why, /lefthook\.yml, which no repair may; its commit is not taken apart/);
  const refused = await c.tip();
  assert.notEqual(refused, c.base);
  assert.equal(await c.status(), "", "nothing uncommitted tells of it");
  for (const day of ["2026-12-04", "2026-12-05"]) {
    const { code, issue, log } = await c.night(day);
    assert.equal(code, 1);
    assert.match(issue, /it changes lefthook\.yml, which no repair may; look at it/, log);
    assert.equal(await c.gitIn(c.worktree, "rev-parse", "HEAD"), refused, "its worktree stays");
  }
});

test("a clean worktree of a repair that changed nothing protected is removed", async (t) => {
  const c = await sandbox(t);
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 0, log);
  assert.ok(!existsSync(c.worktree));
});
