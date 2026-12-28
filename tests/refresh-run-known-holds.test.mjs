import assert from "node:assert/strict";
import { test } from "node:test";

import { byCodeUnit } from "../tools/order.mjs";
import { HOLD_CHANGE_MAX } from "../tools/refresh-run.mjs";
import { held, KNOWN, knownList, OK } from "./refresh-git-sandbox.mjs";
import { GUARD, guarded, HELD, REFUSE_ALL } from "./refresh-guarded-checkout.mjs";
import { write } from "./refresh-sandbox.mjs";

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
