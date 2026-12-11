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
import { readArrowQuestData } from '../tools/route.mjs';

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
const FLAME = "a Midsummer Fire Festival quest started by taking the flame in the other side's capital";
const THERE_BY_DESIGN = new Map([
  [7926, "The Darkmoon Faire ends at the faire's neutral Gelvas Grimegate, whose store spawns are in Elwynn Forest"],
  [9324, FLAME], [9325, FLAME], [9326, FLAME], [9330, FLAME], [9331, FLAME], [9332, FLAME],
]);
const HORDE_RACES = 2 + 16 + 32 + 128 + 2 ** 33;

test('on real data, Speaking with Nezzliok (585) and Speaking with Gan\'zulah (586) start and end at the Bubbling Cauldron of Grom\'gol, in Stranglethorn Vale', { skip }, async () => {
  const quests = await questsOf('Horde');
  for (const id of [585, 586]) {
    const q = quests.get(id);
    assert.ok(q?.starts?.length && q?.ends?.length, `quest ${id} has a start and an end`);
    assert.deepEqual(maps(q.starts), [STRANGLETHORN_VALE], `quest ${id} starts only in Stranglethorn Vale, not at the cauldrons of Durotar, Mulgore and Loch Modan`);
    assert.deepEqual(maps(q.ends), [STRANGLETHORN_VALE], `quest ${id} ends only in Stranglethorn Vale`);
  }
});

test("on real data, ... and that note you found (79007) starts at the Burned-Out Remains in The Barrens, where ForeverDB and QuestieDB put them, though its end stands in Westfall", { skip }, async () => {
  const q = (await questsOf('Horde')).get(79007);
  assert.deepEqual(maps(q?.starts), [1413]);
  assert.deepEqual(maps(q?.ends), [1436]);
});

test('on real data, the Horde quests QuestieDB gives Alliance races but the store and their Horde starters put on the Horde side take Horde races', { skip }, async () => {
  const quests = await questsOf('Horde');
  for (const [id, why] of [[99199, 'A Donation of Runecloth, Oura Stormspinner in Mulgore'], [99200, 'Additional Runecloth, Oura Stormspinner'], [92846, "Outcast Necromancers, Orgrul in Shen'dralas"]]) {
    assert.equal(quests.get(id)?.races, HORDE_RACES, `${id} ${why}`);
  }
});

for (const faction of ['Horde', 'Alliance']) {
  test(`on real data, no ${faction} quest for ${faction} races starts or ends in the other side's starting zones or capitals, each one there by design named`, { skip }, async () => {
    const letter = faction === 'Horde' ? 'H' : 'A';
    const enemy = HOME_MAPS[letter === 'H' ? 'A' : 'H'];
    const quests = [...(await questsOf(faction)).values()].filter((q) => raceSide(q.races) === letter);
    assert.ok(quests.length > 1000, `the ${faction} build holds its side's quests (${quests.length})`);
    const bad = quests.filter((q) => {
      if (THERE_BY_DESIGN.has(q.id)) return false;
      return [...maps(q.starts), ...maps(q.ends)].some((m) => enemy.has(m));
    });
    assert.deepEqual(bad.map((q) => `${q.id} ${q.name}: starts ${maps(q.starts).join('/')} ends ${maps(q.ends).join('/')}`), []);
  });
}
