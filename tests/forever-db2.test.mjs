import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { repoRoot } from "../tools/config.mjs";
import { runDb2, TABLE_MAP, TYPES } from "../tools/forever/db2.mjs";
import { byCodeUnit } from "../tools/order.mjs";
import { fixtureText, readLines } from "./jsonl-files.mjs";
import { tempDir } from "./temp-dir.mjs";

const fixture = (table) => fixtureText("forever", "db2", `${table}.csv`);
const KEY = "11111111222222223333333344444444";
const buildInfo = (version, key = KEY) =>
  `Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|Version!STRING:0|Product!STRING:0\nus|1|${key}|${version}|wowf\n`;
const BUILDS = {
  wowf: [
    {
      product: "wowf",
      version: "1.60.1.71200",
      created_at: "2026-12-01 10:00:00",
      build_config: "cccccccccccccccccccccccccccccccc",
    },
    {
      product: "wowf",
      version: "1.60.1.71139",
      created_at: "2026-11-25 19:13:07",
      build_config: KEY,
    },
  ],
};
const LAST_MODIFIED = "Mon, 30 Nov 2026 22:34:49 GMT";
const sha = (text) => createHash("sha256").update(text).digest("hex");

function sandbox(t, { absent = [], status = {} } = {}) {
  const dir = tempDir(t, "tauracle-db2-");
  const wowRoot = join(dir, "game", "_forever_");
  mkdirSync(wowRoot, { recursive: true });
  writeFileSync(join(dir, "game", ".build.info"), buildInfo("1.60.1.71139"));
  const calls = [];
  const lines = [];
  const web = {
    cacheRoot: join(dir, "cache"),
    rawCacheRoot: join(dir, "raw"),
    ledgerPath: join(dir, "refresh.json"),
    now: () => new Date("2026-12-03T12:00:00Z"),
    sleep: async () => {},
    plain: async (url, { headers = {} } = {}) => {
      calls.push({ url, headers });
      if (url === "https://wago.tools/api/builds")
        return { status: 200, text: JSON.stringify(BUILDS) };
      const m = /^https:\/\/wago\.tools\/db2\/(\w+)\/csv\?build=([\d.]+)$/.exec(url);
      if (!m) return { status: 404, text: "not found" };
      const [, table] = m;
      if (status[table]) return { status: status[table], text: "error" };
      if (absent.includes(table)) return { status: 400, text: '{"errors":"Table not found."}' };
      if (headers["If-Modified-Since"] === LAST_MODIFIED) return { status: 304, text: "" };
      return { status: 200, text: fixture(table), lastModified: LAST_MODIFIED };
    },
  };
  const root = join(dir, "forever");
  const run = (opts = {}) =>
    runDb2({ wowRoot, web, root, log: (line) => lines.push(line), ...opts });
  const file = (type) => join(root, "out", "db2", `${type}.jsonl`);
  const out = (type) => readFileSync(file(type), "utf8");
  const records = (type) => readLines(file(type));
  const manifest = () =>
    JSON.parse(readFileSync(join(root, "out", "db2", "manifest.json"), "utf8"));
  return { dir, root, wowRoot, calls, lines, run, out, records, manifest };
}

const fieldsById = (records) => Object.fromEntries(records.map((r) => [r.id, r.fields]));

test("every contract type the client carries has its wago table in the map, and each table names a contract type", () => {
  assert.deepEqual([...TYPES].sort(byCodeUnit), [
    "encounter",
    "faction",
    "item",
    "itemset",
    "quest",
    "skill",
    "spell",
    "talent",
    "taxi",
    "zone",
  ]);
  for (const [table, def] of Object.entries(TABLE_MAP))
    assert.ok(TYPES.includes(def.type), `${table} -> ${def.type}`);
});

test("items join Item and ItemSparse by id; Item rows without ItemSparse are hidden in the client", async (t) => {
  const s = sandbox(t);
  await s.run();
  const items = s.records("item");
  assert.deepEqual(
    items.map((r) => r.id),
    [17, 25, 40, 900],
    "sorted by id; ItemSparse-only 900 kept",
  );
  assert.deepEqual(fieldsById(items), {
    17: {
      class: 4,
      subclass: 4,
      slot: 4,
      name: "Test Shirt, Plain",
      quality: 1,
      itemLevel: 1,
      minLevel: 0,
      classes: -1,
      races: -1,
      extra: { sellPrice: 1, buyPrice: 5, bonding: 0 },
    },
    25: {
      class: 2,
      subclass: 7,
      slot: 21,
      name: "Worn Practice Blade",
      quality: 1,
      itemLevel: 2,
      minLevel: 1,
      classes: -1,
      races: -1,
      extra: {
        description: 'Says "hi"\ntwice',
        statAllocations: [
          { stat: 7, allocation: 4000 },
          { stat: 3, allocation: 2500 },
        ],
        sellPrice: 7,
        buyPrice: 35,
        bonding: 0,
      },
    },
    40: { class: 15, subclass: 0, slot: 0 },
    900: {
      name: "Orphan Charm",
      quality: 2,
      itemLevel: 10,
      minLevel: 5,
      classes: 4,
      races: 1101,
      extra: {
        sellPrice: 0,
        buyPrice: 0,
        bonding: 1,
        startQuestId: 321,
        itemSetId: 41,
        requiredSkill: 164,
        requiredSkillRank: 25,
      },
    },
  });
  assert.equal(items[0].type, "item");
  assert.equal(items[0].source, "db2");
  assert.equal(
    items[0].hash,
    sha('17,4,4,6,4,3,132759\n17,,"Test Shirt, Plain",-1,-1,0,0,-1,1,5,0,0,1,-1,0,0,0,0,4,1'),
    "hash of the raw rows it came from, Item first",
  );
  const m = s.manifest().types.item;
  assert.deepEqual(
    {
      expected: m.expected,
      collected: m.collected,
      missing: m.missing,
      missingCount: m.missingCount,
      failed: m.failed,
      hiddenInClient: m.hiddenInClient,
    },
    { expected: 4, collected: 4, missing: [], missingCount: 0, failed: [], hiddenInClient: 1 },
  );
  assert.equal(m.hash, sha(s.out("item")));
});

test("spells take the name, rank, difficulty-0 levels and school; a spell without SpellName is hidden", async (t) => {
  const s = sandbox(t);
  await s.run({ types: ["spell"] });
  assert.deepEqual(fieldsById(s.records("spell")), {
    5: { name: "Test Kill" },
    7: { extra: { subtext: "Passive" } },
    133: {
      name: "Fireball",
      rank: 1,
      extra: { description: "Hurls a fiery ball.", baseLevel: 1, maxLevel: 0 },
      level: 1,
      school: 4,
    },
    143: {
      name: "Fireball",
      rank: 2,
      extra: {
        description: "Hurls a bigger fiery ball.",
        auraDescription: "Burning.",
        baseLevel: 6,
        maxLevel: 11,
      },
      level: 6,
      school: 4,
    },
  });
  const m = s.manifest().types.spell;
  assert.equal(m.expected, 4);
  assert.equal(m.hiddenInClient, 1);
});

test("talents, skills, zones and taxi nodes pull their joined and looked-up rows", async (t) => {
  const s = sandbox(t);
  await s.run({ types: ["talent", "skill", "zone", "taxi"] });
  assert.deepEqual(fieldsById(s.records("talent")), {
    23: {
      name: "Fireball",
      extra: { tabId: 41, tier: 2, column: 3, ranks: [133, 143], tabName: "Fire", tabOrder: 1 },
      classes: 128,
    },
    24: {
      extra: {
        tabId: 41,
        tier: 3,
        column: 1,
        ranks: [999],
        prereqs: [{ talentId: 23, rank: 1 }],
        tabName: "Fire",
        tabOrder: 1,
      },
      classes: 128,
    },
  });
  assert.deepEqual(fieldsById(s.records("skill")), {
    6: {
      name: "Frost",
      extra: {
        categoryId: 7,
        abilities: [
          {
            id: 69,
            spellId: 116,
            minSkillRank: 1,
            classMask: 128,
            acquireMethod: 0,
            trivialHigh: 0,
            trivialLow: 0,
          },
        ],
      },
    },
    164: {
      name: "Blacksmithing",
      extra: {
        description: "Craft metal",
        categoryId: 11,
        abilities: [
          {
            id: 2660,
            spellId: 2660,
            minSkillRank: 1,
            classMask: 0,
            acquireMethod: 1,
            trivialHigh: 15,
            trivialLow: 10,
          },
          {
            id: 2661,
            spellId: 2661,
            minSkillRank: 15,
            classMask: 0,
            acquireMethod: 0,
            trivialHigh: 55,
            trivialLow: 45,
          },
        ],
      },
    },
  });
  assert.deepEqual(fieldsById(s.records("zone")), {
    1: {
      name: "Test Morogh",
      extra: {
        internalName: "TestMorogh",
        mapId: 0,
        explorationLevel: 0,
        factionGroupMask: 2,
        mapName: "Eastern Kingdoms",
      },
    },
    2: {
      name: "Longshore",
      extra: {
        internalName: "Longshore",
        mapId: 0,
        parentAreaId: 40,
        explorationLevel: 0,
        factionGroupMask: 0,
        mapName: "Eastern Kingdoms",
      },
    },
    14: {
      name: "Testotar",
      extra: {
        internalName: "Testotar",
        mapId: 1,
        explorationLevel: 0,
        factionGroupMask: 4,
        mapName: "Kalimdor",
        uiMapId: 1411,
        uiMaps: [{ id: 1411, name: "Testotar" }],
      },
    },
  });
  assert.deepEqual(fieldsById(s.records("taxi")), {
    1: {
      name: "Test Abbey",
      extra: {
        mapId: 0,
        position: { x: -8888.5, y: -0.25, z: 94.75 },
        flags: 1024,
        mountCreatureIds: [308, 0],
        paths: [
          { id: 7, to: 2, cost: 110 },
          { id: 8, to: 5, cost: 20 },
        ],
      },
    },
    2: {
      name: "Test City, Testshire",
      extra: {
        mapId: 0,
        position: { x: -8832.5, y: 478.5, z: 109.5 },
        flags: 1025,
        mountCreatureIds: [0, 541],
        paths: [{ id: 6, to: 1, cost: 110 }],
      },
    },
  });
  const { tables } = s.manifest();
  assert.equal(tables.SkillLineAbility.rows, 4);
  assert.equal(
    tables.SkillLineAbility.orphans,
    1,
    "ability 9999 names skill line 777, which SkillLine lacks",
  );
  assert.equal(tables.UiMapAssignment.orphans, 1, "the continent assignment has AreaID 0");
  assert.equal(tables.TaxiPath.orphans, 0);
});

test("factions, item sets, encounters and quest ids map one row to one record", async (t) => {
  const s = sandbox(t);
  await s.run({ types: ["faction", "itemset", "encounter", "quest"] });
  assert.deepEqual(fieldsById(s.records("faction")), {
    1: { name: "PLAYER, Test", extra: { reputationIndex: -1 } },
    72: {
      name: "Test City",
      extra: {
        description: "The test city.",
        reputationIndex: 19,
        parentFactionId: 469,
        reputation: [
          { slot: 0, raceMasks: [1101, 0], classMask: 0, base: 3000, max: 0, flags: 16 },
          { slot: 1, raceMasks: [690, 0], classMask: 0, base: -42000, max: 0, flags: 4 },
        ],
      },
    },
  });
  assert.deepEqual(fieldsById(s.records("itemset")), {
    1: { name: "The Testers", extra: { itemIds: [11729, 11726] } },
    41: {
      name: "Test Arms",
      extra: { itemIds: [12940, 12939], requiredSkill: 164, requiredSkillRank: 200 },
    },
  });
  assert.deepEqual(fieldsById(s.records("encounter")), {
    227: {
      name: "High Tester Gerstahn",
      extra: { mapId: 230, difficultyId: 0, orderIndex: 0, faction: -1 },
    },
  });
  assert.deepEqual(fieldsById(s.records("quest")), {
    1: { extra: { uniqueBitFlag: 46698 } },
    2: { extra: { uniqueBitFlag: 2617 } },
  });
});

test("the manifest names the build, each table's row count and the per-type expected and collected counts", async (t) => {
  const s = sandbox(t);
  const result = await s.run();
  const m = s.manifest();
  assert.equal(result.skipped, false);
  assert.equal(m.source, "db2");
  assert.deepEqual(m.build, { product: "wowf", version: "1.60.1.71139", buildKey: KEY });
  assert.equal(m.ranAt, "2026-12-03T12:00:00.000Z");
  assert.deepEqual(m.absentTables, []);
  assert.equal(m.tables.Item.rows, 3);
  assert.equal(m.tables.ItemSparse.rows, 3);
  assert.equal(m.tables.TaxiPath.rows, 3);
  assert.deepEqual(
    Object.fromEntries(Object.entries(m.types).map(([k, v]) => [k, [v.expected, v.collected]])),
    {
      item: [4, 4],
      spell: [4, 4],
      talent: [2, 2],
      skill: [2, 2],
      zone: [3, 3],
      taxi: [2, 2],
      faction: [2, 2],
      itemset: [2, 2],
      encounter: [1, 1],
      quest: [2, 2],
    },
  );
  assert.equal(Object.keys(TABLE_MAP).length, 20);
  assert.equal(s.calls.length, 21, "one request per table plus the build list");
  assert.ok(
    s.lines.some((l) => /^done item collected=4\/4 missing=0 hidden=1 failed=0$/.test(l)),
    s.lines.join("\n"),
  );
  assert.ok(
    s.lines.some((l) =>
      /^done db2 build=1\.60\.1\.71139 types=10 tables=20 absent=0 failed=0 requests=21 /.test(l),
    ),
    s.lines.join("\n"),
  );
});

test("an unchanged build with every output present is skipped with no request; --force revalidates and keeps bytes", async (t) => {
  const s = sandbox(t);
  await s.run();
  const before = s.out("item");
  const first = s.calls.length;

  const again = await s.run();
  assert.equal(again.skipped, true);
  assert.equal(s.calls.length, first, "no request at all");
  assert.ok(s.lines.some((l) => l.startsWith("skip db2 build=1.60.1.71139")));

  const forced = await s.run({ force: true });
  assert.equal(forced.skipped, false);
  const csvCalls = s.calls.slice(first).filter((c) => c.url.includes("/db2/"));
  assert.equal(csvCalls.length, 20);
  assert.ok(
    csvCalls.every((c) => c.headers["If-Modified-Since"] === LAST_MODIFIED),
    "each table is a conditional request",
  );
  assert.equal(s.out("item"), before, "a 304 rebuilds the same bytes from the cached CSV");
  assert.ok(Object.values(s.manifest().tables).every((tb) => tb.via === "not-modified"));
});

test("a missing output file reruns from the cache; a new build fetches its own tables", async (t) => {
  const s = sandbox(t);
  await s.run();
  const first = s.calls.length;
  rmSync(join(s.root, "out", "db2", "zone.jsonl"));
  const rerun = await s.run();
  assert.equal(rerun.skipped, false);
  assert.equal(s.calls.length, first, "same day: every table from the cache");
  assert.equal(s.records("zone").length, 3);

  writeFileSync(
    join(s.wowRoot, "..", ".build.info"),
    buildInfo("1.60.1.71200", "cccccccccccccccccccccccccccccccc"),
  );
  await s.run();
  const fresh = s.calls.slice(first).filter((c) => c.url.includes("/db2/"));
  assert.equal(fresh.length, 20);
  assert.ok(fresh.every((c) => c.url.endsWith("?build=1.60.1.71200")));
  assert.equal(s.manifest().build.version, "1.60.1.71200");
});

test("a table wago lacks is recorded as absent; its type has an empty output and a later run still skips", async (t) => {
  const s = sandbox(t, { absent: ["QuestV2", "UiMap"] });
  const result = await s.run();
  assert.equal(result.ok, true);
  const m = s.manifest();
  assert.deepEqual(m.absentTables, ["QuestV2", "UiMap"]);
  assert.deepEqual(
    { ...m.types.quest, hash: undefined },
    {
      expected: 0,
      collected: 0,
      missing: [],
      missingCount: 0,
      failed: [],
      hiddenInClient: 0,
      absent: ["QuestV2"],
      hash: undefined,
    },
  );
  assert.equal(s.out("quest"), "");
  assert.deepEqual(
    s.records("zone").find((r) => r.id === 14).fields.extra.uiMaps,
    [{ id: 1411 }],
    "the assignment stays; the name it lacks is absent",
  );
  const calls = s.calls.length;
  assert.equal((await s.run()).skipped, true);
  assert.equal(s.calls.length, calls);
});

test("a table that fails for another reason marks its type failed, keeps the old output and is retried next run", async (t) => {
  const s = sandbox(t, { status: { Faction: 503 } });
  const result = await s.run();
  assert.equal(result.ok, false);
  const m = s.manifest();
  assert.deepEqual(m.failedTables, [{ table: "Faction", code: "HTTP_503" }]);
  assert.deepEqual(m.types.faction.failed, [{ id: null, code: "HTTP_503" }]);
  assert.equal(existsSync(join(s.root, "out", "db2", "faction.jsonl")), false);
  assert.equal(s.records("item").length, 4, "other types are written");
  const rerun = await s.run({ force: true });
  assert.equal(rerun.skipped, false);
});

test("--ids and --max mark the type partial, list what they left out as missing, and do not count as a finished run", async (t) => {
  const s = sandbox(t);
  await s.run({ types: ["item"], ids: [1, 100], max: 1 });
  assert.deepEqual(
    s.records("item").map((r) => r.id),
    [17],
  );
  const m = s.manifest().types.item;
  assert.deepEqual(
    { expected: m.expected, collected: m.collected, missing: m.missing, partial: m.partial },
    { expected: 3, collected: 1, missing: [25, 40], partial: true },
  );
  const calls = s.calls.length;
  assert.equal((await s.run({ types: ["item"] })).skipped, false);
  assert.equal(s.calls.length, calls, "from the cache");
});

test("--dry-run lists the table urls and fetches and writes nothing", async (t) => {
  const s = sandbox(t);
  const result = await s.run({ dryRun: true, types: ["taxi"] });
  assert.deepEqual(result.urls, [
    "https://wago.tools/db2/TaxiNodes/csv?build=1.60.1.71139",
    "https://wago.tools/db2/TaxiPath/csv?build=1.60.1.71139",
  ]);
  assert.equal(s.calls.length, 0);
  assert.equal(existsSync(s.root), false);
});

test("records are deterministic: a second build of the same CSVs writes identical bytes for every type", async (t) => {
  const s = sandbox(t);
  await s.run();
  const first = Object.fromEntries(TYPES.map((ty) => [ty, s.out(ty)]));
  rmSync(join(s.root, "out"), { recursive: true });
  await s.run();
  assert.deepEqual(Object.fromEntries(TYPES.map((ty) => [ty, s.out(ty)])), first);
  assert.deepEqual(
    readdirSync(join(s.root, "out", "db2")).sort(),
    [...TYPES.map((ty) => `${ty}.jsonl`), "manifest.json"].sort(byCodeUnit),
  );
});

const db2 = (...args) =>
  spawnSync(
    process.execPath,
    [join(repoRoot, "tools", "forever", "db2.mjs"), "--dry-run", ...args],
    { encoding: "utf8" },
  );

test("refuses --config without a path instead of reading the default one, and an option it does not have", () => {
  const noPath = db2("--config");
  assert.equal(noPath.status, 1);
  assert.match(noPath.stderr, /^db2 failed code=ERR_PARSE_ARGS_INVALID_OPTION_VALUE /);
  const unknown = db2("--types", "item");
  assert.equal(unknown.status, 1);
  assert.match(unknown.stderr, /^db2 failed code=ERR_PARSE_ARGS_UNKNOWN_OPTION /);
});

test("refuses a --max that is not a whole number of 1 or more, instead of writing every record", () => {
  for (const max of ["ten", "0", "1.5", ""]) {
    const refused = db2("--max", max);
    assert.equal(refused.status, 1, max);
    assert.ok(
      refused.stderr.startsWith(`db2 failed code=USAGE reason="--max '${max}' is not`),
      max,
    );
  }
});
