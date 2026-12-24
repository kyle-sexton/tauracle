import assert from "node:assert/strict";
import { test } from "node:test";

import { runSpec } from "../tools/lua-spec.mjs";

test("a passing Lua spec reports each case as passed", async () => {
  const results = await runSpec(
    'describe("math", function() it("adds", function() expect(1 + 1).to_equal(2) end) end)',
  );
  assert.deepEqual(results, [{ name: "math adds", ok: true }]);
});

test("a failing Lua spec reports the case with its message", async () => {
  const [result] = await runSpec(
    'describe("math", function() it("adds", function() expect(1 + 1).to_equal(3) end) end)',
  );
  assert.equal(result.ok, false);
  assert.match(result.message, /expected 3, got 2/);
});
