import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { readGlobals } from "../tools/lua.mjs";
import { OUT, readNextStep, seedLua, stripComments } from "../tools/nextstep.mjs";
import { byCodeUnit } from "../tools/order.mjs";

const fixture = join(import.meta.dirname, "fixtures", "nextstep", "QuestRoute");
const readSeed = async (text) =>
  (
    await readGlobals(
      `local ns = { Boot = { Step = function() end } }\nassert(load(${JSON.stringify(text)}))(nil, ns)\n__seed = ns.NextStepSeed`,
      ["__seed"],
    )
  ).__seed;

test("comments go, quotes inside strings stay", () => {
  assert.equal(
    stripComments("a = \"x -- y\" -- the Ogre's camp\nb = 1 --[[ c's ]] c = 2"),
    'a = "x -- y" \nb = 1  c = 2',
  );
});

test("the seed keeps placed objective spots and drops tricky-only and non-objective keys, without running the files", async () => {
  const seed = await readNextStep(fixture);
  assert.equal(seed.version, "9.9.9");
  assert.deepEqual(Object.keys(seed.spots).sort(byCodeUnit), ["100:o1", "100:o2", "200:o1"]);
  assert.deepEqual(seed.spots["100:o1"], {
    x: 10.5,
    y: -20.25,
    inst: 0,
    zone: 40,
    sub: "Fake Cave",
  });
  assert.deepEqual(seed.spots["100:o2"], { x: 11, y: -21, inst: 0, zone: 40 });
  assert.equal(seed.dropped, 2);
  assert.deepEqual(seed.entrances, {
    "Fake Cave": [
      { x: 30, y: -40, inst: 0 },
      { x: 31, y: -41, inst: 0 },
    ],
  });
  assert.deepEqual(seed.notes, { "100:o1": "Up the hill, not in the pit" });
  assert.equal(seed.ports.length, 2);
  assert.deepEqual(seed.ports[0].to, ["Dock B"]);
  assert.deepEqual(
    seed.crossings.map((c) => [c.a, c.b, c.zone]),
    [
      [12, 40, 40],
      [490, 1377, 490],
    ],
  );
});

test("the generated Lua hands the same seed to the addon and ends with its boot step", async () => {
  const seed = await readNextStep(fixture);
  const text = seedLua(seed);
  assert.ok(text.trimEnd().endsWith('ns.Boot:Step("Sources\\\\NextStep\\\\Data.lua")'));
  const __seed = await readSeed(text);
  assert.deepEqual(__seed.spots["200:o1"], {
    x: 5,
    y: 6,
    inst: 2991,
    zone: 16593,
    sub: "Far Highlands",
  });
  assert.equal(__seed.crossings[1].b, 1377);
});

test("the committed seed parses and holds the shipped release", async () => {
  const text = readFileSync(OUT, "utf8");
  const __seed = await readSeed(text);
  assert.ok(Object.keys(__seed.spots).length > 100, "spots");
  assert.ok(__seed.ports.length > 0 && __seed.crossings.length > 0, "travel tables");
});

test("quotes and rows over 120 bytes come out as StyLua lays them out", async () => {
  const seed = {
    version: "1",
    spots: {
      "1:o1": { inst: 0, sub: "a".repeat(57), x: 1, y: 2, zone: 40 },
      "1:o2": { inst: 0, sub: "a".repeat(58), x: 1, y: 2, zone: 40 },
      "1:o3": { inst: 0, sub: `é${"a".repeat(56)}`, x: 1, y: 2, zone: 40 },
    },
    entrances: {},
    notes: {
      "1:o1": 'Say "hi"',
      "1:o2": `The Ogre's "gate"`,
      "1:o3": `It's 'a "gate"'`,
      "1:o4": "The Ogre's gate",
    },
    ports: [],
    crossings: [],
  };
  const text = seedLua(seed);
  const between = (from, to) => text.slice(text.indexOf(from), text.indexOf(to));
  const expanded = (sub) => `{
      inst = 0,
      sub = "${sub}",
      x = 1,
      y = 2,
      zone = 40,
    }`;
  assert.equal(
    between("  spots", "  entrances"),
    `  spots = {
    ["1:o1"] = { inst = 0, sub = "${"a".repeat(57)}", x = 1, y = 2, zone = 40 },
    ["1:o2"] = ${expanded("a".repeat(58))},
    ["1:o3"] = ${expanded(`é${"a".repeat(56)}`)},
  },
`,
  );
  assert.equal(
    between("  notes", "  ports"),
    `  notes = {
    ["1:o1"] = 'Say "hi"',
    ["1:o2"] = 'The Ogre\\'s "gate"',
    ["1:o3"] = "It's 'a \\"gate\\"'",
    ["1:o4"] = "The Ogre's gate",
  },
`,
  );
  assert.deepEqual((await readSeed(text)).notes, seed.notes);
});

test("the committed seed is in the layout that the tool writes, which the Lua check holds to StyLua", async () => {
  const text = readFileSync(OUT, "utf8");
  assert.equal(
    text,
    seedLua(await readSeed(text)),
    `${OUT} and the layout in tools/nextstep.mjs differ. Fix: change seedLua until its output passes stylua --check, then write the file with the tool. Not a fix: formatting the file by hand, or marking it linguist-generated.`,
  );
});
