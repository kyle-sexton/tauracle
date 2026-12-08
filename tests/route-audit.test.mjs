import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { aggregateGuides, auditFaction, majority, questChoice, questieNpcs } from '../tools/route-audit.mjs';
import { readForeverFacts } from '../tools/route.mjs';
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

test('an aggregate accept of a world-event, unwitnessed or other-faction quest in the store is flagged', () => {
  const step = (questId) => ({ elements: [{ kind: 'accept', questId }] });
  const guides = [{ name: '30-32 X', steps: [step(1), step(2), step(3), step(4), step(5)] }];
  const facts = { quests: new Map([[1, { seasonal: true }], [2, { absent: true }], [3, { faction: 'A' }], [4, { faction: 'AH' }]]) };
  assert.deepEqual(questChoice(guides, 'Horde', facts).map((r) => `${r.kind}:${r.questId}`), ['quest-event:1', 'quest-unwitnessed:2', 'quest-faction-store:3']);
});

const aggregateInputs = [...inputs, ...['Horde', 'Alliance'].map((f) => join(addonRoot, `Tauracle_Route${f}`, 'Aggregate.lua')), join(repoRoot, 'data', 'forever', 'store', 'quest.jsonl')];
const aggregateMissing = aggregateInputs.filter((f) => !existsSync(f));
for (const faction of ['Horde', 'Alliance']) test(`on real data, the audit walks every ${faction} aggregate step and no aggregate accept is a quest the store keeps off the route`, { skip: aggregateMissing.length ? `missing ${aggregateMissing.join(', ')}` : false }, async () => {
  const guides = await aggregateGuides(faction);
  const { stats, findings } = await auditFaction(faction, { aggregate: true });
  assert.equal(stats.steps, guides.reduce((n, g) => n + g.steps.length, 0));
  assert.equal((Array.isArray(findings) ? findings : []).filter((r) => r.kind === 'quest-missing' || r.kind === 'quest-other-faction').length, 0);
  assert.deepEqual(questChoice(guides, faction, await readForeverFacts(join(repoRoot, 'data', 'forever', 'store'))).map((r) => `${r.guide}:${r.questId}`), []);
});
