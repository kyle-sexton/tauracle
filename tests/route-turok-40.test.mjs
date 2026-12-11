import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { readForeverFacts } from '../tools/route.mjs';
import { formatStep, missing, recordedDone, TUROK, walk } from './route-walk/run.mjs';

const root = join(import.meta.dirname, '..');
const state = JSON.parse(readFileSync(TUROK, 'utf8'));

const ARROW_YARDS = 40;
const ZONE_LEVELS_ABOVE = 5;
const MOVING_GIVER = { 5821: 'Bodyguard for Hire: Cork Gizelton walks the Gizelton caravan path, and the arrow follows the path' };
const UNPLACED_MAPS = { 2548: 'Riverglades, a Forever zone RXPGuides\' cata map table lacks' };

function questData() {
  const dir = join(root, 'data/quests/Horde');
  const out = new Map();
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    for (const q of JSON.parse(readFileSync(join(dir, f), 'utf8')).quests ?? []) if (!out.has(q.id)) out.set(q.id, q);
  }
  return out;
}

/** The class quests of each chain whose last quest teaches a spell: { spell -> Set<questId> }, prerequisites followed. */
function abilityChains(quests, facts) {
  const out = new Map();
  for (const [id, fact] of facts.quests) {
    const q = quests.get(id);
    if (!fact.ability || !q?.classes || !(Math.floor(q.classes / 1024) % 2) || !(Math.floor((q.races ?? 32) / 32) % 2)) continue;
    const chain = new Set();
    const walkBack = (qid) => {
      const p = quests.get(qid);
      if (!p?.classes || chain.has(qid)) return;
      chain.add(qid);
      for (const pre of [...(p.preQuestSingle ?? []), ...(p.preQuestGroup ?? [])]) walkBack(pre);
    };
    walkBack(id);
    for (const t of fact.teaches) out.set(Number(String(t).replace('spell:', '')), chain);
  }
  return out;
}

const skip = missing.length ? `missing ${missing.join(', ')} (node tools/data.mjs, tools/plan.mjs, tools/route.mjs, tools/route.mjs --aggregate)` : false;

test('route: Turok (Tauren druid, 28) walks from his saved state to 40 without a done, abandoned, grey, dead or misdirected step', { skip }, async (t) => {
  const { steps, inferred } = await walk(state, { to: 40 });
  t.diagnostic(`done recorded ${recordedDone(state).length}, counted done before his RestedXP mark ${inferred.length} (UNVERIFIED: his saves record no turn-ins between RestedXP's tracking at 24 and the Journal from 26)`);
  t.diagnostic(`first 15: ${steps.slice(0, 15).map(formatStep).join('\n')}`);
  const done = new Set(recordedDone(state));
  const abandoned = new Set(state.abandoned);

  await t.test('the route runs to 40: no error, no end, no step he cannot act on', () => {
    assert.deepEqual(steps.filter((s) => s.error || s.ended).map((s) => s.error ?? `ended at ${s.level}`), []);
    assert.deepEqual(steps.filter((s) => s.stuck).map((s) => `${s.id} at ${s.level}`), []);
    assert.equal(steps.at(-1).level, 39, 'the last step is taken at 39, on the way to 40');
  });

  await t.test('no accept of a quest he turned in, abandoned, or outlevelled (grey)', () => {
    const accepts = steps.filter((s) => s.kind === 'accept');
    assert.ok(accepts.length > 50, `the walk accepts quests (${accepts.length})`);
    assert.deepEqual(accepts.filter((s) => done.has(s.questId)).map((s) => s.questId), []);
    assert.deepEqual(accepts.filter((s) => abandoned.has(s.questId) || s.abandoned).map((s) => s.questId), []);
    assert.deepEqual(accepts.filter((s) => s.grey).map((s) => `${s.questId} [${s.questLevel}] at ${s.level}`), []);
    assert.deepEqual(accepts.filter((s) => s.waits).map((s) => s.questId), [], 'every accept shown can be taken');
  });

  await t.test('no druid class quest teaching a spell he knows, or one a spell he knows replaces (Abolish Poison over Cure Poison)', async () => {
    const chains = abilityChains(questData(), await readForeverFacts(join(root, 'data/forever/store')));
    const known = new Set([...state.spells, ...state.superseded.filter(([, by]) => state.spells.includes(by)).map(([spell]) => spell)]);
    const sent = [...known].flatMap((spell) => [...(chains.get(spell) ?? [])]);
    assert.ok(chains.get(8946)?.has(6128), 'Gathering the Cure (6128) is in the Cure Poison chain');
    assert.ok(state.log.some((q) => q.id === 6128) && known.has(8946), 'his log holds Gathering the Cure, and Abolish Poison replaces Cure Poison');
    for (const spell of [5487, 1066, 768]) assert.ok(known.has(spell) && chains.get(spell)?.size, `he knows spell ${spell} and a chain teaches it`);
    assert.deepEqual(steps.filter((s) => sent.includes(s.questId)).map((s) => `${s.id} ${s.kind} ${s.questId}`), []);
  });

  await t.test('each accept and turn-in arrow lands on its giver or taker', () => {
    const measured = steps.filter((s) => (s.kind === 'accept' || s.kind === 'turnin') && !UNPLACED_MAPS[s.pin?.uiMapId ?? s.aim?.uiMapId]);
    assert.ok(measured.length > 100, `arrows measured (${measured.length})`);
    assert.deepEqual(measured.filter((s) => s.toNpc == null).map((s) => `${s.id} ${s.kind} ${s.questId}`), [], 'the data places the NPC');
    const far = measured.filter((s) => s.toNpc > ARROW_YARDS && !MOVING_GIVER[s.questId]);
    assert.deepEqual(far.map((s) => `${s.id} ${s.kind} ${s.questId} ${Math.round(s.toNpc)} yd from ${s.aim?.name}`), []);
    const unplaced = steps.filter((s) => UNPLACED_MAPS[s.pin?.uiMapId ?? s.aim?.uiMapId]).length;
    t.diagnostic(`arrows left unmeasured on unplaced maps: ${unplaced} (${Object.values(UNPLACED_MAPS).join('; ')})`);
  });

  await t.test('no quest step in a zone that opens far above him, such as Silithus at 35', () => {
    const high = steps.filter((s) => s.questId && s.zoneMin > s.level + ZONE_LEVELS_ABOVE);
    assert.deepEqual(high.map((s) => `${s.id} ${s.kind} ${s.questId} in ${s.zone} (${s.zoneMin}) at ${s.level}`), []);
    assert.ok(steps.some((s) => s.questId && s.zoneMin > s.level), 'some steps lead to zones a few levels up');
  });

  t.diagnostic(`threat-held accepts shown (the objectives wait): ${steps.filter((s) => s.kind === 'accept' && typeof s.held === 'number').map((s) => `${s.questId}@${s.level}->${s.held}`).join(' ')}`);
  t.diagnostic(`continent crossings: ${steps.filter((s) => s.crossing).map((s) => `${s.id}@${s.level}`).join(' ')}`);
});
