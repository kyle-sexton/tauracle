// The objective list an override carries: in the order its source lists them (the game's quest log, the Wowhead
// page), since the addon reads list position as the game's objective index; and with QuestieDB's id-less (event)
// objectives kept when the winner is a web page that cannot list them. Expected values come from the brief's rules:
// "override objectives keep the game's/Wowhead page's objective order" and "keep QuestieDB event (and any other
// id-less) objectives ... unless the game record lists the full objective set".

import assert from "node:assert/strict";
import { test } from "node:test";

import { decideQuest, stableJson } from "../tools/consensus.mjs";
import { compileQuestOverrides } from "../tools/plan.mjs";

const WH = "https://www.wowhead.com/forever/quest=7";
const page = (objectives) => ({
  objectives,
  url: WH,
  checkedAt: "2026-12-04T00:00:00.000Z",
  items: {},
  spots: {},
  sources: [],
});
const QUESTIE_KIND = {
  npc: "creature",
  item: "item",
  object: "object",
  reputation: "reputation",
  spell: "spell",
};
const questie = (objectives) => ({ id: 7, objectives });
const game = (rows) => ({
  questId: 7,
  objectives: rows,
  poi: null,
  seenAt: "2026-12-05T00:00:00Z",
});
const ids = (list) => list.map((o) => `${o.kind}:${o.id ?? o.name}`);

const WEB_KINDS = ["item", "npc", "object", "reputation", "spell"];

for (const kind of WEB_KINDS) {
  test(`order: a Wowhead ${kind} list keeps the page's order (30, 10, 20), not sorted by id`, () => {
    const r = decideQuest({
      questId: 7,
      wowhead: page([30, 10, 20].map((id) => ({ kind, id, name: `n${id}`, count: 1 }))),
      questie: questie([{ kind: QUESTIE_KIND[kind], id: 10, name: "n10" }]),
    });
    assert.deepEqual(ids(r.overrides.objectives.value), [`${kind}:30`, `${kind}:10`, `${kind}:20`]);
  });
}

const GAME_TYPES = [
  ["item", "item"],
  ["monster", "npc"],
  ["object", "object"],
  ["reputation", "reputation"],
  ["spell", "spell"],
  ["event", "event"],
];

for (const [type, kind] of GAME_TYPES) {
  test(`order: a game record of ${type} objectives keeps the quest log's order (Zeta, Alpha, Mid)`, () => {
    const r = decideQuest({
      questId: 7,
      game: game(
        ["Zeta: 0/1", "Alpha: 0/1", "Mid: 0/1"].map((text) => ({ type, text, numRequired: 1 })),
      ),
      questie: questie([{ kind: "item", id: 10, name: "Other" }]),
    });
    const o = r.overrides.objectives;
    assert.equal(o.source, "game");
    assert.deepEqual(
      o.value.map((x) => [x.kind, x.name]),
      [
        [kind, "Zeta"],
        [kind, "Alpha"],
        [kind, "Mid"],
      ],
    );
  });
}

const EVENT = {
  kind: "event",
  text: "Find the hidden camp",
  points: [{ uiMapId: 1411, x: 0.5, y: 0.5 }],
};

for (const kind of WEB_KINDS) {
  test(`events: a Wowhead ${kind} override keeps QuestieDB's event objective, last as QuestieDB lists it`, () => {
    const r = decideQuest({
      questId: 7,
      wowhead: page([
        { kind, id: 20, name: "n20", count: 2 },
        { kind, id: 10, name: "n10", count: 1 },
      ]),
      questie: questie([{ kind: QUESTIE_KIND[kind], id: 10, name: "n10" }, EVENT]),
    });
    assert.deepEqual(r.overrides.objectives.value, [
      { kind, id: 20, name: "n20", count: 2 },
      { kind, id: 10, name: "n10", count: 1 },
      { kind: "event", id: null, name: "Find the hidden camp" },
    ]);
  });
}

test("events: every id-less QuestieDB objective is kept, in QuestieDB's order", () => {
  const second = { kind: "event", text: "Escort the scout" };
  const r = decideQuest({
    questId: 7,
    wowhead: page([{ kind: "item", id: 20, name: "n20", count: 1 }]),
    questie: questie([EVENT, { kind: "item", id: 10, name: "n10" }, second]),
  });
  assert.deepEqual(ids(r.overrides.objectives.value), [
    "item:20",
    "event:Find the hidden camp",
    "event:Escort the scout",
  ]);
});

test("events: a game record lists the full set, so its own event shows once and QuestieDB's adds nothing", () => {
  const r = decideQuest({
    questId: 7,
    game: game([
      { type: "item", text: "n20: 0/1", numRequired: 1 },
      { type: "event", text: "Find the hidden camp" },
    ]),
    wowhead: page([{ kind: "item", id: 20, name: "n20", count: 1 }]),
    questie: questie([{ kind: "item", id: 10, name: "n10" }, EVENT]),
  });
  assert.equal(r.overrides.objectives.source, "game");
  assert.deepEqual(ids(r.overrides.objectives.value), ["item:20", "event:Find the hidden camp"]);
});

test("events: a game record with no event objective drops QuestieDB's event (the game lists the full set)", () => {
  const r = decideQuest({
    questId: 7,
    game: game([{ type: "item", text: "n20: 0/1", numRequired: 1 }]),
    wowhead: page([{ kind: "item", id: 20, name: "n20", count: 1 }]),
    questie: questie([{ kind: "item", id: 10, name: "n10" }, EVENT]),
  });
  assert.deepEqual(ids(r.overrides.objectives.value), ["item:20"]);
});

test("events: a Wowhead list that agrees with QuestieDB writes no override, so QuestieDB's list and event stay", () => {
  const r = decideQuest({
    questId: 7,
    wowhead: page([{ kind: "item", id: 10, name: "n10", count: 1 }]),
    questie: questie([{ kind: "item", id: 10, name: "n10" }, EVENT]),
  });
  assert.equal(r.overrides.objectives, undefined);
});

test("events: the compiled override keeps the event by kind and text, in its place, with no id for the Lua", () => {
  const r = decideQuest({
    questId: 7,
    wowhead: page([{ kind: "item", id: 20, name: "n20", count: 1 }]),
    questie: questie([{ kind: "item", id: 10, name: "n10" }, EVENT]),
  });
  const { quests } = compileQuestOverrides({ 7: r.overrides });
  assert.deepEqual(quests[7].objectives, [
    { kind: "item", id: 20, name: "n20", count: 1 },
    { kind: "event", name: "Find the hidden camp" },
  ]);
});

test("order: the same inputs give the same bytes run after run", () => {
  const run = () =>
    decideQuest({
      questId: 7,
      wowhead: page([
        { kind: "npc", id: 30, name: "c", count: 1 },
        { kind: "item", id: 10, name: "a", count: 1 },
      ]),
      questie: questie([{ kind: "item", id: 11, name: "b" }, EVENT]),
    }).overrides;
  assert.equal(stableJson(run()), stableJson(run()));
  assert.deepEqual(ids(run().objectives.value), [
    "npc:30",
    "item:10",
    "event:Find the hidden camp",
  ]);
});
