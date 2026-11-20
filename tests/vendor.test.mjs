import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { vendorAll, vendorFiles, vendorLibs } from '../tools/vendor.mjs';
import { readGlobals } from '../tools/lua.mjs';

const addonsDir = join(import.meta.dirname, 'fixtures', 'vendor', 'AddOns');

function run(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-vendor-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  return { out, report: vendorFiles(addonsDir, out) };
}

async function runAsync(t) {
  const out = mkdtempSync(join(tmpdir(), 'tauracle-vendor-'));
  t.after(() => rmSync(out, { recursive: true, force: true }));
  return { out, report: await vendorAll(addonsDir, out) };
}

test('QuestieDB is copied as Tauracle_QuestieDB with a manifest the game will load', (t) => {
  const { out } = run(t);
  const dir = join(out, 'Tauracle_QuestieDB');
  assert.ok(existsSync(join(dir, 'Tauracle_QuestieDB.toc')));
  assert.ok(!existsSync(join(dir, 'QuestieDB_Forever.toc')));
  assert.ok(!existsSync(join(dir, 'QuestieDB_Camelot.toc')));
  const toc = readFileSync(join(dir, 'Tauracle_QuestieDB.toc'), 'utf8');
  assert.match(toc, /^## IconTexture: Interface\\AddOns\\Tauracle_QuestieDB\\icons\\/m);
  assert.match(toc, /^## X-Quest-2-S: oQOBGT\+x$/m);
  assert.ok(existsSync(join(dir, 'src', 'config.lua')));
});

test('the QuestieDB copy publishes its own global and leaves LibQuestieDB and QuestDB to the original', (t) => {
  const { out } = run(t);
  const api = readFileSync(join(out, 'Tauracle_QuestieDB', 'src', 'api.lua'), 'utf8');
  assert.match(api, /^_G\.TauracleQuestieDB = LibQuestieDB$/m);
  assert.doesNotMatch(api, /^\s*_G\.LibQuestieDB\s*=/m);
  assert.doesNotMatch(api, /^\s*_G\[entityType\.name/m);
});

test('the map-pin libraries are LibStub libraries renamed so they never share another addon\'s instance', (t) => {
  const { out } = run(t);
  const dir = join(out, 'Tauracle', 'Vendor', 'Libs', 'HereBeDragons');
  const core = readFileSync(join(dir, 'HereBeDragons-2.0.lua'), 'utf8');
  const pins = readFileSync(join(dir, 'HereBeDragons-Pins-2.0.lua'), 'utf8');
  assert.match(core, /"HereBeDragonsTauracle-2\.0"/);
  assert.match(pins, /"HereBeDragonsTauracle-Pins-2\.0"/);
  assert.match(pins, /LibStub\("HereBeDragonsTauracle-2\.0"\)/);
  assert.doesNotMatch(core + pins, /"HereBeDragons-/);
});

test('a map library that is not a LibStub library (Questie\'s QuestieLoader module) is refused', (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-libs-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(addonsDir, dir, { recursive: true });
  writeFileSync(join(dir, 'RXPGuides', 'libs', 'HereBeDragons', 'HereBeDragons-2.0.lua'), 'local HereBeDragons = QuestieLoader:CreateModule("HBD")\n');
  assert.throws(() => vendorLibs(dir, join(dir, 'out')), /HereBeDragons-2\.0\.lua is not a LibStub library/);
});

test('the map-pin libraries are copied into Tauracle/Vendor/Libs', (t) => {
  const { out } = run(t);
  for (const file of ['LibStub/LibStub.lua', 'CallbackHandler-1.0/CallbackHandler-1.0.lua', 'HereBeDragons/HereBeDragons-2.0.lua', 'HereBeDragons/HereBeDragons-Pins-2.0.lua']) {
    assert.ok(existsSync(join(out, 'Tauracle', 'Vendor', 'Libs', file)), file);
  }
});

test('AceDB, AceGUI and the mainline AceConfig are copied into Tauracle/Vendor/Libs, without the edit-box widgets', (t) => {
  const { out } = run(t);
  const libs = join(out, 'Tauracle', 'Vendor', 'Libs');
  for (const file of ['AceDB-3.0/AceDB-3.0.lua', 'AceGUI-3.0/AceGUI-3.0.lua', 'AceGUI-3.0/widgets/AceGUIContainer-BlizOptionsGroup.lua',
    'AceGUI-3.0/widgets/AceGUIWidget-CheckBox.lua', 'AceConfig-3.0/AceConfig-3.0.lua', 'AceConfig-3.0/AceConfigDialog-3.0/AceConfigDialog-3.0.lua']) {
    assert.ok(existsSync(join(libs, file)), file);
  }
  assert.match(readFileSync(join(libs, 'AceConfig-3.0', 'AceConfigDialog-3.0', 'AceConfigDialog-3.0.lua'), 'utf8'), /fixture mainline AceConfigDialog/);
  assert.ok(!existsSync(join(libs, 'AceGUI-3.0', 'widgets', 'AceGUIWidget-EditBox.lua')));
  assert.ok(!existsSync(join(libs, 'mainline')));
});

test('Ace3\'s licence travels with the Ace copies, and a missing one is refused', (t) => {
  const { out } = run(t);
  assert.deepEqual(readFileSync(join(out, 'Tauracle', 'Vendor', 'Libs', 'Ace3-LICENSE.txt')),
    readFileSync(join(addonsDir, 'GatherLite', 'scripts', 'libraries', 'Ace3-LICENSE.txt')));
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-ace-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(addonsDir, dir, { recursive: true });
  rmSync(join(dir, 'GatherLite', 'scripts', 'libraries', 'Ace3-LICENSE.txt'));
  assert.throws(() => vendorLibs(dir, join(dir, 'out')), /Ace3-LICENSE\.txt is missing/);
});

test('the area-to-map table is generated with overrides applied', async (t) => {
  const { out } = run(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'Zones', 'AreaToUiMap.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nlocal chunk = assert(load([==[${source}]==]))\nchunk("Tauracle", ns)`, ['ns']);
  assert.deepEqual(ns.AreaToUiMap, { 0: 0, 1: 1426, 12: 1453, 141: 1438 });
});

// Expected weights are worked by hand from the synthetic ScaleTemplates.lua and ClassicHawsJon.lua fixtures, in the
// order Pawn applies at login: template starter values with the class never-usable list, the provider's weights on
// top, zero weights dropped, then the Forever corrections (Mana, Health, resilience and spell power dropped; an
// ignore weight on a primary stat dropped; spell hit, crit and haste folded into hit, crit and haste, larger wins).
test('Pawn\'s Forever scales are extracted with the template merge, keyed by class and spec', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'Pawn', 'Scales.lua'), 'utf8');
  const { druid1, druid2, rogue0 } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)
druid1, druid2, rogue0 = ns.PawnScales[11][1], ns.PawnScales[11][2], ns.PawnScales[4][0]`, ['druid1', 'druid2', 'rogue0']);
  const ignore = -1000000;
  assert.deepEqual(druid2, {
    Stamina: 0.01, Armor: 0.1, HitRating: 2, CritRating: 1, HasteRating: 1, IsWand: ignore, IsPlate: ignore,
    Strength: 2, Agility: 1.5, MeleeDps: 4,
  }, 'template starter values fill the stats the provider left out; the provider wins where it names one');
  assert.deepEqual(druid1, { Armor: 0.1, HitRating: 9, CritRating: 3, HasteRating: 1, IsWand: ignore, IsPlate: ignore },
    'a zero provider weight removes the template value; spell hit replaces the dropped hit; the larger crit stays');
  assert.deepEqual(rogue0, {
    Armor: 0.1, HitRating: 1, CritRating: 1, HasteRating: 1, IsPlate: ignore, IsMail: ignore, IsShield: ignore, Agility: 1.2,
  }, 'the Forever addition to the never-usable list applies; an ignore weight on stamina is dropped');
});

test('WhatsTraining\'s Forever trainer spells are extracted as data, keyed by class file and level', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'WhatsTraining', 'Spells.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)`, ['ns']);
  assert.deepEqual(ns.TrainerSpells.DRUID['24'], [
    { id: 1822, cost: 2600, requiredIds: [768] },
    { id: 3029, cost: 4500, requiredIds: [16942], requiredTalentId: 16942 },
  ]);
  assert.deepEqual(ns.TrainerSpells.HUNTER['4'][1], { id: 9999, cost: 100, faction: 'Horde' });
  assert.equal(ns.TrainerSpells.WARLOCK, undefined, 'a file with tomes and no spellsByLevel adds no trainer class');
  assert.doesNotMatch(source, /forClass/);
});

test('WhatsTraining\'s rank groups, pet abilities, quest spells, trainer factions, tomes, weapon skills and rank-ups are vendored', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'WhatsTraining', 'Spells.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)`, ['ns']);
  const d = ns.TrainerData;
  assert.deepEqual(d.overridden, { DRUID: [[1822, 1823]] });
  assert.deepEqual(d.petAbilities, { 4187: true, 24545: true });
  assert.deepEqual(d.questSpells.DRUID['5487'][1], { races: [6], level: 10, area: 1638, quests: [6002] });
  assert.deepEqual(d.factions.roles.DRUID.Horde, [81, 609]);
  assert.deepEqual(d.tomes, { byLevel: { 8: [{ itemId: 16302, cost: 100, family: 'Imp' }] }, taught: { 16302: 3110 }, summons: { 688: true } });
  assert.deepEqual(d.weapons['227'], { classes: { DRUID: true, WARRIOR: false },
    trainers: { Alliance: [], Horde: [{ npc: 11869, name: 'Ansekhwa', area: 1638, uiMapId: 1456, x: 40.8, y: 62.6 }] } });
  assert.deepEqual(d.weapons['200'], { classes: { WARRIOR: true }, level: 20, cost: 10000, trainers: { Alliance: [], Horde: [] } });
  assert.equal(d.weapons['196'].classes.ROGUE, true, 'the Camelot override runs after the shared weapon file');
  assert.deepEqual(d.ranks['186'], [
    { spell: 2576, skill: 50, rank: 'Journeyman', source: 'trainer', cost: 500 },
    { spell: 3564, skill: 125, rank: 'Expert', source: 'trainer', cost: 5000 },
  ]);
});

test('GatherLite\'s node kinds and Forever node positions are vendored as data, with its icons', async (t) => {
  const { out } = await runAsync(t);
  const dir = join(out, 'Tauracle', 'Vendor', 'GatherLite');
  const objects = readFileSync(join(dir, 'Objects.lua'), 'utf8');
  const nodes = readFileSync(join(dir, 'Nodes.lua'), 'utf8');
  const { ns } = await readGlobals(`ns = {}\nassert(load([==[${objects}]==]))("Tauracle", ns)\nassert(load([==[${nodes}]==]))("Tauracle", ns)`, ['ns']);
  assert.deepEqual(ns.GatherObjects['2055'], { kind: 'ore', name: 'copper_vein', label: 'Copper Vein', aliases: ['Weak Copper Vein'], minSkill: 1,
    levels: [1, 25, 50, 100], icon: 'Interface\\AddOns\\Tauracle\\Vendor\\GatherLite\\icons\\Ore\\copper' });
  assert.equal(ns.GatherObjects['2843'].minSkill, undefined, 'chests need no skill');
  assert.deepEqual(ns.GatherObjects['180582'], { kind: 'fishing', name: 'oily_blackmouth_school', label: 'Oily Blackmouth School',
    icon: 'Interface\\AddOns\\Tauracle\\Vendor\\GatherLite\\icons\\Fish\\fish' }, 'fishing pools are vendored too');
  assert.deepEqual(ns.GatherNodes['1731']['1413'], [0.5, 0.25, 0.51, 0.26]);
  assert.ok(existsSync(join(dir, 'icons', 'Ore', 'copper.tga')));
});

test('RestedXP\'s level-banded Forever stat weights are extracted as data with its licence, zero weights dropped', async (t) => {
  const { out } = await runAsync(t);
  const dir = join(out, 'Tauracle', 'Vendor', 'RestedXP');
  const source = readFileSync(join(dir, 'StatWeights.lua'), 'utf8');
  const { sets } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)\nsets = ns.RXPStatWeights`, ['sets']);
  assert.deepEqual(sets, [
    { class: 'DRUID', spec: 'Feral Combat', kind: 'Speedrun', min: 10, max: 19, title: 'Druid Speedrun 10-19',
      weights: { ITEM_MOD_STRENGTH_SHORT: 2, ITEM_MOD_DAMAGE_PER_SECOND_SHORT: 14 } },
    { class: 'PRIEST', spec: 'Discipline', kind: 'Hardcore', min: 10, max: 19, title: 'Priest Hardcore 10-19',
      weights: { ITEM_MOD_INTELLECT_SHORT: 1.5 } },
    { class: 'WARRIOR', kind: 'Speedrun', min: 1, max: 9, title: 'Warrior Speedrun 1-9', weights: { ITEM_MOD_STRENGTH_SHORT: 1.25 } },
  ]);
  assert.deepEqual(readFileSync(join(dir, 'LICENSE')), readFileSync(join(addonsDir, 'RXPGuides', 'LICENSE')));
});

test('RestedXP\'s curated trainer list is vendored per class as a set of spell ids, race keys left out', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'RestedXP', 'Spells.lua'), 'utf8');
  const { list } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)\nlist = ns.RXPTrainerSpells`, ['list']);
  assert.deepEqual(list, { DRUID: { 1126: true, 774: true, 8921: true } });
});

// Expected values are read off the synthetic db.lua and dangerousMobs.lua fixtures by hand: map percentages over 100,
// Elwynn Forest 1429 and Dun Morogh 1426 from the fixture zone table, Hellfire Peninsula absent from it.
test('RestedXP\'s low-health tables are vendored with the Night Elf key as the game\'s race token, empty lists dropped', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'RestedXP', 'Survival.lua'), 'utf8');
  const { em } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)\nem = ns.RXPEmergency`, ['em']);
  assert.deepEqual(em, {
    items: { 118: 'minor healing potion', 1251: 'linen bandage', 6898: 'orb of soran\'ruk' },
    spells: { Tauren: { 20549: 'Warstomp' }, NightElf: { 20580: 'shadowmeld' }, DRUID: { 22812: 'barkskin' } },
  });
});

test('RestedXP\'s dangerous mobs are vendored per faction and map, one row per place, a patrol at its first point', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'RestedXP', 'Survival.lua'), 'utf8');
  const { d } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)\nd = ns.RXPDangers`, ['d']);
  assert.deepEqual(d, {
    Alliance: { 1429: [
      { name: 'Fixture Murloc', min: 6, max: 6, class: 'Normal', move: 'Fast Patrol', x: 0.5545, y: 0.6811, patrol: true },
      { name: 'Fixture Ogre', min: 11, max: 12, class: 'Elite', move: 'Idle', notes: 'Charge / Stun', x: 0.254, y: 0.938 },
      { name: 'Fixture Ogre', min: 11, max: 12, class: 'Elite', move: 'Idle', notes: 'Charge / Stun', x: 0.286, y: 0.916 },
    ] },
    Horde: { 1426: [{ name: 'Fixture Yeti', min: 9, max: 10, class: 'Rare', x: 0.4, y: 0.5 }] },
  }, 'the repeated spot is kept once, the Outland zone and the target-only location give no row');
});

test('the report names each source and its version', async (t) => {
  const { report } = await runAsync(t);
  assert.deepEqual(report.map((r) => `${r.source}:${r.version}`), ['QuestieDB:contract-4', 'RXPGuides-Libs:copied', 'QuestieDB-Zones:3-areas',
    'Pawn-Scales:3-scales', 'RXPGuides-StatWeights:3-sets', 'RXPGuides-Survival:4-places-1-unresolved', 'RXPGuides-Travel:1-flights-3-healers',
    'WhatsTraining-Spells:2-classes', 'GatherLite-Nodes:4-objects', 'Questie-Policy:4-hidden-2-tags']);
});

test('RestedXP\'s flight times are vendored by flight master name, each zone\'s flight master named, spirit healers in HereBeDragons\' x and y', async (t) => {
  const { out } = await runAsync(t);
  const source = readFileSync(join(out, 'Tauracle', 'Vendor', 'RestedXP', 'Travel.lua'), 'utf8');
  const { tr } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)\ntr = ns.RXPTravel`, ['tr']);
  const flights = tr.flights.Horde;
  assert.deepEqual(flights['Camp Alpha, Zone One'], { 'Bravo\'s Rest, Zone Two': 95 }, 'a destination with no node row is dropped');
  assert.deepEqual(Object.keys(flights).sort(), ['Bravo\'s Rest, Zone Two', 'Camp Alpha, Zone One'], 'an untimed flight master keeps its name');
  assert.deepEqual(tr.zones, { Horde: { 1001: 'Camp Alpha, Zone One' } }, 'a zone whose node has no row is dropped');
  assert.deepEqual(tr.healers[1], [{ x: -40, y: 300, name: 'Field Two' }, { x: 11, y: 10, name: 'Field Three' }]);
  assert.deepEqual(tr.healers[0], [{ x: 20.25, y: -100.5, name: 'Field One' }]);
});

test('Questie\'s blacklist, tag corrections and auto-quest deny lists are vendored as the Forever client sees them', async (t) => {
  const { out } = await runAsync(t);
  const dir = join(out, 'Tauracle', 'Vendor', 'Questie');
  const source = readFileSync(join(dir, 'Policy.lua'), 'utf8');
  const { policy } = await readGlobals(`ns = {}\nassert(load([==[${source}]==]))("Tauracle", ns)\npolicy = ns.QuestiePolicy`, ['policy']);
  assert.deepEqual(policy.blacklist, { 7462: true, 1374: true, 78124: 'map', 78132: true },
    'a false entry and an expression false on Forever (Era content, not Cataclysm) are dropped; HIDE_ON_MAP hides the pin only');
  assert.deepEqual(policy.tags, { 17: 81, 19: 1 }, 'a correction for TBC and later is not Forever\'s');
  assert.deepEqual(policy.autoDeny, { npcs: { 15176: true }, accept: { 155: true }, turnIn: { 7810: true, 7811: true } });
  assert.deepEqual(policy.supplies, { food: [4540, 4541, 117], drink: [159, 1179] }, 'the townsfolk menu\'s food and drink lists');
  assert.deepEqual(readFileSync(join(dir, 'LICENSE.md')), readFileSync(join(addonsDir, 'Questie', 'LICENSE.md')));
});

test('WhatsTraining\'s and GatherLite\'s MIT licence files travel with their vendored copies', async (t) => {
  const { out } = await runAsync(t);
  for (const source of ['WhatsTraining', 'GatherLite']) {
    assert.deepEqual(readFileSync(join(out, 'Tauracle', 'Vendor', source, 'LICENSE')), readFileSync(join(addonsDir, source, 'LICENSE')), source);
  }
});

test('a source without its LICENSE file is refused', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'tauracle-licence-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  cpSync(addonsDir, dir, { recursive: true });
  rmSync(join(dir, 'GatherLite', 'LICENSE'));
  await assert.rejects(vendorAll(dir, join(dir, 'out')), /GatherLite has no LICENSE file/);
});

test('nothing from GatherLite\'s GPL route library is copied', async (t) => {
  const { out } = await runAsync(t);
  const files = readdirSync(join(out, 'Tauracle'), { recursive: true }).map((f) => String(f).replaceAll('\\', '/'));
  assert.ok(files.length > 0);
  assert.deepEqual(files.filter((f) => /routes|navigation/i.test(f)), []);
  for (const f of files.filter((x) => x.endsWith('.lua'))) assert.doesNotMatch(readFileSync(join(out, 'Tauracle', f), 'utf8'), /NavigationFixture/, f);
});
