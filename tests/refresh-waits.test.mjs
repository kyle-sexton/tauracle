import assert from "node:assert/strict";
import { test } from "node:test";

import { gameCloses, LOCK_WAIT_MS, waitForLock } from "../tools/refresh-run.mjs";

test("a run waits for a held lock and takes it when it is free, or gives up after three hours", async () => {
  const held = { ok: false, holder: { pid: 7, since: null } };
  const answers = [held, held, { ok: true }];
  const waited = [];
  const sleep = async (ms) => waited.push(ms);
  const told = [];
  assert.deepEqual(
    await waitForLock((h) => told.push(h.pid), { take: () => answers.shift(), sleep }),
    { ok: true },
  );
  assert.deepEqual([waited.length, told], [2, [7]]);
  waited.length = 0;
  assert.equal((await waitForLock(() => {}, { take: () => held, sleep })).ok, false);
  assert.equal(
    waited.reduce((a, b) => a + b),
    LOCK_WAIT_MS,
  );
});

test("the game counts as closed after a minute without it, so a relog is no chance to rewrite the addon", async () => {
  const seen = [true, false, true, false, false];
  assert.equal(
    await gameCloses(1, { running: () => seen.shift(), now: () => 0, sleep: async () => {} }),
    true,
  );
  assert.deepEqual(seen, []);
  let at = 0;
  assert.equal(
    await gameCloses(180000, {
      running: () => true,
      now: () => at,
      sleep: async (ms) => {
        at += ms;
      },
    }),
    false,
  );
  assert.equal(at, 180000);
});
