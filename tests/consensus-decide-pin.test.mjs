import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

import { decide } from "../tools/consensus.mjs";
import { decideCases, decideLine } from "./consensus-decide-cases.mjs";

const pin = JSON.parse(
  readFileSync(join(import.meta.dirname, "fixtures", "consensus", "decide-pin.json"), "utf8"),
);
const REORDERED = /^(start|end) /;

test("pin: decide() reproduces every objectives, location and itemSource result fixtures/consensus/decide-pin.json recorded before its rules moved into data/authority.json", () => {
  const cases = decideCases().filter((c) => !REORDERED.test(c.name));
  assert.ok(cases.length > 100);
  const differ = cases
    .map((c) => [c.name, decideLine(decide(c.field, c.candidates)), pin[c.name]])
    .filter(([, got, want]) => got !== want);
  assert.deepEqual(differ, []);
});

const P = (uiMapId, x, y) => ({ uiMapId, x, y });
const giver = (id, x) => ({ kind: "npc", id, points: [P(1426, x, 0.5)] });
const at = (source, value, extra = {}) => ({
  value,
  ...(source === "wowhead" || source === "foreverdb"
    ? { url: `https://src/${source}` }
    : { file: `src/${source}` }),
  checkedAt: "t",
  ...extra,
});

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

test("start (D73): ForeverDB seen in Forever agreeing with QuestieDB against Wowhead leaves no override", () => {
  const d = decide("start", {
    wowhead: at("wowhead", giver(2, 0.2)),
    questie: at("questie", giver(1, 0.8)),
    foreverdb: at("foreverdb", giver(1, 0.8), { seen: true }),
  });
  assert.equal(d.winner, "foreverdb");
  assert.equal(d.override, null);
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

test("start (D73): the game record outranks ForeverDB seen in Forever", () => {
  const d = decide("start", {
    game: at("game", giver(5, 0.4)),
    questie: at("questie", giver(1, 0.8)),
    foreverdb: at("foreverdb", giver(3, 0.5), { seen: true }),
  });
  assert.equal(d.winner, "game");
});
