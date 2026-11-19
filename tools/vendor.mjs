// Copies source addons' code and data from the game's AddOns folder into this repository's addon/ tree.
// Copies are git-ignored and rebuilt by re-running this tool. Usage: node tools/vendor.mjs
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { addonRoot, loadConfig } from './config.mjs';
import { readGlobals } from './lua.mjs';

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

// Pawn's scale file is code that registers scales with Pawn. Run it in wasmoon with Pawn's entry points
// stubbed as the Forever client, and keep only the numbers: ns.PawnScales[classId][specId or 0] = weights.
const PAWN_STUBS = String.raw`
VgerCore = { IsClassic = false, IsBurningCrusade = false, IsForever = true }
PawnLocal = { UI = {} }
PawnIgnoreStatValue = -1000000
SECONDARYHANDSLOT = "Off Hand"
function PawnGetClassInfo() return "Class" end
function UnitClass() return "Druid", "DRUID" end
function PawnSetAllScaleProviderScalesVisible() end
function PawnGetVisibleScaleCount() return 1 end
function PawnEnableAllScalesForClass() end
__scales = {}
function PawnAddPluginScaleFromTemplate(_, classId, specId, weights)
  local scale = { class = classId, spec = specId or 0, weights = weights }
  __scales[#__scales + 1] = scale
  return scale
end
function PawnAddPluginScaleProvider(_, _, addScales) addScales() end
`;

const luaValue = (v) =>
  Array.isArray(v)
    ? `{ ${v.map(luaValue).join(', ')} }`
    : typeof v === 'object'
      ? `{ ${Object.entries(v).map(([k, x]) => `${/^\d+$/.test(k) ? `[${k}]` : k} = ${luaValue(x)}`).join(', ')} }`
      : typeof v === 'string' ? JSON.stringify(v) : String(v);

async function vendorPawn(addonsDir, outRoot) {
  const src = readFileSync(join(addonsDir, 'Pawn', 'ClassicHawsJon.lua'), 'utf8').replace(/^﻿/, '');
  const { __scales } = await readGlobals(`${PAWN_STUBS}\n${src}`, ['__scales']);
  const byClass = {};
  for (const s of __scales) (byClass[s.class] ??= {})[s.spec] = s.weights;
  const lines = [
    '-- Generated by tools/vendor.mjs from Pawn ClassicHawsJon.lua (Forever scales, curated by HawsJon). Do not edit.',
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

// MIT asks that its notice travel with every copy: the source's LICENSE goes beside the vendored files.
function copyLicence(src, dest, source) {
  const file = join(src, 'LICENSE');
  if (!existsSync(file)) throw new Error(`${source} has no LICENSE file; update tools/vendor.mjs`);
  mkdirSync(dest, { recursive: true });
  cpSync(file, join(dest, 'LICENSE'));
}

// WhatsTraining's Forever class files register spells per level with wt.forClass(token). Run each in wasmoon
// with that entry point stubbed and keep only the numbers: ns.TrainerSpells[classFile][level] = spells.
async function vendorWhatsTraining(addonsDir, outRoot) {
  const dir = join(addonsDir, 'WhatsTraining', 'Classes', 'Camelot');
  const byClass = {};
  for (const file of readdirSync(dir).filter((f) => f.endsWith('.lua')).sort()) {
    const src = readFileSync(join(dir, file), 'utf8').replace(/^﻿/, '');
    if (!/class\.spellsByLevel\s*=/.test(src)) continue;
    const body = src.replace(/^local _, wt = \.\.\.$/m, 'local _, wt = nil, __wt');
    const stub = '__wt = { ClassData = {} }\nfunction __wt.forClass(token) __wt.ClassData[token] = __wt.ClassData[token] or {} return __wt.ClassData[token] end';
    const { __classData } = await readGlobals(`${stub}\n${body}\n__classData = __wt.ClassData`, ['__classData']);
    for (const [token, data] of Object.entries(__classData)) byClass[token] = data.spellsByLevel;
  }
  const lines = [
    '-- Generated by tools/vendor.mjs from WhatsTraining Classes/Camelot (Forever trainer spells). Do not edit.',
    'local _, ns = ...',
    'ns.TrainerSpells = {',
    ...Object.entries(byClass).map(([token, levels]) => `  ${token} = ${luaValue(levels)},`),
    '}',
    '',
  ];
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'WhatsTraining', 'Spells.lua');
  mkdirSync(join(dest, '..'), { recursive: true });
  writeFileSync(dest, lines.join('\n'));
  copyLicence(join(addonsDir, 'WhatsTraining'), join(dest, '..'), 'WhatsTraining');
  return { source: 'WhatsTraining-Spells', version: `${Object.keys(byClass).length}-classes` };
}

// GatherLite: its object list (nodes.lua, code that fills a table) is run in wasmoon and kept as
// ns.GatherObjects[objectId] = { kind, name, icon }; its Forever node positions (a plain table) are copied
// as ns.GatherNodes[objectId][uiMapId] = { x, y, ... }; its icons and MIT LICENSE are copied beside them. Fishing is
// left out, and nothing under plugins/routes/navigation/ (GPL-3.0, which would make Tauracle GPL) is ever read.
const GATHER_KINDS = new Set(['ore', 'herb', 'container']);
const GATHER_ICONS = 'Interface\\AddOns\\Tauracle\\Vendor\\GatherLite\\icons\\';

async function vendorGatherLite(addonsDir, outRoot) {
  const src = join(addonsDir, 'GatherLite');
  const dest = join(outRoot, 'Tauracle', 'Vendor', 'GatherLite');
  rmSync(dest, { recursive: true, force: true });
  mkdirSync(dest, { recursive: true });
  const nodesLua = readFileSync(join(src, 'scripts', 'nodes.lua'), 'utf8')
    .replace(/^local name, _GatherLite = \.\.\.;?$/m, '_GatherLite = { name = "GatherLite" }');
  const { __db } = await readGlobals(`${nodesLua}\n__db = _GatherLite.nodeDB`, ['__db']);
  const objects = {};
  for (const node of __db) {
    if (!GATHER_KINDS.has(node.type)) continue;
    const icon = GATHER_ICONS + node.icon.replace(/^Interface\\AddOns\\GatherLite\\icons\\/, '');
    const minSkill = Array.isArray(node.levels) ? node.levels[0] : undefined;
    for (const id of node.id) objects[id] = minSkill === undefined ? { kind: node.type, name: node.name, icon } : { kind: node.type, name: node.name, minSkill, icon };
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

/** Vendors every source, including the ones extracted by running their code. */
export async function vendorAll(addonsDir, outRoot) {
  return [...vendorFiles(addonsDir, outRoot), await vendorPawn(addonsDir, outRoot), await vendorWhatsTraining(addonsDir, outRoot), await vendorGatherLite(addonsDir, outRoot)];
}

if (import.meta.main) {
  const addonsDir = join(loadConfig().wowRoot, 'Interface', 'AddOns');
  if (!existsSync(join(addonsDir, 'QuestieDB'))) throw new Error(`QuestieDB is not installed in ${addonsDir}`);
  for (const r of await vendorAll(addonsDir, addonRoot)) console.log(`${r.source} ${r.version}`);
}
