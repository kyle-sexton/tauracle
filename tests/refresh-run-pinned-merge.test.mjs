import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { basename, join } from "node:path";
import { test } from "node:test";

import { readLedger } from "../tools/refresh.mjs";
import { checkout, GUIDE, OK, person, RESEARCH, repairable } from "./refresh-git-sandbox.mjs";
import { before } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const BRANCH = "refresh/2026-12-04";
const FF = "merge --ff-only";
const NOT_ONE_STEP = /is not found as one step of main in the main checkout/;
const newResearch = () => ({
  pages: [{ url: "https://a.example/x", files: [RESEARCH], via: "plain", changed: true }],
  research: (live) => {
    write(join(live, basename(RESEARCH)), { ...GUIDE, asOf: "2026-12-04" });
    return `changed=${basename(RESEARCH)}`;
  },
});
const ledger = (c) => readLedger(c.ctx.ledgerPath);
const pushed = (c) => c.calls.filter((s) => /^git push origin [0-9a-f]{40}:/.test(s));
const commit = async (c, path) => {
  write(`${c.repo}/${path}`, "{}\n");
  await c.git("add", path);
  await c.git("commit", "-qm", path);
  return c.head();
};
const isIn = (c, sha, branch) =>
  c.git("merge-base", "--is-ancestor", sha, branch).then(
    () => true,
    () => false,
  );

test("a research branch that moves after it was looked at is merged at the commit looked at", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  let [looked, later] = [];
  before(does, FF, async () => {
    looked = await c.git("rev-parse", BRANCH);
    const tree = await c.git("rev-parse", "HEAD~0^{tree}");
    later = await c.git("commit-tree", tree, "-p", looked, "-m", "later");
    await c.git("update-ref", `refs/heads/${BRANCH}`, later);
  });
  const { log } = await c.night("2026-12-04");
  assert.ok(c.calls.includes(`git ${FF} ${looked} => 0`), log);
  assert.match(await c.onMain(RESEARCH), /2026-12-04/);
  assert.equal(await isIn(c, later, "main"), false);
  assert.equal(await c.git("rev-parse", BRANCH), later, "what came later is not deleted");
});

test("origin's main that moves as it is merged is merged at the commit seen, under its name", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  const mine = await commit(c, "tools/mine.mjs");
  await person(c, { "tools/person.mjs": "//\n" });
  let theirs;
  before(does, "merge --no-edit", async () => {
    theirs = await c.git("rev-parse", "origin/main");
    await c.git("update-ref", "refs/remotes/origin/main", mine);
  });
  const { said, log } = await c.night("2026-12-04");
  assert.ok(said(/ sync 1 new commit\(s\) of origin\/main \(merge commit\)$/), log);
  assert.equal(await c.git("rev-parse", "main^1", "main^2"), `${mine}\n${theirs}`);
  assert.equal(await c.git("log", "-1", "--format=%s", "main"), "Merge origin/main into main");
});

test("a branch switch before the merge lets the research wait", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const main = await c.head();
  before(does, "diff --name-only", () => c.git("switch", "-q", "-c", "mine"));
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.equal(await c.git("rev-parse", "main", "mine"), `${main}\n${main}`, log);
  assert.equal(ledger(c).pendingMerge?.branch, BRANCH);
  assert.ok(!c.calls.some((s) => s.startsWith("git merge --")));
});

test("a branch switch as git merges stops the run: main is not taken for merged, and the research stays", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const main = await c.head();
  before(does, FF, () => c.git("switch", "-q", "-c", "mine"));
  const { code, issue, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(issue, NOT_ONE_STEP, log);
  assert.equal(await c.git("rev-parse", "main"), main);
  assert.ok(await c.git("rev-parse", BRANCH));
  assert.deepEqual([pushed(c), ledger(c).refused], [[], undefined]);
});

test("main rewound as git fast-forwards it is an unclear step: the run stops and rolls nothing back", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  await commit(c, "tools/second.mjs");
  await c.git("push", "-q", "origin", "main");
  before(does, FF, () => c.git("reset", "-q", "--hard", "HEAD~1"));
  const { issue, log } = await c.night("2026-12-04");
  assert.match(issue, NOT_ONE_STEP, log);
  assert.equal(await c.head(), await c.git("rev-parse", BRANCH));
  assert.deepEqual([pushed(c), ledger(c).refused], [[], undefined]);
});

for (const [name, extra] of [
  ["rewound", async () => {}],
  ["replaced", (c) => commit(c, "data/overrides/mine.json")],
])
  test(`main ${name} while the merged research is tested keeps the research for the next run`, async (t) => {
    const does = newResearch();
    const c = await checkout(t, does);
    const good = await c.head();
    let now;
    does.npm = async (main) => {
      if (main && !now) {
        await c.git("reset", "-q", "--hard", good);
        await extra(c);
        now = await c.head();
      }
      return OK;
    };
    const { said, log } = await c.night("2026-12-04");
    const tip = await c.git("rev-parse", BRANCH);
    assert.ok(said(/ merge waits: main no longer holds \w{7}, so \S+ is not merged$/), log);
    assert.deepEqual([await c.head(), await isIn(c, tip, "main")], [now, false], log);
    assert.deepEqual([ledger(c).pendingMerge?.branch, ledger(c).refused], [BRANCH, undefined]);
    assert.doesNotMatch(await c.onMain(RESEARCH), /2026-12-04/);
    Object.assign(does, { pages: [], research: undefined });
    const second = await c.night("2026-12-05");
    assert.match(await c.onMain(RESEARCH), /2026-12-04/, second.log);
    assert.match(readFileSync(`${c.repo}/${RESEARCH}`, "utf8"), /2026-12-04/);
    assert.equal(ledger(c).pendingMerge, undefined);
  });

test("commits tested by an earlier run are not published from another branch", async (t) => {
  const c = await checkout(t, {});
  const tested = await commit(c, "data/overrides/mine.json");
  write(c.ctx.ledgerPath, { pendingPush: true, tested });
  await c.git("switch", "-q", "-c", "mine");
  const { code, said, issue, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.ok(said(/ push waits: this checkout is on mine, not main$/), log);
  assert.match(issue, /nothing is committed, merged or published until `git switch main` there/);
  assert.deepEqual([pushed(c), c.pulls, ledger(c).pendingPush], [[], [], true]);
  await c.git("switch", "-q", "main");
  const second = await c.night("2026-12-05");
  assert.deepEqual([pushed(c).length, ledger(c).pendingPush], [1, undefined], second.log);
});

test("a branch switch after origin's new commits passed their tests stops the second publish", async (t) => {
  const does = { createFails: true };
  const c = await checkout(t, does);
  const tested = await commit(c, "data/overrides/mine.json");
  write(c.ctx.ledgerPath, { pendingPush: true, tested });
  let isSwitched = false;
  does.beforeGit = async (line) => {
    if (line.startsWith("push origin --delete")) await person(c, { "tools/person.mjs": "//\n" });
    const isMerged = ![undefined, tested].includes(ledger(c).tested);
    if (!isMerged || isSwitched || !line.startsWith("symbolic-ref")) return;
    isSwitched = true;
    await c.git("switch", "-q", "-c", "mine");
  };
  const { said, log } = await c.night("2026-12-04");
  assert.ok(isSwitched && said(/ push waits: this checkout is on mine, not main$/), log);
  assert.deepEqual([pushed(c).length, ledger(c).pendingPush], [1, true], log);
});

test("a branch switch while open pull requests are listed stops the push, and the commits go out the next night", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  const tested = await commit(c, "data/overrides/mine.json");
  write(c.ctx.ledgerPath, { pendingPush: true, tested });
  does.onRun = async (file, args) => {
    if (file !== "gh" || args[0] !== "pr" || args[1] !== "list") return;
    does.onRun = undefined;
    await c.git("switch", "-q", "-c", "mine");
  };
  const { code, said, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.ok(said(/ push waits: this checkout is on mine, not main$/), log);
  assert.deepEqual([pushed(c), c.pulls, ledger(c).pendingPush], [[], [], true]);
  await c.git("switch", "-q", "main");
  const second = await c.night("2026-12-05");
  assert.deepEqual([pushed(c).length, ledger(c).pendingPush], [1, undefined], second.log);
});

test("a branch switch once a repair is judged sound holds the repair and pushes nothing", async (t) => {
  const does = repairable();
  const c = await checkout(t, does);
  before(does, "merge-tree", () => c.git("switch", "-q", "-c", "mine"));
  const { code, said, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.ok(said(/ repair failed: this checkout is on mine, not main; \S+-repair is held$/), log);
  assert.deepEqual([pushed(c), c.pulls], [[], []]);
  assert.equal(await c.git("show", `${BRANCH}-repair:tools/route.mjs`), "// v1");
});

test("a sync that stops the run while refused commits are published moves main nowhere", async (t) => {
  const does = { createFails: true };
  const c = await checkout(t, does);
  const tested = await commit(c, "data/overrides/mine.json");
  write(c.ctx.ledgerPath, { pendingPush: true, heldPublish: true, tested });
  does.beforeGit = async (line) => {
    if (line.startsWith("push origin --delete")) await person(c, { "tools/person.mjs": "//\n" });
    return line.startsWith("rev-list --parents")
      ? { code: 128, stdout: "", stderr: "" }
      : undefined;
  };
  const { code, issue, said, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(issue, NOT_ONE_STEP, log);
  assert.ok(said(/ push waits: this checkout is stuck$/), log);
  assert.equal(await c.git("rev-parse", "main^1"), tested, "the merge stays to be looked at");
  assert.equal(await c.git("branch", "--list", "refresh/*"), "");
  assert.deepEqual([ledger(c).pendingPush, ledger(c).heldPublish], [true, true]);
});

for (const [name, from, to, isMerged] of [
  ["renames a file into the research", "tools/route.mjs", "data/research/route.json", false],
  ["adds research with an accented name", null, "data/research/é ü.json", true],
])
  test(`a waiting branch that ${name} is ${isMerged ? "merged" : "never merged"}`, async (t) => {
    const c = await checkout(t, {});
    const main = await c.head();
    const worktree = `${c.repo}-refresh-2026-12-03`;
    const branch = "refresh/2026-12-03";
    await c.git("worktree", "add", "-q", "-b", branch, worktree);
    if (from) await c.gitIn(worktree, "mv", from, to);
    else write(`${worktree}/${to}`, "{}\n");
    await c.gitIn(worktree, "add", "-A");
    await c.gitIn(worktree, "commit", "-qm", "research");
    write(c.ctx.ledgerPath, { pendingMerge: { branch, worktree, pages: [] } });
    const { code, said, log } = await c.night("2026-12-04");
    assert.equal(code, isMerged ? 0 : 1, log);
    assert.equal(said(/ changes tools\/route\.mjs, outside data\/research\//), !isMerged, log);
    if (isMerged) assert.equal(await c.onMain(to), "{}");
    else assert.equal(await c.head(), main);
  });
