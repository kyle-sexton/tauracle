import assert from "node:assert/strict";
import { test } from "node:test";

import { readGlobals } from "../tools/lua.mjs";

test("readGlobals returns the named globals a Lua chunk defines", async () => {
  const globals = await readGlobals(
    'TauracleJournal = { version = 1, entries = { { kind = "load" } } }',
    ["TauracleJournal"],
  );
  assert.deepEqual(globals, { TauracleJournal: { version: 1, entries: [{ kind: "load" }] } });
});

test("readGlobals reports a Lua syntax error instead of returning partial data", async () => {
  await assert.rejects(readGlobals("TauracleJournal = {", ["TauracleJournal"]));
});
