import assert from "node:assert/strict";
import {
  appendFileSync,
  chmodSync,
  existsSync,
  readFileSync,
  rmSync,
  statSync,
  symlinkSync,
} from "node:fs";
import { test } from "node:test";

import { readLedger } from "../tools/refresh.mjs";
import { once, person, repairable } from "./refresh-git-sandbox.mjs";
import {
  bothWays,
  filesAt,
  GONE,
  guarded,
  HELD,
  HERE_ONLY,
  linksNeedNoRight,
  NEW_QUESTS,
  OUTPUTS,
  QUESTS,
} from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const MOBS = "data/overrides/mobs.json";
const PERSON = ["commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "person"];
const quests = (c) => readFileSync(`${c.repo}/${QUESTS}`, "utf8");
const commitOnMain = async (c) => c.git("update-ref", "refs/heads/main", await c.git(...PERSON));
const before = (does, command, act) => {
  let left = 1;
  does.beforeGit = async (line) => {
    if (!line.startsWith(command) || !left) return;
    left -= 1;
    await act();
  };
};

for (const [name, does, branch, step] of bothWays) {
  test(`a file only this checkout ignores is never read as ${name} outputs when it replaced one staged as deleted`, async (t) => {
    const c = await guarded(t, { ...does });
    await c.git("rm", "-q", "--cached", QUESTS);
    appendFileSync(`${c.repo}/.gitignore`, `${QUESTS}\n`);
    write(`${c.repo}/${QUESTS}`, '{"mine":1}\n');
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.ok(
      log.includes(` ${step} failed: ${QUESTS} is staged as deleted, yet a file is in its place`),
      log,
    );
    assert.deepEqual([await c.refreshBranches(), c.pulls, await c.onMain(QUESTS)], ["", [], "{}"]);
    assert.equal(quests(c), '{"mine":1}\n');
  });

  if (linksNeedNoRight) {
    test(`a linked folder in the new worktree never leads the copy of ${name} outputs back to the files here`, async (t) => {
      const c = await guarded(t, { ...does });
      write(
        `${c.base}/hooks/post-checkout`,
        `#!/bin/sh\nrm -r data/overrides\nln -s "${c.repo}/data/overrides" data/overrides\n`,
      );
      chmodSync(`${c.base}/hooks/post-checkout`, 0o755);
      const { ino } = statSync(`${c.repo}/${QUESTS}`);
      const { code, log } = await c.night("2026-12-04");
      assert.equal(code, 1);
      assert.match(log, new RegExp(` ${step} failed: ${branch} has no whole copy: `));
      assert.match(log, /not reached through plain folders: overrides is none/);
      assert.deepEqual([quests(c), statSync(`${c.repo}/${QUESTS}`).ino], [NEW_QUESTS, ino]);
      assert.deepEqual([await c.status(), await c.refreshBranches()], [c.dirty, ""], log);
    });

    test(`${name} outputs under a folder that became a link are refused`, async (t) => {
      const c = await guarded(t, { ...does }, { "data/overrides/sub/a.json": "{}\n" });
      write(`${c.base}/private/a.json`, '{"mine":1}\n');
      await c.git("rm", "-q", "-r", "--cached", "data/overrides/sub");
      rmSync(`${c.repo}/data/overrides/sub`, { recursive: true });
      symlinkSync(`${c.base}/private`, `${c.repo}/data/overrides/sub`);
      const { code, log } = await c.night("2026-12-04");
      assert.equal(code, 1);
      assert.match(log, new RegExp(` ${step} failed: data/overrides/sub`));
      assert.deepEqual([await c.refreshBranches(), c.pulls], ["", []]);
    });
  }

  test(`what a person stages here after ${name} outputs were copied stays staged`, async (t) => {
    const given = { ...does };
    const c = await guarded(t, given);
    const head = await c.head();
    before(given, "rev-parse --git-path index", async () => {
      write(`${c.repo}/${QUESTS}`, HERE_ONLY);
      await c.git("add", QUESTS);
      write(`${c.repo}/${QUESTS}`, NEW_QUESTS);
    });
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, /data\/overrides changed here meanwhile/);
    assert.equal(await c.git("show", `:${QUESTS}`), HERE_ONLY.trim());
    assert.deepEqual([await c.head(), quests(c)], [head, NEW_QUESTS]);
    assert.equal(await c.refreshBranches(), branch);
  });

  test(`${name} outputs stay as they are here while another git holds the index`, async (t) => {
    const given = { ...does };
    const c = await guarded(t, given);
    const head = await c.head();
    const lock = `${c.repo}/.git/index.lock`;
    before(given, "rev-parse --git-path index", () => write(lock, "theirs"));
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, /the index is not locked: EEXIST/);
    assert.equal(readFileSync(lock, "utf8"), "theirs", "their lock stays");
    assert.deepEqual([await c.head(), await c.status()], [head, c.dirty], log);
    assert.equal(await c.refreshBranches(), branch);
  });
}

for (const [name, act, why] of [
  [
    "an edit",
    (c) => write(`${c.repo}/${QUESTS}`, HERE_ONLY),
    /data\/overrides changed here meanwhile/,
  ],
  ["a staged file", (c) => c.git("add", QUESTS), /data\/overrides changed here meanwhile/],
  ["a commit", commitOnMain, /main here has another commit now/],
  ["a branch switch", (c) => c.git("switch", "-q", "-c", "mine"), /on mine, not main/],
])
  test(`${name} made here while npm test runs is not committed as tested`, async (t) => {
    const given = {};
    const c = await guarded(t, given);
    let left;
    once(given, "npm", async () => {
      await act(c);
      left = [quests(c), await c.head(), await c.status()];
    });
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, why);
    assert.deepEqual([quests(c), await c.head(), await c.status()], left, log);
    assert.deepEqual([await c.refreshBranches(), c.pulls, await c.onMain(QUESTS)], ["", [], "{}"]);
  });

test("a commit made here while no output changed is not recorded as tested", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  await c.git("checkout", "-q", "--", QUESTS, GONE);
  await c.git("clean", "-qf", "data/overrides");
  const tested = await c.head();
  once(given, "npm", () => commitOnMain(c));
  const { log } = await c.night("2026-12-04");
  assert.notEqual(await c.head(), tested);
  assert.equal(readLedger(c.ctx.ledgerPath).tested, tested, log);
});

const LANDING = "update-ref refs/heads/main";

test("a commit that reaches main as the tested outputs land stays, and they wait on their branch", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  before(given, LANDING, () => commitOnMain(c));
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, / consensus failed: main does not take refresh\/2026-12-04-outputs in/);
  assert.equal(await c.git("log", "-1", "--format=%s", "main"), "person");
  assert.deepEqual([await c.status(), await c.refreshBranches()], [c.dirty, OUTPUTS], log);
  assert.ok(!existsSync(`${c.repo}/.git/index.lock`));
});

test("a branch switch as the tested outputs land moves neither branch and stages nothing", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  const head = await c.head();
  before(given, LANDING, () => c.git("symbolic-ref", "HEAD", "refs/heads/mine"));
  await c.git("branch", "mine");
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.deepEqual(
    [await c.git("rev-parse", "main", "mine"), await c.status(), await c.refreshBranches()],
    [`${head}\n${head}`, c.dirty, OUTPUTS],
    log,
  );
});

test("nothing can be staged here while the tested outputs land", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  let refused;
  before(given, LANDING, async () => {
    refused = await c.git("add", QUESTS).catch((error) => error.message);
  });
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 0, log);
  assert.match(refused, /index\.lock/);
  assert.deepEqual([await c.status(), await c.onMain(QUESTS)], [[""], NEW_QUESTS.trim()]);
});

const repairedOnce = (act) => {
  let merges = 0;
  return repairable(async () => {
    merges += 1;
    if (merges === 1) await act();
  });
};

test("held outputs come back file by file: what a sync changed beside them stays", async (t) => {
  const c = await guarded(
    t,
    repairedOnce(() => person(c, { [MOBS]: '{"theirs":1}\n' })),
    { [MOBS]: "{}\n" },
  );
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 0, log);
  assert.deepEqual(
    [await c.onMain(MOBS), await c.onMain(QUESTS)],
    ['{"theirs":1}', NEW_QUESTS.trim()],
  );
  assert.ok(!(await filesAt(c, c.origin, "main")).includes(GONE), "a held deletion comes back too");
  assert.deepEqual([await c.status(), await c.refreshBranches()], [[""], ""], log);
});

test("held outputs a sync changed too wait on their branch", async (t) => {
  const c = await guarded(
    t,
    repairedOnce(() => person(c, { [QUESTS]: '{"theirs":1}\n' })),
  );
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, /data\/overrides\/quests\.json changed on main too/);
  assert.deepEqual([await c.onMain(QUESTS), quests(c)], ['{"theirs":1}', '{"theirs":1}\n']);
  assert.equal(await c.git("show", `${HELD}:${QUESTS}`), NEW_QUESTS.trim());
  assert.deepEqual(await c.status(), [""]);
});

const REPAIR = "refresh/2026-12-04-repair";
for (const [name, branch] of [
  ["repair", REPAIR],
  ["held", HELD],
])
  test(`a commit added to the ${name} branch while the pull request waits outlives the cleanup`, async (t) => {
    let newer;
    const does = repairedOnce(async () => {
      newer = await c.git("commit-tree", `${branch}^{tree}`, "-p", branch, "-m", "newer");
      await c.git("update-ref", `refs/heads/${branch}`, newer);
    });
    const c = await guarded(t, does);
    const { log, issue } = await c.night("2026-12-04");
    assert.equal(await c.git("rev-parse", branch), newer, log);
    assert.equal(await c.refreshBranches(), branch);
    assert.equal(await c.onMain(QUESTS), NEW_QUESTS.trim(), "the pinned outputs still land");
    assert.ok(issue.includes(`- \`${branch}\``), issue);
  });
