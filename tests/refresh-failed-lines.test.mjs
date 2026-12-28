import assert from "node:assert/strict";
import { test } from "node:test";

import { failedStepLines } from "../tools/refresh/failed-lines.mjs";
import { checkout, OK, RESEARCH } from "./refresh-git-sandbox.mjs";
import { write } from "./refresh-sandbox.mjs";

const at = (line) => `2026-12-27T14:00:00.000Z ${line}`;
const quiet = (n) => Array.from({ length: n }, (_, i) => at(`forever row=${i}`));

test("the lines of a failed step that the log tail lost are kept, with the output under them", () => {
  const lines = [
    "== run 2026-12-27T11:00:00.000Z pid=1",
    at("claude start C:/claude.exe"),
    at("claude exit=1"),
    "  error: Not logged in",
    at("claude failed: 2 page(s) stay pending for the next run"),
    ...quiet(25),
  ];
  assert.deepEqual(failedStepLines(lines, ["claude"], 25), lines.slice(2, 5));
  assert.deepEqual(failedStepLines(lines, [], 25), [], "no failed step, nothing to tell");
  assert.deepEqual(failedStepLines(lines, ["claude"], 40), [], "the tail shows them already");
  assert.deepEqual(failedStepLines(lines, ["branch"], 25), [], "a step the log does not name");
});

test("the output of an earlier start that succeeded is not told as the failure's", () => {
  const lines = [
    at("claude exit=0"),
    "  a full report of a good start",
    at("claude failed: 1 page(s) stay pending for the next run"),
    ...quiet(25),
  ];
  assert.deepEqual(failedStepLines(lines, ["claude"], 25), [lines[2]]);
});

test("no line is told twice: a block the tail starts in the middle of ends where the tail starts", () => {
  const output = Array.from({ length: 30 }, (_, i) => `  line ${i}`);
  const lines = [at("vendor exit=1"), ...output];
  for (const tailLines of [1, 12, 25, 30, 31, 99]) {
    const told = failedStepLines(lines, ["build"], tailLines);
    const tail = lines.slice(-tailLines);
    assert.deepEqual(
      told.filter((l) => tail.includes(l)),
      [],
      `${tailLines} tail lines`,
    );
  }
  assert.deepEqual(failedStepLines(lines, ["build"], 25), [lines[0], ...output.slice(0, 5)]);
});

test("a build failure shows the command that failed, and a long output only its end", () => {
  const output = Array.from({ length: 40 }, (_, i) => `  line ${i}`);
  const lines = [
    at("vendor exit=0"),
    "  fine",
    at("route exit=1"),
    ...output,
    at("build failed: the installed versions are not recorded, so the next run tries again"),
    ...quiet(25),
  ];
  assert.deepEqual(failedStepLines(lines, ["build"], 25), [
    lines[2],
    "  ...",
    ...output.slice(-10),
    lines[43],
  ]);
});

test("the issue of a night whose early claude step failed says why, without this machine's paths", async (t) => {
  const c = await checkout(t, {
    pages: [{ url: "https://a.example/x", files: [RESEARCH], changed: true }],
    claudeCode: 1,
    research: () => `usage limit reached, see ${c.repo}/data/x.log`,
    audit: () => {
      write(`${c.repo}/tests/fixtures/route-audit/Horde.known.json`, "N1\n");
      return {
        ...OK,
        stdout: Array.from({ length: 24 }, (_, i) => `held-added Horde route|${i}`).join("\n"),
      };
    },
  });
  const { issue, code } = await c.night("2026-12-04");
  assert.equal(code, 1);
  const [early, tail] = issue.split("**Log tail**");
  assert.doesNotMatch(tail, /usage limit reached/);
  assert.match(early, /\*\*Failed steps earlier in the log:\*\*\n\n```text\n/);
  assert.match(early, / {2}usage limit reached, see \.\/data\/x\.log\n/);
  assert.match(early, /claude failed: 1 page\(s\) stay pending/);
  assert.ok(!issue.includes(c.repo));
});
