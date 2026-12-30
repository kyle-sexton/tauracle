import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { buildAggregate, foreverWithReputation } from "../tools/route.mjs";
import { guidesOf } from "./aggregate-guides.mjs";
import { missingWalk, storeDir, walkAggregate } from "./route-aggregate-walk.mjs";
import { skipIf } from "./skip-if.mjs";

const zones = new Map([
  ["The Barrens", 1413],
  ["Desolace", 1443],
  ["Hillsbrad Foothills", 1424],
  ["Orgrimmar", 1454],
  ["Undercity", 1458],
  ["Stormwind City", 1453],
]);
const continents = new Map([
  [1413, 1414],
  [1443, 1414],
  [1454, 1414],
  [1424, 1415],
  [1458, 1415],
  [1453, 1415],
]);
const leveling = {
  asOf: "2026-12-08",
  sources: [],
  factions: {
    Horde: [
      { from: 30, to: 32, zones: ["Hillsbrad Foothills"] },
      { from: 33, to: 34, zones: ["Desolace"] },
    ],
  },
};
const at = (uiMapId, x = 0.5, y = 0.5) => ({ uiMapId, x, y });
const quest = ({ id, level, starts, ends, mobPoints = [], ...extra }) => ({
  id,
  name: `Quest ${id}`,
  level,
  requiredLevel: level - 2,
  races: 0,
  classes: 0,
  starts,
  ends,
  objectives: mobPoints.map((points, i) => ({
    kind: "creature",
    id: id * 10 + i,
    name: `Mob ${id}`,
    elite: false,
    points,
  })),
  ...extra,
});
const xp = new Map();

const QUESTS = [
  quest({
    id: 1,
    level: 30,
    starts: [at(1424)],
    ends: [at(1424)],
    mobPoints: [[at(1424, 0.4, 0.4)]],
  }),
  quest({ id: 2, level: 30, starts: [at(1424)], ends: [at(1424)], mobPoints: [[at(1424)]] }),
  quest({
    id: 3,
    level: 30,
    starts: [at(1424)],
    ends: [at(1424)],
    mobPoints: [[at(1424)]],
    sort: 3277,
  }),
  quest({ id: 4, level: 31, starts: [at(1424)], ends: [at(1424)], mobPoints: [[at(1424)]] }),
  quest({ id: 5, level: 31, starts: [at(1424)], ends: [at(1424)], mobPoints: [[at(1424)]] }),
  quest({ id: 6, level: 31, starts: [at(1424)], ends: [at(1424)], mobPoints: [[at(1424)]] }),
  quest({ id: 7, level: 31, starts: [at(1413)], ends: [at(1413)], mobPoints: [[at(1413)]] }),
  quest({ id: 8, level: 33, starts: [at(1454)], ends: [at(1454)], mobPoints: [[at(1443)]] }),
  quest({ id: 9, level: 33, starts: [at(1454)], ends: [at(1454)] }),
  quest({
    id: 10,
    level: 33,
    starts: [at(1443)],
    ends: [at(1443)],
    mobPoints: [[at(1443)]],
    preQuestSingle: [9],
  }),
  quest({ id: 11, level: 30, starts: [at(1424)], ends: [at(1413)], mobPoints: [[at(1424)]] }),
  quest({ id: 12, level: 32, starts: [at(1424), at(1454)], ends: [at(1413)] }),
  quest({ id: 13, level: 33, starts: [at(1443)], ends: [at(1443)], mobPoints: [[at(1443)]] }),
  quest({ id: 17, level: 30, starts: [at(1424)], ends: [at(1424)], mobPoints: [[at(1424)]] }),
  quest({ id: 14, level: 30, starts: [at(1453)], ends: [at(1424)], mobPoints: [[at(1424)]] }),
  quest({
    id: 15,
    level: 33,
    starts: [at(1443)],
    ends: [at(1443)],
    objectives: [{ kind: "reputation", id: 93, elite: false, points: [] }],
  }),
  quest({
    id: 16,
    level: 33,
    starts: [at(1443)],
    ends: [at(1443)],
    objectives: [
      { kind: "reputation", id: 93, elite: false, points: [] },
      { kind: "creature", id: 160, name: "Mob 16", elite: false, points: [at(1443, 0.6, 0.6)] },
    ],
  }),
];

const facts = {
  quests: new Map([
    [2, { seasonal: true }],
    [4, { absent: true }],
    [5, { faction: "A" }],
    [6, { sideline: true }],
    [13, { faction: "AH" }],
    [17, { later: true }],
  ]),
  battlegrounds: new Set([3277]),
  continents,
  factions: new Map([[93, "Magram Clan Centaur"]]),
  reputation: {
    Horde: new Map([
      [13, { min: [93, 3000] }],
      [15, { max: [92, 3000], goal: [93, 3000] }],
      [16, { min: [93, 3000], goal: [93, 3000] }],
    ]),
  },
};

const aggregateOf = (quests, forever = facts) =>
  buildAggregate({ maps: [{ uiMapId: 0, quests, npcs: [] }], leveling, zones, xp, forever });
const build = (forever) => aggregateOf(QUESTS, forever);
const isStep = (kind, questId) => (s) =>
  s.elements[0].kind === kind && s.elements[0].questId === questId;
const placed = (guides) =>
  new Set(guides.flatMap((g) => g.steps.map((s) => s.elements[0].questId)));
const where = (guides, kind, questId) =>
  guides.find((g) => g.steps.some(isStep(kind, questId)))?.name;

test("the store leaves out world-event, unwitnessed, sideline, battleground and other-faction quests", () => {
  const { factions, report } = build();
  const ids = placed(factions.Horde);
  for (const q of [2, 3, 4, 5, 6, 17]) assert.ok(!ids.has(q), `quest ${q} left out`);
  for (const q of [1, 13]) assert.ok(ids.has(q), `quest ${q} kept`);
  assert.deepEqual(
    {
      event: report.excluded.event,
      absent: report.excluded.absent,
      later: report.excluded.later,
      sideline: report.excluded.sideline,
      pvp: report.excluded.pvp,
    },
    { event: 1, absent: 1, later: 1, sideline: 1, pvp: 1 },
  );
  assert.equal(report.Horde.otherFaction, 1);
  const without = placed(build({}).factions.Horde);
  for (const q of [2, 4, 5, 6])
    assert.ok(without.has(q), `quest ${q} is only left out by the store`);
});

test("a quest of the band's levels off the band's zones gets a guide of its own zone after the named ones", () => {
  const { factions } = build();
  assert.deepEqual(
    factions.Horde.map((g) => g.name),
    ["30-32 Hillsbrad Foothills", "30-32 The Barrens", "33-34 Desolace"],
  );
  assert.equal(where(factions.Horde, "accept", 7), "30-32 The Barrens");
});

test("a quest that starts in a capital joins the zone of its work, or its chain's; an enemy capital start is no start", () => {
  const { factions } = build();
  assert.equal(where(factions.Horde, "accept", 8), "33-34 Desolace");
  assert.equal(
    where(factions.Horde, "accept", 9),
    "33-34 Desolace",
    "a talk quest in the city follows the quest it opens",
  );
  assert.ok(
    !placed(factions.Horde).has(14),
    "a quest given only in Stormwind is not for the Horde",
  );
});

test("a start on the continent of the work wins, and a step on another continent moves to a guide there", () => {
  const { factions, report } = build();
  assert.equal(
    where(factions.Horde, "accept", 12),
    "30-32 The Barrens",
    "taken in Orgrimmar, not Hillsbrad, for a Barrens turn-in",
  );
  const accept12 = factions.Horde.flatMap((g) => g.steps).find(isStep("accept", 12));
  assert.equal(accept12.point.uiMapId, 1454);
  assert.equal(where(factions.Horde, "accept", 11), "30-32 Hillsbrad Foothills");
  assert.equal(
    where(factions.Horde, "turnin", 11),
    "30-32 The Barrens",
    "the Barrens turn-in leaves the Hillsbrad guide",
  );
  assert.ok(report.Horde.carried >= 1);
  for (const g of factions.Horde) {
    for (const s of g.steps)
      if (s.point)
        assert.equal(
          continents.get(s.point.uiMapId),
          continents.get(g.uiMapId),
          `${g.name} ${s.elements[0].kind} ${s.elements[0].questId}`,
        );
  }
});

test("reputation requirements become accept guards; a reputation objective the accept already demands needs no step, one it does not leaves the quest out", () => {
  const { factions, report } = build();
  const steps = factions.Horde.flatMap((g) => g.steps);
  const accept = (q) => steps.find(isStep("accept", q));
  assert.deepEqual(accept(13).guards.at(-1), { kind: "minreputation", factionId: 93, standing: 5 });
  assert.deepEqual(accept(16).guards.at(-1), { kind: "minreputation", factionId: 93, standing: 5 });
  assert.deepEqual(
    steps
      .filter((s) => s.elements[0].questId === 16)
      .map((s) => `${s.elements[0].kind}:${s.elements[0].objective ?? ""}`),
    ["accept:", "complete:2", "turnin:"],
  );
  assert.ok(!placed(factions.Horde).has(15));
  assert.deepEqual(
    report.unroutableQuests.find((q) => q.id === 15),
    { id: 15, name: "Quest 15", reason: "objective:reputation" },
  );
});

test("a city quest whose item drops on both continents tells no zone of its own: it follows its chain, however long the chain", () => {
  const city = [at(1454)];
  const cloth = {
    objectives: [
      { kind: "item", id: 1040, name: "Cloth", elite: false, points: [at(1413), at(1424)] },
    ],
  };
  const chain = [
    quest({ id: 101, level: 33, starts: city, ends: city }),
    quest({ id: 102, level: 33, starts: city, ends: city, preQuestSingle: [101] }),
    quest({ id: 103, level: 33, starts: city, ends: city, preQuestSingle: [102] }),
    quest({ id: 104, level: 33, starts: city, ends: city, preQuestSingle: [103], ...cloth }),
    quest({ id: 105, level: 33, starts: city, ends: city, preQuestSingle: [104] }),
    quest({
      id: 106,
      level: 33,
      starts: city,
      ends: [at(1443)],
      mobPoints: [[at(1443)]],
      preQuestSingle: [105],
    }),
  ];
  const { factions } = aggregateOf(chain);
  for (const q of [101, 102, 103, 104, 105, 106])
    assert.match(
      where(factions.Horde, "accept", q) ?? "",
      / Desolace$/,
      `quest ${q} joins the Desolace guide of the quest its chain leads to`,
    );
});

test("a reward's step names the container only on the side whose quest data has it", () => {
  const spot = [at(1424)];
  const trapped = quest({
    id: 20,
    level: 30,
    starts: spot,
    ends: spot,
    objectives: [
      {
        kind: "item",
        id: 501,
        name: "Shellfish",
        elite: false,
        points: spot,
        objects: [{ id: 9, name: "Shellfish Trap", points: spot }],
      },
    ],
  });
  const stew = quest({
    id: 21,
    level: 30,
    starts: spot,
    ends: spot,
    objectives: [{ kind: "item", id: 500, name: "Stew", elite: false, points: spot }],
  });
  const { factions } = buildAggregate({
    maps: {
      Horde: [{ uiMapId: 0, quests: [trapped, stew], npcs: [] }],
      Alliance: [{ uiMapId: 0, quests: [stew], npcs: [] }],
    },
    leveling: {
      ...leveling,
      factions: { Horde: leveling.factions.Horde, Alliance: leveling.factions.Horde },
    },
    zones,
    xp,
    forever: {
      continents,
      rewards: new Map([
        [500, { questId: 20, name: "Quest 20", asks: [{ text: "Shellfish", count: 10 }] }],
      ]),
    },
  });
  const text = (faction) =>
    factions[faction].flatMap((g) => g.steps).find(isStep("complete", 21)).text;
  assert.deepEqual(
    [text("Horde"), text("Alliance")],
    [
      "Collect Stew: the reward of Quest 20 (bring 10 Shellfish, in Shellfish Trap)",
      "Collect Stew: the reward of Quest 20 (bring 10 Shellfish)",
    ],
  );
});

test("an object comes after the items its quest lists before it, however near it stands: the key opens the cage (2994)", () => {
  const part = (kind, id, x) => ({
    kind,
    id,
    name: `${kind} ${id}`,
    elite: false,
    points: [at(1443, x)],
  });
  const order = (...objectives) =>
    aggregateOf([quest({ id: 1, level: 33, starts: [at(1443)], ends: [at(1443)], objectives })])
      .factions.Horde.flatMap((g) => g.steps)
      .filter((s) => s.elements[0].kind === "complete")
      .map((s) => s.elements[0].objective);
  assert.deepEqual(order(part("item", 5, 0.9), part("object", 6, 0.51)), [1, 2]);
  assert.deepEqual(
    order(part("object", 6, 0.9), part("item", 5, 0.51)),
    [2, 1],
    "an object listed first waits for nothing",
  );
});

test("the accepts of a class quest chain go once another quest the character can take has taught each lesson the chain leads to", () => {
  const HUNTER = 4;
  const ROGUE = 8;
  const ORC = 2;
  const TAUREN = 32;
  const lesson = (id, races, classes, extra = {}) =>
    quest({ id, level: 30, starts: [at(1424)], ends: [at(1424)], races, classes, ...extra });
  const quests = [
    lesson(401, 0, HUNTER),
    lesson(402, 0, HUNTER, { preQuestSingle: [401] }),
    lesson(403, ORC, HUNTER),
    lesson(404, TAUREN, ROGUE),
    lesson(405, ORC, ROGUE),
    lesson(406, TAUREN, ROGUE),
  ];
  const teaches = {
    402: ["spell:1", "spell:2"],
    403: ["spell:1", "spell:2"],
    404: ["spell:3"],
    405: ["spell:3"],
    406: ["spell:4"],
  };
  const { factions } = aggregateOf(quests, {
    ...facts,
    quests: new Map(
      Object.entries(teaches).map(([id, list]) => [Number(id), { ability: true, teaches: list }]),
    ),
  });
  const steps = factions.Horde.flatMap((g) => g.steps);
  const taught = (kind, q) =>
    steps
      .find(isStep(kind, q))
      .guards.filter((g) => g.kind === "lesson")
      .map((g) => g.taught);
  for (const q of [401, 402, 403])
    assert.deepEqual(taught("accept", q), [[[402, 403]]], `quest ${q}`);
  assert.deepEqual(taught("turnin", 402), [], "a chain already taken is finished");
  for (const q of [404, 405, 406])
    assert.deepEqual(
      taught("accept", q),
      [],
      `no other quest teaches the same character ${q}'s lesson`,
    );
});

test("a quest repeatable only so its start item can be had again is routed when the store says it hands that item", () => {
  const tome = [
    quest({ id: 201, level: 30, starts: [at(1424)], ends: [at(1424)], special: 1 }),
    quest({ id: 202, level: 30, starts: [at(1424)], ends: [at(1424)], preQuestSingle: [201] }),
  ];
  const run = (handsStartItem) =>
    aggregateOf(tome, {
      ...facts,
      quests: new Map(handsStartItem ? [[201, { handsStartItem: true }]] : []),
    });
  assert.ok(
    placed(run(true).factions.Horde).has(201),
    "the store names it among a start item's sources: routed",
  );
  assert.equal(run(false).report.excluded.repeatable, 1, "any other repeatable quest is left out");
  assert.ok(!placed(run(false).factions.Horde).has(201));
});

test("a quest started by an item only a quest hands out waits for the item in hand, follows that quest, and a reward quest that waits on it is reported", () => {
  const hill = [at(1424)];
  const tomeQuests = [
    quest({ id: 301, level: 30, starts: hill, ends: hill, special: 1 }),
    quest({
      id: 302,
      level: 30,
      starts: hill,
      ends: hill,
      startItem: {
        id: 9001,
        name: "Tome",
        from: [{ kind: "quest", name: "Quest 301" }],
        rewardOf: [301],
      },
    }),
    quest({
      id: 303,
      level: 30,
      starts: hill,
      ends: hill,
      startItem: {
        id: 9002,
        name: "Ring",
        from: [{ kind: "quest", name: "Quest 304" }],
        rewardOf: [304],
      },
    }),
    quest({ id: 304, level: 30, starts: hill, ends: hill, preQuestSingle: [303] }),
  ];
  const { factions, report } = aggregateOf(tomeQuests, {
    ...facts,
    quests: new Map([[301, { handsStartItem: true }]]),
  });
  const steps = factions.Horde.flatMap((g) => g.steps);
  const index = (kind, q) => steps.findIndex(isStep(kind, q));
  const accept = steps[index("accept", 302)];
  assert.deepEqual(
    accept.guards.filter((g) => g.kind !== "minlevel"),
    [{ kind: "itemcount", items: [9001], count: 1 }],
    "the Tome in hand opens it, not a turn-in a repeatable quest may never report",
  );
  assert.equal(accept.text, "Starts from Tome (reward of Quest 301)");
  assert.ok(
    index("turnin", 301) >= 0 && index("turnin", 301) < index("accept", 302),
    "the quest that hands the Tome comes first",
  );
  assert.deepEqual(report.Horde.itemCycles, [{ questId: 303, reward: 304 }]);
});

test("a far zone's trip is weighed without the class quests kept there: they neither pay for it nor lengthen it", () => {
  const farLeveling = {
    asOf: "2026-12-11",
    sources: [],
    factions: { Horde: [{ from: 10, to: 12, zones: ["Durotar"] }] },
  };
  const farZones = new Map([
    ["Durotar", 1411],
    ["Mulgore", 1412],
  ]);
  const frames = { toWorld: (_uiMapId, x, y) => ({ inst: 1, x: x * 1000, y: y * 1000 }) };
  const model = {
    grind: new Map([
      [10, 3600],
      [11, 3600],
      [12, 3600],
    ]),
    walkSpeed: 10,
    talkSeconds: 10,
    crossingSeconds: 60,
    entrySeconds: 600,
  };
  const durotar = [at(1411)];
  const mulgore = [at(1412)];
  const far = (keptAs) =>
    buildAggregate({
      maps: [
        {
          uiMapId: 0,
          npcs: [],
          quests: [
            quest({ id: 1, level: 10, starts: durotar, ends: durotar }),
            quest({
              id: 2,
              level: 10,
              starts: mulgore,
              ends: mulgore,
              classes: keptAs === "class" ? 1 : 0,
            }),
            quest({ id: 3, level: 10, starts: mulgore, ends: mulgore }),
          ],
        },
      ],
      leveling: farLeveling,
      zones: farZones,
      xp,
      model,
      frames,
      forever: {
        ...facts,
        continents: new Map([
          [1411, 1414],
          [1412, 1414],
        ]),
        quests: new Map([
          [1, { xp: 1000 }],
          [2, { xp: 3000, ...(keptAs === "class" ? { ability: true } : { mount: true }) }],
          [3, { xp: 500 }],
        ]),
      },
    }).factions.Horde;
  const asClass = placed(far("class"));
  assert.ok(asClass.has(2), "the warrior quest is kept regardless");
  assert.ok(
    !asClass.has(3),
    "quest 3 pays 500 xp for a 620 s trip (600 s to reach Mulgore, 10 s at each of its giver and finisher) at 3600 xp an hour: left out",
  );
  assert.ok(
    placed(far("mount")).has(3),
    "a mount quest every class walks there for pays the trip with it (3500 xp): kept",
  );
});

const accepts = (guides) =>
  guides.flatMap((g) =>
    g.steps
      .filter((s) => s.elements[0].kind === "accept")
      .map((s) => ({ guide: g.name, step: s, q: s.elements[0].questId })),
  );
const realMissing = (faction) =>
  missingWalk(faction).concat([join(storeDir, "quest.jsonl")].filter((f) => !existsSync(f)));
const skipReal = (faction) =>
  realMissing(faction).length ? `missing ${realMissing(faction).join(", ")}` : false;

for (const faction of ["Horde", "Alliance"]) {
  test(
    `real ${faction} aggregate: no accept of a world-event, unwitnessed, later-phase, battleground or other-faction quest`,
    skipIf(skipReal(faction)),
    async () => {
      const forever = await foreverWithReputation(storeDir);
      const letter = faction === "Horde" ? "H" : "A";
      const guides = await guidesOf(faction);
      assert.ok(guides.length > 0, `the aggregate has ${faction} guides`);
      const taken = accepts(guides);
      const bad = taken.filter(({ q }) => {
        const f = forever.quests.get(q) ?? {};
        return (
          f.seasonal ||
          f.absent ||
          f.later ||
          (["A", "H"].includes(f.faction) && f.faction !== letter)
        );
      });
      assert.deepEqual(
        bad.map(({ guide, q }) => `${guide}:${q}`),
        [],
      );
      const pvp = [
        8368, 8427, 8428, 8436, 8437, 98887, 98889, 8372, 8374, 8393, 8399, 8400, 98895, 8260,
      ];
      assert.deepEqual(
        taken.filter(({ q }) => pvp.includes(q)).map(({ guide, q }) => `${guide}:${q}`),
        [],
      );
    },
  );
}

test(
  "real Horde aggregate: capital quests are routed and Long-Term Solutions waits for Magram reputation",
  skipIf(skipReal("Horde")),
  async () => {
    const guides = await guidesOf("Horde");
    const steps = guides.flatMap((g) => g.steps);
    const has = (kind, q) => steps.some(isStep(kind, q));
    for (const q of [2981, 4294])
      assert.ok(
        has("accept", q) && has("turnin", q),
        `quest ${q} (start or end in a capital) is routed`,
      );
    const threat = guides.find((g) => g.steps.some(isStep("accept", 2981)));
    assert.equal(
      threat?.zone,
      "Feralas",
      "A Threat in Feralas (2981), given in a capital, joins the guide of the zone its work is in",
    );
    const acceptOf = (q) => guides.find((g) => g.steps.some(isStep("accept", q)));
    const ripple = acceptOf(650)?.steps.find(isStep("accept", 650));
    assert.equal(
      ripple?.point?.uiMapId,
      1454,
      "Ripple Recovery (650) is accepted in Orgrimmar, where the store puts its giver",
    );
    assert.equal(
      acceptOf(77)?.zone,
      "The Hinterlands",
      "Ripple Recovery opens A Sticky Situation (77, store chain), whose work is in The Hinterlands",
    );
    const solutions = steps.find(isStep("accept", 93072));
    assert.ok(
      solutions.guards.some(
        (g) => g.kind === "minreputation" && g.factionId === 93 && g.standing === 5,
      ),
      JSON.stringify(solutions.guards),
    );
  },
);

const WALKS = [
  ["Horde", "Tauren", "DRUID", 1446, 30],
  ["Alliance", "Human", "WARRIOR", 1453, 33],
];
for (const [faction, race, cls, startMap, start] of WALKS) {
  test(
    `real ${faction} aggregate walk ${start}-60: a step at every level, quests enough to level without grinding, few continent crossings`,
    skipIf(skipReal(faction)),
    async (t) => {
      const w = await walkAggregate({ faction, race, cls, k: 2, start, startMap });
      t.diagnostic(
        `k=2: ${w.steps} steps, ${w.quests} quests, ${w.crossings} crossings, ${((100 * w.dry) / w.total).toFixed(1)}% of the XP ground at levels ${w.dryLevels.join(",") || "none"}`,
      );
      assert.equal(w.empty, 0, "the route always shows a step");
      assert.ok(
        w.dry / w.total <= 0.05,
        `${((100 * w.dry) / w.total).toFixed(1)}% of ${start}-60 ground with no quest`,
      );
      assert.ok(
        w.crossings <= 15 + 2,
        `${w.crossings} continent crossings: at most 15, and the trip there and back to the race's riding trainer at 40`,
      );
    },
  );
}
