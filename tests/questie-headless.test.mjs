/**
 * QuestieDB loaded headlessly (tools/questie.mjs). The encoding stand-ins are checked against the RFC vectors; the
 * parity test runs the whole load and dump against an in-game `/taur dump quests all` (tools/snapshot.mjs --all writes
 * it to .work/questie-dump-reference with the Plan.lua, zone table, adapter files and QuestieDB version the game loaded)
 * and is skipped on a machine without the install or that dump, or when the install's QuestieDB differs from the dump's. Every difference it finds must have one of the causes in CAUSES.
 */

import assert from "node:assert/strict";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { deflateSync } from "node:zlib";

import { questRecords } from "../tools/forever/extract/questie.mjs";
import { globalAsJson } from "../tools/lua.mjs";
import {
  CAUSES,
  compareQuestDirs,
  difference,
  headlessDump,
  loadQuestieDB,
  questieVersion,
  stubEngine,
  tocFiles,
} from "../tools/questie.mjs";
import { REFERENCE_DIR, writeQuestData } from "../tools/snapshot.mjs";
import { skipIf } from "./skip-if.mjs";
import { tempDir } from "./temp-dir.mjs";

const root = join(import.meta.dirname, "..");

async function inLua(source, names) {
  const lua = await stubEngine();
  try {
    await lua.doString(
      `local function bytes(h) return (h:gsub("..", function(x) return string.char(tonumber(x, 16)) end)) end\n${source}`,
    );
    const out = {};
    for (const name of names) out[name] = await globalAsJson(lua, name);
    return out;
  } finally {
    lua.global.close();
  }
}

test("C_EncodingUtil.DeserializeCBOR decodes the RFC 8949 Appendix A examples as the game's Lua tables", async () => {
  const vectors = [
    ["00", 0],
    ["17", 23],
    ["1818", 24],
    ["1903e8", 1000],
    ["20", -1],
    ["3863", -100],
    ["f93c00", 1],
    ["f93e00", 1.5],
    ["f9c400", -4],
    ["fb3ff199999999999a", 1.1],
    ["fa47c35000", 100000],
    ["f4", false],
    ["f5", true],
    ["6449455446", "IETF"],
    ["83010203", [1, 2, 3]],
    ["a26161016162820203", { a: 1, b: [2, 3] }],
  ];
  const source = `__out = {}\n${vectors.map(([hex], i) => `__out[${i + 1}] = C_EncodingUtil.DeserializeCBOR(bytes("${hex}"))`).join("\n")}
__map = C_EncodingUtil.DeserializeCBOR(bytes("a201020304"))
__mapKeys = { __map[1], __map[3], math.type(next(__map)) }`;
  const { __out, __mapKeys } = await inLua(source, ["__out", "__mapKeys"]);
  assert.deepEqual(
    __out,
    vectors.map(([, v]) => v),
  );
  assert.deepEqual(
    __mapKeys,
    [2, 4, "integer"],
    "a CBOR map with integer keys indexes like the game's table: t[1], t[3]",
  );
});

test("C_EncodingUtil.DecodeBase64 decodes the RFC 4648 section 10 vectors, and DecompressString inflates", async () => {
  const packed = deflateSync(Buffer.from("QuestieDB id header")).toString("base64");
  const { __out } = await inLua(
    `__out = { C_EncodingUtil.DecodeBase64("Zg=="), C_EncodingUtil.DecodeBase64("Zm9vYmE="),
    C_EncodingUtil.DecodeBase64("Zm9vYmFy"), C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64("${packed}"), 1) }`,
    ["__out"],
  );
  assert.deepEqual(__out, ["f", "fooba", "foobar", "QuestieDB id header"]);
});

test("the TOC file list keeps its order, drops metadata and comments, and turns backslashes into slashes", () => {
  assert.deepEqual(
    tocFiles(
      "## Interface: 16001\r\n# GENERATED\r\n\r\nsrc\\config.lua\r\nsupport\\Forever\\Zones\\dungeons.lua\r\n",
    ),
    ["src/config.lua", "support/Forever/Zones/dungeons.lua"],
  );
});

test("a field difference is float below 1e-9, order of the same points, or a value", () => {
  const p = (x, y) => ({ uiMapId: 1411, x, y });
  assert.equal(difference([p(0.42060000000000003, 0.5)], [p(0.4206, 0.5)]), "float");
  assert.equal(difference([p(0.1, 0.2), p(0.3, 0.4)], [p(0.3, 0.4), p(0.1, 0.2)]), "order");
  assert.equal(
    difference(
      [
        { points: [[0.1, 0.2]], uiMapId: 1 },
        { points: [[0.5, 0.6]], uiMapId: 2 },
      ],
      [
        { points: [[0.5, 0.6]], uiMapId: 2 },
        { points: [[0.1, 0.2]], uiMapId: 1 },
      ],
    ),
    "order",
  );
  assert.equal(difference([p(0.1, 0.2)], [p(0.1, 0.21)]), "value");
  assert.equal(
    difference(
      [
        [0.1, 0.2],
        [0.3, 0.4],
      ],
      [
        [0.3, 0.4],
        [0.1, 0.2],
      ],
    ),
    "value",
    "a path's own points keep their order",
  );
  assert.equal(difference([211022], [211033]), "value");
  assert.equal(difference({ id: 2 }, { id: 2 }), null);
});

test("two data/quests folders compare per map, row and field; a row or map one side lacks is unexplained", (t) => {
  const dir = () => tempDir(t, "taur-parity-");
  const a = dir();
  const b = dir();
  const write = (d, name, v) => writeFileSync(join(d, name), JSON.stringify(v));
  const quest = (id, x) => ({ id, name: `Q${id}`, starts: [{ uiMapId: 1411, x, y: 0.5 }] });
  write(a, "1411.json", {
    uiMapId: 1411,
    quests: [quest(1, 0.42060000000000003), quest(2, 0.1)],
    npcs: [{ id: 9, finishers: [211022] }],
  });
  write(b, "1411.json", {
    uiMapId: 1411,
    quests: [quest(1, 0.4206), quest(3, 0.1)],
    npcs: [{ id: 9, finishers: [211033] }],
  });
  write(b, "1412.json", { uiMapId: 1412, quests: [], npcs: [] });
  const r = compareQuestDirs(a, b);
  assert.deepEqual(r.fields, { "quests.starts": { float: 1, order: 0 } });
  assert.deepEqual(r.unexplained, [
    { map: "1412.json", kind: "map" },
    { map: "1411.json", kind: "quests", id: 2 },
    { map: "1411.json", kind: "quests", id: 3 },
    {
      map: "1411.json",
      kind: "npcs",
      id: 9,
      field: "finishers",
      actual: [211022],
      expected: [211033],
    },
  ]);
});

const configPath = join(root, "tauracle.config.json");
const wowRoot = existsSync(configPath)
  ? JSON.parse(readFileSync(configPath, "utf8")).wowRoot
  : null;
const addonsDir = wowRoot ? join(wowRoot, "Interface", "AddOns") : null;
const installed = addonsDir && existsSync(join(addonsDir, "QuestieDB", "QuestieDB_Forever.toc"));
const beside = (name, fallback) =>
  existsSync(join(REFERENCE_DIR, name)) ? join(REFERENCE_DIR, name) : fallback;
const plan = beside("Plan.lua", join(root, "addon", "Tauracle", "Generated", "Plan.lua"));
const dataAddon = beside("Tauracle_Data", join(root, "addon", "Tauracle_Data"));
const pinnedAdapter = join(REFERENCE_DIR, "Tauracle");
const loadMissing = [
  !installed && "the QuestieDB install (wowRoot)",
  !existsSync(plan) && plan,
  !existsSync(join(dataAddon, "Zones.lua")) && dataAddon,
].filter(Boolean);
const redump =
  "run /taur dump quests all in game, /reload, close the game, then node tools/snapshot.mjs --all";
const pinnedVersion = existsSync(join(REFERENCE_DIR, "questiedb.txt"))
  ? readFileSync(join(REFERENCE_DIR, "questiedb.txt"), "utf8").trim()
  : null;
const paritySkip = loadMissing.length
  ? `missing ${loadMissing.join(", ")}`
  : existsSync(join(REFERENCE_DIR, "1411.json"))
    ? !existsSync(pinnedAdapter) || !pinnedVersion
      ? `the in-game dump has no adapter copy or QuestieDB version beside it: ${redump}`
      : pinnedVersion === questieVersion(addonsDir)
        ? false
        : `the in-game dump ran QuestieDB ${pinnedVersion}, the install is ${questieVersion(addonsDir)}: ${redump}`
    : `missing ${REFERENCE_DIR}`;

test(
  "the headless load and dump of the live adapter runs with no error and no global the stubs lack",
  skipIf(loadMissing.length ? `missing ${loadMissing.join(", ")}` : false),
  async (t) => {
    t.diagnostic(`real data: ${[addonsDir, plan, dataAddon].join(", ")}`);
    const { dump, missing, errors } = await headlessDump({
      addonsDir,
      dataAddon,
      plan,
      faction: "Horde",
    });
    assert.deepEqual(errors, []);
    assert.deepEqual(missing, [], "QuestieDB read no global STUBS lacks");
    assert.ok(Object.keys(dump.quests ?? {}).length > 0);
  },
);

test(
  "QuestieDB's faction corrections follow UnitFactionGroup: quest 78124 starts at the Horde or the Alliance NPC",
  skipIf(installed ? false : "no QuestieDB install (wowRoot in tauracle.config.json)"),
  async (t) => {
    t.diagnostic(`real data: ${addonsDir}`);
    const startedBy = async (faction) => {
      const { lua } = await loadQuestieDB(addonsDir, { faction });
      try {
        await lua.doString('__out = LibQuestieDB.Quest.Get(78124, "startedBy")');
        return await globalAsJson(lua, "__out");
      } finally {
        lua.global.close();
      }
    };
    assert.deepEqual(
      await startedBy("Horde"),
      [[211022], [409496]],
      "QuestieDB foreverQuestFixes.lua questFixesHorde[78124].startedBy",
    );
    assert.notDeepEqual(await startedBy("Alliance"), [[211022], [409496]]);
  },
);

test(
  "the headless dump matches the in-game dump per map, row and field, each difference with a known cause",
  skipIf(paritySkip),
  async (t) => {
    t.diagnostic(
      `real data: ${[addonsDir, REFERENCE_DIR, plan, dataAddon, pinnedAdapter].join(", ")}`,
    );
    const { dump, missing, errors } = await headlessDump({
      addonsDir,
      dataAddon,
      plan,
      faction: "Horde",
      tauracleDir: pinnedAdapter,
    });
    assert.deepEqual(errors, []);
    assert.deepEqual(missing, [], "QuestieDB read no global STUBS lacks");
    const out = join(tempDir(t, "taur-headless-"), "quests");
    mkdirSync(out);
    writeQuestData(dump, out);
    const r = compareQuestDirs(out, REFERENCE_DIR);
    for (const [field, counts] of Object.entries(r.fields))
      t.diagnostic(`${field} float=${counts.float} order=${counts.order}`);
    t.diagnostic(
      `maps=${r.maps} rows=${r.rows} causes: float = ${CAUSES.float}; order = ${CAUSES.order}`,
    );
    assert.ok(r.maps > 0 && r.rows > 0);
    assert.deepEqual(
      r.unexplained.slice(0, 20),
      [],
      `${r.unexplained.length} differences with no known cause`,
    );
  },
);

test(
  "the questie extractor gives every QuestieDB quest a quest record, as the in-game dump shows quest 784",
  skipIf(installed ? false : "no QuestieDB install (wowRoot in tauracle.config.json)"),
  async (t) => {
    t.diagnostic(`real data: ${addonsDir}`);
    const records = await questRecords(addonsDir);
    assert.ok(
      records.length > 5648,
      `${records.length} quests, more than the 5648 the dump places on a map`,
    );
    assert.deepEqual(records.find((r) => r.id === 784).fields, {
      name: "Vanquish the Betrayers",
      level: 7,
      minLevel: 3,
      races: 8589934770,
      objectives: [
        { kind: "npc", id: 3128, text: "Kul Tiras Sailor" },
        { kind: "npc", id: 3129, text: "Kul Tiras Marine" },
        { kind: "npc", id: 3192, text: "Lieutenant Benedict" },
      ],
      extra: { flags: 8, special: 0, sort: 14 },
    });
  },
);
