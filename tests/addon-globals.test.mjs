import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

const root = join(import.meta.dirname, "..");
const listFile = "addon/Tauracle/Core/ClientApi/Frames.lua";
const [, body] = /^local GLOBALS = \{\n([\s\S]*?)^\}/m.exec(
  readFileSync(join(root, listFile), "utf8"),
);
const listed = new Set([...body.matchAll(/^ {2}(\w+) = /gm)].map((m) => m[1]));

const missingNames = (file, source) =>
  source
    .split("\n")
    .flatMap((line, i) =>
      [...line.matchAll(/[.:]Global\((["'])(\w+)\1\)/g)]
        .filter(([, , name]) => !listed.has(name))
        .map(
          ([, , name]) =>
            `${file}:${i + 1}: ${name} is not in GLOBALS in ${listFile}, so Global returns nil. ` +
            `Correct the spelling, or add the name there and to selene-std.yaml. ` +
            `Building the name from a variable is not a fix.`,
        ),
    );

test("a name that ClientApi.Global does not know is reported with its place", () => {
  const found = missingNames("a.lua", 'api.Global("UIParent")\nif api.Global("Nope") then end');
  assert.deepEqual(
    found.map((m) => m.split(" is not in")[0]),
    ["a.lua:2: Nope"],
  );
});

test("every name the addon asks ClientApi.Global for is in its list", () => {
  const files = globSync("addon/**/*.lua", { cwd: root });
  const sources = files.map((file) => [file, readFileSync(join(root, file), "utf8")]);
  assert.ok(sources.some(([, source]) => source.includes('Global("')));
  const found = sources.flatMap(([file, source]) => missingNames(file, source));
  assert.deepEqual(found, [], found.join("\n"));
});
