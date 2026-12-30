import assert from "node:assert/strict";
import { join } from "node:path";
import { test } from "node:test";

import { addonRoot, repoRoot } from "../tools/config.mjs";
import { CLASS_IDS } from "../tools/forever/extract/whatstraining.mjs";
import { byCodeUnit } from "../tools/order.mjs";
import { hasBit, RACES } from "../tools/races.mjs";
import { readArrowQuestData, readForeverFacts } from "../tools/route.mjs";
import { defaultFrames } from "../tools/route-audit.mjs";
import { allStarts, benchFaction } from "../tools/route-bench.mjs";
import { missingFiles, skipIf } from "./skip-if.mjs";

const STORE = join(repoRoot, "data", "forever", "store");
const DATA = join(addonRoot, "Tauracle_Data");
const frames = defaultFrames();
const noData = frames
  ? missingFiles(
      [
        join(DATA, "Quests.lua"),
        join(addonRoot, "Tauracle", "Generated", "Plan.lua"),
        ...["Horde", "Alliance"].flatMap((faction) =>
          ["Route.lua", "Aggregate.lua"].map((f) => join(addonRoot, `Tauracle_Route${faction}`, f)),
        ),
        join(STORE, "quest.jsonl"),
        join(STORE, "spell.jsonl"),
        join(repoRoot, "data", "quests"),
      ],
      "node tools/data.mjs, tools/plan.mjs, tools/route.mjs --aggregate",
    )
  : "missing the db2 UiMap tables (node tools/forever/db2.mjs)";

const OTHER_LETTER = { Horde: "A", Alliance: "H" };

const GIVEN_INSIDE =
  "Arcane Refreshment: its giver stands inside Dire Maul, which the route has no point outside of";
const GROUP_ONLY = {
  7583: "Suppression: a raid quest",
  7631: "Dreadsteed of Xoroth: its chain runs through Scholomance and Dire Maul",
};
const UNREACHABLE = {
  Horde: { 7463: GIVEN_INSIDE, ...GROUP_ONLY },
  Alliance: {
    7463: GIVEN_INSIDE,
    ...GROUP_ONLY,
    7647: "Judgment and Redemption: 7644's giver stands inside Scholomance",
    94505: "Call of Water: 94500's objective item has no place",
  },
};

async function loadTaughtQuests(faction, facts) {
  const quests = new Map();
  for (const row of await readArrowQuestData(DATA, faction)) {
    for (const q of row.quests ?? []) {
      if (!quests.has(q.id)) quests.set(q.id, q);
    }
  }
  return [...quests.values()].filter(
    (q) =>
      q.classes &&
      facts.quests.get(q.id)?.ability &&
      !UNREACHABLE[faction][q.id] &&
      facts.quests.get(q.id).faction !== OTHER_LETTER[faction],
  );
}

function lessonsForRun({ taught, run, race, from, to, facts }) {
  const classBit = 2 ** (CLASS_IDS[run.class] - 1);
  const lessons = new Map();
  for (const q of taught) {
    const level = q.level > 0 ? q.level : q.requiredLevel;
    if (level < from || level >= to || (q.requiredLevel ?? 1) >= to) continue;
    if (!hasBit(q.classes, classBit) || (q.races && !hasBit(q.races, race))) continue;
    const lesson = facts.quests.get(q.id).teaches.join(",");
    lessons.set(lesson, [...(lessons.get(lesson) ?? []), q]);
  }
  return lessons;
}

function checkRunLessons({ faction, run, from, to, lessons, turnins, missed, wrongPlace }) {
  for (const [lesson, list] of lessons) {
    const done = list.find((q) => turnins.has(q.id));
    if (!done) {
      missed.push(`${faction} ${run.race} ${run.class} ${from}-${to} ${lesson}`);
    } else if (!(done.ends ?? []).some((p) => p.uiMapId === turnins.get(done.id))) {
      wrongPlace.push(`${run.race} ${run.class} ${done.id} turned in at ${turnins.get(done.id)}`);
    }
  }
}

export function abilityWalkTest(faction, from, to) {
  test(
    `on real data, every ${faction} start's aggregate walk turns in, where the quest ends, a class quest for each ability its class quests teach, ${from}-${to}`,
    skipIf(noData),
    async () => {
      const facts = await readForeverFacts(STORE);
      const taught = await loadTaughtQuests(faction, facts);
      assert.ok(
        taught.length > 40,
        `${faction} has ability class quests in its quest data (${taught.length})`,
      );
      const missed = [];
      const wrongPlace = [];
      const runs = await benchFaction(faction, {
        frames,
        starts: allStarts(faction),
        sources: ["aggregate"],
        from,
        to,
      });
      for (const run of runs) {
        const [race] = RACES.find(([, , f, token]) => f === faction && token === run.race);
        const turnins = new Map(
          run.trace.filter((t) => t.kind === "turnin").map((t) => [t.questId, t.zone]),
        );
        const lessons = lessonsForRun({ taught, run, race, from, to, facts });
        checkRunLessons({ faction, run, from, to, lessons, turnins, missed, wrongPlace });
      }
      assert.deepEqual(missed.sort(byCodeUnit), []);
      assert.deepEqual(wrongPlace, []);
    },
  );
}
