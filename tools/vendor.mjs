// Copies source addons' code and data from the game's AddOns folder into this repository's addon/ tree.
// Copies are git-ignored and rebuilt by re-running this tool. Usage: node tools/vendor.mjs
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, loadConfig, repoRoot } from './config.mjs';
import { readGlobals } from './lua.mjs';
import { zoneIds } from './route.mjs';

// Paths under RXPGuides' libs/, in the load order of its embeds_Mainline.xml (the file this client loads);
// a `mainline/` copy lands without that prefix. Only the AceGUI widgets the options dialog builds are copied:
// the edit boxes call ClearCursor, which only ClientApi may call.
const LIBS = [
  'LibStub/LibStub.lua',
  'CallbackHandler-1.0/CallbackHandler-1.0.lua',
  'AceDB-3.0/AceDB-3.0.lua',
  'AceGUI-3.0/AceGUI-3.0.lua',
  ...['BlizOptionsGroup', 'InlineGroup', 'ScrollFrame', 'SimpleGroup', 'TreeGroup'].map((w) => `AceGUI-3.0/widgets/AceGUIContainer-${w}.lua`),
  ...['Button', 'CheckBox', 'Heading', 'Label'].map((w) => `AceGUI-3.0/widgets/AceGUIWidget-${w}.lua`),
  'mainline/AceConfig-3.0/AceConfigRegistry-3.0/AceConfigRegistry-3.0.lua',
  'mainline/AceConfig-3.0/AceConfigCmd-3.0/AceConfigCmd-3.0.lua',
  'mainline/AceConfig-3.0/AceConfigDialog-3.0/AceConfigDialog-3.0.lua',
  'mainline/AceConfig-3.0/AceConfig-3.0.lua',
  'HereBeDragons/HereBeDragons-2.0.lua',
  'HereBeDragons/HereBeDragons-Pins-2.0.lua',
];
// RXPGuides ships its Ace3 copies without Ace3's BSD notice; GatherLite (a source already) ships it.
const ACE_LICENCE = join('GatherLite', 'scripts', 'libraries', 'Ace3-LICENSE.txt');

// QuestieDB reads its data from its own TOC metadata by addon name, so it stays its own addon folder,
// renamed to Tauracle_QuestieDB with a manifest whose name matches the folder.
function vendorQuestieDB(addonsDir, outRoot) {
  const dest = join(outRoot, 'Tauracle_QuestieDB');
  rmSync(dest, { recursive: true, force: true });
  cpSync(join(addonsDir, 'QuestieDB'), dest, { recursive: true });
  rmSync(join(dest, 'QuestieDB_Camelot.toc'), { force: true });
  const toc = join(dest, 'Tauracle_QuestieDB.toc');
  renameSync(join(dest, 'QuestieDB_Forever.toc'), toc);
  const text = readFileSync(toc, 'utf8').replaceAll('Interface\\AddOns\\QuestieDB\\', 'Interface\\AddOns\\Tauracle_QuestieDB\\');
  writeFileSync(toc, text);
  // The original QuestieDB and Questie keep the LibQuestieDB and QuestDB/NpcDB/... globals; the copy
  // publishes only TauracleQuestieDB, so loading after Questie never swaps Questie's data out.
  const apiFile = join(dest, 'src', 'api.lua');
  const api = readFileSync(apiFile, 'utf8')
    .replace(/^(\s*)_G\[entityType\.name \.\. "DB"\] = entity$/m, '$1-- Tauracle copy: entity globals stay with the original QuestieDB')
    .replace(/^_G\.LibQuestieDB = LibQuestieDB$/m, '_G.TauracleQuestieDB = LibQuestieDB');
  if (!/^_G\.TauracleQuestieDB = LibQuestieDB$/m.test(api)) throw new Error('QuestieDB src/api.lua no longer sets _G.LibQuestieDB; update tools/vendor.mjs');
  writeFileSync(apiFile, api);
  const contract = /^## X-Contract-Version: (\d+)/m.exec(text);
  return { source: 'QuestieDB', version: contract ? `contract-${contract[1]}` : 'unknown' };
}

// Upstream LibStub libraries from RXPGuides (Questie's HereBeDragons is a QuestieLoader module that needs
// Questie loaded). HereBeDragons is renamed so it never shares an instance with another addon's copy.
export function vendorLibs(addonsDir, outRoot) {
  for (const file of LIBS) {
    const text = readFileSync(join(addonsDir, 'RXPGuides', 'libs', file), 'utf8');
    if (file.startsWith('HereBeDragons/') && !/LibStub:NewLibrary\(/.test(text)) throw new Error(`${file} is not a LibStub library; update tools/vendor.mjs`);
    const dest = join(outRoot, 'Tauracle', 'Vendor', 'Libs', file.replace(/^mainline\//, ''));
    mkdirSync(join(dest, '..'), { recursive: true });
    writeFileSync(dest, text.replace(/"HereBeDragons-(2\.0|Pins-2\.0)"/g, '"HereBeDragonsTauracle-$1"'));
  }
  const aceLicence = join(addonsDir, ACE_LICENCE);
  if (!existsSync(aceLicence)) throw new Error(`${ACE_LICENCE} is missing; Ace3's notice must travel with its copy`);
  cpSync(aceLicence, join(outRoot, 'Tauracle', 'Vendor', 'Libs', 'Ace3-LICENSE.txt'));
  // The route arrow's art (Display/Arrow.lua).
  const arrow = join(addonsDir, 'RXPGuides', 'Textures', 'rxp_navigation_arrow-1.blp');
  if (existsSync(arrow)) {
    mkdirSync(join(outRoot, 'Tauracle', 'Vendor', 'Textures'), { recursive: true });
    cpSync(arrow, join(outRoot, 'Tauracle', 'Vendor', 'Textures', 'arrow.blp'));
  }
  return { source: 'RXPGuides-Libs', version: 'copied' };
}

// Questie's zone tables are Lua source held in strings ([[return { ... }]]); the override table wins.
function vendorZones(addonsDir, outRoot) {
  const src = readFileSync(join(addonsDir, 'QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'), 'utf8');
  const table = (name) => {
    const m = new RegExp(`ZoneDB\\.private\\.${name}\\s*=\\s*\\[\\[(return \\{[\\s\\S]*?\\})\\]\\]`).exec(src);
    if (!m) throw new Error(`areaIdToUiMapId.lua has no ${name} table`);
    return m[1];
  };
  const main = table('areaIdToUiMapId');
  const lua = [
    '-- Generated by tools/vendor.mjs from QuestieDB support/Forever/Zones/areaIdToUiMapId.lua. Do not edit.',
    'local _, ns = ...',
    `local map = (function() ${main} end)()`,
    `local override = (function() ${table('areaIdToUiMapIdOverride')} end)()`,
    'for areaId, uiMapId in pairs(override) do map[areaId] = uiMapId end',
    'ns.AreaToUiMap = map',
    '',
  ].join('\n');
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'Zones', 'AreaToUiMap.lua');
  mkdirSync(join(dest, '..'), { recursive: true });
  writeFileSync(dest, lua);
  const areas = [...main.matchAll(/^\s*\[\d+\]\s*=/gm)].length;
  return { source: 'QuestieDB-Zones', version: `${areas}-areas` };
}

// Pawn's scale files are code that registers scales with Pawn. Run its templates and the HawsJon provider in wasmoon
// with Pawn's entry points stubbed as the Forever client, and keep only the numbers: each scale's template starter
// values (Pawn's own builder), the provider's weights and the class never-usable list. pawnWeights then merges them
// the way installed Pawn does at login, into ns.PawnScales[classId][specId or 0] = weights.
const PAWN_IGNORE = -1000000;
const PAWN_STUBS = String.raw`
VgerCore = { IsClassic = false, IsBurningCrusade = false, IsForever = true, Fail = function(m) error(m) end }
PawnLocal = { UI = {} }
PawnIgnoreStatValue = ${PAWN_IGNORE}
SECONDARYHANDSLOT = "Off Hand"
tinsert = table.insert
function PawnGetClassInfo() return "Class" end
function UnitClass() return "Druid", "DRUID" end
function PawnSetAllScaleProviderScalesVisible() end
function PawnGetVisibleScaleCount() return 1 end
function PawnEnableAllScalesForClass() end
__scales = {}
function PawnAddPluginScaleFromTemplate(_, classId, specId, weights)
  local base = PawnGetStatValuesForTemplate(PawnFindScaleTemplate(classId, specId))
  local scale = { class = classId, spec = specId or 0, weights = weights, base = base, neverUsable = PawnNeverUsableStats[classId] or {} }
  __scales[#__scales + 1] = scale
  return scale
end
function PawnAddPluginScaleProvider(_, _, addScales) addScales() end
`;

// Stats Pawn drops from every scale on Forever: gone from the game, or never on a Forever item.
const PAWN_DROPPED = ['Mana', 'Health', 'BaseArmor', 'BonusArmor', 'Multistrike', 'ResilienceRating', 'SpellPower',
  'Corruption', 'DominationSocket', 'PrismaticSocket', 'RedSocket', 'YellowSocket', 'BlueSocket', 'MetaSocket',
  'CogwheelSocket', 'ShaTouchedSocket', 'ColorlessSocket'];
// Primary stats are on all armor, so Pawn never lets a scale mark them unusable.
const PAWN_UNIGNORABLE = ['Strength', 'Agility', 'Stamina', 'Intellect'];
// Forever merged melee and spell ratings: the spell rating folds into the melee one and the larger weight stays.
const PAWN_FOLDS = [['HitRating', 'SpellHitRating'], ['CritRating', 'SpellCritRating'], ['HasteRating', 'SpellHasteRating']];

/** One scale's weights as Pawn applies them on Forever, from the starter values, the provider and the never-usable list. */
export function pawnWeights({ base, weights, neverUsable }) {
  const out = { ...base };
  for (const stat of neverUsable) out[stat] = PAWN_IGNORE;
  Object.assign(out, weights);
  for (const [stat, value] of Object.entries(out)) if (value === 0) delete out[stat];
  for (const stat of PAWN_DROPPED) delete out[stat];
  for (const stat of PAWN_UNIGNORABLE) if (out[stat] === PAWN_IGNORE) delete out[stat];
  for (const [kept, folded] of PAWN_FOLDS) {
    if (out[folded] === undefined) continue;
    if (!(out[kept] > out[folded])) out[kept] = out[folded];
    delete out[folded];
  }
  return out;
}

const luaValue = (v) =>
  Array.isArray(v)
    ? `{ ${v.map(luaValue).join(', ')} }`
    : typeof v === 'object'
      ? `{ ${Object.entries(v).map(([k, x]) => `${/^\d+$/.test(k) ? `[${k}]` : /^[A-Za-z_]\w*$/.test(k) ? k : `[${JSON.stringify(k)}]`} = ${luaValue(x)}`).join(', ')} }`
      : typeof v === 'string' ? JSON.stringify(v) : String(v);

async function vendorPawn(addonsDir, outRoot) {
  const read = (file) => readFileSync(join(addonsDir, 'Pawn', file), 'utf8').replace(/^﻿/, '');
  const { __scales } = await readGlobals(`${PAWN_STUBS}\n${read('ScaleTemplates.lua')}\n${read('ClassicHawsJon.lua')}`, ['__scales']);
  const byClass = {};
  for (const s of __scales) (byClass[s.class] ??= {})[s.spec] = pawnWeights(s);
  const lines = [
    '-- Generated by tools/vendor.mjs from Pawn ScaleTemplates.lua and ClassicHawsJon.lua (Forever scales, curated by HawsJon). Do not edit.',
    'local _, ns = ...',
    'ns.PawnScales = {',
    ...Object.entries(byClass).map(([c, specs]) => `  [${c}] = ${luaValue(specs)},`),
    '}',
    '',
  ];
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'Pawn', 'Scales.lua');
  mkdirSync(join(dest, '..'), { recursive: true });
  writeFileSync(dest, lines.join('\n'));
  return { source: 'Pawn-Scales', version: `${__scales.length}-scales` };
}

// RestedXP's Forever stat weights (DB/forever/StatWeights.lua, data in a code file): run in wasmoon as the Forever
// client and keep each level band's numbers, zero weights dropped and names trimmed, as ns.RXPStatWeights = [ set ].
// CC BY-NC-SA: the copy stays git-ignored under Vendor/ and its LICENSE travels with it.
async function vendorRXPWeights(addonsDir, outRoot) {
  const src = join(addonsDir, 'RXPGuides');
  const body = readFileSync(join(src, 'DB', 'forever', 'StatWeights.lua'), 'utf8').replace(/^﻿/, '')
    .replace(/^local _, addon = \.\.\.$/m, 'local _, addon = nil, __rxp');
  if (!/__rxp/.test(body)) throw new Error('RXPGuides StatWeights.lua no longer starts with `local _, addon = ...`; update tools/vendor.mjs');
  const { __weights } = await readGlobals(`__rxp = { game = "FOREVER" }\n${body}\n__weights = __rxp.statWeights`, ['__weights']);
  const sets = Object.keys(__weights).sort().map((key) => {
    const raw = __weights[key];
    const weights = Object.fromEntries(Object.entries(raw).filter(([k, v]) => /^(ITEM_MOD_|STAT_|RESISTANCE)/.test(k) && typeof v === 'number' && v !== 0));
    const set = { class: raw.Class.trim().toUpperCase(), kind: raw.Kind.trim(), min: raw.MIN_LEVEL, max: raw.MAX_LEVEL, title: raw.Title.trim(), weights };
    if (raw.Spec) set.spec = raw.Spec.trim();
    return set;
  });
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'RestedXP');
  mkdirSync(dest, { recursive: true });
  writeFileSync(join(dest, 'StatWeights.lua'), [
    '-- Generated by tools/vendor.mjs from RXPGuides DB/forever/StatWeights.lua (CC BY-NC-SA 4.0, LICENSE beside it). Do not edit.',
    'local _, ns = ...',
    `ns.RXPStatWeights = ${luaValue(sets)}`,
    '',
  ].join('\n'));
  copyLicence(src, dest, 'RXPGuides');
  await vendorRXPTrainerList(src, dest);
  return { source: 'RXPGuides-StatWeights', version: `${sets.length}-sets` };
}

// RestedXP's curated "spells worth training" per class (DB/forever/spells.lua defaultSpellList, by level), kept
// as ns.RXPTrainerSpells[classFile] = { [spellId] = true }; the race keys (cooking, riding) are left out.
async function vendorRXPTrainerList(src, dest) {
  const file = join(src, 'DB', 'forever', 'spells.lua');
  if (!existsSync(file)) return;
  const body = readFileSync(file, 'utf8').replace(/^﻿/, '').replace(/^local _, addon = \.\.\.$/m, 'local _, addon = nil, __rxp');
  const stub = '__rxp = { game = "FOREVER", player = { season = 0 } }\nC_Spell = { RequestLoadSpellData = function() end }';
  const { __list } = await readGlobals(`${stub}\n${body}\n__list = __rxp.defaultSpellList`, ['__list']);
  const byClass = {};
  for (const [key, levels] of Object.entries(__list ?? {})) {
    if (key !== key.toUpperCase()) continue;
    const ids = {};
    for (const list of Object.values(levels)) for (const id of list) ids[id] = true;
    byClass[key] = ids;
  }
  writeFileSync(join(dest, 'Spells.lua'), [
    '-- Generated by tools/vendor.mjs from RXPGuides DB/forever/spells.lua (CC BY-NC-SA 4.0, LICENSE beside it). Do not edit.',
    'local _, ns = ...',
    `ns.RXPTrainerSpells = ${luaValue(byClass)}`,
    '',
  ].join('\n'));
}

/** The text of the table literal assigned to `name` in Lua source (`name = { ... }`), braces balanced, or null. */
export function tableLiteral(src, name) {
  const start = new RegExp(`${name.replace(/\./g, '\\.')}\\s*=\\s*\\{`).exec(src);
  if (!start) return null;
  let depth = 0, quote = null;
  for (let i = start.index + start[0].length - 1; i < src.length; i++) {
    const c = src[i];
    if (quote) {
      if (c === '\\') i++;
      else if (c === quote) quote = null;
    } else if (c === '"' || c === "'") quote = c;
    else if (c === '{') depth++;
    else if (c === '}' && --depth === 0) return src.slice(start.index + start[0].length - 1, i + 1);
  }
  return null;
}

// RestedXP keys a race's emergency spells by its English name; the game's race token has no space (UnitRace's second
// return, RXPGuides.lua:243), so 'Night Elf' never matched.
const RACE_TOKENS = { 'Night Elf': 'NightElf' };

/** One place per row from a dangerous-mob Location: each `.pin` point, and a `.line` patrol at its first point. */
export function dangerPlaces(location, zones) {
  const places = [], seen = new Set();
  let unresolved = 0;
  for (const part of location.split(/[;\r\n]+/)) {
    const m = /^\s*\.(pin|line)\s+([^,]+),(.*)$/.exec(part);
    if (!m) continue;
    const uiMapId = zones.get(m[2].trim());
    const [x, y] = m[3].split(',').map((s) => Number.parseFloat(s));
    if (uiMapId === undefined) { unresolved++; continue; }
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue;
    const key = `${uiMapId}:${x}:${y}`;
    if (seen.has(key)) continue;
    seen.add(key);
    places.push({ uiMapId, x: Math.round(x * 100) / 10000, y: Math.round(y * 100) / 10000, ...(m[1] === 'line' ? { patrol: true } : {}) });
  }
  return { places, unresolved };
}

// RestedXP's low-health tables (DB/forever/db.lua emergencyItems, emergencySpells: only the two literals are run) and its
// dangerous mobs (DB/forever/dangerousMobs.lua, both factions), as ns.RXPEmergency = { items = { [itemId] = name },
// spells = { [race token or class] = { [spellId] = name } } } and ns.RXPDangers[faction][uiMapId] = { { name, min, max,
// class, move?, notes?, x, y, patrol? } }. Zone names resolve through QuestieDB's zone table; Outland zones do not.
async function vendorRXPSurvival(addonsDir, outRoot) {
  const src = join(addonsDir, 'RXPGuides', 'DB', 'forever');
  if (!existsSync(join(src, 'db.lua')) || !existsSync(join(src, 'dangerousMobs.lua'))) return { source: 'RXPGuides-Survival', version: 'missing' };
  const db = readFileSync(join(src, 'db.lua'), 'utf8');
  const literals = ['addon.emergencyItems', 'addon.emergencySpells'].map((name) => {
    const text = tableLiteral(db, name);
    if (!text) throw new Error(`RXPGuides db.lua has no ${name} table; update tools/vendor.mjs`);
    return text;
  });
  const { __items, __spells } = await readGlobals(`__items = ${literals[0]}\n__spells = ${literals[1]}`, ['__items', '__spells']);
  const spells = {};
  for (const [key, list] of Object.entries(__spells)) {
    if (list && Object.keys(list).length) spells[RACE_TOKENS[key] ?? key] = list;
  }
  const body = readFileSync(join(src, 'dangerousMobs.lua'), 'utf8').replace(/^﻿/, '');
  const last = /^addon\.dangerousMobs = dangerousMobs\[_G\.UnitFactionGroup\("player"\)\]\s*$/m;
  if (!last.test(body)) throw new Error('RXPGuides dangerousMobs.lua no longer ends by picking the faction; update tools/vendor.mjs');
  const chunk = body.replace(/^local _, addon = \.\.\.$/m, 'local _, addon = nil, __rxp').replace(last, '__mobs = dangerousMobs');
  const { __mobs } = await readGlobals(`__rxp = { game = "FOREVER" }\n${chunk}`, ['__mobs']);
  const zones = zoneIds(readFileSync(join(addonsDir, 'QuestieDB', 'support', 'Forever', 'Zones', 'areaIdToUiMapId.lua'), 'utf8'));
  const dangers = {};
  let count = 0, unresolved = 0;
  for (const [faction, byZone] of Object.entries(__mobs ?? {})) {
    const mobs = Object.values(byZone).flatMap((zone) => Object.entries(zone)).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
    for (const [name, list] of mobs) {
      for (const mob of list) {
        const found = dangerPlaces(mob.Location ?? '', zones);
        unresolved += found.unresolved;
        for (const p of found.places) {
          const row = { name, min: mob.MinLevel, max: mob.MaxLevel, class: mob.Classification };
          if (mob.Movement) row.move = mob.Movement;
          if (mob.Notes) row.notes = mob.Notes;
          Object.assign(row, { x: p.x, y: p.y }, p.patrol ? { patrol: true } : {});
          (((dangers[faction] ??= {})[p.uiMapId]) ??= []).push(row);
          count++;
        }
      }
    }
  }
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'RestedXP');
  mkdirSync(dest, { recursive: true });
  writeFileSync(join(dest, 'Survival.lua'), [
    '-- Generated by tools/vendor.mjs from RXPGuides DB/forever/db.lua and dangerousMobs.lua (CC BY-NC-SA 4.0, LICENSE beside it). Do not edit.',
    'local _, ns = ...',
    `ns.RXPEmergency = ${luaValue({ items: __items, spells })}`,
    `ns.RXPDangers = ${luaValue(dangers)}`,
    '',
  ].join('\n'));
  copyLicence(join(addonsDir, 'RXPGuides'), dest, 'RXPGuides');
  return { source: 'RXPGuides-Survival', version: `${count}-places-${unresolved}-unresolved` };
}

// The data-file header RestedXP's DB files open with, spelled differently per file (`local _,addon = ...`,
// `local addonName, addon = ...`).
const RXP_HEADER = /^local\s+\w+\s*,\s*addon\s*=\s*\.\.\.\s*$/m;

/** Each name-keyed table of a numeric-or-string-keyed Lua table read through wasmoon (an array or an object). */
const entries = (t) => (Array.isArray(t) ? t.map((v, i) => [String(i + 1), v]) : Object.entries(t ?? {}));

/**
 * RestedXP's Forever travel data as ns.RXPTravel: `flights[faction][from][to]` = seconds between two flight masters by
 * their taxi names (DB/forever/flightData.lua FPDB, keyed there by node id; every named node has a row, timed or not),
 * `zones[faction][uiMapId]` = the name of the
 * zone's flight master (db.lua FPbyZone), and `healers[instance]` = { { x, y, name } } spirit healers in world yards as
 * HereBeDragons reads them (SpiritHealerDB.lua keeps x and y the other way round; RXPGuides map.lua:1079-1082 swaps
 * them). Run in wasmoon as the Forever client; CC BY-NC-SA, git-ignored, its LICENSE beside it.
 */
export async function rxpTravel(dir) {
  const chunk = (file) => {
    const body = readFileSync(join(dir, file), 'utf8').replace(/^﻿/, '');
    if (!RXP_HEADER.test(body)) throw new Error(`RXPGuides ${file} no longer starts with \`local _, addon = ...\`; update tools/vendor.mjs`);
    return `do\n${body.replace(RXP_HEADER, 'local _, addon = nil, __rxp')}\nend`;
  };
  const zonesLiteral = existsSync(join(dir, 'db.lua')) ? tableLiteral(readFileSync(join(dir, 'db.lua'), 'utf8'), 'addon.FPbyZone') : null;
  const { __fp, __healers, __zones } = await readGlobals([
    '__rxp = { game = "FOREVER" }', chunk('flightData.lua'), chunk('SpiritHealerDB.lua'),
    '__fp = __rxp.FPDB', '__healers = __rxp.SpiritHealerWorld', `__zones = ${zonesLiteral ?? '{}'}`,
  ].join('\n'), ['__fp', '__healers', '__zones']);
  const flights = {}, zones = {}, healers = {};
  let timed = 0;
  for (const [faction, nodes] of entries(__fp)) {
    const names = Object.fromEntries(entries(nodes).filter(([, n]) => n?.name).map(([id, n]) => [id, n.name]));
    // Every named flight master is listed, timed or not, so the addon knows each name a `.fp` step may mean.
    const times = (flights[faction] = Object.fromEntries(Object.values(names).map((name) => [name, {}])));
    for (const [id, node] of entries(nodes)) {
      for (const [to, seconds] of entries(node)) {
        if (to === 'name' || typeof seconds !== 'number' || !names[to] || !names[id]) continue;
        times[names[id]][names[to]] = seconds;
        timed++;
      }
    }
    for (const [uiMapId, id] of entries(__zones?.[faction])) if (names[id]) (zones[faction] ??= {})[uiMapId] = names[id];
  }
  for (const [instance, list] of Object.entries(__healers ?? {})) {
    healers[instance] = entries(list).map(([, h]) => ({ x: h.wy, y: h.wx, name: h.name }));
  }
  return { flights, zones, healers, timed };
}

async function vendorRXPTravel(addonsDir, outRoot) {
  const src = join(addonsDir, 'RXPGuides', 'DB', 'forever');
  if (!['flightData.lua', 'SpiritHealerDB.lua'].every((f) => existsSync(join(src, f)))) return { source: 'RXPGuides-Travel', version: 'missing' };
  const { flights, zones, healers, timed } = await rxpTravel(src);
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'RestedXP');
  mkdirSync(dest, { recursive: true });
  writeFileSync(join(dest, 'Travel.lua'), [
    '-- Generated by tools/vendor.mjs from RXPGuides DB/forever/flightData.lua, db.lua and SpiritHealerDB.lua (CC BY-NC-SA 4.0, LICENSE beside it). Do not edit.',
    'local _, ns = ...',
    `ns.RXPTravel = ${luaValue({ flights, zones, healers })}`,
    '',
  ].join('\n'));
  copyLicence(join(addonsDir, 'RXPGuides'), dest, 'RXPGuides');
  const count = Object.values(healers).reduce((n, list) => n + list.length, 0);
  return { source: 'RXPGuides-Travel', version: `${timed}-flights-${count}-healers` };
}

// MIT asks that its notice travel with every copy: the source's LICENSE goes beside the vendored files.
function copyLicence(src, dest, source) {
  const file = join(src, 'LICENSE');
  if (!existsSync(file)) throw new Error(`${source} has no LICENSE file; update tools/vendor.mjs`);
  mkdirSync(dest, { recursive: true });
  cpSync(file, join(dest, 'LICENSE'));
}

// WhatsTraining's Forever class files register data per class with wt.forClass(token) and set a few wt.* tables.
// Run them in wasmoon with those entry points stubbed and keep only the data:
// ns.TrainerSpells[classFile][level] = spells, and ns.TrainerData = { overridden, petAbilities, questSpells,
// factions, tomes, weapons, ranks }. Weapon skills also need the shared Classes/WeaponSkills.lua run first.
const WT_STUB = [
  '__wt = { ClassData = {}, gameVersion = "forever", locale = "enUS", L = { OR = " or " } }',
  'tinsert = table.insert',
  'function __wt.forClass(token) __wt.ClassData[token] = __wt.ClassData[token] or {} return __wt.ClassData[token] end',
].join('\n');
const wtBody = (path) => readFileSync(path, 'utf8').replace(/^﻿/, '').replace(/^local _, wt = \.\.\.$/m, 'local _, wt = nil, __wt');
// Profession rank-ups (Apprentice to Journeyman and up) for the gathering skills and First Aid, by skill line id.
const RANK_FILES = { 186: 'Mining.lua', 182: 'Herbalism.lua', 393: 'Skinning.lua', 129: 'FirstAid.lua' };

async function whatsTrainingRanks(root) {
  const ranks = {};
  for (const [line, file] of Object.entries(RANK_FILES)) {
    const path = join(root, 'Crafting', 'Recipes', 'Camelot', file);
    if (!existsSync(path)) continue;
    const src = readFileSync(path, 'utf8').replace(/^﻿/, '');
    const { __recipes } = await readGlobals(`local ns = { L = setmetatable({}, { __index = function(_, k) return k end }) }\n${src.replace(/^local _, ns = \.\.\.$/m, '')}\n__recipes = ns.Recipes`, ['__recipes']);
    ranks[line] = (__recipes[line] ?? []).filter((r) => r.rank).map((r) => ({
      spell: r.spell, skill: r.skill, rank: r.rank, source: r.source?.[0] ?? 'trainer',
      ...(r.cost === undefined ? {} : { cost: r.cost }), ...(r.level ? { level: r.level } : {}),
      ...(r.teach === undefined ? {} : { item: r.teach }),
      ...(r.quests ? { quests: r.quests.map((q) => (q.faction ? { id: q.id, faction: q.faction } : { id: q.id })) } : {}),
    }));
  }
  return ranks;
}

// data/spell-supersede.json (tools/spell-supersede.mjs, from the client's DB2 tables): each row { spellId, supersededBy }
// becomes a rank group [spellId, supersededBy] of every class that trains or is taught either spell, so a spell the
// player has a better one for counts as known, as a lower rank does.
function foldSupersede(path, byClass, data) {
  if (!existsSync(path)) return;
  const { rows = [] } = JSON.parse(readFileSync(path, 'utf8'));
  const tokens = new Set([...Object.keys(byClass), ...Object.keys(data.questSpells)]);
  for (const token of tokens) {
    const ids = new Set(Object.keys(data.questSpells[token] ?? {}).map(Number));
    for (const spells of Object.values(byClass[token] ?? {})) for (const s of spells) ids.add(s.id);
    for (const r of rows) {
      if (!ids.has(r.spellId) && !ids.has(r.supersededBy)) continue;
      (data.overridden[token] ??= []).push([r.spellId, r.supersededBy]);
    }
  }
}

async function vendorWhatsTraining(addonsDir, outRoot, supersedePath) {
  const root = join(addonsDir, 'WhatsTraining');
  const dir = join(root, 'Classes', 'Camelot');
  const byClass = {};
  const data = { overridden: {}, petAbilities: {}, questSpells: {}, factions: {}, tomes: {}, weapons: {}, ranks: {} };
  for (const file of readdirSync(dir).filter((f) => f.endsWith('.lua') && f !== 'WeaponSkills.lua').sort()) {
    const out = '__out = { classes = __wt.ClassData, quests = __wt.QuestSpells, factions = __wt.TrainerFactions, summons = __wt.WarlockPetSummonIds }';
    const { __out } = await readGlobals(`${WT_STUB}\n${wtBody(join(dir, file))}\n${out}`, ['__out']);
    for (const [token, d] of Object.entries(__out.classes ?? {})) {
      if (d.spellsByLevel) byClass[token] = d.spellsByLevel;
      if (d.overriddenGroups) data.overridden[token] = d.overriddenGroups;
      if (d.petAbilityIds) Object.assign(data.petAbilities, d.petAbilityIds);
      if (d.tomesByLevel) data.tomes = { byLevel: d.tomesByLevel, taught: d.tomeTaughtSpells ?? {}, summons: __out.summons ?? {} };
    }
    if (__out.quests) data.questSpells = __out.quests;
    if (__out.factions) data.factions = __out.factions;
  }
  const shared = join(root, 'Classes', 'WeaponSkills.lua');
  if (existsSync(shared)) {
    const camelot = join(dir, 'WeaponSkills.lua');
    const chunk = [WT_STUB, wtBody(shared), existsSync(camelot) ? wtBody(camelot) : '', '__skills = __wt.WeaponSkills', '__zones = __wt.zoneUiMapIds'].join('\n');
    const { __skills, __zones } = await readGlobals(chunk, ['__skills', '__zones']);
    for (const [id, s] of Object.entries(__skills)) {
      const trainers = {};
      for (const [side, list] of Object.entries(s.trainers ?? {})) {
        trainers[side] = list.filter((t) => !t.groupedOnly).map((t) => ({ npc: t.npc, name: t.name, area: t.zone, uiMapId: __zones[t.zone], x: t.x, y: t.y }));
      }
      data.weapons[id] = { classes: s.classes, ...(s.level ? { level: s.level } : {}), ...(s.cost ? { cost: s.cost } : {}), trainers };
    }
  }
  data.ranks = await whatsTrainingRanks(root);
  foldSupersede(supersedePath, byClass, data);
  const lines = [
    '-- Generated by tools/vendor.mjs from WhatsTraining Classes/Camelot (Forever trainer spells). Do not edit.',
    'local _, ns = ...',
    'ns.TrainerSpells = {',
    ...Object.entries(byClass).map(([token, levels]) => `  ${token} = ${luaValue(levels)},`),
    '}',
    `ns.TrainerData = ${luaValue(data)}`,
    '',
  ];
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'WhatsTraining', 'Spells.lua');
  mkdirSync(join(dest, '..'), { recursive: true });
  writeFileSync(dest, lines.join('\n'));
  copyLicence(join(addonsDir, 'WhatsTraining'), join(dest, '..'), 'WhatsTraining');
  return { source: 'WhatsTraining-Spells', version: `${Object.keys(byClass).length}-classes` };
}

// Questie's own policy tables (GPL-3.0; the copy stays git-ignored, its LICENSE.md beside it): the quest blacklist
// (Database/Corrections/QuestieQuestBlacklist.lua), the quest tag corrections (questTagInfoCorrections.lua) and the
// auto-questing deny lists (Modules/Auto/DisallowedIDs.lua). Each file is run in wasmoon as the Forever client
// (Questie.IsForever, Expansions.Current = Era, every season off), as QuestieCorrections.Initialize does at login;
// a `false` entry is dropped as BlacklistFilter.filterExpansion drops it, and HIDE_ON_MAP stays "map".
const QUESTIE_STUB = String.raw`
__modules = {}
QuestieLoader = {}
function QuestieLoader:CreateModule(name)
  __modules[name] = __modules[name] or { private = {} }
  return __modules[name]
end
QuestieLoader.ImportModule = QuestieLoader.CreateModule
Questie = { IsForever = true, IsClassic = true, IsEra = false, IsSoD = false, IsTBC = false, IsWotlk = false, IsCata = false,
  IsMoP = false, IsSoM = false, IsAnniversaryEra = false, IsAnniversaryHardcore = false, IsHardcore = false,
  IsTitanReforged = false, Debug = function() end, DEBUG_DEVELOP = 0 }
local expansions = QuestieLoader:CreateModule("Expansions")
expansions.Era, expansions.Tbc, expansions.Wotlk, expansions.Cata, expansions.MoP = 1, 2, 3, 4, 5
expansions.Current = expansions.Era
setmetatable(QuestieLoader:CreateModule("l10n"), { __call = function(_, text) return text end })
`;

/** { blacklist, tags, autoDeny } from an installed Questie folder, evaluated as the Forever client. */
export async function questiePolicy(questieDir) {
  const read = (...parts) => readFileSync(join(questieDir, ...parts), 'utf8').replace(/^﻿/, '');
  const chunk = [
    QUESTIE_STUB,
    read('Database', 'Corrections', 'QuestieQuestBlacklist.lua'),
    read('Database', 'Corrections', 'questTagInfoCorrections.lua'),
    read('Modules', 'Auto', 'DisallowedIDs.lua'),
    '__blacklist = __modules.QuestieQuestBlacklist:Load()',
    '__modules.QuestieDB.private.InitializeQuestTagInfoCorrections()',
    '__tags = {}',
    'for id, tag in pairs(__modules.QuestieDB.private.questTagCorrections) do __tags[tostring(id)] = tag[1] end',
    '__deny = __modules.AutoQuesting.private',
    '__deny = { npcs = __deny.disallowedNPCs, accept = __deny.disallowedQuests.accept, turnIn = __deny.disallowedQuests.turnIn }',
    '__hide = {}',
    'for id, v in pairs(__blacklist) do if v == true then __hide[tostring(id)] = true elseif v == "HIDE_ON_MAP" then __hide[tostring(id)] = "map" end end',
  ].join('\n');
  const { __hide, __tags, __deny } = await readGlobals(chunk, ['__hide', '__tags', '__deny']);
  const ids = (o) => Object.fromEntries(Object.keys(o ?? {}).map((id) => [id, true]));
  return { blacklist: __hide, tags: __tags, autoDeny: { npcs: ids(__deny.npcs), accept: ids(__deny.accept), turnIn: ids(__deny.turnIn) },
    supplies: townsfolkSupplies(questieDir) };
}

// The food and drink item lists Questie's townsfolk menu finds vendors by (Modules/QuestieMenu/Townsfolk.lua
// _UpdateFoodDrink), as { food = { itemId, ... }, drink = { ... } }.
function townsfolkSupplies(questieDir) {
  const file = join(questieDir, 'Modules', 'QuestieMenu', 'Townsfolk.lua');
  if (!existsSync(file)) return { food: [], drink: [] };
  const text = readFileSync(file, 'utf8');
  const list = (name) => {
    const m = new RegExp(`local ${name} = \\{(?:[^\\n]*--[^\\n]*\\n)?([\\d,\\s]+)\\}`).exec(text);
    if (!m) throw new Error(`Questie Townsfolk.lua has no ${name} list; update tools/vendor.mjs`);
    return m[1].split(',').map((s) => Number(s.trim())).filter(Boolean);
  };
  return { food: list('food'), drink: list('drink') };
}

async function vendorQuestie(addonsDir, outRoot) {
  const src = join(addonsDir, 'Questie');
  if (!existsSync(join(src, 'Database', 'Corrections', 'QuestieQuestBlacklist.lua'))) return { source: 'Questie-Policy', version: 'missing' };
  const policy = await questiePolicy(src);
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'Questie');
  mkdirSync(dest, { recursive: true });
  writeFileSync(join(dest, 'Policy.lua'), [
    '-- Generated by tools/vendor.mjs from Questie QuestieQuestBlacklist.lua, questTagInfoCorrections.lua and DisallowedIDs.lua,',
    '-- evaluated as the Forever client (GPL-3.0, LICENSE.md beside it). Do not edit.',
    'local _, ns = ...',
    `ns.QuestiePolicy = ${luaValue(policy)}`,
    '',
  ].join('\n'));
  cpSync(join(src, 'LICENSE.md'), join(dest, 'LICENSE.md'));
  return { source: 'Questie-Policy', version: `${Object.keys(policy.blacklist).length}-hidden-${Object.keys(policy.tags).length}-tags` };
}

// GatherLite: its object list (nodes.lua, code that fills a table) is run in wasmoon and kept as
// ns.GatherObjects[objectId] = { kind, name, label, aliases?, minSkill?, levels?, icon } (label and aliases are the
// English names from scripts/locales/enUS.lua, which name matching for learned nodes reads; levels are the skills at
// which the orange, yellow, green and grey skill-up colours start); its Forever node positions (a plain table) are
// copied as ns.GatherNodes[objectId][uiMapId] = { x, y, ... }; its icons and MIT LICENSE are copied beside them.
// Nothing under plugins/routes/navigation/ (GPL-3.0, which would make Tauracle GPL) is ever read.
const GATHER_KINDS = new Set(['ore', 'herb', 'container', 'fishing']);
const GATHER_ICONS = 'Interface\\AddOns\\Tauracle\\Vendor\\GatherLite\\icons\\';

async function gatherLabels(src) {
  const file = join(src, 'scripts', 'locales', 'enUS.lua');
  if (!existsSync(file)) return {};
  const body = readFileSync(file, 'utf8').replace(/^﻿/, '');
  const stub = '__L = {}\nLibStub = function() return { NewLocale = function() return __L end } end';
  const { __L } = await readGlobals(`${stub}\n${body}`, ['__L']);
  return __L ?? {};
}

async function vendorGatherLite(addonsDir, outRoot) {
  const src = join(addonsDir, 'GatherLite');
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'GatherLite');
  rmSync(dest, { recursive: true, force: true });
  mkdirSync(dest, { recursive: true });
  const nodesLua = readFileSync(join(src, 'scripts', 'nodes.lua'), 'utf8')
    .replace(/^local name, _GatherLite = \.\.\.;?$/m, '_GatherLite = { name = "GatherLite" }');
  const { __db } = await readGlobals(`${nodesLua}\n__db = _GatherLite.nodeDB`, ['__db']);
  const labels = await gatherLabels(src);
  const objects = {};
  for (const node of __db) {
    if (!GATHER_KINDS.has(node.type)) continue;
    const icon = GATHER_ICONS + node.icon.replace(/^Interface\\AddOns\\GatherLite\\icons\\/, '');
    const levels = Array.isArray(node.levels) ? node.levels : [];
    const aliases = (node.aliases ?? []).map((a) => labels[`node.${a}`]).filter(Boolean);
    const object = { kind: node.type, name: node.name, label: labels[`node.${node.name}`] ?? node.name };
    if (aliases.length) object.aliases = aliases;
    if (levels.length) object.minSkill = levels[0];
    if (levels.length === 4) object.levels = levels;
    object.icon = icon;
    for (const id of node.id) objects[id] = object;
  }
  writeFileSync(join(dest, 'Objects.lua'), [
    '-- Generated by tools/vendor.mjs from GatherLite scripts/nodes.lua. Do not edit.',
    'local _, ns = ...',
    `ns.GatherObjects = ${luaValue(objects)}`,
    '',
  ].join('\n'));
  const data = readFileSync(join(src, 'plugins', 'database', 'data', 'forever.lua'), 'utf8');
  const body = data.replace(/^local _, addon = \.\.\.$/m, 'local _, ns = ...').replace(/^addon\.predefined = \{$/m, 'ns.GatherNodes = {');
  if (!/^ns\.GatherNodes = \{$/m.test(body)) throw new Error('GatherLite forever.lua no longer sets addon.predefined; update tools/vendor.mjs');
  writeFileSync(join(dest, 'Nodes.lua'), `-- Copied by tools/vendor.mjs from GatherLite plugins/database/data/forever.lua. Do not edit.\n${body}`);
  cpSync(join(src, 'icons'), join(dest, 'icons'), { recursive: true });
  copyLicence(src, dest, 'GatherLite');
  const kinds = new Set(Object.values(objects).map((o) => o.name));
  return { source: 'GatherLite-Nodes', version: `${kinds.size}-objects` };
}

// The installed addons this tool copies from, each with the manifest whose `## Version:` it reads.
const SOURCE_TOCS = [
  ['QuestieDB', 'QuestieDB_Forever.toc'], ['RXPGuides', 'RXPGuides.toc'], ['Pawn', 'Pawn.toc'],
  ['WhatsTraining', 'WhatsTraining.toc'], ['GatherLite', 'GatherLite.toc'],
];

/** [{ id, version }]: each source addon's installed TOC version ('missing' when it is not installed). */
export function installedVersions(addonsDir) {
  return SOURCE_TOCS.map(([id, toc]) => {
    const path = join(addonsDir, id, toc);
    const version = existsSync(path) ? /^## Version:\s*(\S+)/m.exec(readFileSync(path, 'utf8'))?.[1] ?? 'unknown' : 'missing';
    return { id, version };
  });
}

/** Vendors the file-copy sources; returns one { source, version } row per source. */
export function vendorFiles(addonsDir, outRoot) {
  return [vendorQuestieDB(addonsDir, outRoot), vendorLibs(addonsDir, outRoot), vendorZones(addonsDir, outRoot)];
}

/**
 * Vendors every source, including the ones extracted by running their code. opts.supersedePath: the spell supersede
 * map folded into the trainer rank groups (default data/spell-supersede.json).
 */
export async function vendorAll(addonsDir, outRoot, { supersedePath = join(repoRoot, 'data', 'spell-supersede.json') } = {}) {
  return [...vendorFiles(addonsDir, outRoot), await vendorPawn(addonsDir, outRoot), await vendorRXPWeights(addonsDir, outRoot),
    await vendorRXPSurvival(addonsDir, outRoot), await vendorRXPTravel(addonsDir, outRoot), await vendorWhatsTraining(addonsDir, outRoot, supersedePath), await vendorGatherLite(addonsDir, outRoot), await vendorQuestie(addonsDir, outRoot)];
}

if (import.meta.main) {
  const addonsDir = join(loadConfig().wowRoot, 'Interface', 'AddOns');
  if (!existsSync(join(addonsDir, 'QuestieDB'))) throw new Error(`QuestieDB is not installed in ${addonsDir}`);
  for (const r of await vendorAll(addonsDir, addonRoot)) console.log(`${r.source} ${r.version}`);
}
