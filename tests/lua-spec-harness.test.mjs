import assert from "node:assert/strict";
import { test } from "node:test";

import { readGlobals } from "../tools/lua.mjs";
import { runSpec } from "../tools/lua-spec.mjs";

test("a failing case reports its message and the next case still runs", async () => {
  const [failure, pass] = await runSpec(`
    describe("math", function()
      it("fails", function() expect(1 + 1).to_equal(3) end)
      it("adds", function() expect(1 + 1).to_equal(2) end)
    end)
  `);
  assert.equal(failure.name, "math fails");
  assert.equal(failure.ok, false);
  assert.match(failure.message, /expected 3, got 2/);
  assert.deepEqual(pass, { name: "math adds", ok: true });
});

test("readGlobals rejects malformed Lua without returning partial data", async () => {
  await assert.rejects(readGlobals("TauracleJournal = {}\nbroken = {", ["TauracleJournal"]));
});
