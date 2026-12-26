import assert from "node:assert/strict";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { CLASS_IDS } from "../tools/forever/extract/whatstraining.mjs";
import { readGlobals } from "../tools/lua.mjs";
import { byCodeUnit } from "../tools/order.mjs";
import {
  buildPlan,
  compileBestArmor,
  expandItems,
  itemPlacesOnFriendly,
  itemSourceForOthers,
  renderPlanLua,
  startOffHandedItem,
  withoutRareSpawns,
} from "../tools/plan.mjs";
import { skipIf } from "./skip-if.mjs";
import { tempDir } from "./temp-dir.mjs";

const readResearch = (file) =>
  JSON.parse(readFileSync(join(import.meta.dirname, "..", "data", "research", file), "utf8"));
const readPlan = (lua, names, read = "") =>
  readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)\n${read}`, names);

const research = readResearch("druid-feral.json");
const shared = readResearch("shared-macros.json");
const barRoles = readResearch("bar-roles.json");
const { items } = barRoles;
const character = {
  classId: 11,
  specId: 2,
  scaleName: "Feral (Damage)",
  research: "data/research/druid-feral.json",
  leveling: true,
};

test("the plan names the Pawn scale, usable gear, talent order and source priority, each with a citation", () => {
  const plan = buildPlan(character, research);
  assert.deepEqual(plan.scale, { class: 11, spec: 2, name: "Feral (Damage)" });
  assert.deepEqual(plan.usable.armor, [0, 1, 2, 8]);
  assert.deepEqual(plan.usable.weapons, [4, 5, 6, 10, 13, 15]);
  assert.equal(plan.talentBuild.length, 51);
  assert.deepEqual(plan.talentBuild[0], {
    level: 10,
    talent: "Ferocity",
    tree: "Feral Combat",
    rank: 1,
  });
  assert.deepEqual(plan.sourcePriority, {
    ItemValue: { Score: ["Pawn"] },
    QuestSource: { QuestsOn: ["TauracleData"] },
    RouteSource: { StepsFor: ["RestedXP", "Aggregate"] },
  });
  for (const field of ["scale", "usable", "talentBuild", "sourcePriority"]) {
    assert.ok(plan.citations[field]?.length, `${field} has a citation`);
  }
});

const usableBy = (file, classId, specId) => {
  const spec = readResearch(file);
  return buildPlan({ classId, specId, scaleName: spec.spec }, spec).usable;
};

test("a warrior of any spec may carry the ranged weapons the class trains, which a spec guide leaves out", () => {
  for (const [specId, name] of [
    [1, "arms"],
    [2, "fury"],
    [3, "protection"],
  ]) {
    const { weapons } = usableBy(`warrior-${name}.json`, 1, specId);
    for (const [type, subclass] of Object.entries({ bow: 2, gun: 3, thrown: 16, crossbow: 18 }))
      assert.ok(weapons.includes(subclass), `${name} ${type}`);
    assert.equal(new Set(weapons).size, weapons.length, name);
  }
});

test("a spec that swings one type of two-hand or one-hand weapon may take up every other its class trains", () => {
  const twoHand = { axe: 1, mace: 5, polearm: 6, sword: 8, staff: 10 };
  const oneHand = { axe: 0, mace: 4, sword: 7, fist: 13, dagger: 15 };
  for (const [file, specId] of [
    ["warrior-arms.json", 1],
    ["warrior-fury.json", 2],
    ["warrior-protection.json", 3],
  ]) {
    const { weapons } = usableBy(file, 1, specId);
    for (const [type, subclass] of Object.entries(twoHand))
      assert.ok(weapons.includes(subclass), `${file} two-hand ${type}`);
    for (const [type, subclass] of Object.entries(oneHand))
      assert.ok(weapons.includes(subclass), `${file} one-hand ${type}`);
  }
  assert.deepEqual(usableBy("paladin-holy.json", 2, 1).weapons, [0, 1, 4, 5, 6, 7, 8]);
  assert.deepEqual(
    usableBy("paladin-protection.json", 2, 2).weapons,
    [0, 4, 7],
    "a spec whose research names no two-hand weapon gets none",
  );
});

test("every class may wear cloth, which a shaman guide leaves out", () => {
  assert.deepEqual(usableBy("shaman-enhancement.json", 7, 2).armor, [0, 1, 2, 3, 6, 9]);
});

test('a citation naming several sources ("S1,S3") resolves each to its title and URL', () => {
  const plan = buildPlan(character, research);
  for (const line of plan.citations.scale.slice(1)) assert.match(line, / <https:\/\//, line);
});

test("the plan carries the shared macros and its class's, and finisher point count, cited; a spec without them has none", async () => {
  const plan = buildPlan(character, research, shared, items);
  const attackRow = shared.classes.DRUID.macros.find((m) => m.name === "TAUR_Attack");
  const attackAt = plan.macros.findIndex((m) => m.name === "TAUR_Attack");
  assert.deepEqual(plan.macros[attackAt], {
    name: "TAUR_Attack",
    role: "builder",
    learnedAt: 20,
    body: attackRow.body,
    bar: 1,
    pages: ["caster", "cat", "prowl", "bear"],
    modes: {
      tank: { body: attackRow.modes.tank.body },
      healer: { pages: ["cat", "prowl", "bear"] },
    },
  });
  const panic = plan.macros.find((m) => m.name === "TAUR_Panic");
  assert.deepEqual([panic.bar, panic.key, panic.icon], [false, "BUTTON5", "INV_Potion_54"]);
  const eat = plan.macros.find((m) => m.name === "TAUR_EatDrink");
  assert.equal(
    eat.was,
    "TAUR_Eat",
    "a renamed macro keeps its former name, so the game renames it in place",
  );
  const buff = plan.macros.find((m) => m.name === "TAUR_Buff");
  assert.equal(buff.doneIcon, "Achievement_GuildPerk_EverybodysFriend");
  assert.deepEqual(plan.buffs[0], {
    spells: [1126, 5232, 6756, 5234, 8907, 9884, 9885],
    names: [1126, 21849],
  });
  assert.ok(plan.citations.buffs.length > 0);
  assert.equal(plan.macros.length, shared.macros.length + shared.classes.DRUID.macros.length);
  assert.ok(
    plan.citations.macros.some((c) => c.startsWith("mmonster")),
    "a shared macro cites the shared file's sources",
  );
  const priest = buildPlan(
    { ...character, classId: 5, specId: 1 },
    { ...research, class: "PRIEST", macros: undefined, comboPoints: undefined },
    shared,
    items,
  );
  assert.deepEqual(
    priest.buffs.map((b) => b.self ?? false),
    [false, true],
    "a self-only buff says so",
  );
  assert.deepEqual(plan.comboPoints, { finisherAt: 5 });
  assert.ok(plan.citations.macros.length > 0 && plan.citations.comboPoints.length > 0);
  const bare = buildPlan(character, { ...research, macros: undefined, comboPoints: undefined });
  assert.equal(bare.macros, undefined);
  assert.equal(bare.comboPoints, undefined);
  const { body } = await readPlan(
    renderPlanLua([plan]),
    ["body"],
    `body = ns.GeneratedPlan.plans[11][2].macros[${attackAt + 1}].body`,
  );
  assert.equal(body, attackRow.body);
});

test("the druid attack, finisher and interrupt macros reach both Feral specs from one row each, and neither Balance nor Restoration", () => {
  const FILES = {
    "Feral (Damage)": "druid-feral",
    "Feral (Tank)": "druid-feral-tank",
    Balance: "druid-balance",
    Restoration: "druid-restoration",
  };
  const planFor = (scaleName) =>
    buildPlan({ ...character, scaleName }, readResearch(`${FILES[scaleName]}.json`), shared, items);
  const names = (scaleName) => (planFor(scaleName).macros ?? []).map((m) => m.name);
  const feral = ["TAUR_Attack", "TAUR_Finisher", "TAUR_Interrupt"];
  for (const spec of ["Feral (Damage)", "Feral (Tank)"]) {
    for (const name of feral) assert.ok(names(spec).includes(name), `${spec} gets ${name}`);
  }
  for (const spec of ["Balance", "Restoration"]) {
    const got = names(spec);
    for (const name of feral) assert.ok(!got.includes(name), `${spec} has no ${name}`);
    for (const name of ["TAUR_Heal", "TAUR_Buff"])
      assert.ok(got.includes(name), `${spec} keeps ${name}`);
  }
  const tank = planFor("Feral (Tank)");
  const damage = planFor("Feral (Damage)");
  for (const name of feral) {
    assert.deepEqual(
      tank.macros.find((m) => m.name === name),
      damage.macros.find((m) => m.name === name),
      `${name} is the same in both Feral specs`,
    );
  }
  assert.ok(
    !("specs" in damage.macros.find((m) => m.name === "TAUR_Attack")),
    "the spec filter stays out of the plan",
  );
});

test("an unknown weapon type in the research fails instead of being dropped", () => {
  const bad = { ...research, weapons: [...research.weapons, { type: "Laser Swords" }] };
  assert.throws(() => buildPlan(character, bad), /unknown weapon type: Laser Swords/);
});

test("the rendered Lua keys plans by class and spec, with each class's leveling spec as its default", async () => {
  const tank = { ...character, specId: 3, scaleName: "Feral (Tank)", leveling: false };
  const lua = renderPlanLua([buildPlan(character, research), buildPlan(tank, research)]);
  const { ns } = await readPlan(lua, ["ns"]);
  assert.equal(ns.GeneratedPlan.plans["11"]["2"].scale.name, "Feral (Damage)");
  assert.equal(ns.GeneratedPlan.plans["11"]["3"].scale.name, "Feral (Tank)");
  assert.equal(ns.GeneratedPlan.plans["11"]["2"].talentBuild.length, 51);
  assert.deepEqual(ns.GeneratedPlan.defaults, { 11: 2 });
});

test("class and spec ids are numeric keys in Lua, the way the game looks them up", async () => {
  const lua = renderPlanLua([buildPlan(character, research)]);
  const { found } = await readPlan(
    lua,
    ["found"],
    "local p = ns.GeneratedPlan\nfound = p.plans[11] ~= nil and p.plans[11][2] ~= nil and p.defaults[11] == 2",
  );
  assert.equal(found, true);
});

test("the rendered Lua lists each class's specs with name and talent tab, for the first-login wizard", async () => {
  const tank = {
    ...character,
    specId: 3,
    scaleName: "Feral (Tank)",
    leveling: false,
    tab: 2,
    primaryForTab: false,
  };
  const lua = renderPlanLua([
    buildPlan({ ...character, tab: 2, primaryForTab: true }, research),
    buildPlan(tank, research),
  ]);
  const { ns } = await readPlan(lua, ["ns"]);
  assert.deepEqual(ns.GeneratedPlan.specs["11"], {
    2: { name: "Feral (Damage)", tab: 2, primaryForTab: true },
    3: { name: "Feral (Tank)", tab: 2, primaryForTab: false },
  });
});

test("a spec flag that is text does not mark the plan", () => {
  const plan = buildPlan({ ...character, leveling: "false", primaryForTab: "false" }, research);
  assert.deepEqual([plan.leveling, plan.primaryForTab], [false, false]);
});

test("shields count as usable armor when the research lists them", () => {
  const plan = buildPlan(
    { ...character, classId: 1, specId: 3 },
    { ...research, class: "WARRIOR", armor: ["Mail", "Plate", "Shields"] },
  );
  assert.deepEqual(plan.usable.armor, [0, 1, 3, 4, 6]);
});

test("two leveling defaults for one class fail instead of picking one silently", () => {
  const second = { ...character, specId: 3 };
  assert.throws(
    () => renderPlanLua([buildPlan(character, research), buildPlan(second, research)]),
    /two leveling specs for class 11/,
  );
});

test("the rendered Lua carries the bar roles of data/research/bar-roles.json, sources left out", async () => {
  const lua = renderPlanLua([buildPlan(character, research)], { barRoles });
  const { roles } = await readPlan(lua, ["roles"], "roles = ns.GeneratedPlan.barRoles");
  assert.equal(roles.classes.DRUID.pages[1].page, 7);
  assert.equal(roles.zones.utility.first, 61);
  assert.equal(roles.items.travel.ids[0], 6948);
  assert.equal(roles.sideItems.bars.travel.first, 25);
  assert.equal(roles.sideItems.groups[0].list, "travel");
  assert.equal(roles.sources, undefined);
  assert.equal(renderPlanLua([buildPlan(character, research)]).includes("barRoles"), false);
});

test("the rendered Lua carries each class's best armor (data/research/best-armor.json) by armor subclass id", async () => {
  const data = readResearch("best-armor.json");
  const lua = renderPlanLua([buildPlan(character, research)], { bestArmor: data });
  const read =
    "b = ns.GeneratedPlan.bestArmor\nbest = { w = b.WARRIOR[4], h = b.HUNTER[3], m = b.MAGE[2], c = b.MAGE[1] }";
  const { best } = await readPlan(lua, ["best"], read);
  assert.deepEqual(best, { w: 40, h: 40, c: 1 });
  assert.throws(
    () => compileBestArmor({ classes: { MAGE: { from: { Silk: 1 } } } }),
    /unknown armor type: MAGE Silk/,
  );
  assert.equal(renderPlanLua([buildPlan(character, research)]).includes("bestArmor"), false);
});

test("best-armor.json names every class in specs.json, each citing known sources", () => {
  const root = join(import.meta.dirname, "..");
  const data = readResearch("best-armor.json");
  const { classes } = JSON.parse(readFileSync(join(root, "data", "specs.json"), "utf8"));
  const ids = new Set(data.sources.map((x) => x.id));
  assert.deepEqual(
    Object.keys(data.classes).sort(byCodeUnit),
    Object.values(classes)
      .map((c) => c.file)
      .sort(),
  );
  for (const [cls, c] of Object.entries(data.classes)) {
    const refs = c.source.split(",").map((x) => x.trim());
    assert.ok(
      refs.every((id) => ids.has(id)),
      `${cls} cites known sources`,
    );
    assert.ok(
      Object.values(c.from).every((level) => Number.isInteger(level) && level >= 1),
      `${cls} levels`,
    );
  }
});

const spellStore = join(import.meta.dirname, "..", "data", "forever", "store", "spell.jsonl");
test(
  "best-armor.json rests on Forever sources and agrees with the store on who wears each armor and when a trainer teaches it",
  skipIf(!existsSync(spellStore) && "no Forever store"),
  () => {
    const data = readResearch("best-armor.json");
    assert.deepEqual(
      data.sources.filter((s) => !s.url || /classic/i.test(s.title)),
      [],
    );
    const spells = new Map(
      readFileSync(spellStore, "utf8")
        .split("\n")
        .filter(Boolean)
        .map((l) => JSON.parse(l))
        .map((r) => [r.id, r.fields]),
    );
    for (const [type, id] of Object.entries({
      Cloth: 9078,
      Leather: 9077,
      Mail: 8737,
      Plate: 750,
    })) {
      const { classMask, extra } = spells.get(id);
      const worn = Object.entries(CLASS_IDS)
        .filter(([, c]) => classMask & (2 ** (c - 1)))
        .map(([cls]) => [cls, extra.trainer?.[cls]?.level ?? 1]);
      const listed = Object.entries(data.classes)
        .filter(([, c]) => c.from[type])
        .map(([cls, c]) => [cls, c.from[type]]);
      assert.deepEqual(listed.sort(), worn.sort(), type);
    }
  },
);

test("an item token naming a bar-roles.json items list by @key becomes the ids of that list, in its order, its kind kept", async () => {
  const items = {
    camp: { ids: [279974, 279961, 279981] },
    fishing: { ids: [6256], lures: [291005] },
  };
  assert.equal(
    expandItems("#showtooltip\n/use {?item:@camp}", items),
    "#showtooltip\n/use {?item:279974|279961|279981}",
  );
  assert.equal(
    expandItems("/use [mod:shift] {item:@fishing.lures}", items),
    "/use [mod:shift] {item:291005}",
  );
  assert.equal(
    expandItems("/use {?hpotion:@consumable.healing}", {
      consumable: { healing: [241650, 223913] },
    }),
    "/use {?hpotion:241650|223913}",
  );
  assert.equal(expandItems("/cast {1082}", items), "/cast {1082}");
  assert.throws(
    () => expandItems("/use {?item:@engineering}", items),
    /unknown bar-roles items list: engineering/,
  );
  assert.throws(
    () => expandItems("/use {?item:@camp.poles}", items),
    /unknown bar-roles items list: camp\.poles/,
  );
  const withItems = {
    ...research,
    macros: [
      {
        name: "TAUR_Camp",
        role: "utility",
        learnedAt: 1,
        body: "#showtooltip\n/use {?item:@camp}",
        source: "S6",
      },
    ],
  };
  const plan = buildPlan(character, withItems, undefined, items);
  assert.equal(plan.macros[0].body, "#showtooltip\n/use {?item:279974|279961|279981}");
  const { body } = await readPlan(
    renderPlanLua([plan]),
    ["body"],
    "body = ns.GeneratedPlan.plans[11][2].macros[1].body",
  );
  assert.equal(body, "#showtooltip\n/use {?item:279974|279961|279981}");
});

test("no plan is built with a macro command off the list, in a spec's, a shared or a per-mode body", () => {
  const macro = {
    name: "TAUR_Camp",
    role: "utility",
    learnedAt: 1,
    body: "/cast {1082}",
    source: "S6",
  };
  for (const line of [
    "/run print(1)",
    '/dump SendChatMessage("hi","GUILD")',
    "/gquit",
    "/say hello",
    "hello",
  ]) {
    for (const sep of ["\n", "\r"]) {
      const body = `/cast {1082}${sep}${line}`;
      const bad = {
        name: "Error",
        message: `macro TAUR_Camp: ${line.split(" ")[0]} is not a command a macro may use`,
      };
      assert.throws(() => buildPlan(character, { ...research, macros: [{ ...macro, body }] }), bad);
      assert.throws(
        () =>
          buildPlan(character, { ...research, macros: [{ ...macro, modes: { tank: { body } } }] }),
        bad,
      );
      assert.throws(
        () => buildPlan(character, research, { ...shared, macros: [{ ...macro, body }] }, items),
        bad,
      );
    }
  }
});

test("a macro's per-profile body, pages and skip, a buff's profiles and the play modes reach Generated/Plan.lua", async () => {
  const withModes = {
    ...research,
    macros: [
      {
        name: "TAUR_Camp",
        role: "utility",
        learnedAt: 1,
        bar: 1,
        pages: ["caster", "bear"],
        body: "/use {?item:@camp}",
        source: "S6",
        modes: { tank: { body: "/use {?item:@fishing.lures}", note: "dropped" }, healer: "skip" },
      },
    ],
    buffs: [
      {
        name: "Righteous Fury",
        self: true,
        modes: ["tank"],
        spells: [25780],
        names: [25780],
        source: "S6",
      },
    ],
  };
  const plan = buildPlan(character, withModes, undefined, items);
  assert.deepEqual(plan.macros[0].modes, { tank: { body: "/use {?item:291005}" }, healer: "skip" });
  assert.deepEqual(plan.macros[0].pages, ["caster", "bear"]);
  assert.deepEqual(plan.buffs[0], { spells: [25780], names: [25780], self: true, modes: ["tank"] });
  const roles = {
    zones: {},
    items,
    shared: {},
    classes: {},
    modes: { basis: "S1", list: [{ key: "tank", select: "profile", label: "Tank" }] },
  };
  const { out } = await readPlan(
    renderPlanLua([plan], { barRoles: roles }),
    ["out"],
    `local g = ns.GeneratedPlan
local m = g.plans[11][2].macros[1]
out = m.modes.tank.body .. "|" .. m.modes.healer .. "|" .. g.plans[11][2].buffs[1].modes[1] .. "|" .. g.barRoles.modes.list[1].label`,
  );
  assert.equal(out, "/use {?item:291005}|skip|tank|Tank");
});

test("the group contexts reach Generated/Plan.lua without their basis", async () => {
  const roles = {
    zones: {},
    items: {},
    shared: {},
    classes: { HUNTER: { contexts: { "group-no-tank": "solo" } } },
    modes: {
      basis: "S1",
      list: [{ key: "solo", select: "auto", label: "Solo" }],
      contexts: { basis: "S53", default: { "group-tank": "group" }, tankClasses: ["WARRIOR"] },
    },
  };
  const { out } = await readPlan(
    renderPlanLua([buildPlan(character, research)], { barRoles: roles }),
    ["out"],
    `local c = ns.GeneratedPlan.barRoles.modes.contexts
out = tostring(c.basis) .. "|" .. c.default["group-tank"] .. "|" .. c.tankClasses[1] .. "|" .. ns.GeneratedPlan.barRoles.classes.HUNTER.contexts["group-no-tank"]`,
  );
  assert.equal(out, "nil|group|WARRIOR|solo");
});

test("an itemSource winner naming only another race's quest droppers on another continent is left out; one where the quest is done stays", (t) => {
  const store = tempDir(t, "tauracle-store-");
  const jsonl = (name, rows) =>
    writeFileSync(join(store, `${name}.jsonl`), rows.map((r) => JSON.stringify(r)).join("\n"));
  jsonl("zone", [
    { id: 1411, fields: { extra: { parentId: 1414 } } },
    { id: 1413, fields: { extra: { parentId: 1414 } } },
    { id: 1432, fields: { extra: { parentId: 1415 } } },
  ]);
  jsonl("npc", [
    { id: 10, fields: { spawns: [{ uiMapId: 1411 }] } },
    { id: 20, fields: { spawns: [{ uiMapId: 1432 }] } },
    { id: 30, fields: { spawns: [{ uiMapId: 1413 }] } },
    { id: 40, fields: { spawns: [{ uiMapId: 1411 }] } },
  ]);
  jsonl("quest", [
    {
      id: 1,
      fields: { races: 2, starts: [{ kind: "npc", id: 10 }], ends: [{ kind: "npc", id: 10 }] },
    },
    { id: 2, fields: { races: 4 } },
  ]);
  jsonl("item", [{ id: 500, fields: { extra: { relatedQuests: [2] } } }]);
  const reject = itemSourceForOthers(store);
  const override = (value, questie) => ({
    value: value.map((id) => ({ kind: "npc", id })),
    others: { questie: questie.map((id) => ({ kind: "npc", id })) },
  });
  assert.equal(
    reject("1", "itemSource:500", override([20], [20, 30])),
    true,
    "the Dwarf quest's Loch Modan dropper alone, for an Orc quest done in Durotar",
  );
  assert.equal(
    reject("1", "itemSource:500", override([40], [40, 20])),
    false,
    "a dropper in Durotar, where the quest is done",
  );
  assert.equal(
    reject("1", "itemSource:500", override([20, 30], [20, 30])),
    false,
    "no dropper QuestieDB names more",
  );
  assert.equal(
    reject("1", "location:npc:20", override([20], [20, 30])),
    false,
    "only itemSource fields",
  );
});

test("an item location placed only on its droppers friendly to both factions is left out; one on a mob, a mob among them, or a friendly non-dropper stays", (t) => {
  const store = tempDir(t, "tauracle-store-");
  const npc = (id, react, spawns, classification = 0) => ({
    id,
    fields: { spawns, extra: { react, classification } },
  });
  writeFileSync(
    join(store, "npc.jsonl"),
    [
      npc(
        15184,
        [1, 1],
        [
          { uiMapId: 1451, x: 47.8, y: 39.6 },
          { uiMapId: 1451, x: 48.8, y: 37.2 },
        ],
      ),
      npc(2000, [-1, -1], [{ uiMapId: 1418, x: 40, y: 50 }]),
      npc(15571, [1, 1], [{ uiMapId: 1451, x: 30, y: 30 }], 3),
      npc(3000, [1, 1], [{ uiMapId: 1454, x: 50, y: 50 }]),
    ]
      .map((r) => JSON.stringify(r))
      .join("\n"),
  );
  const drops = (id, ...ids) => ({
    id,
    fields: { sources: [...ids.map((x) => ({ id: x, kind: "drop" })), { id: 1, kind: "craft" }] },
  });
  writeFileSync(
    join(store, "item.jsonl"),
    [drops(3829, 15184), drops(5, 2000, 15571, 15184), drops(6, 2000)]
      .map((r) => JSON.stringify(r))
      .join("\n"),
  );
  const reject = itemPlacesOnFriendly(store);
  const at = (...points) => ({ value: points.map(([uiMapId, x, y]) => ({ uiMapId, x, y })) });
  assert.equal(
    reject("713", "location:item:3829", at([1451, 0.478, 0.396], [1451, 0.488, 0.372])),
    true,
    "Frost Oil on Cenarion Hold Infantry",
  );
  assert.equal(
    reject("1", "location:item:5", at([1418, 0.4, 0.5])),
    false,
    "a hostile mob's spawn",
  );
  assert.equal(
    reject("1", "location:item:5", at([1451, 0.478, 0.396], [1418, 0.4, 0.5])),
    false,
    "a hostile mob among the points",
  );
  assert.equal(
    reject("1", "location:item:5", at([1451, 0.3, 0.3])),
    false,
    "a boss the data marks friendly",
  );
  assert.equal(
    reject("713", "location:npc:15184", at([1451, 0.478, 0.396])),
    false,
    "only item locations",
  );
  assert.equal(
    reject("1", "location:item:6", at([1454, 0.5, 0.5])),
    false,
    "a friendly NPC the store names no dropper of the item",
  );
});

test("an item location on a friendly NPC whose own loot names the item is left out when the item's sources leave the drop out", (t) => {
  const store = tempDir(t, "tauracle-loot-");
  const infantry = {
    id: 15184,
    fields: {
      loot: [{ itemId: 3829 }],
      spawns: [{ uiMapId: 1451, x: 47.8, y: 39.6 }],
      extra: { react: [1, 1], classification: 1 },
    },
  };
  const frostOil = { id: 3829, fields: { sources: [{ id: 3454, kind: "craft" }] } };
  writeFileSync(join(store, "npc.jsonl"), JSON.stringify(infantry));
  writeFileSync(join(store, "item.jsonl"), JSON.stringify(frostOil));
  const reject = itemPlacesOnFriendly(store);
  const there = { value: [{ uiMapId: 1451, x: 0.478, y: 0.396 }] };
  assert.equal(reject("713", "location:item:3829", there), true, "its loot names Frost Oil");
  assert.equal(reject("1", "location:item:6", there), false, "its loot leaves item 6 out");
});

test("a start on an NPC is left out where the client's item starts the quest and another quest hands that item; an item start, an item no quest hands and an end stay", (t) => {
  const store = tempDir(t, "tauracle-start-");
  const item = (id, startQuestId, ...sources) => ({
    id,
    fields: { sources, extra: { startQuestId } },
    sources: { sources: "wowhead-page", "extra.startQuestId": "db2" },
  });
  writeFileSync(
    join(store, "item.jsonl"),
    [
      item(6776, 1649, { id: 1793, kind: "quest" }, { id: 1794, kind: "quest" }),
      item(17115, 6661),
      item(281147, 79362, { id: 272291, kind: "drop" }),
      item(900, 901, { id: 901, kind: "quest" }),
    ]
      .map((r) => JSON.stringify(r))
      .join("\n"),
  );
  const reject = startOffHandedItem(store);
  const npc = { value: { kind: "npc", id: 6171 } };
  assert.equal(reject("1649", "start", npc), true, "the Tome of Valor starts 1649, not its reader");
  assert.equal(reject("1649", "start", { value: { kind: "item", id: 6776 } }), false, "the item");
  assert.equal(reject("1649", "end", npc), false, "only start fields");
  assert.equal(reject("6661", "start", npc), false, "no source names where the item is had");
  assert.equal(reject("79362", "start", npc), false, "a mob drops the item");
  assert.equal(reject("901", "start", npc), false, "only the quest itself hands the item");
});

test("an item source that adds only a rare spawn's rare drop to an object that holds the item loses the mob and keeps the object; a common-rank mob, a likely drop or an unlikely object keeps both", (t) => {
  const store = tempDir(t, "taur-rare-");
  const jsonl = (name, rows) =>
    writeFileSync(join(store, `${name}.jsonl`), rows.map((r) => JSON.stringify(r)).join("\n"));
  jsonl(
    "npc",
    [
      [5937, 2],
      [7053, 1],
      [8, 4],
    ].map(([id, classification]) => ({ id, fields: { extra: { classification } } })),
  );
  const drop = (id, chance) => ({ kind: "drop", id, chance });
  const object = (id, chance) => ({ kind: "object", id, chance });
  jsonl(
    "item",
    [
      [5798, [drop(5937, 2.5), object(1, 100)]],
      [2, [drop(7053, 2), object(1, 100)]],
      [3, [drop(8, 40), object(1, 100)]],
      [4, [drop(8, 2), object(1, 5)]],
      [5, [drop(8, 2), drop(7053, 2), object(1, 100)]],
      [6, [object(1, 100)]],
      [7, [drop(8, 2), object(1, 100)]],
    ].map(([id, sources]) => ({ id, fields: { sources } })),
  );
  const amend = withoutRareSpawns(store);
  const source = (item, ...npcs) =>
    amend(`itemSource:${item}`, [
      ...npcs.map((id) => ({ kind: "npc", id })),
      { kind: "object", id: 1 },
    ]).map((v) => `${v.kind}:${v.id}`);
  assert.deepEqual(
    source(5798, 5937),
    ["object:1"],
    "a rare elite, Vile Sting, beside Rocket Car Rubble",
  );
  assert.deepEqual(source(7, 8), ["object:1"], "a plain rare");
  assert.deepEqual(source(2, 7053), ["npc:7053", "object:1"], "an elite that is always there");
  assert.deepEqual(source(3, 8), ["npc:8", "object:1"], "a rare spawn likely to drop it");
  assert.deepEqual(source(4, 8), ["npc:8", "object:1"], "an object that seldom holds it");
  assert.deepEqual(
    source(5, 8, 7053),
    ["npc:8", "npc:7053", "object:1"],
    "a common-rank mob among the droppers",
  );
  assert.deepEqual(source(6, 8), ["npc:8", "object:1"], "a drop chance the store does not name");
});
