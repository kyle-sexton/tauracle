import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { buildPlan, renderPlanLua } from '../tools/plan.mjs';
import { readGlobals } from '../tools/lua.mjs';

const research = JSON.parse(readFileSync(join(import.meta.dirname, '..', 'data', 'research', 'druid-feral.json'), 'utf8'));
const character = { name: 'Turok', classId: 11, specId: 2, scaleName: 'Feral (Damage)', research: 'data/research/druid-feral.json' };

test('the plan names the Pawn scale, usable gear, talent order and source priority, each with a citation', () => {
  const plan = buildPlan(character, research);
  assert.deepEqual(plan.scale, { class: 11, spec: 2, name: 'Feral (Damage)' });
  assert.deepEqual(plan.usable.armor, [0, 1, 2, 8]);
  assert.deepEqual(plan.usable.weapons, [4, 5, 6, 10, 13, 15]);
  assert.equal(plan.talentBuild.length, 51);
  assert.deepEqual(plan.talentBuild[0], { level: 10, talent: 'Ferocity', tree: 'Feral Combat', rank: 1 });
  assert.deepEqual(plan.sourcePriority, { ItemValue: { Score: ['Pawn'] }, QuestSource: { QuestsOn: ['QuestieDB'] } });
  for (const field of ['scale', 'usable', 'talentBuild', 'sourcePriority']) {
    assert.ok(plan.citations[field]?.length, `${field} has a citation`);
  }
});

test('an unknown weapon type in the research fails instead of being dropped', () => {
  const bad = { ...research, weapons: [...research.weapons, { type: 'Laser Swords' }] };
  assert.throws(() => buildPlan(character, bad), /unknown weapon type: Laser Swords/);
});

test('the rendered Lua loads in the game shape ns.GeneratedPlan.characters[name]', async () => {
  const lua = renderPlanLua([buildPlan(character, research)]);
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${lua}]==]))("Tauracle", ns)`, ['ns']);
  assert.equal(ns.GeneratedPlan.characters.Turok.scale.name, 'Feral (Damage)');
  assert.equal(ns.GeneratedPlan.characters.Turok.talentBuild.length, 51);
});
