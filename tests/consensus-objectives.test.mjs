import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import {
  compareEndpoint,
  decideQuest,
  pageObjectives,
  parseMapperData,
  parseQuestPage,
} from "../tools/consensus.mjs";
import { questLevelOf } from "../tools/data/quests.mjs";
import { rawBody } from "../tools/web.mjs";
import { missingFiles, skipIf } from "./skip-if.mjs";

const brief = (list) => list.map((o) => `${o.kind}:${o.id ?? o.name}`);

test("a g_mapperData (0,0) placeholder is no spawn", () => {
  const html = 'var g_mapperData = {"1519":[{"uiMapId":1453,"coords":[[0,0],[50.5,40.2]]}]};';
  assert.deepEqual(
    parseMapperData(html).map((p) => [p.uiMapId, Math.round(p.x * 1000), Math.round(p.y * 1000)]),
    [[1453, 505, 402]],
  );
});

test("a grouped credit counts once alongside linked objectives and plain events", () => {
  const html = `$.extend(g_quests[94489], {});<h1></h1><table class="icon-list">
    <tr><td id="npcgroup-1"><a class="disclosure">Injured Druids healed</a> (7)
      <table><tr><td><a href="/npc=257964">A</a><a href="/npc=258137">B</a></td></tr></table>
    </td></tr>
    <tr><td><a href="/npc=257964">A</a></td></tr>
    <tr><td><a href="/npc=258130">C</a></td></tr>
    <tr><td>Find the camp</td></tr>
  </table>`;
  const { objectives } = parseQuestPage(html, new Map());
  assert.deepEqual(objectives[0].group, [257964, 258137]);
  assert.equal(objectives[0].count, 7);
  assert.deepEqual(brief(objectives), [
    "npc:Injured Druids healed",
    "npc:258130",
    "event:Find the camp",
  ]);
});

test("a group row pairs with the QuestieDB kill credit that shares a member", () => {
  const rows = [
    { kind: "npc", id: null, name: "Injured Druids healed", count: 7, group: [257964, 258137] },
  ];
  const out = pageObjectives(rows, [
    { kind: "npc", id: 257964, name: "Injured Druid", group: [257964, 258137] },
  ]);
  assert.deepEqual(brief(out), ["npc:257964"]);
});

test("a page entry and the QuestieDB event of the same name are one objective, unless the quest log lists the name twice", () => {
  const rows = [{ kind: "npc", id: 236987, name: "Panacea administered", count: 1 }];
  const questie = [{ kind: "event", id: null, name: "Panacea administered" }];
  assert.equal(
    pageObjectives(rows, questie, { tooltip: [{ name: "Panacea administered" }] }).length,
    1,
  );
  const twice = [{ name: "Panacea administered" }, { name: "Panacea administered" }];
  assert.equal(
    pageObjectives(rows, questie, { tooltip: twice }).filter(
      (o) => o.name === "Panacea administered",
    ).length,
    1,
  );
});

test("a kill credited to the quest's own giver is of the mob the other source names, unless the row names the giver", () => {
  const rows = [{ kind: "npc", id: 263190, name: "Freshwater Crocolisk impaled", count: 10 }];
  const questie = [{ kind: "npc", id: 259046, name: "Freshwater Crocolisk" }];
  const tanjani = { kind: "npc", id: 263190, name: "Tan'jani" };
  assert.deepEqual(pageObjectives(rows, questie, { givers: [tanjani] }), [
    { kind: "npc", id: 259046, name: "Freshwater Crocolisk", count: 10 },
  ]);
  assert.deepEqual(
    brief(pageObjectives(rows, questie)),
    ["npc:263190"],
    "another NPC may be the credit",
  );
  const sully = { kind: "npc", id: 260146, name: "Sully" };
  assert.deepEqual(
    brief(
      pageObjectives(
        [{ kind: "npc", id: 260146, name: "Speak with Sully", count: 1 }],
        [{ kind: "npc", id: 260271, name: "Sully" }],
        { givers: [sully] },
      ),
    ),
    ["npc:260146"],
  );
});

test("a page event the quest log does not list, and an item QuestieDB provides, are no objective", () => {
  const rows = [
    { kind: "event", id: null, name: "Explore Zone", count: 1 },
    { kind: "item", id: 15877, name: "Shrine Bauble", count: 1 },
    { kind: "object", id: 15885, name: "Shrine of Dath'Remar", count: 1 },
  ];
  const out = pageObjectives(rows, [{ kind: "object", id: 15885, name: "Shrine of Dath'Remar" }], {
    tooltip: [{ name: "Shrine of Dath'Remar" }],
    sourceItems: [15877],
  });
  assert.deepEqual(brief(out), ["object:15885"]);
});

test("an endpoint naming one of QuestieDB's givers agrees with QuestieDB", () => {
  const questie = {
    kind: null,
    id: null,
    points: [{ uiMapId: 1456, x: 0.5, y: 0.5 }],
    givers: [3041, 3169, 5479],
  };
  assert.equal(
    compareEndpoint(
      { kind: "npc", id: 5479, points: [{ uiMapId: 1453, x: 0.6, y: 0.6 }] },
      questie,
    ),
    false,
  );
  assert.equal(
    compareEndpoint(
      { kind: "npc", id: 9999, points: [{ uiMapId: 1453, x: 0.6, y: 0.6 }] },
      questie,
    ),
    true,
  );
});

test("a quest level is the Forever change Wowhead logs, else the majority of ForeverDB, Wowhead and QuestieDB", () => {
  const logged = {
    fields: { minLevel: 28, extra: { envChangeLines: ["Requires level 26 instead of 28"] } },
    sources: { minLevel: "foreverdb" },
  };
  assert.equal(questLevelOf(logged, "minLevel"), 26);
  const voted = {
    fields: { level: 30 },
    sources: { level: "foreverdb" },
    conflicts: [{ field: "level", values: { foreverdb: 30, "wowhead-list": 28, questie: 28 } }],
  };
  assert.equal(questLevelOf(voted, "level"), 28);
});

const at = (uiMapId, x, y) => ({ uiMapId, x, y });
const itemQuest = ({ vendorItems = [], points = [] } = {}) => ({
  id: 7,
  vendorItems,
  objectives: [{ kind: "item", id: 20, name: "Hide", npcs: [5], points }],
});
const itemPage = (spots, sources) => ({
  objectives: [{ kind: "item", id: 20, name: "Hide", count: 1 }],
  url: "https://www.wowhead.com/forever/quest=7",
  checkedAt: null,
  spots: { "item:20": { points: spots, url: "u", checkedAt: null } },
  items: { 20: { sources, url: "i", checkedAt: null } },
});

test("a Wowhead objective location replaces QuestieDB only on the maps it names", () => {
  const r = decideQuest({
    questId: 7,
    questie: itemQuest({ points: [at(1420, 0.4, 0.4), at(1458, 0.5, 0.5)] }),
    wowhead: itemPage([at(1458, 0.2, 0.2), at(1458, 0.2, 0.2)], []),
  });
  assert.deepEqual(r.overrides["location:item:20"].value, [at(1458, 0.2, 0.2), at(1420, 0.4, 0.4)]);
});

test("an objective item vendors sell takes no Wowhead location or item source", () => {
  const r = decideQuest({
    questId: 7,
    questie: itemQuest({ vendorItems: [20] }),
    wowhead: itemPage([at(1426, 0.2, 0.2)], [{ kind: "object", id: 9, name: "Fishing Rack" }]),
  });
  assert.deepEqual(
    [r.overrides["location:item:20"], r.overrides["itemSource:20"]],
    [undefined, undefined],
  );
});

test("the first start and the finisher added in Forever survive consensus", () => {
  const info = {
    envChange: { lines: ["Quest givers: adds Ends at High Priest Rohan"] },
  };
  const points = [
    { point: "start", id: 376, name: "Laurena" },
    { point: "start", id: 11406, name: "High Priest Rohan" },
    { point: "end", id: 376, name: "Laurena" },
    { point: "end", id: 11406, name: "High Priest Rohan" },
  ];
  const map = { objectives: { 1: { levels: [points] } } };
  const html = `$.extend(g_quests[5639], ${JSON.stringify(info)});new Mapper(${JSON.stringify(map)})`;
  const parsed = parseQuestPage(html, new Map());
  assert.equal(parsed.start.id, 376);
  checkFinisher(parsed);
});

function checkFinisher(parsed) {
  assert.equal(parsed.end.name, "High Priest Rohan");
  const wowhead = {
    ...parsed,
    url: "u",
    checkedAt: "c",
    items: {},
    spots: {},
    spawnless: [],
  };
  const laurena = {
    kind: "npc",
    id: 376,
    points: [{ uiMapId: 1453, x: 0.495, y: 0.446 }],
  };
  const foreverdb = {
    seen: true,
    start: { kind: "npc", id: 11406, points: [] },
    end: laurena,
    url: "f",
    checkedAt: "c",
  };
  const questie = {
    id: 5639,
    objectives: [],
    finishedBy: [376],
    finishers: [{ uiMapId: 1453, x: 0.495, y: 0.446 }],
  };
  const { overrides } = decideQuest({
    questId: 5639,
    wowhead,
    game: null,
    questie,
    foreverdb,
  });
  assert.equal(overrides.end?.value.id, 11406);
}

const pagePath = (id) =>
  join(import.meta.dirname, "../data/web-cache/.raw/www.wowhead.com", `forever_quest=${id}.html`);
const cached = (id) => parseQuestPage(rawBody(readFileSync(pagePath(id), "utf8")), new Map());
const needsPages = (...ids) => skipIf(missingFiles(ids.map(pagePath)));
test(
  "cached grouped and single objectives keep their credits",
  needsPages(4966, 94489, 4285),
  () => {
    for (const id of [4966, 4285]) assert.ok(cached(id).objectives.length > 0, String(id));
    assert.deepEqual(
      cached(94489).objectives.map((o) => o.id ?? o.group?.[0]),
      [257964, 258130],
    );
  },
);
test("quest 1505 keeps its first giver", needsPages(1505), () => {
  assert.equal(cached(1505).start.name, "Tarshaw Jaggedscar");
});
test("quest 5639 keeps its added finisher", needsPages(5639), () => {
  checkFinisher(cached(5639));
});

test("an item the quest database calls a source is an objective when the players' clients say the quest wants it, unless the quest gives it (94829, 93606)", () => {
  const wowhead = {
    url: "u",
    checkedAt: null,
    spots: {},
    items: {},
    spawnless: [],
    start: null,
    end: null,
    objectives: [
      { kind: "item", id: 5, name: "Mementos", count: 5 },
      { kind: "object", id: 6, name: "Buried", count: 5 },
    ],
  };
  const questie = {
    id: 94829,
    objectives: [{ kind: "object", id: 6, name: "Loose Soil" }],
    sourceItems: [5],
  };
  const ids = (players, given) =>
    decideQuest({
      questId: 94829,
      wowhead,
      game: null,
      questie: { ...questie, given },
      foreverdb: null,
      players,
    }).overrides.objectives?.value.map((o) => o.id) ?? null;
  assert.deepEqual(
    [
      ids({ spots: {}, wants: [5] }),
      ids({ spots: {}, wants: [7] }),
      ids(null),
      ids({ spots: {}, wants: [5] }, 5),
    ],
    [[5, 6], null, null, null],
  );
});

test("objectives follow the order the players' clients recorded, an event in its trigger's place (96476)", () => {
  const questie = {
    id: 96476,
    objectives: [
      { kind: "creature", id: 221832, name: "Signs" },
      { kind: "creature", id: 221587, name: "Aeonas" },
      { kind: "event", text: "Trail" },
    ],
  };
  const names = (order) =>
    decideQuest({
      questId: 96476,
      wowhead: null,
      game: null,
      questie,
      foreverdb: null,
      players: { spots: {}, order },
    }).overrides.objectives?.value.map((o) => o.name) ?? null;
  assert.deepEqual(names(["npc:221832", "event", "npc:221587"]), ["Signs", "Trail", "Aeonas"]);
  assert.deepEqual(
    [
      names(["npc:221832", "npc:221587", "event"]),
      names(["npc:221832", "event"]),
      names(["event", "event", "npc:221587"]),
      names(undefined),
    ],
    [null, null, null, null],
    "the same order or other objectives change nothing",
  );
});
