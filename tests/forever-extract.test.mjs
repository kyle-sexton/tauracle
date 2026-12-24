import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";

import { objectRecords } from "../tools/forever/extract/gatherlite.mjs";
import {
  contractLines,
  decodeCbor,
  storedValue,
  tocMetadata,
  writeSource,
} from "../tools/forever/extract/lib.mjs";
import {
  areaIdsByName,
  zoneRecords as nextStepZones,
  questRecords,
} from "../tools/forever/extract/nextstep.mjs";
import { extract as extractPawn, scaleRecords } from "../tools/forever/extract/pawn.mjs";
import {
  bakedEntities,
  layExtras,
  policyRecords,
  zoneRecords,
} from "../tools/forever/extract/questie.mjs";
import {
  dangerRecords,
  mobName,
  spellRecords as rxpSpells,
  taxiRecords,
  weightRecords,
} from "../tools/forever/extract/rxp.mjs";
import {
  classRecords as wtClasses,
  spellRecords as wtSpells,
} from "../tools/forever/extract/whatstraining.mjs";
import { extractAll } from "../tools/forever/extract.mjs";
import { normalize } from "../tools/forever/normalize.mjs";

const sandbox = (t) => {
  const dir = mkdtempSync(join(tmpdir(), "tauracle-extract-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const hex = (s) => Buffer.from(s.replace(/\s/g, ""), "hex");

test("decodeCbor reads RFC 8949 appendix A values and a QuestieDB table row", () => {
  assert.equal(decodeCbor(hex("f93c00")), 1);
  assert.equal(decodeCbor(hex("f97bff")), 65504);
  assert.equal(decodeCbor(hex("fb3ff199999999999a")), 1.1);
  assert.equal(decodeCbor(hex("20")), -1);
  assert.equal(decodeCbor(hex("6161")), "a");
  assert.deepEqual(
    decodeCbor(Buffer.from("oQOBGT+x", "base64")),
    { 3: [16305] },
    "quest 2 startedBy: item 16305",
  );
  assert.throws(() => decodeCbor(hex("8201")), { code: "BAD_CBOR" });
});

test("storedValue joins a chunked metadata value and names a missing part", () => {
  const meta = tocMetadata("## X-A: ~2~\n## X-A-1: ab\n## X-A-2: cd\n## X-B: ~2~\n## X-B-1: ab\n");
  assert.equal(storedValue(meta, "X-A"), "abcd");
  assert.throws(() => storedValue(meta, "X-B"), { code: "BAD_CHUNK" });
});

test("QuestieDB baked rows become npc and object records with spawns on uiMap ids", () => {
  const toc = readFileSync(
    join(import.meta.dirname, "fixtures", "forever", "questie", "QuestieDB_Forever.toc"),
    "utf8",
  );
  const { npc, object, item } = bakedEntities(toc, new Map([[12, 1429]]));
  assert.deepEqual(JSON.parse(JSON.stringify(npc)), [
    {
      id: 46,
      fields: {
        name: "Murloc Forager",
        level: 10,
        minLevel: 9,
        spawns: [{ uiMapId: 1429, x: 50, y: 25 }],
        zoneIds: [12],
        extra: { factionId: 18 },
      },
    },
  ]);
  assert.deepEqual(JSON.parse(JSON.stringify(object)), [
    { id: 324, fields: { name: "Box", extra: {} } },
  ]);
  assert.deepEqual(item, []);
});

test("QuestieDB's area table becomes one zone record per mapped area", () => {
  assert.deepEqual(
    zoneRecords(
      new Map([
        [12, 1429],
        [10007, 255],
      ]),
    ),
    [
      { id: 12, fields: { extra: { uiMapId: 1429 } } },
      { id: 10007, fields: { extra: { uiMapId: 255 } } },
    ],
  );
});

test("Questie policy becomes extra fields on quest, npc and item records, laid over records of the same id", () => {
  const policy = policyRecords({
    blacklist: { 7: true, 8: "map" },
    tags: { 9: 81 },
    autoDeny: { npcs: { 100: true }, accept: { 7: true }, turnIn: {} },
    supplies: { food: [117], drink: [159] },
  });
  assert.deepEqual(policy.quest, [
    { id: 7, fields: { extra: { hidden: "always", autoDenyAccept: true } } },
    { id: 8, fields: { extra: { hidden: "map" } } },
    { id: 9, fields: { extra: { questTag: 81 } } },
  ]);
  assert.deepEqual(policy.npc, [{ id: 100, fields: { extra: { autoDeny: true } } }]);
  assert.deepEqual(policy.item, [
    { id: 117, fields: { extra: { townsfolk: "food" } } },
    { id: 159, fields: { extra: { townsfolk: "drink" } } },
  ]);
  const laid = layExtras([{ id: 100, fields: { name: "Guard", extra: { rank: 1 } } }], policy.npc);
  assert.deepEqual(laid, [
    { id: 100, fields: { name: "Guard", extra: { rank: 1, autoDeny: true } } },
  ]);
});

test("RXPGuides flight times become taxi records by node id and faction", () => {
  const taxi = taxiRecords({
    Alliance: { 2: { name: "Stormwind, Elwynn", 4: 78 } },
    Horde: { 23: { name: "Orgrimmar, Durotar", 25: 228 } },
  });
  assert.deepEqual(taxi, [
    { id: 2, fields: { name: "Stormwind, Elwynn", extra: { flightSeconds: { A: { 4: 78 } } } } },
    {
      id: 23,
      fields: { name: "Orgrimmar, Durotar", extra: { flightSeconds: { H: { 25: 228 } } } },
    },
  ]);
});

test("trainer lists become spell records at their lowest level with every class that trains them", () => {
  const rxp = rxpSpells(
    { DRUID: { 4: [774] }, SHAMAN: { 1: [774] } },
    { Tauren: { 20549: "Warstomp" } },
  );
  assert.deepEqual(rxp, [
    { id: 774, fields: { level: 1, extra: { trainerClasses: ["DRUID", "SHAMAN"] } } },
    { id: 20549, fields: { extra: { emergency: { label: "Warstomp", for: ["Tauren"] } } } },
  ]);
  const wt = wtSpells(
    {
      DRUID: { 6: [{ id: 5177, cost: 100, requiredIds: [5176] }] },
      PRIEST: { 10: [{ id: 19236, cost: 1500, race: 3 }] },
    },
    {
      ranks: { 186: [{ spell: 2580, skill: 1, rank: 1, source: "trainer", cost: 10 }] },
      petAbilities: { 4187: true },
      questSpells: { DRUID: { 768: [{ races: [6, 96], level: 20, area: 1638, quests: [98362] }] } },
      weapons: {
        227: {
          classes: { DRUID: true, MAGE: false },
          cost: 1000,
          trainers: {
            Horde: [{ npc: 3044, name: "Miles Welsh", area: 1638, uiMapId: 1456, x: 1, y: 2 }],
          },
        },
      },
    },
  );
  assert.deepEqual(JSON.parse(JSON.stringify(wt)), [
    {
      id: 5177,
      fields: {
        level: 6,
        extra: {
          trainerClasses: ["DRUID"],
          trainer: { DRUID: { level: 6, cost: 100, requiredIds: [5176] } },
        },
      },
    },
    {
      id: 19236,
      fields: {
        level: 10,
        extra: {
          trainerClasses: ["PRIEST"],
          trainer: { PRIEST: { level: 10, cost: 1500, races: [3] } },
        },
      },
    },
    {
      id: 2580,
      fields: {
        extra: { profession: { skillLine: 186, skill: 1, rank: 1, source: "trainer", cost: 10 } },
      },
    },
    { id: 4187, fields: { extra: { petAbility: true } } },
    {
      id: 768,
      fields: {
        extra: {
          questTaught: { DRUID: [{ races: [6, 96], level: 20, areas: [1638], quests: [98362] }] },
        },
      },
    },
    {
      id: 227,
      fields: {
        extra: {
          weaponSkill: {
            classes: ["DRUID"],
            cost: 1000,
            trainers: {
              Horde: [{ npc: 3044, name: "Miles Welsh", area: 1638, uiMapId: 1456, x: 1, y: 2 }],
            },
          },
        },
      },
    },
  ]);
});

test("WhatsTraining's per-class tables become class records keyed by class id", () => {
  const classes = wtClasses({
    overridden: { DRUID: [[5487, 9634]] },
    factions: {
      factions: { 81: { side: 2, city: true }, 609: { side: 0 }, 530: { side: 2, city: 1 } },
      roles: { DRUID: { Horde: [81, 609, 530] } },
    },
    tomes: {
      byLevel: { 8: [{ itemId: 16302, cost: 100, family: "Imp" }] },
      taught: { 16302: 20270 },
    },
  });
  assert.deepEqual(classes, [
    {
      id: 9,
      fields: {
        name: "WARLOCK",
        extra: {
          tomes: [{ itemId: 16302, level: 8, cost: 100, family: "Imp", taughtSpell: 20270 }],
        },
      },
    },
    {
      id: 11,
      fields: {
        name: "DRUID",
        extra: {
          rankGroups: [[5487, 9634]],
          trainerFactions: {
            Horde: [
              { id: 81, city: true },
              { id: 609, city: false },
              { id: 530, city: false },
            ],
          },
        },
      },
    },
  ]);
});

test("GatherLite nodes become object spawns in map percent; an object with no node keeps its gather facts only", () => {
  const objects = objectRecords(
    {
      324: {
        kind: "ore",
        name: "Small Thorium Vein",
        label: "Small Thorium Vein",
        minSkill: 245,
        levels: [245, 270, 295, 345],
      },
      1731: { kind: "ore", name: "Copper Vein", label: "Copper Vein", minSkill: 1 },
    },
    { 324: { 1419: [0.382, 0.333, 0.392, 0.284] }, 999: { 1420: [0.5, 0.5] } },
  );
  assert.deepEqual(JSON.parse(JSON.stringify(objects)), [
    {
      id: 324,
      fields: {
        name: "Small Thorium Vein",
        extra: { gather: { kind: "ore", minSkill: 245, levels: [245, 270, 295, 345] } },
        spawns: [
          { uiMapId: 1419, x: 38.2, y: 33.3 },
          { uiMapId: 1419, x: 39.2, y: 28.4 },
        ],
      },
    },
    { id: 1731, fields: { name: "Copper Vein", extra: { gather: { kind: "ore", minSkill: 1 } } } },
    { id: 999, fields: { spawns: [{ uiMapId: 1420, x: 50, y: 50 }] } },
  ]);
});

test("Pawn scales become scale records keyed by class and spec with the class bitmask", () => {
  assert.deepEqual(scaleRecords([{ class: 11, spec: 2, weights: { Agility: 1 } }]), [
    {
      id: 1102,
      fields: { classes: 1024, extra: { classId: 11, spec: 2, weights: { Agility: 1 } } },
    },
  ]);
});

test("an extractor's build is the first word of its addon's TOC version, null without a TOC", async (t) => {
  const addonsDir = sandbox(t);
  const put = (file, body) => writeFileSync(join(addonsDir, "Pawn", file), body);
  mkdirSync(join(addonsDir, "Pawn"));
  put(
    "ScaleTemplates.lua",
    "PawnNeverUsableStats = {}\nfunction PawnFindScaleTemplate() return {} end\nfunction PawnGetStatValuesForTemplate() return {} end",
  );
  put("ClassicHawsJon.lua", 'PawnAddPluginScaleFromTemplate("x", 11, 2, { Agility = 1 })');
  const bare = await extractPawn(addonsDir);
  assert.equal(bare.build, null);
  assert.deepEqual(
    bare.byType.scale.map((r) => r.id),
    [1102],
  );
  put("Pawn.toc", "## Title: Pawn\r\n## Version: 2.13.5 beta\r\n");
  assert.equal((await extractPawn(addonsDir)).build, "2.13.5");
});

test("Next Step learned spots become quest records listing each objective spot", () => {
  const quests = questRecords({
    "9:o2": { x: 1, y: 2, inst: 0 },
    "9:o1": { x: 1453.5, y: -10250.7, inst: 0, zone: 40, sub: "The Molsen Farm" },
    "cave:x": { x: 0, y: 0, inst: 0 },
  });
  assert.deepEqual(JSON.parse(JSON.stringify(quests)), [
    {
      id: 9,
      fields: {
        extra: {
          learnedSpots: [
            { objective: 1, x: 1453.5, y: -10250.7, inst: 0, zone: 40, sub: "The Molsen Farm" },
            { objective: 2, x: 1, y: 2, inst: 0 },
          ],
        },
      },
    },
  ]);
});

test("RXPGuides stat weights become one scale record per class, spec and level band, clear of Pawn ids", () => {
  const sets = [
    {
      class: "DRUID",
      kind: "Speedrun",
      min: 10,
      max: 19,
      title: "Druid 10-19",
      weights: { ITEM_MOD_AGILITY_SHORT: 1 },
      spec: "Feral Combat",
    },
    {
      class: "DRUID",
      kind: "Speedrun",
      min: 1,
      max: 9,
      title: "Druid 1-9",
      weights: { ITEM_MOD_INTELLECT_SHORT: 0.7 },
      spec: "Balance",
    },
    {
      class: "MAGE",
      kind: "Speedrun",
      min: 1,
      max: 9,
      title: "Mage 1-9",
      weights: { ITEM_MOD_INTELLECT_SHORT: 1 },
    },
    { class: "DEMONHUNTER", kind: "Speedrun", min: 1, max: 9, title: "x", weights: {} },
  ];
  assert.deepEqual(JSON.parse(JSON.stringify(weightRecords(sets))), [
    {
      id: 110110,
      fields: {
        classes: 1024,
        extra: {
          classId: 11,
          spec: "Feral Combat",
          kind: "Speedrun",
          title: "Druid 10-19",
          minLevel: 10,
          maxLevel: 19,
          weights: { ITEM_MOD_AGILITY_SHORT: 1 },
        },
      },
    },
    {
      id: 110001,
      fields: {
        classes: 1024,
        extra: {
          classId: 11,
          spec: "Balance",
          kind: "Speedrun",
          title: "Druid 1-9",
          minLevel: 1,
          maxLevel: 9,
          weights: { ITEM_MOD_INTELLECT_SHORT: 0.7 },
        },
      },
    },
    {
      id: 80001,
      fields: {
        classes: 128,
        extra: {
          classId: 8,
          kind: "Speedrun",
          title: "Mage 1-9",
          minLevel: 1,
          maxLevel: 9,
          weights: { ITEM_MOD_INTELLECT_SHORT: 1 },
        },
      },
    },
  ]);
});

test("RXPGuides dangerous mobs become npc danger entries by name, one entry per faction and description with its places", () => {
  assert.equal(mobName("Ana'thek the Cruel <Skullsplitter Chief>"), "Ana'thek the Cruel");
  assert.equal(mobName("Besseleth "), "Besseleth");
  const row = (name, x, y, patrol) => ({
    name,
    min: 11,
    max: 11,
    class: "Elite",
    move: "Idle",
    notes: "Charge / Stun",
    x,
    y,
    ...(patrol ? { patrol } : {}),
  });
  const dangers = {
    Alliance: { 1429: [row("Hogger", 0.254, 0.938), row("Hogger", 0.286, 0.916, true)] },
    Horde: { 1429: [row("Hogger ", 0.254, 0.938)], 1411: [row("Nobody", 0.1, 0.1)] },
  };
  const { records, unresolved } = dangerRecords(dangers, new Map([["Hogger", [448]]]));
  const entry = {
    minLevel: 11,
    maxLevel: 11,
    class: "Elite",
    move: "Idle",
    notes: "Charge / Stun",
  };
  assert.deepEqual(JSON.parse(JSON.stringify(records)), [
    {
      id: 448,
      fields: {
        extra: {
          danger: [
            {
              faction: "A",
              ...entry,
              places: [
                { uiMapId: 1429, x: 25.4, y: 93.8 },
                { uiMapId: 1429, x: 28.6, y: 91.6, patrol: true },
              ],
            },
            { faction: "H", ...entry, places: [{ uiMapId: 1429, x: 25.4, y: 93.8 }] },
          ],
        },
      },
    },
  ]);
  assert.deepEqual(unresolved, ["Nobody"]);
});

test("Next Step notes join the learned spots on their quest; caves, docks and crossings become zone records by area id", () => {
  assert.deepEqual(
    JSON.parse(
      JSON.stringify(
        questRecords(
          { "846:o1": { x: 1, y: 2, inst: 1 } },
          { "846:o1": "Quest is up top", x: "dropped" },
        ),
      ),
    ),
    [
      {
        id: 846,
        fields: {
          extra: {
            learnedSpots: [{ objective: 1, x: 1, y: 2, inst: 1 }],
            notes: [{ objective: 1, text: "Quest is up top" }],
          },
        },
      },
    ],
  );
  const areas = areaIdsByName(
    "    [0] = 0, -- Existing fail-safe\n    [111] = 1436, -- Jangolode Mine -> Westfall\n",
    '    [718] = {"Wailing Caverns",nil,17,{{17, 46, 36.5}}},\n',
  );
  assert.deepEqual(
    [...areas],
    [
      ["Existing fail-safe", [0]],
      ["Jangolode Mine", [111]],
      ["Wailing Caverns", [718]],
    ],
  );
  const { records, unresolved } = nextStepZones(
    {
      entrances: {
        "Jangolode Mine": [{ x: 1344.2, y: -10033.3, inst: 0 }],
        Nowhere: [{ x: 1, y: 1, inst: 0 }],
      },
      ports: [
        {
          faction: "Horde",
          kind: "zeppelin",
          name: "Orgrimmar",
          npc: [9564],
          to: ["Undercity"],
          x: 50.8,
          y: 13.5,
          zone: 14,
        },
        {
          faction: "Alliance",
          kind: "boat",
          name: "Auberdine",
          to: ["Menethil Harbor"],
          x: 32,
          y: 43,
          zone: 148,
        },
      ],
      crossings: [{ a: 1497, b: 85, x: 61.8, y: 65, zone: 85 }],
    },
    areas,
  );
  assert.deepEqual(JSON.parse(JSON.stringify(records)), [
    { id: 111, fields: { extra: { entrances: [{ x: 1344.2, y: -10033.3, inst: 0 }] } } },
    {
      id: 14,
      fields: {
        extra: {
          docks: [
            {
              name: "Orgrimmar",
              kind: "zeppelin",
              faction: "Horde",
              to: ["Undercity"],
              npcs: [9564],
              x: 50.8,
              y: 13.5,
            },
          ],
        },
      },
    },
    {
      id: 148,
      fields: {
        extra: {
          docks: [
            {
              name: "Auberdine",
              kind: "boat",
              faction: "Alliance",
              to: ["Menethil Harbor"],
              x: 32,
              y: 43,
            },
          ],
        },
      },
    },
    { id: 85, fields: { extra: { crossings: [{ from: 1497, to: 85, x: 61.8, y: 65 }] } } },
  ]);
  assert.deepEqual(unresolved, ["Nowhere"]);
});

test("contractLines sorts by id and refuses an id given twice", () => {
  const text = contractLines("pawn", "scale", [
    { id: 2, fields: { a: 1 } },
    { id: 1, fields: { a: undefined, b: 2 } },
  ]);
  assert.deepEqual(
    text
      .trim()
      .split("\n")
      .map((l) => {
        const r = JSON.parse(l);
        return [r.id, r.type, r.source, r.fields];
      }),
    [
      [1, "scale", "pawn", { b: 2 }],
      [2, "scale", "pawn", { a: 1 }],
    ],
  );
  assert.throws(
    () =>
      contractLines("pawn", "scale", [
        { id: 1, fields: {} },
        { id: 1, fields: {} },
      ]),
    { code: "DUPLICATE_ID" },
  );
});

test("an extracted questie source joins QuestieDB's quest dump under one source in the store", async (t) => {
  const root = sandbox(t);
  const counts = writeSource(
    root,
    "questie",
    { quest: [{ id: 31, fields: { extra: { hidden: "map" } } }] },
    { build: "1", ranAt: "t" },
  );
  assert.deepEqual(counts, { quest: 1 });
  const manifest = JSON.parse(readFileSync(join(root, "out", "questie", "manifest.json"), "utf8"));
  assert.deepEqual(
    { ...manifest.types.quest, hash: typeof manifest.types.quest.hash },
    { expected: 1, collected: 1, missing: [], missingCount: 0, failed: [], hash: "string" },
  );
  const questsDir = join(root, "quests");
  mkdirSync(questsDir);
  writeFileSync(
    join(questsDir, "1421.json"),
    JSON.stringify({
      uiMapId: 1421,
      quests: [
        {
          id: 31,
          name: "Questie Only",
          level: 10,
          requiredLevel: 8,
          classes: 0,
          races: 0,
          flags: 0,
          special: 0,
          sort: 3,
          objectives: [],
          starts: [],
          ends: [],
        },
      ],
      npcs: [],
    }),
  );
  await normalize({ inRoot: root, outRoot: root, questsDir, log: () => {} });
  const [q31] = readFileSync(join(root, "store", "quest.jsonl"), "utf8")
    .trim()
    .split("\n")
    .map((l) => JSON.parse(l));
  assert.deepEqual(
    [q31.fields.name, q31.fields.extra.hidden, q31.sources.name, q31.sources["extra.hidden"]],
    ["Questie Only", "map", "questie", "questie"],
  );
});

test("an addon whose data cannot be read is named, and the ones after it are still extracted", async (t) => {
  const dir = sandbox(t);
  const addonsDir = join(dir, "AddOns");
  const put = (folder, file, body) => {
    mkdirSync(join(addonsDir, folder, "Data"), { recursive: true });
    writeFileSync(join(addonsDir, folder, "Data", file), body);
  };
  put("Spoken_Quests", "Compendium.lua", "SpokenQuestsCompendium = {}");
  put(
    "ForeverDungeonJournal",
    "Dungeons.lua",
    'local _, ns = ...\nns.DB = { { name = "A", quests = { { id = 5723, name = "Testing", level = 15 } } } }',
  );
  put("ForeverDungeonJournal", "QuestMaps.lua", "local _, ns = ...\nns.QUEST_START_MAPS = {}");
  const { result, failed } = await extractAll({
    addonsDir,
    out: dir,
    sources: ["spoken", "dungeon-journal", "saves"],
    log: () => {},
  });
  assert.deepEqual(Object.keys(failed), ["spoken"]);
  assert.deepEqual(result, { "dungeon-journal": { quest: 1 }, saves: null });
});
