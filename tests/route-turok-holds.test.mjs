import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { auditFaction, defaultFrames } from '../tools/route-audit.mjs';
import { readGlobals } from '../tools/lua.mjs';
import { addonRoot, loadConfig, repoRoot } from '../tools/config.mjs';
import { savePath } from '../tools/journal.mjs';

const rxpSave = (() => {
  try {
    const file = savePath(join(loadConfig().wowRoot, 'WTF'), 'Turok');
    return file && join(file, '..', 'RXPGuides.lua');
  } catch {
    return null;
  }
})();
const needed = [rxpSave ?? 'Turok save', join(addonRoot, 'Tauracle_RouteHorde', 'Route.lua'), join(addonRoot, 'Tauracle_Data', 'Mobs.lua')];
const missing = needed.filter((f) => !existsSync(f));
const frames = missing.length ? null : defaultFrames();
const skip = missing.length ? `missing ${missing.join(', ')}` : !frames ? 'missing the client map frames' : false;

async function turnedInAt() {
  const { RXPCTrackingData } = await readGlobals(readFileSync(rxpSave, 'utf8'), ['RXPCTrackingData']);
  const levels = Object.values(RXPCTrackingData.profiles)[0].levels;
  const out = new Map();
  for (const [level, l] of Object.entries(levels)) {
    for (const quests of Object.values(l.quests ?? {})) for (const id of Object.keys(quests)) out.set(Number(id), Number(level));
  }
  return out;
}

async function held(faction, accepts) {
  const guides = accepts.map(([q, level]) => `{ name = "${level}-${level} check", steps = { { elements = { { kind = "accept", questId = ${q} } } } } }`);
  const { findings } = await auditFaction(faction, { frames, routes: `{ { source = "check", guides = { ${guides.join(', ')} } } }` });
  return new Map(findings.filter((r) => r.kind === 'accept-held').map((r) => [r.questId, r.threat]));
}

const DONE = {
  99080: 'Drive Them Out: Stormherald Ukta, a rare, counted as standing by Herak',
  872: 'The Disruption Ends: Elder Mystic Razorsnout, a rare elite, counted beside Kreenig Snarlsnout',
  843: "Gann's Reclamation: Digger Flameforge, a rare, counted beside Prospector Khazgorm",
  901: "Samophlange: a Venture Co. Drudger on Tinkerer Sniggles' own spawn point counted as a second mob",
  893: 'Weapons of Choice: Razormane spawn points Wowhead lists under two mobs at once, and a summoned Healing Ward IV as a standing add',
  846: "Revenge of Gann: an objective any Bael'dun mob fills, judged on Lord Cyrik's camp instead of the easiest Bael'dun",
};

test('threat holds: quests Turok turned in are not held at his turn-in level by mobs that are not standing there (his RestedXP tracking)', { skip }, async () => {
  const at = await turnedInAt();
  const accepts = Object.keys(DONE).map(Number).map((q) => [q, at.get(q)]);
  for (const [q, level] of accepts) assert.ok(level, `Turok's save records turning in ${q} (${DONE[q]})`);
  const holds = await held('Horde', accepts);
  for (const [q, level] of accepts) assert.equal(holds.get(q), undefined, `${DONE[q]}; Turok turned it in at ${level}, held: ${holds.get(q)}`);
});

test('threat holds: a quest whose own droppers are neutral beasts is judged on them, not on a hostile dropper of the same item elsewhere', { skip }, async () => {
  const store = readFileSync(join(repoRoot, 'data', 'forever', 'store', 'npc.jsonl'), 'utf8').split('\n');
  const ursera = JSON.parse(store.find((l) => l.startsWith('{"id":250928,')));
  assert.deepEqual([ursera.fields.name, ursera.fields.extra.react, ursera.fields.level, ursera.fields.spawns[0].uiMapId], ['Highlands Ursera', [0, 0], 8, 2521],
    'the store has the Zephras Isle Highlands Ursera neutral at level 8');
  const holds = await held('Horde', [[92553, 9]]);
  assert.equal(holds.get(92553), undefined, `Restocking the Larders (quest level 6) at the 1-9 guide's top: ${holds.get(92553)}`);
});

test('threat holds: a kill-credit NPC friendly to the player is no fight, whatever its level', { skip }, async () => {
  const holds = await held('Horde', [[92514, 9], [92595, 9], [99141, 12], [6146, 60]]);
  assert.deepEqual([...holds.keys()], [], `Illaya Amberwind, Deathguard Kristof and Nathanos Blightcaller are friendly to the Horde in the store (react): ${[...holds.values()].join(' | ')}`);
});
