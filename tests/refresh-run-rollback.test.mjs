import assert from "node:assert/strict";
import { existsSync, readFileSync, rmSync, statSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import { test } from "node:test";

import { changeLockedIndex } from "../tools/refresh/index-lock.mjs";
import { readLedger } from "../tools/refresh.mjs";
import {
  checkout,
  failing,
  GUIDE,
  held,
  KNOWN,
  knownList,
  OK,
  person,
  RESEARCH,
} from "./refresh-git-sandbox.mjs";
import { before, commitOnMain, QUESTS } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const KNOWN_DIR = dirname(KNOWN);
const ALLIANCE = KNOWN.replace("Horde", "Alliance");
const [GONE, NOTES, ADDED, INTENDED] = ["gone", "notes", "added", "intended"].map(
  (n) => `${KNOWN_DIR}/${n}.json`,
);
const [STAGED, HERE] = [knownList(held(1)), knownList(held(2))];
const UNDER_NEWER = /main still has the refused merge \w{7} under newer commits/;

const read = (c, path) =>
  existsSync(`${c.repo}/${path}`) ? readFileSync(`${c.repo}/${path}`, "utf8") : "gone";
const pushed = (c) =>
  c.calls.flatMap((s) => s.match(/^git push origin ([0-9a-f]{40}):refs\/heads\//)?.[1] ?? []);
const override = (name) => `data/overrides/${name}.json`;
const commit = async (c, name) => {
  write(`${c.repo}/${override(name)}`, "{}\n");
  await c.git("add", override(name));
  await c.git("commit", "-qm", name);
  return c.head();
};
const newResearch = () => ({
  pages: [{ url: "https://a.example/x", files: [RESEARCH], via: "plain", changed: true }],
  research: (live) => {
    write(join(live, basename(RESEARCH)), { ...GUIDE, asOf: "2026-12-04" });
    return `changed=${basename(RESEARCH)}`;
  },
});

test("a refused merge goes out and leaves what is staged or edited in the known lists as it was", async (t) => {
  const does = { ...newResearch(), npm: (main) => (main ? failing("T one") : OK) };
  const files = Object.fromEntries([ALLIANCE, GONE, NOTES].map((f) => [f, knownList([])]));
  const c = await checkout(t, does, { files });
  const good = await c.head();
  for (const path of [KNOWN, ALLIANCE, ADDED]) write(`${c.repo}/${path}`, STAGED);
  rmSync(`${c.repo}/${GONE}`);
  await c.git("add", "--", KNOWN_DIR);
  for (const path of [KNOWN, NOTES]) write(`${c.repo}/${path}`, HERE);
  write(`${c.repo}/${INTENDED}`, HERE);
  await c.git("add", "-N", INTENDED);
  const here = async () => [
    await c.git("status", "--porcelain", "--", KNOWN_DIR),
    await c.git("ls-files", "--stage", "--", KNOWN_DIR),
    await c.git("diff", "--cached", "--name-status", "--", KNOWN_DIR),
    ...[KNOWN, ALLIANCE, ADDED, NOTES].map((path) => read(c, path)),
  ];
  const mine = await here();
  const { said, log } = await c.night("2026-12-04");
  assert.ok(said(/ merge failed: tests fail after the merge; main is back at \w+; /), log);
  assert.equal(await c.head(), good);
  assert.deepEqual(await here(), mine, log);
});

test("a refused merge that changed a known list edited here since stays in with the edit, and the run stops", async (t) => {
  const c = await checkout(t, {});
  const back = await c.head();
  write(`${c.repo}/${KNOWN}`, STAGED);
  await c.git("commit", "-qam", "refused");
  const at = await c.head();
  write(c.ctx.ledgerPath, { refused: { at, back } });
  write(`${c.repo}/${KNOWN}`, HERE);
  const { code, issue, log } = await c.night("2026-12-04");
  assert.deepEqual([await c.head(), read(c, KNOWN)], [at, HERE], log);
  assert.equal(code, 1);
  assert.match(issue, /still has a merge the run refused/);
  assert.deepEqual(readLedger(c.ctx.ledgerPath).refused, { at, back });
});

test("a commit made here while the merged research is tested is published only once it is tested too", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const tested = [];
  let mine;
  does.npm = async (main) => {
    if (!main) return OK;
    tested.push(await c.head());
    mine ??= await commit(c, "mine");
    return OK;
  };
  const { log } = await c.night("2026-12-04");
  assert.deepEqual(pushed(c), [mine], log);
  assert.ok(tested.includes(mine), "npm test ran on the published commit");
});

test("a commit made here while unpublished commits are tested is published only once it is tested too", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  await commit(c, "unpushed");
  write(c.ctx.ledgerPath, { pendingPush: true });
  const tested = [];
  const last = "during the test before the publish";
  const names = ["during the test of the build", last];
  does.npm = async () => {
    tested.push(await c.head());
    if (names.length) await commit(c, names.shift());
    return OK;
  };
  const { log } = await c.night("2026-12-04");
  assert.equal(tested.length, 3, log);
  assert.deepEqual(pushed(c), [tested[2]], log);
  assert.equal(await c.onMain(override(last)), "{}");
});

test("a commit made here while merged research fails its tests is not taken out with the merge", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const back = await c.head();
  let at;
  let mine;
  does.npm = async (main) => {
    if (!main) return OK;
    at ??= await c.head();
    mine ??= await commit(c, "mine");
    return failing("T one");
  };
  const { issue, log } = await c.night("2026-12-04");
  assert.equal(await c.head(), mine, log);
  assert.match(issue, UNDER_NEWER);
  assert.deepEqual(readLedger(c.ctx.ledgerPath).refused, { at, back });
  const second = await c.night("2026-12-05");
  assert.equal(await c.head(), mine, second.log);
});

test("a commit made here while origin's new commits fail their tests is not taken out with them", async (t) => {
  const does = { createFails: true };
  const c = await checkout(t, does);
  const back = await commit(c, "unpushed");
  write(c.ctx.ledgerPath, { pendingPush: true, tested: back });
  before(does, "push origin --delete", () => person(c, { "tools/person.mjs": "//\n" }));
  let at;
  let mine;
  does.npm = async () => {
    at ??= await c.head();
    mine ??= await commit(c, "mine");
    return failing("T one");
  };
  const { issue, log } = await c.night("2026-12-04");
  assert.equal(await c.head(), mine, log);
  assert.match(issue, UNDER_NEWER);
  assert.deepEqual(readLedger(c.ctx.ledgerPath).refused, { at, back });
});

const ledger = (c) => readLedger(c.ctx.ledgerPath);
const failsHere = () => ({ ...newResearch(), npm: (main) => (main ? failing("T one") : OK) });
const MOVE = "update-ref refs/heads/main";
const MOVES_FILES = /^read-tree -m -u [0-9a-f]{40} /;
const whole = (c) => c.git("status", "--porcelain");

test("a branch made at the refused merge and switched to while it is tested is not moved, and the merge goes out once main is back", async (t) => {
  const does = newResearch();
  const c = await checkout(t, does);
  const good = await c.head();
  does.npm = async (main) => {
    if (!main) return OK;
    if ((await c.git("symbolic-ref", "--short", "HEAD")) === "main")
      await c.git("switch", "-q", "-c", "mine");
    return failing("T one");
  };
  const { code, issue, log } = await c.night("2026-12-04");
  const [mine, main] = (await c.git("rev-parse", "mine", "main")).split("\n");
  assert.equal(code, 1);
  assert.equal(mine, main, log);
  assert.notEqual(main, good);
  assert.deepEqual(ledger(c).refused, { at: main, back: good });
  assert.match(issue, /still has the refused merge \w{7}, and the main checkout is on mine/);
  await c.git("switch", "-q", "main");
  Object.assign(does, { pages: [], research: undefined, npm: undefined });
  const second = await c.night("2026-12-05");
  assert.deepEqual([await c.head(), await c.git("rev-parse", "mine")], [good, mine], second.log);
  assert.equal(ledger(c).refused, undefined);
});

for (const [name, act, why] of [
  ["a commit", commitOnMain, /may have moved only in part from \w{7} to \w{7}/],
  [
    "a branch switch",
    async (c) => {
      await c.git("branch", "mine");
      await c.git("symbolic-ref", "HEAD", "refs/heads/mine");
    },
    /still has the refused merge \w{7}, and the main checkout is on mine/,
  ],
])
  test(`${name} that lands as a refused merge is taken out stops it: no branch, file or note is lost`, async (t) => {
    const does = failsHere();
    const c = await checkout(t, does);
    let left;
    before(does, MOVE, async () => {
      const at = await c.head();
      await act(c);
      left = [await c.git("rev-parse", "HEAD", "main"), await whole(c), at];
    });
    const { code, issue, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.deepEqual(
      [await c.git("rev-parse", "HEAD", "main"), await whole(c), ledger(c).refused.at],
      left,
      log,
    );
    assert.match(issue, why);
    assert.ok(!existsSync(`${c.repo}/.git/index.lock`));
  });

const stopsMove = (does, act) => {
  does.beforeGit = async (line) => {
    if (!MOVES_FILES.test(line)) return undefined;
    does.beforeGit = undefined;
    await act?.();
    return { code: 128, stdout: "", stderr: "fatal: no file today" };
  };
};

test("a refused merge whose files git does not take out stays in whole, the run stops, and the next one takes it out", async (t) => {
  const does = failsHere();
  const c = await checkout(t, does);
  const back = await c.head();
  write(`${c.repo}/${ADDED}`, STAGED);
  await c.git("add", ADDED);
  stopsMove(does);
  const { code, log } = await c.night("2026-12-04");
  const at = await c.head();
  assert.equal(code, 1);
  assert.notEqual(at, back);
  assert.deepEqual([ledger(c).refused, await whole(c)], [{ at, back }, `A  ${ADDED}`], log);
  assert.ok(!c.calls.includes("route-audit.mjs"), "nothing is built on it");
  Object.assign(does, { pages: [], research: undefined, npm: undefined });
  const second = await c.night("2026-12-05");
  assert.deepEqual([await c.head(), await whole(c)], [back, `A  ${ADDED}`], second.log);
  assert.equal(ledger(c).refused, undefined);
});

test("a refused merge taken out only in part keeps its note and stops every run until its files are looked at", async (t) => {
  const does = failsHere();
  const c = await checkout(t, does);
  const back = await c.head();
  stopsMove(does, () => commitOnMain(c));
  const first = await c.night("2026-12-04");
  const { refused, moving } = ledger(c);
  assert.deepEqual([refused.back, moving], [back, { from: refused.at, to: back }], first.log);
  assert.match(first.issue, /moved only in part from \w{7} to \w{7}/);
  assert.equal(await c.git("rev-parse", "HEAD^"), back, "the commit made meanwhile stays");
  Object.assign(does, { pages: [], npm: undefined });
  const second = await c.night("2026-12-05");
  assert.equal(second.code, 1);
  assert.match(second.issue, /still has files of a move of main from/);
  assert.deepEqual([ledger(c).refused, ledger(c).moving], [refused, moving]);
  await c.git("reset", "-q", "--hard");
  const third = await c.night("2026-12-06");
  assert.deepEqual(
    [third.code, ledger(c).refused, ledger(c).moving],
    [0, undefined, undefined],
    third.log,
  );
});

const NOTE_EDITS = [
  ["staged", async (c) => c.git("add", NOTES), `M  ${NOTES}`],
  ["unstaged", async () => {}, `M ${NOTES}`],
  ["untracked", async () => {}, `?? ${NOTES}`],
];
for (const [name, act, state] of NOTE_EDITS)
  for (const later of ["committed", "held"])
    test(`a file of the owner beside the known lists (${name}) stays as it is when outputs are ${later} after a rollback`, async (t) => {
      const does = newResearch();
      let runs = 0;
      does.npm = (main) => {
        if (!main) return OK;
        runs += 1;
        return runs === 1 || later === "held" ? failing("T one") : OK;
      };
      does.audit = (main) => {
        if (main) write(`${c.repo}/${KNOWN}`, STAGED);
        return OK;
      };
      const files = name === "untracked" ? {} : { [NOTES]: knownList([]) };
      const c = await checkout(t, does, { files });
      write(`${c.repo}/${NOTES}`, HERE);
      write(`${c.repo}/${QUESTS}`, '{"1":{}}\n');
      await act(c);
      const index = await c.git("ls-files", "--stage", "--", NOTES);
      const { said, log } = await c.night("2026-12-04");
      assert.ok(said(/ merge failed: tests fail after the merge; /), log);
      assert.deepEqual(
        [await whole(c), await c.git("ls-files", "--stage", "--", NOTES), read(c, NOTES)],
        [state, index, HERE],
        log,
      );
      const [cwd, rev] =
        later === "held" ? [c.repo, "refresh/2026-12-04-data"] : [c.origin, "main"];
      const at = (path) => c.gitIn(cwd, "show", `${rev}:${path}`).catch(() => "absent");
      assert.deepEqual(
        [await at(QUESTS), `${await at(KNOWN)}\n`, await at(NOTES)],
        ['{"1":{}}', STAGED, name === "untracked" ? "absent" : knownList([]).trim()],
        log,
      );
    });

for (const [name, runs] of [
  ["plan.mjs", (_file, args) => basename(args[0]) === "plan.mjs"],
  ["npm test", (file) => file === "npm"],
])
  test(`a commit that lands as ${name} starts on merged research leaves the merge untested, and is tested itself`, async (t) => {
    const does = newResearch();
    const c = await checkout(t, does);
    const tested = [];
    let mine;
    let merged;
    does.onRun = async (file, args, { cwd }) => {
      if (cwd !== c.repo || mine || !ledger(c).refused || !runs(file, args)) return;
      merged = await c.head();
      mine = await commit(c, "mine");
    };
    does.npm = async (main) => {
      if (main) tested.push([await c.head(), ledger(c).tested]);
      return OK;
    };
    const { log } = await c.night("2026-12-04");
    assert.ok(merged && mine !== merged, log);
    assert.deepEqual(pushed(c), [mine], log);
    assert.ok(tested.some(([head]) => head === mine));
    assert.ok(!tested.some(([, mark]) => mark === merged), "the merge never counts as tested");
  });

for (const [name, act] of [
  ["commits that keep coming", (c, n) => commit(c, `mine-${n}`)],
  ["a branch switch", (c, n) => n === 1 && c.git("switch", "-q", "-c", "mine")],
])
  test(`${name} while unpublished commits are tested: nothing counts as tested or is published`, async (t) => {
    const does = {};
    const c = await checkout(t, does);
    await commit(c, "unpushed");
    write(c.ctx.ledgerPath, { pendingPush: true });
    let n = 0;
    does.npm = async () => {
      n += 1;
      await act(c, n);
      return OK;
    };
    const { code, log } = await c.night("2026-12-04");
    assert.deepEqual([code, pushed(c)], [1, []], log);
    assert.deepEqual([ledger(c).tested, ledger(c).pendingPush], [undefined, true]);
  });

const outputs = (c) => write(`${c.repo}/${QUESTS}`, '{"1":{}}\n');
const originMain = (c) => c.gitIn(c.origin, "rev-parse", "main");

test("a commit that lands as main here joins origin's is not marked as tested", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  outputs(c);
  does.beforeGit = async (line) => {
    if (!MOVES_FILES.test(line)) return;
    does.beforeGit = undefined;
    await commitOnMain(c);
  };
  const { log } = await c.night("2026-12-04");
  assert.equal(await c.git("rev-parse", "HEAD^"), await originMain(c), log);
  assert.equal(ledger(c).tested, await originMain(c));
});

test("a commit that lands before main here joins origin's stays, and is joined and published the next night", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  outputs(c);
  let mine;
  before(does, MOVE, undefined, async () => {
    await commitOnMain(c);
    mine = await c.head();
  });
  const first = await c.night("2026-12-04");
  assert.equal(first.code, 1);
  assert.ok(mine, first.log);
  assert.equal(await c.head(), mine, first.log);
  assert.equal(ledger(c).published, await c.git("rev-parse", `${mine}^`));
  assert.notEqual(ledger(c).tested, mine);
  const second = await c.night("2026-12-05");
  assert.equal(second.code, 0, second.log);
  assert.equal(await c.git("log", "-1", "--format=%s", mine), "person");
  assert.equal(ledger(c).published, undefined);
});

for (const isRaced of [true, false])
  test(`commits held aside after two refused nights ${isRaced ? "stay when another lands meanwhile" : "leave what is staged here"}`, async (t) => {
    const does = { checks: () => "failure" };
    const c = await checkout(t, does);
    outputs(c);
    await c.night("2026-12-04");
    const held = await c.head();
    write(`${c.repo}/${ADDED}`, STAGED);
    await c.git("add", ADDED);
    if (isRaced) before(does, MOVE, () => commitOnMain(c));
    const { code, log } = await c.night("2026-12-05");
    assert.equal(code, 1);
    const branches = await c.git("branch", "--list", "--format=%(refname:short)", "refresh/*");
    assert.deepEqual(
      [await whole(c), branches, ledger(c).pendingPush],
      [`A  ${ADDED}`, "refresh/2026-12-05-push", isRaced ? true : undefined],
      log,
    );
    assert.equal(await c.git("rev-parse", isRaced ? "HEAD^" : branches), held);
    if (!isRaced) assert.equal(await c.head(), await originMain(c));
  });

for (const [name, line] of [
  ["the fetch", "fetch origin"],
  ["the start of the merge", "merge --no-edit"],
])
  test(`a commit made here at ${name} that brings origin's new commits in outlives their rollback`, async (t) => {
    const does = { createFails: true, npm: () => failing("T one") };
    const c = await checkout(t, does);
    const tested = await commit(c, "unpushed");
    write(c.ctx.ledgerPath, { pendingPush: true, tested });
    let mine;
    let isRetry = false;
    does.beforeGit = async (command) => {
      if (command.startsWith("push origin --delete")) {
        isRetry = true;
        await person(c, { "tools/person.mjs": "//\n" });
      } else if (isRetry && !mine && command.startsWith(line)) mine = await commit(c, "mine");
    };
    const { said, log } = await c.night("2026-12-04");
    assert.ok(said(/ sync 1 new commit\(s\) of origin\/main \(merge commit\)$/), log);
    assert.ok(said(/ push failed: tests fail with origin's new commits; /), log);
    assert.deepEqual([await c.head(), await c.git("rev-parse", "HEAD^")], [mine, tested], log);
    assert.equal(await whole(c), "");
    assert.equal(ledger(c).refused, undefined);
  });

test("the locked copy of the index is never newer than the index, so git still finds an edit made as it was written", async (t) => {
  const c = await checkout(t, {});
  const index = `${c.repo}/.git/index`;
  const times = [];
  const changed = await changeLockedIndex(index, async ({ GIT_INDEX_FILE }) => {
    times.push(statSync(GIT_INDEX_FILE).mtimeMs, statSync(index).mtimeMs);
    return OK;
  });
  assert.equal(changed.code, 0);
  assert.ok(times[0] <= times[1], times.join(" "));
});
