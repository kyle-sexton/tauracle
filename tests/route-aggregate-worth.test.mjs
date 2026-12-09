import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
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
