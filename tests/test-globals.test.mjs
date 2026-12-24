import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

const root = join(import.meta.dirname, "..");
const globalsFile = "selene-std.yaml";
const declared = [
  ...readFileSync(join(root, globalsFile), "utf8").matchAll(/^ {2}([A-Za-z_][\w.]*):/gm),
].map((m) => m[1]);

const isWithin = (path, parent) => path === parent || path.startsWith(`${parent}.`);
const isDeclared = (path) => declared.some((d) => isWithin(d, path) || isWithin(path, d));

function undeclaredStubs(file, source) {
  return source
    .split("\n")
    .flatMap((line, i) =>
      [...line.matchAll(/\bTestGlobals(?:\.|\[["'])([A-Za-z_][\w.]*)/g)]
        .filter(([, path]) => !isDeclared(path))
        .map(
          ([, path]) =>
            `${file}:${i + 1}: TestGlobals.${path} is not declared in ${globalsFile}. ` +
            `Correct the spelling, or, if the game has this name, declare it there with its real args or fields. ` +
            `Building the name from a variable, or declaring it as "any: true", is not a fix.`,
        ),
    );
}

test("a stub under an unknown global or field name is reported with its place", () => {
  const found = undeclaredStubs(
    "a.spec.lua",
    [
      "ns.TestGlobals.GetQuestLogTitle, ns.TestGlobals.UnitNames = nil, nil",
      "ns.TestGlobals.C_QuestLog.GetInfos = nil",
      'ns.TestGlobals["GetClock"] = nil',
    ].join("\n"),
  );
  assert.deepEqual(
    found.map((m) => m.split(" is not declared")[0]),
    [
      "a.spec.lua:1: TestGlobals.UnitNames",
      "a.spec.lua:2: TestGlobals.C_QuestLog.GetInfos",
      "a.spec.lua:3: TestGlobals.GetClock",
    ],
  );
});

test("every global a Lua spec stubs through TestGlobals is declared", () => {
  const found = globSync("tests/**/*.lua", { cwd: root }).flatMap((file) =>
    undeclaredStubs(file, readFileSync(join(root, file), "utf8")),
  );
  assert.deepEqual(found, [], found.join("\n"));
});
