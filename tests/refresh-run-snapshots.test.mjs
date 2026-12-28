import assert from "node:assert/strict";
import { appendFileSync, chmodSync, existsSync, readFileSync, rmSync } from "node:fs";
import { test } from "node:test";

import { HOLD_CHANGE_MAX } from "../tools/refresh-run.mjs";
import { failing, held, KNOWN, knownList, OK, person, repairable } from "./refresh-git-sandbox.mjs";
import {
  ADDED,
  before,
  bothWays,
  commitOnMain,
  editsHere,
  filesAt,
  GONE,
  guarded,
  HELD,
  HERE_ONLY,
  NEW_QUESTS,
  QUESTS,
  quests,
} from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const EXTRA = "data/overrides/extra.json";
const LANDING = "update-ref refs/heads/main";
const lockOf = (c) => `${c.repo}/.git/index.lock`;
const testsOf = (c) => c.calls.filter((s) => s === "npm test");

test("holds that reach the known lists as the outputs are read count against HOLD_CHANGE_MAX", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  write(`${c.repo}/${KNOWN}`, knownList(held(1)));
  before(
    given,
    "status --porcelain -z --untracked-files=all --no-renames -- data/overrides tests/",
    () => write(`${c.repo}/${KNOWN}`, knownList(held(HOLD_CHANGE_MAX + 1))),
  );
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1, log);
  assert.match(log, / audit failed: 26 new held accepts, more than 25/);
  assert.deepEqual([`${await c.onMain(KNOWN)}\n`, c.pulls], [knownList([]), []]);
});

test("a known list that replaced one staged as deleted is refused before its holds are read", async (t) => {
  const c = await guarded(t);
  await c.git("rm", "-q", "--cached", KNOWN);
  appendFileSync(`${c.repo}/.gitignore`, `${KNOWN}\n`);
  write(`${c.repo}/${KNOWN}`, knownList(held(HOLD_CHANGE_MAX + 1)));
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, / audit failed: the known lists are not compared: \S+ is staged as deleted, /);
  assert.deepEqual([testsOf(c), c.pulls, await c.refreshBranches()], [[], [], ""]);
});

for (const [name, act, why] of editsHere)
  test(`${name} made here while npm test fails is neither held nor cleared`, async (t) => {
    let left;
    const c = await guarded(t, {
      npm: async (main) => {
        if (!main) return OK;
        await act(c);
        left = [quests(c), await c.head(), await c.status()];
        return failing("T one");
      },
    });
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.match(log, why);
    assert.deepEqual([quests(c), await c.head(), await c.status()], left, log);
    assert.deepEqual([await c.refreshBranches(), c.pulls], ["", []]);
  });

for (const [name, does, branch, step] of bothWays) {
  const landedIn = (c) => (step === "hold" ? [c.repo, HELD] : [c.origin, "main"]);

  test(`a file that only the new worktree has is not committed with ${name} outputs`, async (t) => {
    const c = await guarded(t, { ...does });
    write(`${c.base}/hooks/post-checkout`, `#!/bin/sh\necho '{}' > ${EXTRA}\n`);
    chmodSync(`${c.base}/hooks/post-checkout`, 0o755);
    const { log } = await c.night("2026-12-04");
    assert.deepEqual(await filesAt(c, ...landedIn(c)), [ADDED, QUESTS], log);
  });

  test(`${name} outputs are refused when a hook adds a file to their commit`, async (t) => {
    const c = await guarded(t, { ...does });
    c.setHook(`#!/bin/sh\necho '{}' > ${EXTRA}\ngit add ${EXTRA}\n`);
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1, log);
    assert.match(log, new RegExp(` ${step} failed: ${branch} does not change exactly `));
    assert.deepEqual([await c.status(), await c.refreshBranches()], [c.dirty, ""], log);
  });

  for (const [what, entry] of [
    ["holds other content", `100644,$(echo '{"3":{}}' | git hash-object -w --stdin)`],
    ["holds a link", `120000,$(git rev-parse :${QUESTS})`],
  ])
    test(`${name} outputs are refused when a hook leaves their files alone but their commit ${what}`, async (t) => {
      const c = await guarded(t, { ...does });
      const head = await c.head();
      c.setHook(`#!/bin/sh\ngit update-index --cacheinfo "${entry},${QUESTS}"\n`);
      const { code, log } = await c.night("2026-12-04");
      assert.deepEqual([code, c.pulls, await c.onMain(QUESTS)], [1, [], "{}"], log);
      assert.match(log, new RegExp(` ${step} failed: ${branch} does not change exactly `));
      assert.deepEqual(
        [await c.head(), await c.status(), await c.refreshBranches(), quests(c)],
        [head, c.dirty, "", NEW_QUESTS],
        log,
      );
    });

  test(`${name} outputs with line ends git converts still count as the same content`, async (t) => {
    const c = await guarded(t, { ...does }, { ".gitattributes": "* text=auto eol=lf\n" });
    write(`${c.repo}/${QUESTS}`, NEW_QUESTS.replaceAll("\n", "\r\n"));
    const { log } = await c.night("2026-12-04");
    const [cwd, rev] = landedIn(c);
    assert.equal(await c.gitIn(cwd, "show", `${rev}:${QUESTS}`), NEW_QUESTS.trim(), log);
  });

  for (const [state, file, act] of [
    ["MM", QUESTS, (path) => write(path, NEW_QUESTS)],
    ["AM", ADDED, (path) => write(path, NEW_QUESTS)],
    ["MD", QUESTS, (path) => rmSync(path)],
  ])
    test(`${name} outputs with a file staged otherwise than it is here (${state}) are refused, and what is staged stays`, async (t) => {
      const c = await guarded(t, { ...does });
      write(`${c.repo}/${file}`, HERE_ONLY);
      await c.git("add", file);
      act(`${c.repo}/${file}`);
      const left = await c.status();
      assert.ok(left.includes(`${state} ${file}`));
      const { code, log } = await c.night("2026-12-04");
      assert.equal(code, 1);
      assert.ok(log.includes(` ${step} failed: ${file} is staged, yet differs from the file here`));
      assert.equal(await c.git("show", `:${file}`), HERE_ONLY.trim());
      assert.deepEqual([await c.status(), await c.refreshBranches(), c.pulls], [left, "", []], log);
    });
}

const switchAway = (c) => c.git("symbolic-ref", "HEAD", "refs/heads/mine");

test("main is moved back while the index is still locked", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  await c.git("branch", "mine");
  const locked = [];
  const look = () => locked.push(existsSync(lockOf(c)));
  before(given, LANDING, () => switchAway(c), look);
  const { log } = await c.night("2026-12-04");
  assert.deepEqual([locked, existsSync(lockOf(c))], [[true], false], log);
  assert.equal(await c.git("rev-parse", "main"), await c.git("rev-parse", "mine"));
});

test("when main cannot be moved back the run stops and says so on the issue", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  await c.git("branch", "mine");
  before(
    given,
    LANDING,
    () => switchAway(c),
    async () => {
      await c.git("symbolic-ref", "HEAD", "refs/heads/main");
      await commitOnMain(c);
    },
  );
  const { code, log, issue } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, / stuck failed: main in the main checkout took in \w{7} but its index did not/);
  assert.match(issue, /main could not be moved back/);
  assert.equal(await c.git("log", "-1", "--format=%s", "main"), "person");
  assert.deepEqual([c.pulls, existsSync(lockOf(c))], [[], false]);
});

for (const [when, command] of [
  ["after the last check", "diff --name-only -z --no-renames"],
  ["right before git writes them", "read-tree -m -u"],
])
  for (const [name, file] of [
    ["an edit", QUESTS],
    ["a new file", ADDED],
    ["an edit of a file they delete", GONE],
  ])
    test(`${name} made here ${when} is not replaced by held outputs, and none of them come back`, async (t) => {
      const given = repairable(() => {
        before(given, command, () => write(`${c.repo}/${file}`, HERE_ONLY));
      });
      const c = await guarded(t, given);
      const { code, log } = await c.night("2026-12-04");
      assert.equal(code, 1);
      assert.match(log, /outputs are not put back \(exit=128\); they wait there/);
      assert.equal(readFileSync(`${c.repo}/${file}`, "utf8"), HERE_ONLY);
      assert.deepEqual(
        [await c.status(), await c.refreshBranches()],
        [[file === ADDED ? `?? ${file}` : `M ${file}`], HELD],
        log,
      );
    });

for (const [name, file] of [
  ["change", QUESTS],
  ["delete", GONE],
])
  for (const command of ["write-tree", "update-index -q --refresh"])
    test(`a file held outputs ${name} stays deleted when it is deleted here as git runs ${command}, and they wait on their branch`, async (t) => {
      const given = repairable(() => {
        before(given, command, () => rmSync(`${c.repo}/${file}`));
      });
      const c = await guarded(t, given);
      const { code, log } = await c.night("2026-12-04");
      assert.equal(code, 1, log);
      assert.ok(!existsSync(`${c.repo}/${file}`), log);
      assert.match(log, /outputs are not put back \(exit=1\); they wait there/);
      assert.ok(log.includes(`${file} was deleted here meanwhile`), log);
      assert.deepEqual([await c.status(), await c.refreshBranches()], [[`D ${file}`], HELD], log);
    });

test("held outputs wait on their branch when a sync makes git ignore one of them", async (t) => {
  const c = await guarded(
    t,
    repairable(async () => {
      const ignored = readFileSync(`${c.repo}/.gitignore`, "utf8");
      await person(c, { ".gitignore": `${ignored}${ADDED}\n` });
    }),
  );
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, /git ignores data\/overrides\/added\.json here now/);
  assert.deepEqual([await c.status(), await c.refreshBranches()], [[""], HELD], log);
});
