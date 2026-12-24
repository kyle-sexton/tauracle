import assert from "node:assert/strict";
import { test } from "node:test";

import { createEngine, globalAsJson } from "../tools/lua.mjs";
import { compileGuideText } from "../tools/route.mjs";
import { toLua } from "../tools/route-audit.mjs";
import { loadAddon, PORT_FILES } from "./route-lua.mjs";

const stepOf = (lines) =>
  compileGuideText(
    ["#name 1-6 Test", "step", ...lines.map((l) => `    ${l}`), "    .accept 416"].join("\n"),
  ).guide.steps[0];
const compiled = (lines) => {
  const { completewith, completewithIf, label, labelIf } = stepOf(lines);
  return Object.fromEntries(
    Object.entries({ completewith, completewithIf, label, labelIf }).filter(
      ([, v]) => v !== undefined,
    ),
  );
};

const HORDE_DRUID = { class: "DRUID", race: "Tauren", faction: "Horde" };
const ALLIANCE_PRIEST = { class: "PRIEST", race: "Human", faction: "Alliance" };
const HORDE_WARRIOR = { class: "WARRIOR", race: "Orc", faction: "Horde" };

const CASES = [
  {
    shape: "a plain label",
    lines: ["#completewith steelsnap"],
    step: { completewith: "steelsnap" },
    horde: { completewith: "steelsnap" },
    alliance: { completewith: "steelsnap" },
  },
  {
    shape: "next",
    lines: ["#completewith next"],
    step: { completewith: "next" },
    horde: { completewith: "next" },
    alliance: { completewith: "next" },
  },
  {
    shape: "a label for one faction",
    lines: ["#completewith ForestHollowsA << Horde"],
    step: { completewithIf: [{ value: "ForestHollowsA", filter: "Horde" }] },
    horde: { completewith: "ForestHollowsA" },
    alliance: {},
  },
  {
    shape: "a label for some classes",
    lines: ["#completewith NeeruFireblade << Warrior/Shaman/Hunter"],
    step: { completewithIf: [{ value: "NeeruFireblade", filter: "Warrior/Shaman/Hunter" }] },
    horde: {},
    alliance: {},
    warrior: { completewith: "NeeruFireblade" },
  },
  {
    shape: "a filter with no space after <<",
    lines: ["#completewith xp10 <<!Druid !Priest"],
    step: { completewithIf: [{ value: "xp10", filter: "!Druid !Priest" }] },
    horde: {},
    alliance: {},
    warrior: { completewith: "xp10" },
  },
  {
    shape: "a filtered line, then a plain one",
    lines: ["#completewith A << Horde", "#completewith B"],
    step: { completewithIf: [{ value: "A", filter: "Horde" }, { value: "B" }] },
    horde: { completewith: "A" },
    alliance: { completewith: "B" },
  },
  {
    shape: "a plain line first wins for everyone",
    lines: ["#completewith B", "#completewith A << Horde"],
    step: { completewith: "B" },
    horde: { completewith: "B" },
    alliance: { completewith: "B" },
  },
  {
    shape: "a label for one class",
    lines: ["#label GoldshireEnd << Priest"],
    step: { labelIf: [{ value: "GoldshireEnd", filter: "Priest" }] },
    horde: {},
    alliance: { label: "GoldshireEnd" },
  },
];

for (const c of CASES) {
  test(`compiled completewith and label: ${c.shape}`, () =>
    assert.deepEqual(compiled(c.lines), c.step));
}

test("the route gives each character the completewith and label RXPGuides reads for it (GuideLoader.lua parseLine: a filtered tag line is read only where its filter applies; the first read wins)", async () => {
  const got = {};
  const want = {};
  const lua = await createEngine();
  try {
    await loadAddon(lua, PORT_FILES);
    for (const c of CASES) {
      const step = toLua({ elements: [], guards: [], warnings: [], ...compiled(c.lines) });
      for (const [who, ctx] of [
        ["horde", HORDE_DRUID],
        ["alliance", ALLIANCE_PRIEST],
        ["warrior", HORDE_WARRIOR],
      ]) {
        if (!(who in c)) continue;
        await lua.doString(`local s = ${step}
          local steps = __addon_ns.RoutePort.Chain({ { name = "1-6 Test", variant = "standard", defaultfor = "${ctx.race}", steps = { s } } },
            { class = "${ctx.class}", race = "${ctx.race}", faction = "${ctx.faction}", level = 1, game = "FOREVER", variant = "standard" })
          __out = { completewith = steps[1].completewith, label = steps[1].label }`);
        const read = await globalAsJson(lua, "__out");
        got[`${c.shape}: ${who}`] = Array.isArray(read) ? {} : read;
        want[`${c.shape}: ${who}`] = c[who];
      }
    }
  } finally {
    lua.global.close();
  }
  assert.deepEqual(got, want);
});
