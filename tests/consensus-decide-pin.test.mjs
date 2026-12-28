import assert from "node:assert/strict";
import { test } from "node:test";

import { decide } from "../tools/consensus.mjs";

const P = (uiMapId, x, y) => ({ uiMapId, x, y });
const VALUES = {
  objectives: [
    [{ kind: "item", id: 1, name: "a", count: 1 }],
    [{ kind: "item", id: 2, name: "b" }],
    [{ kind: "item", id: 1, name: "a", count: 2 }],
  ],
  location: [[P(1, 0.5, 0.5)], [P(1, 0.9, 0.5)], [P(1, 0.51, 0.5)]],
  itemSource: [
    [{ kind: "npc", id: 1 }],
    [{ kind: "npc", id: 2 }],
    [
      { kind: "npc", id: 1 },
      { kind: "npc", id: 2 },
    ],
  ],
};

const giver = (id, x) => ({ kind: "npc", id, points: [P(1426, x, 0.5)] });
const at = (source, value, extra = {}) => ({
  value,
  ...(source === "wowhead" || source === "foreverdb"
    ? { url: `https://src/${source}` }
    : { file: `src/${source}` }),
  checkedAt: "t",
  ...extra,
});

function candidatesFor(kind, row) {
  const candidates = {};
  for (const [source, value] of Object.entries(row)) {
    if (!value) continue;
    const byName = kind === "objectives" && source === "game";
    candidates[source] = at(
      source,
      byName ? value.map((o) => ({ ...o, id: null, count: o.count ?? null })) : value,
    );
  }
  return candidates;
}

for (const [field, sources] of [
  ["objectives", ["game", "wowhead", "questie"]],
  ["location:item:1", ["learned", "game", "wowhead", "questie"]],
  ["itemSource:1", ["learned", "game", "wowhead", "questie"]],
]) {
  test(`${field} decisions cite the highest ranked source and override only a missing or conflicting baseline`, () => {
    const kind = field.split(":")[0];
    const choices = [null, ...VALUES[kind]];
    const combinations = sources.reduce(
      (rows, source) =>
        rows.flatMap((row) => choices.map((value) => ({ ...row, [source]: value }))),
      [{}],
    );
    for (const row of combinations) {
      const candidates = candidatesFor(kind, row);
      const ranked = sources.filter((s) => row[s] && !(kind === "itemSource" && s === "game"));
      const [winner, ...others] = ranked;
      const d = decide(field, candidates);
      const why = JSON.stringify(row);
      if (!winner) {
        assert.equal(d, null, why);
        continue;
      }
      const [center, , nearby] = VALUES.location;
      const agreementGroup = (v) => (v === nearby ? center : v);
      const disagree = others.filter((s) => agreementGroup(row[s]) !== agreementGroup(row[winner]));
      assert.equal(d.winner, winner, why);
      assert.deepEqual(d.disagree, disagree, why);
      assert.equal(d.tieBreak, null, why);
      if (row.questie && !disagree.includes("questie")) assert.equal(d.override, null, why);
      else {
        assert.equal(d.override.source, winner, why);
        assert.deepEqual(Object.keys(d.override.others), others, why);
        assert.equal(
          d.override.url ?? d.override.file,
          candidates[winner].url ?? candidates[winner].file,
          why,
        );
      }
    }
  });
}

test("start (D73): ForeverDB seen in Forever outranks Wowhead; its override changes QuestieDB's value", () => {
  const d = decide("start", {
    wowhead: at("wowhead", giver(2, 0.2)),
    questie: at("questie", giver(1, 0.8)),
    foreverdb: at("foreverdb", giver(3, 0.5), { seen: true }),
  });
  assert.equal(d.winner, "foreverdb");
  assert.deepEqual(d.disagree, ["wowhead", "questie"]);
  assert.equal(d.override.source, "foreverdb");
  assert.deepEqual(d.override.value, giver(3, 0.5));
});

test("end (D73): a ForeverDB row not seen in Forever ranks below Wowhead, with QuestieDB", () => {
  for (const seen of [false, null]) {
    const d = decide("end", {
      wowhead: at("wowhead", giver(2, 0.2)),
      questie: at("questie", giver(1, 0.8)),
      foreverdb: at("foreverdb", giver(1, 0.8), { seen }),
    });
    assert.equal(d.winner, "wowhead", `seen=${seen}`);
    assert.equal(d.override.source, "wowhead");
  }
});

test("end (D73): QuestieDB against an unseen ForeverDB row with nothing above them is unresolved and carries no winner value", () => {
  const d = decide("end", {
    questie: at("questie", giver(1, 0.8)),
    foreverdb: at("foreverdb", giver(4, 0.1), { seen: false }),
  });
  assert.equal(d.winner, null);
  assert.equal(d.unresolved, true);
  assert.deepEqual(d.override, {
    unresolved: true,
    candidates: { questie: giver(1, 0.8), foreverdb: giver(4, 0.1) },
  });
});

test("end (D73): QuestieDB agreeing with an unseen ForeverDB row is settled with no override", () => {
  const d = decide("end", {
    questie: at("questie", giver(1, 0.8)),
    foreverdb: at("foreverdb", giver(1, 0.8), { seen: false }),
  });
  assert.equal(d.winner, "questie");
  assert.equal(d.unresolved, false);
  assert.equal(d.override, null);
});
