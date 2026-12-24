import assert from "node:assert/strict";
import { test } from "node:test";

import { createEngine } from "../tools/lua.mjs";
import { compileGuideText } from "../tools/route.mjs";
import { loadAddon } from "./route-lua.mjs";

const compile = (lines, variant) =>
  compileGuideText(
    ["#name 1-6 Test", "step", ...lines.map((l) => `    ${l}`), "    .accept 1"].join("\n"),
    { variant },
  ).guide.steps;

let lua;
test.before(async () => {
  lua = await createEngine();
  await loadAddon(lua, ["Core/Boot.lua", "Features/Route/Filter.lua"]);
});
test.after(() => lua.global.close());

async function forClasses(
  step,
  { classes = ["WARRIOR", "PALADIN", "PRIEST", "MAGE"], race = "Human", level = 5 } = {},
) {
  const out = [];
  for (const cls of classes) {
    lua.global.set("__filter", step.filter ?? null);
    await lua.doString(
      `__fits = __addon_ns.RouteFilter.Applies(__filter, { class = "${cls}", race = "${race}", faction = "Alliance", level = ${level} })`,
    );
    if (lua.global.get("__fits")) out.push(cls);
  }
  return out;
}

test("#season keeps a step whose list names season 0", () => {
  assert.equal(compile(["#season 0,1"]).length, 1);
  assert.equal(compile(["#season 0;2"]).length, 1);
  assert.equal(compile(["#season 2"]).length, 0);
});

test("a filtered gating tag hides the step only from the characters it fits", async () => {
  assert.deepEqual(await forClasses(compile(["#season 2 << Priest/Mage"])[0]), [
    "WARRIOR",
    "PALADIN",
  ]);
  assert.deepEqual(await forClasses(compile(["#xprate >1.49 << Mage"])[0]), [
    "WARRIOR",
    "PALADIN",
    "PRIEST",
  ]);
  assert.deepEqual(await forClasses(compile(["#hardcore << !Paladin"])[0]), ["PALADIN"]);
  assert.equal(compile(["#hardcore << !Paladin"], "survival")[0].filter, undefined);
});

test("the first #xprate line that fits wins, and the step filter still holds", async () => {
  const [step] = compile(["#xprate <1.5 << Mage", "#xprate >1.5"]);
  assert.deepEqual(await forClasses(step), ["MAGE"]);
  const [filtered] = compileGuideText(
    ["#name 1-6 Test", "step << Priest/Mage", "    #season 2 << Priest", "    .accept 1"].join(
      "\n",
    ),
  ).guide.steps;
  assert.deepEqual(await forClasses(filtered), ["MAGE"]);
});

test("#xprate ranges and bare rates follow XpRateCheck at rate 1", () => {
  assert.equal(compile(["#xprate 0.5-1.5"]).length, 1);
  assert.equal(compile(["#xprate 1.5-1.99"]).length, 0);
  assert.equal(compile(["#xprate 1.2"]).length, 0);
  assert.equal(compile(["#xprate <1.5"]).length, 1);
});

test("#optional with a filter is optional only for the characters it fits", () => {
  const [step] = compile(["#optional << Paladin"]);
  assert.equal(step.optional, undefined);
  assert.deepEqual(step.optionalIf, [{ filter: "Paladin" }]);
  assert.equal(compile(["#optional << Paladin", "#optional"])[0].optional, true);
});

test("#level waits for the level as a minlevel guard", () => {
  assert.deepEqual(compile(["#level 10"])[0].guards, [{ kind: "minlevel", level: 10 }]);
});

test("a reward split that leaves a class out gains a turn-in, without a reward, for the classes it misses", async () => {
  const [step] = compileGuideText(
    [
      "#name 9-13 Test",
      "step",
      "    .turnin 92880,1 >>Turn in Return to Valanaar << Warrior/Paladin",
      "    .turnin 92880,2 >>Turn in Return to Valanaar << Rogue",
      "    .turnin 92880,3 >>Turn in Return to Valanaar << Hunter/Mage/Druid/Priest/Warlock",
    ].join("\n"),
  ).guide.steps;
  const cover = step.elements[3];
  assert.equal(step.elements.length, 4);
  assert.deepEqual(
    { ...cover, filter: undefined },
    { kind: "turnin", questId: 92880, text: "Turn in Return to Valanaar", filter: undefined },
  );
  const classes = [
    "WARRIOR",
    "PALADIN",
    "ROGUE",
    "HUNTER",
    "MAGE",
    "DRUID",
    "PRIEST",
    "WARLOCK",
    "SHAMAN",
  ];
  assert.deepEqual(await forClasses(cover, { classes, race: "Skyborne", level: 12 }), ["SHAMAN"]);
});
