import assert from "node:assert/strict";
import { appendFileSync, chmodSync, existsSync, readFileSync, rmSync, symlinkSync } from "node:fs";
import { test } from "node:test";

import { byCodeUnit } from "../tools/order.mjs";
import { checkout, failing, GUIDE, OK, RESEARCH, repairable } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

const GUARD = [
  "#!/bin/sh",
  "git rev-parse --verify --quiet HEAD >/dev/null || exit 0",
  'if [ "$(git symbolic-ref --quiet --short HEAD)" = main ] &&',
  '  [ "$(git rev-parse --path-format=absolute --git-dir)" = "$(git rev-parse --path-format=absolute --git-common-dir)" ]; then',
  '  echo "guardrails: committing on default branch main in main checkout" >&2',
  "  exit 1",
  "fi",
  "",
].join("\n");
const REFUSE_ALL = '#!/bin/sh\necho "hook: refused" >&2\nexit 1\n';

const QUESTS = "data/overrides/quests.json";
const [GONE, ADDED] = ["data/overrides/gone.json", "data/overrides/added.json"];
const NEW_QUESTS = '{"1":{}}\n';
const OUTPUTS = "refresh/2026-12-04-outputs";
const HELD = "refresh/2026-12-04-data";

const change = (c) => {
  write(`${c.repo}/${QUESTS}`, NEW_QUESTS);
  write(`${c.repo}/${ADDED}`, "{}\n");
  rmSync(`${c.repo}/${GONE}`);
};

async function guarded(t, does = {}) {
  const c = await checkout(t, does, { hook: GUARD, files: { [GONE]: "{}\n" } });
  change(c);
  await assert.rejects(c.git("commit", "-qam", "on main"), /guardrails: committing on default/);
  await c.git("reset", "-q");
  const status = async () => (await c.git("status", "--porcelain")).split("\n").sort();
  const dirty = await status();
  assert.equal(dirty.length, 3);
  return {
    ...c,
    status,
    dirty,
    setHook: (text) => write(`${c.base}/hooks/pre-commit`, text),
    refreshBranches: () => c.git("branch", "--list", "--format=%(refname:short)", "refresh/*"),
    lanes: async () =>
      (await c.git("worktree", "list", "--porcelain")).match(/^worktree .+$/gm).slice(1),
  };
}
const filesAt = async (c, cwd, rev) =>
  (await c.gitIn(cwd, "ls-tree", "-r", "--name-only", rev, "data/overrides")).split("\n");
const assertNeverCommitsHere = (c) =>
  assert.deepEqual(
    c.calls.filter((s) => /^git (commit |switch)/.test(s)),
    [],
    "the main checkout commits nothing and switches to no branch",
  );

test("with the worktree guard on, changed, added and deleted outputs are committed in a linked worktree, come to main here and are published", async (t) => {
  const c = await guarded(t);
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 0, log);
  assertNeverCommitsHere(c);
  assert.equal(await c.onMain(QUESTS), NEW_QUESTS.trim());
  assert.deepEqual(await filesAt(c, c.origin, "main"), [ADDED, QUESTS]);
  assert.equal(await c.head(), await c.gitIn(c.origin, "rev-parse", "main"));
  assert.deepEqual(
    [await c.status(), await c.refreshBranches(), await c.lanes()],
    [[""], "", []],
    "no change, branch or worktree is left",
  );
});

test("with the worktree guard on, outputs that fail the tests are held on their branch and main here stays clean and unmoved", async (t) => {
  const c = await guarded(t, { npm: (main) => (main ? failing("T one") : OK) });
  const before = await c.head();
  const { code, log, issue } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assertNeverCommitsHere(c);
  assert.deepEqual(await filesAt(c, c.repo, HELD), [ADDED, QUESTS], log);
  assert.equal(await c.git("show", `${HELD}:${QUESTS}`), NEW_QUESTS.trim());
  assert.deepEqual([await c.head(), await c.status(), await c.lanes()], [before, [""], []], log);
  assert.equal(await c.git("symbolic-ref", "--short", "HEAD"), "main");
  assert.match(issue, /- `refresh\/2026-12-04-data`/);
});

test("with the worktree guard on, claude's research is committed in its worktree and lands", async (t) => {
  const research = { ...GUIDE, asOf: "2026-12-04" };
  const c = await guarded(t, {
    pages: [{ url: "https://a.example/x", files: [RESEARCH], changed: true }],
    research: (liveDir) => {
      write(`${liveDir}/druid-feral.json`, research);
      return "changed=druid-feral.json facts=asOf";
    },
  });
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 0, log);
  assert.equal(JSON.parse(await c.onMain(RESEARCH)).asOf, "2026-12-04");
  assertNeverCommitsHere(c);
});

test("outputs a hook refuses in the worktree stay uncommitted here, nothing else is left, and the next night publishes them", async (t) => {
  const c = await guarded(t);
  const before = await c.head();
  c.setHook(REFUSE_ALL);
  const first = await c.night("2026-12-04");
  assert.equal(first.code, 1);
  assert.ok(first.said(/ consensus failed: commit exit=1; data\/overrides stays uncommitted$/));
  assert.match(first.log, /hook: refused/);
  assert.deepEqual(
    [await c.head(), await c.status(), await c.refreshBranches(), await c.lanes()],
    [before, c.dirty, "", []],
    first.log,
  );
  c.setHook(GUARD);
  const second = await c.night("2026-12-05");
  assert.equal(second.code, 0, second.log);
  assert.deepEqual(await filesAt(c, c.origin, "main"), [ADDED, QUESTS]);
});

test("held outputs a hook refuses stay in their worktree, and the next night commits them on their branch", async (t) => {
  const c = await guarded(t, { npm: (main) => (main ? failing("T one") : OK) });
  c.setHook(REFUSE_ALL);
  const first = await c.night("2026-12-04");
  assert.equal(first.code, 1);
  assert.match(
    first.log,
    / hold failed: data\/overrides not committed on refresh\/2026-12-04-data/,
  );
  const [lane] = await c.lanes();
  assert.equal(readFileSync(`${lane.slice("worktree ".length)}/${QUESTS}`, "utf8"), NEW_QUESTS);
  assert.deepEqual(await c.status(), [""], "main here keeps its last tested outputs");
  c.setHook(GUARD);
  const second = await c.night("2026-12-05");
  assert.deepEqual(await filesAt(c, c.repo, HELD), [ADDED, QUESTS], second.log);
  assert.deepEqual(await c.lanes(), []);
  assert.match(second.issue, /earlier run held .*`refresh\/2026-12-04-data`/);
});

for (const [name, does, step] of [
  ["tested", {}, "consensus"],
  ["failing", { npm: () => failing("T one") }, "hold"],
])
  test(`${name} outputs stay uncommitted here when git makes no worktree for them`, async (t) => {
    const c = await guarded(t, does);
    await c.git("branch", "refresh");
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, new RegExp(` ${step} failed: .*data/overrides stays uncommitted`));
    assert.deepEqual([await c.status(), await c.lanes()], [c.dirty, []], log);
  });

test("a branch of outputs a cut-off run never brought to main is named on the issue", async (t) => {
  const c = await guarded(t);
  await c.git("branch", OUTPUTS.replace("04", "03"));
  const { issue } = await c.night("2026-12-04");
  assert.match(issue, /earlier run held .*`refresh\/2026-12-03-outputs`/);
});

test("the repair of held outputs starts from their branch", async (t) => {
  let lane;
  const c = await guarded(t, {
    npm: (main) => (main ? failing("T one") : OK),
    repair: (worktree) => {
      lane = [readFileSync(`${worktree}/${QUESTS}`, "utf8"), existsSync(`${worktree}/${GONE}`)];
    },
  });
  await c.night("2026-12-04");
  assert.deepEqual(lane, [NEW_QUESTS, false]);
});

const HERE_ONLY = '{"2":{}}\n';
const inMain = (c, ...commands) =>
  [
    "#!/bin/sh",
    "unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX",
    `cd "${c.repo}"`,
    ...commands,
    "",
  ].join("\n");
const bothWays = [
  ["tested", {}, OUTPUTS, "consensus"],
  ["failing", { npm: (main) => (main ? failing("T one") : OK) }, HELD, "hold"],
];

for (const [name, does, branch, step] of bothWays) {
  test(`${name} outputs whose copy breaks off midway stay whole and uncommitted here, and nothing half copied is left`, async (t) => {
    const c = await guarded(t, does);
    write(`${c.repo}/data/overrides/sub/last.json`, "{}\n");
    const dirty = await c.status();
    const before = await c.head();
    write(`${c.base}/hooks/post-checkout`, "#!/bin/sh\necho x > data/overrides/sub\n");
    chmodSync(`${c.base}/hooks/post-checkout`, 0o755);
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, new RegExp(` ${step} failed: ${branch} has no whole copy: `));
    assert.equal(readFileSync(`${c.repo}/${QUESTS}`, "utf8"), NEW_QUESTS);
    assert.equal(readFileSync(`${c.repo}/${ADDED}`, "utf8"), "{}\n");
    assert.deepEqual(
      [await c.head(), await c.status(), await c.refreshBranches(), await c.lanes()],
      [before, dirty, "", []],
      log,
    );
  });

  test(`a private file only this checkout ignores is never copied with ${name} outputs, nor committed, nor touched`, async (t) => {
    const c = await guarded(t, does);
    const PRIVATE = "data/overrides/private.json";
    write(`${c.repo}/${PRIVATE}`, '{"mine":1}\n');
    appendFileSync(`${c.repo}/.gitignore`, `${PRIVATE}\n`);
    c.setHook(`#!/bin/sh\n[ ! -e ${PRIVATE} ] || { echo "hook: private" >&2; exit 1; }\n`);
    const { log } = await c.night("2026-12-04");
    const [cwd, rev] = step === "hold" ? [c.repo, HELD] : [c.origin, "main"];
    assert.deepEqual(await filesAt(c, cwd, rev), [ADDED, QUESTS], log);
    assert.doesNotMatch(log, /hook: private/);
    assert.equal(readFileSync(`${c.repo}/${PRIVATE}`, "utf8"), '{"mine":1}\n');
    assert.deepEqual(await c.status(), ["M .gitignore"]);
  });

  test(`an edit made here after ${name} outputs were copied stays, and the copy is kept on its branch`, async (t) => {
    const c = await guarded(t, does);
    const before = await c.head();
    c.setHook(inMain(c, `printf '%s' '${HERE_ONLY}' > ${QUESTS}`));
    const { code, log, issue } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, new RegExp(` ${step} failed: .*data/overrides`));
    assert.match(log, /data\/overrides changed here meanwhile/);
    assert.equal(readFileSync(`${c.repo}/${QUESTS}`, "utf8"), HERE_ONLY);
    assert.deepEqual([await c.head(), await c.status()], [before, c.dirty], log);
    assert.equal(await c.git("show", `${branch}:${QUESTS}`), NEW_QUESTS.trim());
    assert.ok(issue.includes(`- \`${branch}\``));
    assert.deepEqual(await c.lanes(), []);
  });

  test(`a switch to another branch while ${name} outputs are committed leaves that branch and its files alone`, async (t) => {
    const c = await guarded(t, does);
    const before = await c.head();
    c.setHook(inMain(c, "git switch -q -c mine"));
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, /this checkout is on mine, not main/);
    assert.equal(await c.git("symbolic-ref", "--short", "HEAD"), "mine");
    assert.deepEqual(
      [await c.git("rev-parse", "main", "mine"), await c.status(), await c.refreshBranches()],
      [`${before}\n${before}`, c.dirty, branch],
      log,
    );
  });

  test(`a commit a person makes on main while ${name} outputs are committed stays, and so do the outputs here`, async (t) => {
    const c = await guarded(t, does);
    c.setHook(
      inMain(
        c,
        `git update-ref refs/heads/main "$(git commit-tree 'HEAD^{tree}' -p HEAD -m person)"`,
      ),
    );
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, /main here has another commit now/);
    assert.equal(await c.git("log", "-1", "--format=%s"), "person");
    assert.equal(readFileSync(`${c.repo}/${QUESTS}`, "utf8"), NEW_QUESTS);
    assert.deepEqual([await c.status(), await c.refreshBranches()], [c.dirty, branch], log);
  });

  const linksNeedNoRight = process.platform !== "win32";
  if (linksNeedNoRight)
    test(`a link among ${name} outputs is refused: nothing is copied, and it stays here`, async (t) => {
      const c = await guarded(t, does);
      symlinkSync("../../tools/route.mjs", `${c.repo}/data/overrides/link.json`);
      const dirty = await c.status();
      const { code, log } = await c.night("2026-12-04");
      assert.equal(code, 1);
      assert.match(log, new RegExp(` ${step} failed: data/overrides/link.json is no plain file; `));
      assert.deepEqual([await c.status(), await c.refreshBranches()], [dirty, ""], log);
    });

  test(`the branch of ${name} outputs stays while its worktree cannot be removed`, async (t) => {
    const c = await guarded(t, does);
    c.setHook('#!/bin/sh\ngit worktree lock "$PWD"\n');
    const { log } = await c.night("2026-12-04");
    assert.match(log, /cleanup worktree remove \S+ exit=128/);
    assert.equal(await c.refreshBranches(), branch);
    assert.equal((await c.lanes()).length, 1);
    if (step === "consensus")
      assert.match(
        log,
        new RegExp(` cleanup failed: ${branch} stays: its worktree is not removed`),
      );
  });
}

test("an edit made here while a repair of held outputs merged is not replaced by them", async (t) => {
  const c = await guarded(
    t,
    repairable(() => write(`${c.repo}/${QUESTS}`, HERE_ONLY)),
  );
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, /outputs are not put back \(exit=1\); they wait there/);
  assert.equal(readFileSync(`${c.repo}/${QUESTS}`, "utf8"), HERE_ONLY);
  assert.equal(await c.git("show", `${HELD}:${QUESTS}`), NEW_QUESTS.trim());
});

test("known lists a refused commit left changed here are committed the next night, though the audit reports no change", async (t) => {
  const KNOWN = "tests/fixtures/route-audit/Horde.known.json";
  let audits = 0;
  const does = {
    audit: () => {
      audits += 1;
      if (audits > 1) return OK;
      write(`${c.repo}/${KNOWN}`, "N1\n");
      return { ...OK, stdout: "held-added Horde route|1\n" };
    },
  };
  const c = await guarded(t, does);
  c.setHook(REFUSE_ALL);
  assert.equal((await c.night("2026-12-04")).code, 1);
  assert.deepEqual(await c.status(), [...c.dirty, ` M ${KNOWN}`].sort(byCodeUnit));
  c.setHook(GUARD);
  const { code, log } = await c.night("2026-12-05");
  assert.equal(code, 0, log);
  assert.equal(audits, 2);
  assert.equal(await c.onMain(KNOWN), "N1");
  assert.deepEqual(await c.status(), [""]);
});
