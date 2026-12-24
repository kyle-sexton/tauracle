// The route's quest ids (tools/route.mjs routeQuestIds) and the consensus CLI's --quest check. A negative quest id is
// RXPGuides' skip-if-missing form of the same quest (RXPGuides functions.lua turnin and complete: `if id < 0 then
// id = math.abs(id); element.skipIfMissing = true`); the installed Forever guides use it for -414, -2218, -92709,
// -94774, -96408 and -98021.

import assert from "node:assert/strict";
import { test } from "node:test";

import { maxPagesArg, questIdArg } from "../tools/consensus-args.mjs";
import { compileGuideText, routeQuestIds } from "../tools/route.mjs";

const guide = (lines) =>
  compileGuideText(["#name 1-6 Test", "step", ...lines.map((l) => `    ${l}`)].join("\n")).guide;

const SHAPES = [
  {
    shape: "positive id on accept, turnin and complete",
    lines: [".accept 416", ".turnin 1339,2", ".complete 12,1"],
    ids: [12, 416, 1339],
    tally: {},
  },
  {
    shape: "negative turnin id is the same quest",
    lines: [".turnin -414 >>Turn in Stout to Kadrell"],
    ids: [414],
    tally: { negative: 1 },
  },
  {
    shape: "negative turnin id with a reward",
    lines: [".turnin -92709,1"],
    ids: [92709],
    tally: { negative: 1 },
  },
  { shape: "negative accept id", lines: [".accept -2218"], ids: [2218], tally: { negative: 1 } },
  {
    shape: "negative and positive forms of one quest count once",
    lines: [".accept 98021", ".turnin -98021"],
    ids: [98021],
    tally: { negative: 1 },
  },
  {
    shape: "a non-numeric id is no quest",
    lines: [".turnin abc", ".accept 416"],
    ids: [416],
    tally: { invalid: 1 },
  },
  {
    shape: "an empty id is no quest",
    lines: [".accept", ".accept 0"],
    ids: [],
    tally: { invalid: 2 },
  },
];

for (const c of SHAPES) {
  test(`routeQuestIds: ${c.shape}`, () => {
    const tally = {};
    assert.deepEqual(routeQuestIds([guide(c.lines)], tally), c.ids);
    assert.deepEqual(tally, c.tally);
  });
}

test("routeQuestIds sorts ascending across guides and needs no tally", () => {
  assert.deepEqual(
    routeQuestIds([guide([".accept 900"]), guide([".turnin -5", ".accept 30"])]),
    [5, 30, 900],
  );
});

const ARGS = [
  ["30", 30],
  ["414", 414],
  ["abc", null],
  ["0", null],
  ["-414", null],
  ["1.5", null],
  ["", null],
];

for (const [value, id] of ARGS.filter(([, id]) => id !== null)) {
  test(`--quest ${JSON.stringify(value)} is quest ${id}`, () => {
    assert.equal(questIdArg(value), id);
  });
}

for (const [value] of ARGS.filter(([, id]) => id === null)) {
  test(`--quest ${JSON.stringify(value)} is refused, naming the value`, () => {
    assert.throws(
      () => questIdArg(value),
      (e) =>
        e instanceof Error &&
        e.message.includes("--quest") &&
        e.message.includes(JSON.stringify(value)),
    );
  });
}

test("--max-pages is a whole number, no limit when absent, and refused otherwise", () => {
  assert.deepEqual([undefined, "0", "25"].map(maxPagesArg), [Number.POSITIVE_INFINITY, 0, 25]);
  for (const value of ["abc", "", "-1", "1.5", "NaN"])
    assert.throws(() => maxPagesArg(value), /--max-pages needs a whole number/);
});

const TURNINS = [
  {
    shape: "a positive turn-in keeps its reward",
    line: ".turnin 1339,2",
    element: { kind: "turnin", questId: 1339, reward: 2 },
  },
  {
    shape: "a negative turn-in is the quest, skipped when missing",
    line: ".turnin -414",
    element: { kind: "turnin", questId: 414, skipIfMissing: true },
  },
  {
    shape: "a negative turn-in with a reward is skipped when incomplete too, its reward dropped",
    line: ".turnin -92709,1",
    element: { kind: "turnin", questId: 92709, skipIfMissing: true, skipIfIncomplete: true },
  },
];

for (const c of TURNINS) {
  test(`compiled turn-in (RXPGuides functions.lua addon.functions.turnin): ${c.shape}`, () => {
    assert.deepEqual(guide([c.line]).steps[0].elements, [c.element]);
  });
}
