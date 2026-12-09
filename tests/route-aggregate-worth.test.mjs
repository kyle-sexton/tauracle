import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { aggregateGuides } from '../tools/route-audit.mjs';
import { storeFacts } from '../tools/route-bench.mjs';
import { readQuestXp } from '../tools/route.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';

const STORE = join(repoRoot, 'data', 'forever', 'store');
const QUEST_XP = join(addonRoot, 'Tauracle_QuestieDB', 'support', 'Forever', 'QuestXP');
const aggregate = (faction) => join(addonRoot, `Tauracle_Route${faction}`, 'Aggregate.lua');
const noData = ['Horde', 'Alliance'].every((f) => existsSync(aggregate(f))) && existsSync(join(STORE, 'quest.jsonl')) && existsSync(QUEST_XP)
  ? false : 'missing Aggregate.lua, the store or QuestieDB QuestXP (node tools/route.mjs --aggregate)';

const questsOf = (guides) => new Set(guides.flatMap((g) => g.steps.flatMap((s) => s.elements.map((e) => e.questId))));

const DUSKWOOD_MISSION_VII = 81736;
const TIRISFAL_22_27_QUEST = 91858;
const FURENS_ARMOR = 1782;

test('on real data, the Alliance aggregate leaves out Duskwood Mission VII, which no Forever source gives experience for, and keeps Furen\'s Armor from the same guide', { skip: noData }, async () => {
  const { xp } = storeFacts(STORE);
  const questXp = await readQuestXp(QUEST_XP);
  assert.equal(xp[DUSKWOOD_MISSION_VII], undefined, 'the store names no experience for Duskwood Mission VII');
  assert.equal(questXp.get(DUSKWOOD_MISSION_VII), undefined, 'QuestieDB QuestXP names none either');
  assert.equal(xp[FURENS_ARMOR], 3400, 'Furen\'s Armor pays 3400 xp (store)');
  const guides = await aggregateGuides('Alliance');
  const duskwood = guides.find((g) => g.name === '27-29 Duskwood');
  assert.ok(duskwood, 'the Alliance aggregate has its 27-29 Duskwood guide');
  assert.ok(questsOf([duskwood]).has(FURENS_ARMOR), 'Furen\'s Armor stays in 27-29 Duskwood');
  assert.ok(!questsOf(guides).has(DUSKWOOD_MISSION_VII), 'a quest that pays nothing costs the walk to it and back: left out');
});

test('on real data, the Horde aggregate leaves out 22-27 Tirisfal Glades, a zone the band\'s research does not name whose one quest pays less than the trip there, and keeps 10-17 Durotar', { skip: noData }, async () => {
  const leveling = JSON.parse(readFileSync(join(repoRoot, 'data', 'research', 'leveling-zones.json'), 'utf8'));
  const band = (from) => leveling.factions.Horde.find((b) => b.from === from);
  assert.ok(!band(22).zones.includes('Tirisfal Glades') && !band(10).zones.includes('Durotar'), 'both zones are outside their band\'s researched zones');
  assert.equal(storeFacts(STORE).xp[TIRISFAL_22_27_QUEST], 435, 'its quest pays 435 xp (store)');
  const names = (await aggregateGuides('Horde')).map((g) => g.name);
  assert.ok(names.includes('10-17 Durotar'), 'Durotar\'s 10-17 quests pay more than the trip: kept');
  assert.ok(!names.includes('22-27 Tirisfal Glades'), 'a quarter hour to reach it (RoutePort.REALIGN_FAR) grinding at 22 pays 3986 xp (155 a kill, a kill every 35 s): left out');
});
