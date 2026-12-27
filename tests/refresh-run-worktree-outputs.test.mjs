import assert from "node:assert/strict";
import { existsSync, readFileSync, rmSync } from "node:fs";
import { test } from "node:test";

import { checkout, failing, GUIDE, OK, RESEARCH } from "./refresh-git-sandbox.mjs";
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

test("a commit a person makes on main meanwhile stays, and the outputs are uncommitted here again", async (t) => {
  const c = await guarded(t);
  c.setHook(
    `#!/bin/sh\nunset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX\ncd "${c.repo}" && git update-ref refs/heads/main "$(git commit-tree 'HEAD^{tree}' -p HEAD -m person)"\n`,
  );
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, / consensus failed: main does not take refresh\/2026-12-04-outputs in \(exit=/);
  assert.equal(await c.git("log", "-1", "--format=%s"), "person");
  assert.equal(readFileSync(`${c.repo}/${QUESTS}`, "utf8"), NEW_QUESTS);
  assert.deepEqual(
    [await c.status(), await c.refreshBranches(), await c.lanes()],
    [c.dirty, "", []],
    log,
  );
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
