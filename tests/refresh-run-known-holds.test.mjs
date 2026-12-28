import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { test } from "node:test";

import { byCodeUnit } from "../tools/order.mjs";
import { HOLD_CHANGE_MAX } from "../tools/refresh-run.mjs";
import { writeKnownLists } from "../tools/route-audit.mjs";
import { failRename, failRenames } from "./failing-fs.mjs";
import { failing, held, KNOWN, knownList, OK, once } from "./refresh-git-sandbox.mjs";
import { GUARD, guarded, HELD, QUESTS, quests, REFUSE_ALL } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const ALLIANCE = KNOWN.replace("Horde", "Alliance");
const reviewsOf = (c) =>
  c.calls.filter((s) => s.startsWith("gh issue create") && s.includes("threat-hold-review"));

test("known lists a refused commit left changed here are committed and reviewed the next night, though the audit reports no change", async (t) => {
  const added = held(2);
  let audits = 0;
  const does = {
    audit: () => {
      audits += 1;
      if (audits > 1) return OK;
      write(`${c.repo}/${KNOWN}`, knownList(added));
      return { ...OK, stdout: added.map((key) => `held-added Horde ${key}`).join("\n") };
    },
  };
  const c = await guarded(t, does);
  c.setHook(REFUSE_ALL);
  assert.equal((await c.night("2026-12-04")).code, 1);
  assert.deepEqual(await c.status(), [...c.dirty, ` M ${KNOWN}`].sort(byCodeUnit));
  assert.deepEqual(reviewsOf(c), []);
  c.setHook(GUARD);
  const { code, log } = await c.night("2026-12-05");
  assert.equal(code, 0, log);
  assert.equal(audits, 2);
  assert.equal(`${await c.onMain(KNOWN)}\n`, knownList(added));
  assert.deepEqual(await c.status(), [""]);
  const [review, ...more] = reviewsOf(c);
  assert.deepEqual(more, []);
  for (const key of added) assert.ok(review.includes(`- Horde: \`${key}\``), review);
});

for (const [name, before, after, kind] of [
  ["new", [], held(HOLD_CHANGE_MAX + 1), "new"],
  ["dropped", held(HOLD_CHANGE_MAX + 1), [], "dropped"],
])
  for (const playing of [false, true])
    test(`more ${name} holds than HOLD_CHANGE_MAX left in the known lists are refused, though the audit ${playing ? "waits for the game" : "reports no change"}`, async (t) => {
      const c = await guarded(t, {}, { [KNOWN]: knownList(before) });
      write(`${c.repo}/${KNOWN}`, knownList(after));
      const { code, log } = await c.night("2026-12-04", "05:00", { game: () => playing });
      assert.equal(code, 1);
      assert.match(
        log,
        new RegExp(
          ` audit failed: ${HOLD_CHANGE_MAX + 1} ${kind} held accepts, more than ${HOLD_CHANGE_MAX}`,
        ),
      );
      assert.equal(`${await c.onMain(KNOWN)}\n`, knownList(before));
      assert.equal(`${await c.git("show", `${HELD}:${KNOWN}`)}\n`, knownList(after));
      assert.deepEqual([reviewsOf(c), c.pulls], [[], []]);
    });

test("a known list that cannot be read is not published", async (t) => {
  const c = await guarded(t);
  write(`${c.repo}/${KNOWN}`, "{");
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(log, / audit failed: the known lists are not compared: /);
  assert.deepEqual(c.pulls, []);
});

test("holds left in the known lists that the audit takes back count as no change", async (t) => {
  const left = held(HOLD_CHANGE_MAX + 1);
  const c = await guarded(t, {
    audit: () => {
      write(`${c.repo}/${KNOWN}`, knownList([]));
      return { ...OK, stdout: left.map((key) => `held-removed Horde ${key}`).join("\n") };
    },
  });
  write(`${c.repo}/${KNOWN}`, knownList(left));
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 0, log);
  assert.equal(`${await c.onMain(KNOWN)}\n`, knownList([]));
  assert.deepEqual([await c.status(), reviewsOf(c)], [[""], []]);
});

const UNREADABLE = { ...OK, code: 128, stderr: "fatal: the known lists are not readable" };
const readsKnown = (line) =>
  line.startsWith("status ") && line.includes("tests/fixtures/route-audit");

test("nothing is published while git cannot say whether the known lists changed", async (t) => {
  const c = await guarded(t, { beforeGit: (line) => (readsKnown(line) ? UNREADABLE : undefined) });
  write(`${c.repo}/${KNOWN}`, knownList(held(HOLD_CHANGE_MAX + 1)));
  const left = [await c.head(), await c.status(), quests(c)];
  const { code, log } = await c.night("2026-12-04");
  assert.deepEqual([code, c.pulls, await c.onMain(QUESTS)], [1, [], "{}"], log);
  assert.match(log, / audit failed: the known lists are not compared: git status exit=128 fatal: /);
  assert.deepEqual([await c.head(), await c.status(), quests(c)], left, log);
});

test("a known list staged here while npm test runs keeps the tested outputs from landing, though it was unchanged before", async (t) => {
  const given = {};
  const c = await guarded(t, given);
  const staged = knownList(held(1));
  once(given, "npm", async () => {
    write(`${c.repo}/${KNOWN}`, staged);
    await c.git("add", KNOWN);
  });
  const { code, log } = await c.night("2026-12-04");
  assert.deepEqual([code, c.pulls], [1, []], log);
  assert.match(log, / consensus failed: tests\/fixtures\/route-audit changed here meanwhile; /);
  assert.equal(`${await c.git("show", `:${KNOWN}`)}\n`, staged);
});

const knownHere = async (c) => [
  `${await c.git("show", `:${KNOWN}`)}\n`,
  readFileSync(`${c.repo}/${KNOWN}`, "utf8"),
];

test("a failed audit leaves known lists that were staged in part before it as they were, and says why", async (t) => {
  const c = await guarded(t, { audit: () => failing("audit") });
  const mine = [knownList(held(1)), knownList(held(2))];
  write(`${c.repo}/${KNOWN}`, mine[0]);
  await c.git("add", KNOWN);
  write(`${c.repo}/${KNOWN}`, mine[1]);
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.deepEqual(await knownHere(c), mine, log);
  assert.match(log, / audit failed: \S+ is not put back: \S+Horde\.known\.json was changed here /);
});

const auditWriting = (c, names, known) =>
  writeKnownLists(
    c.repo,
    names.map((faction) => ({ faction, was: Buffer.from(knownList([])), known })),
  );

test("an audit that cannot write the second known list leaves both clean when they were clean before it", async (t) => {
  const files = { [ALLIANCE]: knownList([]) };
  const audit = () => {
    assert.throws(() => auditWriting(c, ["Alliance", "Horde"], held(3)), /ENOSPC/);
    return failing("audit");
  };
  const c = await guarded(t, { audit }, files);
  failRenames(t, (to) => (to === join(c.repo, KNOWN) ? "ENOSPC" : null));
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.equal(await c.git("status", "--porcelain", "--", dirname(KNOWN)), "", log);
  assert.doesNotMatch(log, /is not put back/);
});

for (const isStaged of [false, true])
  test(`a known list that was clean before the audit keeps an edit made during it (${isStaged ? "staged" : "not staged"}) when the audit refuses it, and the log says so`, async (t) => {
    const mine = knownList(held(1));
    const audit = async () => {
      write(`${c.repo}/${KNOWN}`, mine);
      if (isStaged) await c.git("add", KNOWN);
      assert.throws(() => auditWriting(c, ["Horde"], held(3)), /changed here meanwhile/);
      return failing("audit");
    };
    const c = await guarded(t, { audit });
    const { code, log } = await c.night("2026-12-04");
    assert.equal(code, 1);
    assert.deepEqual(await knownHere(c), [isStaged ? mine : knownList([]), mine], log);
    assert.match(
      log,
      / audit failed: \S+ is not put back: \S+Horde\.known\.json changed here during /,
    );
  });

test("a failed audit leaves the known lists alone when git could not say whether they were clean before it", async (t) => {
  let audited = false;
  const c = await guarded(t, {
    beforeGit: (line) => (!audited && readsKnown(line) ? UNREADABLE : undefined),
    audit: () => {
      audited = true;
      return failing("audit");
    },
  });
  const mine = knownList(held(1));
  write(`${c.repo}/${KNOWN}`, mine);
  const { code, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.deepEqual(await knownHere(c), [knownList([]), mine], log);
  assert.match(log, / audit failed: \S+ is not put back: git status exit=128 /);
});

const alliance = async (c) => {
  const path = `${c.repo}/${ALLIANCE}`;
  return [
    existsSync(path) && readFileSync(path, "utf8"),
    await c.git("ls-files", "--stage", "--", ALLIANCE),
    await c.git("status", "--porcelain", "--", ALLIANCE),
  ];
};
const firstWrittenOnly = (repo) => () => {
  write(`${repo()}/${ALLIANCE}`, knownList(held(3)));
  return failing("audit");
};
const IN_HEAD = { [ALLIANCE]: knownList([]) };

for (const [state, files, act] of [
  ["MM", IN_HEAD, (path) => write(path, knownList(held(2)))],
  ["AM", {}, (path) => write(path, knownList(held(2)))],
  ["MD", IN_HEAD, (path) => rmSync(path)],
])
  test(`the audit does not run on known lists when one is staged in part (${state}), so a failed second write cannot take what is not staged`, async (t) => {
    const c = await guarded(t, { audit: firstWrittenOnly(() => c.repo) }, files);
    write(`${c.repo}/${ALLIANCE}`, knownList(held(1)));
    await c.git("add", ALLIANCE);
    act(`${c.repo}/${ALLIANCE}`);
    const left = await alliance(c);
    assert.equal(left[2], `${state} ${ALLIANCE}`);
    const { code, log } = await c.night("2026-12-04");
    assert.deepEqual([code, c.calls.includes("route-audit.mjs"), c.pulls], [1, false, []], log);
    assert.deepEqual(await alliance(c), left, log);
    assert.match(
      log,
      /Alliance\.known\.json is staged, yet differs from the file here; the audit /,
    );
  });

test("the audit does not run on known lists when one replaced a list staged as deleted", async (t) => {
  const c = await guarded(t, { audit: firstWrittenOnly(() => c.repo) }, IN_HEAD);
  await c.git("rm", "-q", "--cached", ALLIANCE);
  write(`${c.repo}/${ALLIANCE}`, knownList(held(2)));
  const left = await alliance(c);
  const { code, log } = await c.night("2026-12-04");
  assert.deepEqual([code, c.calls.includes("route-audit.mjs")], [1, false], log);
  assert.deepEqual(await alliance(c), left, log);
});

test("the audit does not run while git cannot say whether the known lists changed", async (t) => {
  const c = await guarded(t, {
    beforeGit: (line) => (readsKnown(line) ? UNREADABLE : undefined),
    audit: firstWrittenOnly(() => c.repo),
  });
  const { code, log } = await c.night("2026-12-04");
  assert.deepEqual([code, c.calls.includes("route-audit.mjs")], [1, false], log);
  assert.ok(!existsSync(`${c.repo}/${ALLIANCE}`));
});

for (const [state, stage] of [
  ["M", () => {}],
  ["M ", (c) => c.git("add", ALLIANCE)],
])
  test(`a changed first known list (${stage.length ? "staged" : "not staged"}) keeps its bytes when the audit cannot write the second`, async (t) => {
    const before = [ALLIANCE, KNOWN].map(() => knownList(held(1)));
    const audit = () => {
      const lists = ["Alliance", "Horde"].map((faction, i) => ({
        faction,
        was: Buffer.from(before[i]),
        known: held(3),
      }));
      assert.throws(() => writeKnownLists(c.repo, lists), /EIO/);
      return failing("audit");
    };
    const c = await guarded(t, { audit }, IN_HEAD);
    write(`${c.repo}/${ALLIANCE}`, before[0]);
    write(`${c.repo}/${KNOWN}`, before[1]);
    await stage(c);
    const left = await alliance(c);
    assert.ok(left[2].startsWith(state));
    failRename(t, join(c.repo, KNOWN));
    const { code, log } = await c.night("2026-12-04");
    assert.deepEqual([code, c.calls.includes("route-audit.mjs")], [1, true], log);
    assert.deepEqual(await alliance(c), left, log);
    assert.equal(readFileSync(`${c.repo}/${KNOWN}`, "utf8"), before[1]);
    assert.equal(readdirSync(dirname(`${c.repo}/${KNOWN}`)).length, 2);
  });
