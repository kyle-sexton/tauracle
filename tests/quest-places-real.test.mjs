/**
 * Where Tauracle_Data puts quest givers, on the real build (addon/Tauracle_Data, Generated/Plan.lua) read through the
 * QuestSource port, against the vetted store (data/forever/store).
 */
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, repoRoot } from '../tools/config.mjs';
import { HOME_MAPS, raceSide } from '../tools/data/quests.mjs';
import { readArrowQuestData, readForeverFacts } from '../tools/route.mjs';

const STORE = join(repoRoot, 'data', 'forever', 'store');
const DATA = join(addonRoot, 'Tauracle_Data');
const missing = [join(DATA, 'Quests.lua'), join(addonRoot, 'Tauracle', 'Generated', 'Plan.lua'), join(STORE, 'quest.jsonl')].filter((f) => !existsSync(f));
const skip = missing.length ? `missing ${missing.join(', ')} (node tools/data.mjs, tools/plan.mjs)` : false;

const read = {};
const questsOf = (faction) => (read[faction] ??= (async () => {
  const out = new Map();
  for (const m of await readArrowQuestData(DATA, faction)) for (const q of m.quests ?? []) if (!out.has(q.id)) out.set(q.id, q);
  return out;
})());
const maps = (points) => [...new Set((points ?? []).map((p) => p.uiMapId))].sort((a, b) => a - b);

const STRANGLETHORN_VALE = 1434;
const NEUTRAL_THERE = new Map([[7926, "The Darkmoon Faire ends at the faire's neutral Gelvas Grimegate, whose store spawns are in Elwynn Forest"]]);

test('on real data, Speaking with Nezzliok (585) and Speaking with Gan\'zulah (586) start and end at the Bubbling Cauldron of Grom\'gol, in Stranglethorn Vale', { skip }, async () => {
  const quests = await questsOf('Horde');
  for (const id of [585, 586]) {
    const q = quests.get(id);
    assert.ok(q?.starts?.length && q?.ends?.length, `quest ${id} has a start and an end`);
    assert.deepEqual(maps(q.starts), [STRANGLETHORN_VALE], `quest ${id} starts only in Stranglethorn Vale, not at the cauldrons of Durotar, Mulgore and Loch Modan`);
    assert.deepEqual(maps(q.ends), [STRANGLETHORN_VALE], `quest ${id} ends only in Stranglethorn Vale`);
  }
});

for (const faction of ['Horde', 'Alliance']) {
  test(`on real data, no ${faction} quest for ${faction} races starts or ends in the other side's starting zones or capitals, world events and the Darkmoon Faire aside`, { skip }, async () => {
    const letter = faction === 'Horde' ? 'H' : 'A';
    const enemy = HOME_MAPS[letter === 'H' ? 'A' : 'H'];
    const facts = await readForeverFacts(STORE);
    const quests = [...(await questsOf(faction)).values()].filter((q) => raceSide(q.races) === letter);
    assert.ok(quests.length > 1000, `the ${faction} build holds its side's quests (${quests.length})`);
    const bad = quests.filter((q) => {
      const f = facts.quests.get(q.id) ?? {};
      if (f.seasonal || NEUTRAL_THERE.has(q.id) || (['A', 'H'].includes(f.faction) && f.faction !== letter)) return false;
      return [...maps(q.starts), ...maps(q.ends)].some((m) => enemy.has(m));
    });
    assert.deepEqual(bad.map((q) => `${q.id} ${q.name}: starts ${maps(q.starts).join('/')} ends ${maps(q.ends).join('/')}`), []);
  });
}
