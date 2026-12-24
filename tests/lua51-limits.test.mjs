import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { checkAddon, checkSource, createChecker, literalCount } from "../tools/lua51-limits.mjs";

const addonRoot = join(import.meta.dirname, "..", "addon");

const withUpvalues = (count) => {
  const names = Array.from({ length: count }, (_, i) => `v${i}`);
  return (
    names.map((n, i) => `local ${n} = ${i}`).join("\n") +
    `\nreturn function() return ${names.join(" + ")} end\n`
  );
};

test("a function over the 5.1 upvalue limit is reported, one at the limit is not", async (t) => {
  const lua = await createChecker();
  t.after(() => lua.global.close());
  assert.deepEqual((await checkSource(lua, withUpvalues(60), "ok.lua")).over, []);
  const over = await checkSource(lua, withUpvalues(61), "bad.lua");
  assert.equal(over.upvalues, 61);
  assert.deepEqual(over.over, ["function at line 62: upvalues 61 > 60"]);
});

test("globals are not counted as upvalues, as in 5.1", async (t) => {
  const lua = await createChecker();
  t.after(() => lua.global.close());
  const r = await checkSource(lua, "return function() return print, string, table end", "g.lua");
  assert.equal(r.upvalues, 0);
});

test("a file that does not compile is reported", async (t) => {
  const lua = await createChecker();
  t.after(() => lua.global.close());
  const r = await checkSource(lua, "local x = = 1", "broken.lua");
  assert.match(r.over[0], /^does not compile: /);
});

test("literalCount counts distinct literals and names, and a -- inside a string is not a comment", () => {
  assert.equal(literalCount('local a = "x -- y" -- note\nlocal b = 1, 1, "x -- y"'), 5);
});

test("every file each addon folder loads is within the Lua 5.1 compile limits", async () => {
  const dirs = readdirSync(addonRoot)
    .map((d) => join(addonRoot, d))
    .filter((d) => statSync(d).isDirectory());
  const over = [];
  for (const dir of dirs)
    for (const r of await checkAddon(dir)) for (const o of r.over) over.push(`${r.name}: ${o}`);
  assert.deepEqual(over, []);
});

test("the command keeps its verdict when the reader closes the output early", async () => {
  const command = join(import.meta.dirname, "..", "tools", "lua51-limits.mjs");
  const child = spawn(process.execPath, [command, join(addonRoot, "Tauracle")]);
  child.stdout.destroy();
  const [code] = await once(child, "exit");
  assert.equal(code, 0);
});
