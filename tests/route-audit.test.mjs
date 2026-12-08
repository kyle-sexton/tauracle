import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { auditFaction, majority, questieNpcs } from '../tools/route-audit.mjs';
import { addonRoot, repoRoot } from '../tools/config.mjs';

const finding = { guideMap: 1, guideX: 0.5, guideY: 0.5, dataX: 0.6, dataY: 0.5, yards: 100, npcIds: [7] };
const at = (x) => new Map([[7, [{ uiMapId: 1, x, y: 0.5 }]]]);

test('a spot disagreement goes to the side QuestieDB stands with, else it is split', () => {
  assert.equal(majority(finding, at(0.51)), 'data', 'QuestieDB with the guide: the arrow on Tauracle_Data is wrong');
  assert.equal(majority(finding, at(0.59)), 'guide', 'QuestieDB with Tauracle_Data: the guide alone is off');
  assert.equal(majority(finding, at(0.8)), 'split');
  assert.equal(majority(finding, new Map()), 'split');
  assert.equal(majority({ ...finding, npcIds: [8] }, at(0.51)), 'split');
});

const inputs = ['Tauracle_RouteHorde/Route.lua', 'Tauracle_Data/Quests.lua', 'Tauracle/Generated/Plan.lua'].map((f) => join(addonRoot, f));
const missing = inputs.filter((f) => !existsSync(f));

for (const faction of ['Horde', 'Alliance']) test(`on real data, no ${faction} quest giver is placed where the guide and QuestieDB both put it elsewhere`, { skip: missing.length ? `missing ${missing.join(', ')}` : false }, async () => {
  const { findings } = await auditFaction(faction);
  const questie = questieNpcs(join(repoRoot, 'data', 'quests', faction));
  const wrong = (Array.isArray(findings) ? findings : []).filter((r) => r.kind === 'spot-off' && majority(r, questie) === 'data');
  assert.deepEqual(wrong.map((r) => `${r.guide}#${r.step} ${r.questName}`), []);
  assert.equal((Array.isArray(findings) ? findings : []).filter((r) => r.kind === 'quest-missing').length, 0);
});
