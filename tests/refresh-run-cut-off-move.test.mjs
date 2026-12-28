import assert from "node:assert/strict";
import { existsSync, rmSync, utimesSync } from "node:fs";
import { basename, join } from "node:path";
import { test } from "node:test";

import { readLedger } from "../tools/refresh.mjs";
import { checkout, failing, GUIDE, OK, RESEARCH } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

const REFUSES = {
  pages: [{ url: "https://a.example/x", files: [RESEARCH], via: "plain", changed: true }],
  research: (live) => {
    write(join(live, basename(RESEARCH)), { ...GUIDE, asOf: "2026-12-04" });
    return `changed=${basename(RESEARCH)}`;
  },
  npm: (main) => (main ? failing("T one") : OK),
};
const LEFT = /still has files of a move of main from \w{7} to \w{7} that was not finished/;
const ledger = (c) => readLedger(c.ctx.ledgerPath);

async function killedAt(t, command) {
  const does = { ...REFUSES };
  const c = await checkout(t, does);
  const back = await c.head();
  const reached = Promise.withResolvers();
  does.beforeGit = async (line) => {
    if (!command.test(line)) return;
    reached.resolve({ moving: ledger(c).moving, head: await c.head() });
    await new Promise(() => {});
  };
  const ended = c.night("2026-12-04").then(({ log }) => assert.fail(`the run ended: ${log}`));
  const seen = await Promise.race([reached.promise, ended]);
  Object.assign(does, { beforeGit: undefined, pages: [], research: undefined, npm: undefined });
  const hoursAgo = new Date("2026-12-04T06:00:00Z");
  utimesSync(`${c.repo}/.git/index.lock`, hoursAgo, hoursAgo);
  const { pendingMerge, ...left } = ledger(c);
  assert.ok(pendingMerge);
  write(c.ctx.ledgerPath, left);
  return { ...c, back, seen, at: left.refused.at };
}

test("a run killed after main moved back but before its files did leaves a note that stops the next runs", async (t) => {
  const c = await killedAt(t, /^read-tree -m -u [0-9a-f]{40} /);
  const { at, back, seen } = c;
  const moving = { from: at, to: back };
  assert.deepEqual(seen, { moving, head: back }, "it is noted before main moves");
  for (const day of ["2026-12-05", "2026-12-06"]) {
    const { code, issue, log } = await c.night(day);
    assert.equal(code, 1);
    assert.match(issue, LEFT, log);
    assert.deepEqual([ledger(c).moving, ledger(c).refused], [moving, { at, back }]);
    assert.ok(!c.calls.includes("plan.mjs"), "nothing is built on it");
  }
  await c.git("reset", "-q", "--hard");
  const { code, log } = await c.night("2026-12-07");
  assert.deepEqual([code, ledger(c).moving, ledger(c).refused], [0, undefined, undefined], log);
  assert.equal(await c.head(), back);
});

test("a run killed before main moved back is caught up by the next one", async (t) => {
  const c = await killedAt(t, /^update-ref refs\/heads\/main /);
  const { at, back, seen } = c;
  assert.deepEqual(seen, { moving: { from: at, to: back }, head: at });
  const { code, said, log } = await c.night("2026-12-05");
  assert.ok(said(/ recover the move from \w{7} to \w{7} left no file behind$/), log);
  assert.ok(said(/ recover a refused merge is still in; main is back at \w{7}$/), log);
  assert.deepEqual([code, await c.head(), ledger(c).refused], [0, back, undefined], log);
  assert.equal(await c.git("status", "--porcelain"), "");
});

for (const [name, path] of [
  ["alone in a new folder", "tools/new/left.mjs"],
  ["git ignores", "addon/Tauracle_Left/left.lua"],
])
  test(`a file ${name} that a cut-off move left behind stops the run until it is gone`, async (t) => {
    const c = await checkout(t, {});
    const to = await c.head();
    write(`${c.repo}/${path}`, "//\n");
    await c.git("add", "-f", path);
    await c.git("commit", "-qm", "refused");
    const from = await c.head();
    await c.git("reset", "-q", "--soft", to);
    await c.git("reset", "-q");
    write(c.ctx.ledgerPath, { moving: { from, to }, refused: { at: from, back: to } });
    write(`${c.repo}/tools/new/mine.mjs`, "//\n");
    const { issue, log } = await c.night("2026-12-04");
    assert.match(issue, LEFT, log);
    assert.ok(existsSync(`${c.repo}/${path}`));
    rmSync(`${c.repo}/${path}`);
    const second = await c.night("2026-12-05");
    assert.doesNotMatch(second.issue, LEFT);
    assert.deepEqual([ledger(c).moving, ledger(c).refused], [undefined, undefined], second.log);
  });

test("a recovery that breaks off stops the run: nothing is built or published, and the notes stay", async (t) => {
  const c = await checkout(t, {});
  const to = await c.head();
  write(`${c.repo}/data/overrides/mine.json`, "{}\n");
  await c.git("add", "-A");
  await c.git("commit", "-qm", "unpublished");
  const tested = await c.head();
  const left = { moving: { from: tested, to }, pendingPush: true, tested };
  write(c.ctx.ledgerPath, left);
  const lock = `${c.repo}/.git/index.lock`;
  write(`${lock}/not-a-file`, "");
  const hoursAgo = new Date("2026-12-04T01:00:00Z");
  utimesSync(lock, hoursAgo, hoursAgo);
  const { code, issue, said, log } = await c.night("2026-12-04");
  assert.equal(code, 1);
  assert.match(
    issue,
    /could not be looked at or settled, so nothing is built, merged or published/,
  );
  assert.ok(said(/ recover failed: /), log);
  const { moving, pendingPush } = ledger(c);
  assert.deepEqual({ moving, pendingPush, tested: ledger(c).tested }, left);
  assert.ok(!c.calls.some((s) => /^(vendor|plan|data)\.mjs|^npm|^git (push|merge)/.test(s)), log);
  assert.deepEqual([await c.head(), c.pulls], [tested, []]);
});
