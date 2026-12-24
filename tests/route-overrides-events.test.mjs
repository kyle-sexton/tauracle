// tools/route.mjs withOverrides lays an objectives override over a data/quests row as the QuestieDB port does in the
// game: an override entry with no id (an event, which tools/consensus.mjs keeps under QuestieDB's own text) is
// QuestieDB's event, spawns and all, whatever objective kind won beside it.

import assert from "node:assert/strict";
import { test } from "node:test";

import { withOverrides } from "../tools/route.mjs";

const CAMP = [{ uiMapId: 1411, x: 0.7, y: 0.7 }];
const EVENT = { kind: "event", text: "Find the camp", points: CAMP };
const WINNERS = [
  ["npc", { kind: "creature", id: 301, name: "Wisp", points: [] }],
  ["npc", { kind: "killcredit", id: 302, name: "Wisp Credit", points: [] }],
  ["item", { kind: "item", id: 400, name: "Claw", points: [] }],
  ["object", { kind: "object", id: 200, name: "Chest", points: [] }],
  ["reputation", { kind: "reputation", id: 69, points: [] }],
  ["spell", { kind: "spell", id: 8000, points: [] }],
];

for (const [kind, row] of WINNERS) {
  test(`objectives: ${kind}:${row.id} then QuestieDB's event keeps the event's text and spawns, in the override's order`, () => {
    const q = withOverrides(
      { id: 9, objectives: [row, EVENT] },
      {
        objectives: [
          { kind: "event", name: "Find the camp" },
          { kind, id: row.id, name: "X" },
        ],
      },
    );
    assert.deepEqual(
      q.objectives.map((o) => `${o.kind}:${o.id ?? o.text}`),
      ["event:Find the camp", `${row.kind}:${row.id}`],
    );
    assert.deepEqual(q.objectives[0].points, CAMP);
  });
}

test("objectives: an event QuestieDB lacks is new, its text the override's, with no spawns", () => {
  const q = withOverrides(
    { id: 9, objectives: [{ ...EVENT, points: [] }] },
    { objectives: [{ kind: "event", name: "Escort the scout" }] },
  );
  assert.deepEqual(
    q.objectives.map((o) => [o.kind, o.id ?? null, o.text, o.points]),
    [["event", null, "Escort the scout", []]],
  );
});

test("objectives: a list that leaves an objective with no spawns keeps QuestieDB's, every one of which has spawns", () => {
  const q = withOverrides(
    { id: 9, objectives: [EVENT] },
    { objectives: [{ kind: "event", name: "Escort the scout" }] },
  );
  assert.deepEqual(q.objectives, [EVENT]);
});

test("objectives: an override without the event drops it", () => {
  const q = withOverrides(
    { id: 9, objectives: [WINNERS[2][1], EVENT] },
    { objectives: [{ kind: "item", id: 400, name: "Claw" }] },
  );
  assert.deepEqual(
    q.objectives.map((o) => o.kind),
    ["item"],
  );
});
