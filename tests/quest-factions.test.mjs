import assert from "node:assert/strict";
import { cpSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { factionFields } from "../tools/forever/normalize.mjs";
import { buildAggregate, readQuestData, readQuestXp } from "../tools/route.mjs";
import { tempDir } from "./temp-dir.mjs";

const fixtures = join(import.meta.dirname, "fixtures");
const zones = new Map([
  ["The Barrens", 1413],
  ["Stonetalon Mountains", 1442],
  ["Darkshore", 1439],
]);
const leveling = {
  asOf: "2026-11-19",
  sources: [],
  factions: {
    Horde: [{ from: 10, to: 17, zones: ["The Barrens"] }],
    Alliance: [{ from: 10, to: 16, zones: ["Darkshore"] }],
  },
};
const ALLIANCE_START = { uiMapId: 1439, x: 0.52, y: 0.61 };

function questData(t) {
  const dir = tempDir(t, "taur-factions-");
  cpSync(join(fixtures, "quests"), join(dir, "Horde"), { recursive: true });
  mkdirSync(join(dir, "Alliance"));
  for (const f of ["1413.json", "1439.json", "1442.json"]) {
    const map = JSON.parse(readFileSync(join(fixtures, "quests", f), "utf8"));
    for (const q of map.quests) if (q.id === 201) q.starts = [ALLIANCE_START];
    writeFileSync(join(dir, "Alliance", f), JSON.stringify(map));
  }
  return dir;
}

const startOf = (rows, id) => rows.flatMap((m) => m.quests).find((q) => q.id === id)?.starts;

test("quest data: each faction reads its own folder, no faction reads both in faction order, a flat folder reads as it is", (t) => {
  const dir = questData(t);
  const fixtureStart = [{ uiMapId: 1439, x: 0.37, y: 0.44 }];
  const CASES = [
    { shape: "Horde", rows: readQuestData(dir, "Horde"), maps: 3, start: fixtureStart },
    { shape: "Alliance", rows: readQuestData(dir, "Alliance"), maps: 3, start: [ALLIANCE_START] },
    { shape: "every faction", rows: readQuestData(dir), maps: 6, start: fixtureStart },
    {
      shape: "a flat fixture folder for Alliance",
      rows: readQuestData(join(fixtures, "quests"), "Alliance"),
      maps: 3,
      start: fixtureStart,
    },
  ];
  for (const c of CASES) {
    assert.equal(c.rows.length, c.maps, `${c.shape}: map files read`);
    assert.deepEqual(startOf(c.rows, 201), c.start, `${c.shape}: where 201 starts`);
  }
});

test("the aggregate route builds each faction from its own quest data; the Horde guides are those of the Horde rows alone", async (t) => {
  const dir = questData(t);
  const xp = await readQuestXp(join(fixtures, "questxp"));
  const own = buildAggregate({
    maps: { Horde: readQuestData(dir, "Horde"), Alliance: readQuestData(dir, "Alliance") },
    leveling,
    zones,
    xp,
  });
  const hordeOnly = buildAggregate({ maps: readQuestData(dir, "Horde"), leveling, zones, xp });
  const accept = (guides) =>
    guides[0].steps.find((s) => s.elements[0].kind === "accept" && s.elements[0].questId === 201)
      ?.point;
  assert.deepEqual(
    accept(own.factions.Alliance),
    { uiMapId: 1439, zx: 0.52, zy: 0.61, space: "map" },
    "Alliance takes 201 at its own start",
  );
  assert.deepEqual(
    accept(hordeOnly.factions.Alliance),
    { uiMapId: 1439, zx: 0.37, zy: 0.44, space: "map" },
    "the Horde rows start 201 elsewhere",
  );
  assert.deepEqual(own.factions.Horde, hordeOnly.factions.Horde);
});

const name = "Darkshore Mysteries";
const FIELDS = [
  {
    shape: "every faction alike: the fields as they are",
    byFaction: {
      Horde: { name, level: 12, extra: { sort: 148 } },
      Alliance: { name, level: 12, extra: { sort: 148 } },
    },
    want: { name, level: 12, extra: { sort: 148 } },
  },
  {
    shape: "races and classes differ: each faction keeps its own, the rest is shared",
    byFaction: {
      Horde: { name, races: 8589934770, extra: { sort: 1 } },
      Alliance: { name, races: 4294967373, classes: 8, extra: { sort: 1 } },
    },
    want: {
      name,
      extra: {
        sort: 1,
        factions: { Horde: { races: 8589934770 }, Alliance: { races: 4294967373, classes: 8 } },
      },
    },
  },
  {
    shape: "an extra key differs: it moves under the faction's extra",
    byFaction: {
      Horde: { name, extra: { flags: 8, sort: 1519 } },
      Alliance: { name, extra: { flags: 8, sort: 1497 } },
    },
    want: {
      name,
      extra: {
        flags: 8,
        factions: { Horde: { extra: { sort: 1519 } }, Alliance: { extra: { sort: 1497 } } },
      },
    },
  },
  {
    shape: "one faction alone has the quest: listed with nothing of its own",
    byFaction: { Horde: { name, level: 12 } },
    want: { name, level: 12, extra: { factions: { Horde: {} } } },
  },
];

for (const c of FIELDS) {
  test(`store questie records join the factions without repeating what they share: ${c.shape}`, () => {
    assert.deepEqual(factionFields(c.byFaction), c.want);
  });
}
