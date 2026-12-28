import assert from "node:assert/strict";
import { chmodSync, existsSync, rmSync } from "node:fs";
import { test } from "node:test";

import { runProcess } from "../tools/process.mjs";
import { refreshLanes } from "../tools/refresh/lanes.mjs";
import { checkout } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

const BRANCH = "refresh/2026-12-04-outputs";

async function sandbox(t, { refuse = () => false, pretend = () => false } = {}) {
  const c = await checkout(t, {});
  const said = [];
  const git = async (args) =>
    refuse(args) || pretend(args)
      ? { code: refuse(args) ? 1 : 0, stdout: "", stderr: "refused" }
      : runProcess("git", ["-C", c.repo, ...args], { cwd: c.repo });
  const lanes = refreshLanes({
    git,
    commitOf: async (rev) => (await git(["rev-parse", "-q", "--verify", rev])).stdout.trim(),
    laneRoot: `${c.repo}-refresh-`,
    day: () => "2026-12-04",
    log: (step, detail) => said.push(`${step} ${detail}`),
    failTail: () => {},
  });
  return {
    ...c,
    ...lanes,
    said,
    branches: () => c.git("branch", "--list", "--format=%(refname:short)", "refresh/*"),
    postCheckout: (text) => {
      write(`${c.base}/hooks/post-checkout`, text);
      chmodSync(`${c.base}/hooks/post-checkout`, 0o755);
    },
  };
}

test("a branch is deleted only at the commit it is expected at", async (t) => {
  const c = await sandbox(t);
  const lane = await c.openLane("-outputs", "main");
  assert.equal(lane.base, await c.head());
  const newer = await c.git("commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "newer");
  await c.git("update-ref", `refs/heads/${BRANCH}`, newer);
  assert.equal(await c.removeLane(lane, lane.base), false);
  assert.equal(await c.branches(), BRANCH);
  assert.equal(await c.dropBranch(BRANCH, ""), false, "no expected commit, no deletion");
  assert.equal(await c.dropBranch(BRANCH, newer), true);
  assert.equal(await c.branches(), "");
});

test("a branch whose worktree is not removed stays, also when it is dropped later", async (t) => {
  const c = await sandbox(t);
  const lane = await c.openLane("-outputs", "main");
  await c.git("worktree", "lock", lane.worktree);
  assert.equal(await c.removeLane(lane, lane.base, { force: true }), false);
  assert.equal(await c.dropBranch(BRANCH, lane.base), false);
  assert.equal(await c.branches(), BRANCH);
  assert.ok(existsSync(lane.worktree));
  assert.ok(c.said.includes(`cleanup failed: ${BRANCH} stays: its worktree is not removed`));
});

test("a worktree git makes and then fails on is taken back with its branch", async (t) => {
  const c = await sandbox(t);
  c.postCheckout("#!/bin/sh\nexit 1\n");
  const lane = await c.openLane("-outputs", "main");
  assert.notEqual(lane.code, 0);
  assert.equal(await c.branches(), "");
  assert.ok(!existsSync(lane.worktree));
});

test("a half-made worktree that cannot be removed keeps its branch", async (t) => {
  const c = await sandbox(t);
  c.postCheckout('#!/bin/sh\ngit worktree lock "$PWD"\nexit 1\n');
  const lane = await c.openLane("-outputs", "main");
  assert.notEqual(lane.code, 0);
  assert.equal(await c.branches(), BRANCH);
  assert.ok(existsSync(lane.worktree));
});

test("when git cannot list the branches no worktree is made and no branch of that name is touched", async (t) => {
  const c = await sandbox(t, { refuse: (args) => args[0] === "branch" });
  await c.git("branch", BRANCH);
  assert.equal((await c.openLane("-outputs", "main")).code, 1);
  assert.equal(await c.branches(), BRANCH);
});

for (const [name, args, line] of [
  ["another branch", ["-b", "mine"], "branch refs/heads/mine"],
  ["a commit without a branch", ["--detach"], "detached"],
])
  test(`a missing worktree registered at the same path for ${name} stays registered`, async (t) => {
    const c = await sandbox(t);
    const path = `${c.repo}-refresh-2026-12-04-outputs`;
    const older = await c.git("commit-tree", "HEAD^{tree}", "-m", "older");
    await c.git("worktree", "add", "-q", ...args, path, older);
    rmSync(path, { recursive: true });
    const lane = await c.openLane("-outputs", "main");
    assert.notEqual(lane.code, 0);
    const kept = (await c.git("worktree", "list", "--porcelain")).split("\n\n")[1];
    assert.deepEqual(kept.split("\n").slice(0, 3), [`worktree ${path}`, `HEAD ${older}`, line]);
    assert.ok(c.said.some((l) => l.endsWith("that worktree is registered for something else")));
  });

test("a half-made worktree git says it removed but still lists keeps its branch", async (t) => {
  const c = await sandbox(t, { pretend: (args) => args[1] === "remove" });
  c.postCheckout("#!/bin/sh\nexit 1\n");
  assert.notEqual((await c.openLane("-outputs", "main")).code, 0);
  assert.equal(await c.branches(), BRANCH);
  assert.ok(c.said.some((l) => l.endsWith("that worktree is not seen removed")));
});
