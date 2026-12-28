import assert from "node:assert/strict";
import { basename } from "node:path";
import { test } from "node:test";

import { readLedger } from "../tools/refresh.mjs";
import { checkout, OK } from "./refresh-git-sandbox.mjs";
import { before, commitOnMain, NEW_QUESTS, QUESTS, quests } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

const OLD = ["old", "old", "old"];
const NOT_RELEASED = /, so the new build is not released; the last good build is back$/;
const ledger = (c) => readLedger(c.ctx.ledgerPath);

for (const [name, act, why] of [
  ["a commit", commitOnMain, / data failed: main here has another commit now, /],
  [
    "a branch switch",
    (c) => c.git("switch", "-q", "-c", "mine"),
    / data failed: this checkout is on mine, not main, /,
  ],
])
  for (const isChanged of [false, true])
    test(`${name} made here while the build is planned refuses the build${isChanged ? " and leaves the changed outputs" : ""}`, async (t) => {
      const does = {};
      const c = await checkout(t, does);
      if (isChanged) write(`${c.repo}/${QUESTS}`, NEW_QUESTS);
      let isCompiled = false;
      let tests = 0;
      does.npm = () => {
        tests += 1;
        return OK;
      };
      does.onRun = async (_file, args) => {
        const script = basename(args[0]);
        if (script === "data.mjs") isCompiled = true;
        if (script !== "plan.mjs" || !isCompiled) return;
        does.onRun = undefined;
        await act(c);
      };
      const { code, said, log } = await c.night("2026-12-04");
      assert.equal(code, 1);
      assert.ok(said(why) && said(NOT_RELEASED), log);
      assert.deepEqual([c.build(), ledger(c).tested, tests], [OLD, undefined, 0], log);
      assert.equal(quests(c), isChanged ? NEW_QUESTS : "{}\n");
      assert.equal(await c.git("branch", "--list", "refresh/*"), "");
      assert.deepEqual(c.pulls, []);
    });

test("a commit made here as the tested outputs are committed refuses the build, and the next run publishes both", async (t) => {
  const does = {};
  const c = await checkout(t, does);
  write(`${c.repo}/${QUESTS}`, NEW_QUESTS);
  before(does, "worktree remove", () => commitOnMain(c));
  const { said, log } = await c.night("2026-12-04");
  assert.ok(said(NOT_RELEASED), log);
  assert.deepEqual([c.build(), ledger(c).tested, ledger(c).pendingPush], [OLD, undefined, true]);
  const second = await c.night("2026-12-05");
  assert.equal(second.code, 0, second.log);
  assert.equal(`${await c.onMain(QUESTS)}\n`, NEW_QUESTS);
  assert.equal(ledger(c).pendingPush, undefined);
});

test("a run that starts on another branch builds nothing there, and the next one on main does", async (t) => {
  const c = await checkout(t, {});
  await c.git("switch", "-q", "-c", "mine");
  const { code, issue, said, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.ok(said(/ data skipped: this checkout is on mine, not main$/), log);
  assert.match(issue, /The main checkout is on mine, not main/);
  assert.ok(!c.calls.includes("data.mjs"));
  assert.deepEqual([c.build(), ledger(c).tested], [OLD, undefined]);
  await c.git("switch", "-q", "main");
  const second = await c.night("2026-12-05");
  assert.equal(second.code, 0, second.log);
  assert.equal(c.build()[0], "new");
});
