import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { defaultFrames } from '../tools/route-audit.mjs';
import { allStarts, benchFaction } from '../tools/route-bench.mjs';
import { readArrowQuestData, readForeverFacts } from '../tools/route.mjs';
import { skipIf } from './skip-if.mjs';

const STORE = join(repoRoot, 'data', 'forever', 'store');
const DATA = join(addonRoot, 'Tauracle_Data');
const frames = defaultFrames();
const NEED = [
  'Tauracle_Data/Quests.lua',
  'Tauracle/Generated/Plan.lua',
  'Tauracle_RouteHorde/Aggregate.lua',
  'Tauracle_RouteAlliance/Aggregate.lua',
]
  .map((f) => join(addonRoot, f))
  .concat([
    join(STORE, 'quest.jsonl'),
    join(STORE, 'spell.jsonl'),
    join(repoRoot, 'data', 'quests'),
  ])
  .filter((f) => !existsSync(f));
const noData = frames
  ? NEED.length
    ? `missing ${NEED.join(', ')} (node tools/data.mjs, tools/plan.mjs, tools/route.mjs --aggregate)`
    : false
  : 'missing the db2 UiMap tables (node tools/forever/db2.mjs)';

const RACE_BIT = {
  Human: 1,
  Orc: 2,
  Dwarf: 4,
  NightElf: 8,
  Scourge: 16,
  Tauren: 32,
  Gnome: 64,
  Troll: 128,
};
const SKYBORNE_BIT = { Alliance: 2 ** 32, Horde: 2 ** 33 };
const CLASS_BIT = {
  WARRIOR: 1,
  PALADIN: 2,
  HUNTER: 4,
  ROGUE: 8,
  PRIEST: 16,
  SHAMAN: 64,
  MAGE: 128,
  WARLOCK: 256,
  DRUID: 1024,
};
const LETTER = { Horde: 'H', Alliance: 'A' };
const hasBit = (mask, bit) => Math.floor(mask / bit) % 2 === 1;

const GIVEN_INSIDE =
  'Arcane Refreshment: its giver stands inside Dire Maul, which the route has no point outside of';
const GROUP_ONLY = {
  7583: 'Suppression: a raid quest',
  7631: 'Dreadsteed of Xoroth: its chain runs through Scholomance and Dire Maul',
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

const ALLOWED_MISSES = [];

for (const faction of ['Horde', 'Alliance']) {
  test(
    `on real data, every ${faction} start's aggregate walk turns in, where the quest ends, a class quest for each ability its class quests teach, 1-30 and 30-60`,
    skipIf(noData),
    async () => {
      const facts = await readForeverFacts(STORE);
      const quests = new Map();
      for (const row of await readArrowQuestData(DATA, faction))
        for (const q of row.quests ?? []) if (!quests.has(q.id)) quests.set(q.id, q);
      const taught = [...quests.values()].filter(
        (q) =>
          q.classes &&
          facts.quests.get(q.id)?.ability &&
          !UNREACHABLE[faction][q.id] &&
          ![LETTER.Horde, LETTER.Alliance]
            .filter((l) => l !== LETTER[faction])
            .includes(facts.quests.get(q.id)?.faction),
      );
      assert.ok(
        taught.length > 40,
        `${faction} has ability class quests in its quest data (${taught.length})`,
      );
      const missed = [],
        wrongPlace = [];
      for (const [from, to] of [
        [1, 30],
        [30, 60],
      ]) {
        for (const run of await benchFaction(faction, {
          frames,
          starts: allStarts(faction),
          sources: ['aggregate'],
          from,
          to,
        })) {
          const race = run.race === 'Skyborne' ? SKYBORNE_BIT[faction] : RACE_BIT[run.race];
          const turnins = new Map(
            run.trace.filter((t) => t.kind === 'turnin').map((t) => [t.questId, t.zone]),
          );
          const lessons = new Map();
          for (const q of taught) {
            const level = q.level > 0 ? q.level : q.requiredLevel;
            if (level < from || level >= to || (q.requiredLevel ?? 1) >= to) continue;
            if (!hasBit(q.classes, CLASS_BIT[run.class]) || (q.races && !hasBit(q.races, race)))
              continue;
            const lesson = facts.quests.get(q.id).teaches.join(',');
            lessons.set(lesson, [...(lessons.get(lesson) ?? []), q]);
          }
          for (const [lesson, list] of lessons) {
            const done = list.find((q) => turnins.has(q.id));
            if (!done) missed.push(`${faction} ${run.race} ${run.class} ${from}-${to} ${lesson}`);
            else if (!(done.ends ?? []).some((p) => p.uiMapId === turnins.get(done.id)))
              wrongPlace.push(
                `${run.race} ${run.class} ${done.id} turned in at ${turnins.get(done.id)}`,
              );
          }
        }
      }
      assert.deepEqual(
        missed.sort(),
        ALLOWED_MISSES.filter((line) => line.startsWith(`${faction} `)).sort(),
      );
      assert.deepEqual(wrongPlace, []);
    },
  );
}
