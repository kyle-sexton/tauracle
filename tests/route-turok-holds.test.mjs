import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { auditFaction, defaultFrames } from '../tools/route-audit.mjs';
import { readGlobals } from '../tools/lua.mjs';
import { addonRoot, loadConfig, repoRoot } from '../tools/config.mjs';
import { savePath } from '../tools/journal.mjs';
import { harness, missing as harnessMissing } from './route-stops/harness.mjs';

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

async function heldRows(faction, accepts) {
  const guides = accepts.map(([q, level]) => `{ name = "${level}-${level} check", steps = { { elements = { { kind = "accept", questId = ${q} } } } } }`);
  const { findings } = await auditFaction(faction, { frames, routes: `{ { source = "check", guides = { ${guides.join(', ')} } } }` });
  return new Map(findings.filter((r) => r.kind === 'accept-held').map((r) => [r.questId, r]));
}

async function held(faction, accepts) {
  return new Map([...(await heldRows(faction, accepts))].map(([q, r]) => [q, r.threat]));
}

async function clientHarness() {
  const h = await harness();
  const sizes = Object.fromEntries(frames.ids().map((id) => [id, frames.map(id).frame]).filter(([, f]) => f && f.u1 !== f.u0 && f.v1 !== f.v0)
    .map(([id, f]) => [id, `{${(f.maxY - f.minY) / (f.u1 - f.u0)},${(f.maxX - f.minX) / (f.v1 - f.v0)}}`]));
  await h.lua.doString(`local sizes = {${Object.entries(sizes).map(([id, s]) => `[${id}]=${s}`).join(',')}}
__addon_ns.ClientApi.MapSize = function(uiMapId) local s = uiMapId and sizes[uiMapId] if s then return s[1], s[2] end end`);
  return h;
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

test("threat holds: the addon, which sees no objectives for a quest not yet in the log, holds what the audit holds at Turok's turn-in levels", { skip: skip || (harnessMissing.length ? `missing ${harnessMissing.join(', ')}` : false) }, async () => {
  const at = await turnedInAt();
  const quests = [...at.keys()];
  const accepts = quests.map((q) => [q, at.get(q)]);
  for (const [q, level] of accepts) assert.ok(level, `Turok's save records turning in ${q}`);
  const audit = await heldRows('Horde', accepts);
  const h = await clientHarness();
  try {
    for (const [q, level] of accepts) {
      const game = await h.assess(q, level);
      assert.deepEqual(game.held === true ? { back: game.back ?? null } : undefined, audit.has(q) ? { back: audit.get(q).back ?? null } : undefined,
        `${q} at Turok's turn-in level ${level}: the addon (${game.text}) and the audit (${audit.get(q)?.threat}) disagree`);
      if (DONE[q]) assert.equal(game.held, false, `${DONE[q]}; Turok turned it in at ${level}, the addon holds it: ${game.text}`);
    }
  } finally {
    h.close();
  }
});

test('threat holds: the audit counts the other targets of a kill-many objective as the addon does (store: 12 Thistlefur Avengers for 216, 8 Voodoo Trolls for 826)', { skip: skip || (harnessMissing.length ? `missing ${harnessMissing.join(', ')}` : false) }, async () => {
  const accepts = [[216, 23], [826, 10]];
  const audit = await heldRows('Horde', accepts);
  const h = await clientHarness();
  try {
    for (const [q, level] of accepts) {
      const game = await h.assess(q, level);
      assert.equal(game.held, true, `${q} at ${level}: the addon counts the target's own neighbours as adds: ${game.text}`);
      assert.equal(audit.get(q)?.back, game.back, `${q} at ${level}: the audit (${audit.get(q)?.threat}) holds it as the addon does (${game.text})`);
    }
  } finally {
    h.close();
  }
});

test('threat holds: a summoned demon, a ritual Doomguard, a Scourge invader or a Season of Discovery rune creature is no standing add (store: a Summoned name; no loot at 20 points or over three zones; overrides)', { skip }, async () => {
  const store = new Map(readFileSync(join(repoRoot, 'data', 'forever', 'store', 'npc.jsonl'), 'utf8').split('\n')
    .filter((l) => /^\{"id":(5677|11859|16383|16394),/.test(l)).map((l) => JSON.parse(l)).map((r) => [r.id, r.fields]));
  assert.deepEqual([...store.values()].map((f) => [f.name, f.spawns.length > 0]).sort(), [['Doomguard', true], ['Flameshocker', true], ['Pallid Horror', true], ['Summoned Succubus', true]],
    'Wowhead lists spawn points for each');
  assert.ok(new Set(store.get(11859).spawns.map((s) => s.uiMapId)).has(1454), 'Wowhead has the Doomguard in Orgrimmar, where a warlock casts Ritual of Doom');
  const holds = await held('Horde', [[1513, 22], [8424, 54]]);
  assert.equal(holds.get(1513), undefined, `The Binding: its Summoned Succubus answers the summoning circle, with no Pallid Horror or Flameshocker in Undercity outside the invasion: ${holds.get(1513)}`);
  assert.ok(!/Doomguard/.test(holds.get(8424) ?? ''), `War on the Shadowsworn: ${holds.get(8424)}`);
  const alliance = await held('Alliance', [[13, 16]]);
  assert.ok(!/Undying Laborer/.test(alliance.get(13) ?? ''), `The People's Militia: Wowhead sights one lootless Undying Laborer at 429 points over Westfall, Loch Modan and Stormwind: ${alliance.get(13)}`);
});
