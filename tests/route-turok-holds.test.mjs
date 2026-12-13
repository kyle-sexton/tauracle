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

test('threat holds: the audit counts the other targets of a kill-many objective as the addon does (store: 12 Thistlefur Avengers for 216, 10 Young Panthers for 190)', { skip: skip || (harnessMissing.length ? `missing ${harnessMissing.join(', ')}` : false) }, async () => {
  const accepts = [[216, 23], [190, 29]];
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

test('threat holds: a summoned demon, a ritual Doomguard or a Scourge invader is no standing add, while a real pull still holds', { skip }, async () => {
  const holds = await held('Horde', [[1513, 22], [8424, 54], [1131, 21]]);
  assert.match(holds.get(1131) ?? '', /^Steelsnap is level 30 .*Pesterhide Snarler/, `Steelsnap at 21 with his Pesterhide Snarlers, where Turok died at 28, is held: ${holds.get(1131)}`);
  assert.equal(holds.get(1513), undefined, `The Binding: its Summoned Succubus answers the summoning circle, with no Pallid Horror or Flameshocker in Undercity outside the invasion: ${holds.get(1513)}`);
  assert.ok(!/Doomguard/.test(holds.get(8424) ?? ''), `War on the Shadowsworn: no ritual Doomguard in the pull: ${holds.get(8424)}`);
});

test("threat holds: Bear Form loosens Turok's holds a little: Ongeku frees at 36, where a druid reports soloing him, Steelsnap stays held at 28 where he died", { skip: skip || (harnessMissing.length ? `missing ${harnessMissing.join(', ')}` : false) }, async () => {
  const at = await turnedInAt();
  const h = await clientHarness();
  const knows = (spells) => h.lua.doString(`local s = {${spells.map((id) => `[${id}]=true`).join(',')}}
__addon_ns.ClientApi.KnownSpell = function(id) return s[id] == true end`);
  const both = async (q, level) => {
    await knows([]);
    const plain = await h.assess(q, level);
    await knows([5487]);
    return { plain, bear: await h.assess(q, level) };
  };
  try {
    const [guestsAt, ignitionAt] = [at.get(95508), at.get(858)];
    assert.ok(guestsAt && ignitionAt, "Turok's save records turning in 95508 and 858");
    const guests = await both(95508, guestsAt);
    assert.notEqual(guests.bear.held, true, `Unwelcome Guests: Turok turned it in at ${guestsAt}, the addon still holds it: ${guests.bear.text}`);
    const ignition = await both(858, ignitionAt);
    assert.deepEqual([ignition.bear.held, ignition.bear.back], [true, 19],
      `a known false hold: Turok turned in Ignition at ${ignitionAt}, though four Venture Co. spawn within 16 yards of Supervisor Lugwizzle on his platform: ${ignition.bear.text}`);
    const ongeku = await both(1373, 36);
    assert.deepEqual([ongeku.plain.held, ongeku.bear.held], [true, false], `Ongeku at 36: ${ongeku.plain.text}`);
    const steelsnap = await both(1131, 28);
    assert.equal(steelsnap.bear.held, true, `Steelsnap at 28, where Turok died, is held in Bear Form: ${steelsnap.bear.text}`);
    for (const q of [190, 186, 1131]) {
      for (let level = 28; level <= 35; level++) {
        const { plain, bear } = await both(q, level);
        assert.ok(!bear.held || (plain.held && (bear.back ?? 99) <= (plain.back ?? 99)),
          `${q} at ${level}: Bear Form holds it ${bear.held ? `until ${bear.back}` : 'not at all'}, longer than the solo limit (${plain.held ? `until ${plain.back}` : 'not held'})`);
      }
    }
  } finally {
    h.close();
  }
});
