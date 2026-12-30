import {
  cpSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { join } from "node:path";

import { addonRoot, loadConfig } from "./config.mjs";
import { readGlobals } from "./lua.mjs";
import { byCodeUnit } from "./order.mjs";
import { printLine } from "./print.mjs";
import { phaseLua } from "./questie-phases.mjs";
import { zoneIds } from "./route-zones.mjs";

const LIBS = [
  "LibStub/LibStub.lua",
  "CallbackHandler-1.0/CallbackHandler-1.0.lua",
  "AceDB-3.0/AceDB-3.0.lua",
  "AceGUI-3.0/AceGUI-3.0.lua",
  ...["BlizOptionsGroup", "InlineGroup", "ScrollFrame", "SimpleGroup", "TreeGroup"].map(
    (w) => `AceGUI-3.0/widgets/AceGUIContainer-${w}.lua`,
  ),
  ...["Button", "CheckBox", "Heading", "Label"].map(
    (w) => `AceGUI-3.0/widgets/AceGUIWidget-${w}.lua`,
  ),
  "mainline/AceConfig-3.0/AceConfigRegistry-3.0/AceConfigRegistry-3.0.lua",
  "mainline/AceConfig-3.0/AceConfigCmd-3.0/AceConfigCmd-3.0.lua",
  "mainline/AceConfig-3.0/AceConfigDialog-3.0/AceConfigDialog-3.0.lua",
  "mainline/AceConfig-3.0/AceConfig-3.0.lua",
  "HereBeDragons/HereBeDragons-2.0.lua",
  "HereBeDragons/HereBeDragons-Pins-2.0.lua",
];
const ACE_LICENSE = join("GatherLite", "scripts", "libraries", "Ace3-LICENSE.txt");

const readLua = (...parts) => readFileSync(join(...parts), "utf8").replace(/^\uFEFF/, "");
function bindRxp(name, body) {
  const bound = body.replace(/^local _, addon = \.\.\.$/m, "local _, addon = nil, __rxp");
  if (bound === body)
    throw new Error(
      `RXPGuides ${name} no longer starts with \`local _, addon = ...\`; update tools/vendor.mjs`,
    );
  return bound;
}

function vendorQuestieDB(addonsDir, outRoot) {
  const dest = join(outRoot, "Tauracle_QuestieDB");
  rmSync(dest, { recursive: true, force: true });
  cpSync(join(addonsDir, "QuestieDB"), dest, { recursive: true });
  rmSync(join(dest, "QuestieDB_Camelot.toc"), { force: true });
  const toc = join(dest, "Tauracle_QuestieDB.toc");
  renameSync(join(dest, "QuestieDB_Forever.toc"), toc);
  const text = readFileSync(toc, "utf8").replaceAll(
    "Interface\\AddOns\\QuestieDB\\",
    "Interface\\AddOns\\Tauracle_QuestieDB\\",
  );
  writeFileSync(toc, text);
  const apiFile = join(dest, "src", "api.lua");
  const api = readFileSync(apiFile, "utf8")
    .replace(
      /^(\s*)_G\[entityType\.name \.\. "DB"\] = entity$/m,
      "$1-- Tauracle copy: entity globals stay with the original QuestieDB",
    )
    .replace(/^_G\.GetLibQuestieDB = .*\n/m, "")
    .replace(/^(\s*)_G\.LibQuestieDB = .+$/gm, "$1local _ = LibQuestieDB")
    .replace(
      /^return LibQuestieDB\s*$/m,
      "_G.TauracleQuestieDB = LibQuestieDB\n\nreturn LibQuestieDB\n",
    );
  if (!/^_G\.TauracleQuestieDB = LibQuestieDB$/m.test(api))
    throw new Error(
      "QuestieDB src/api.lua no longer returns LibQuestieDB; update tools/vendor.mjs",
    );
  writeFileSync(apiFile, api);
  const contract = /^## X-Contract-Version: (\d+)/m.exec(text);
  return { source: "QuestieDB", version: contract ? `contract-${contract[1]}` : "unknown" };
}

export function vendorLibs(addonsDir, outRoot) {
  for (const file of LIBS) {
    const text = readFileSync(join(addonsDir, "RXPGuides", "libs", file), "utf8");
    if (file.startsWith("HereBeDragons/") && !/LibStub:NewLibrary\(/.test(text))
      throw new Error(`${file} is not a LibStub library; update tools/vendor.mjs`);
    const dest = join(outRoot, "Tauracle", "Vendor", "Libs", file.replace(/^mainline\//, ""));
    mkdirSync(join(dest, ".."), { recursive: true });
    writeFileSync(
      dest,
      text.replace(/"HereBeDragons-(2\.0|Pins-2\.0)"/g, '"HereBeDragonsTauracle-$1"'),
    );
  }
  const aceLicense = join(addonsDir, ACE_LICENSE);
  if (!existsSync(aceLicense))
    throw new Error(`${ACE_LICENSE} is missing; Ace3's notice must travel with its copy`);
  cpSync(aceLicense, join(outRoot, "Tauracle", "Vendor", "Libs", "Ace3-LICENSE.txt"));
  const arrow = join(addonsDir, "RXPGuides", "Textures", "rxp_navigation_arrow-1.blp");
  if (existsSync(arrow)) {
    mkdirSync(join(outRoot, "Tauracle", "Vendor", "Textures"), { recursive: true });
    cpSync(arrow, join(outRoot, "Tauracle", "Vendor", "Textures", "arrow.blp"));
  }
  return { source: "RXPGuides-Libs", version: "copied" };
}

const PAWN_IGNORE = -1000000;
const PAWN_STUBS = `
VgerCore = { IsClassic = false, IsBurningCrusade = false, IsForever = true, Fail = function(m) error(m) end }
PawnCore = VgerCore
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

const PAWN_DROPPED = [
  "Mana",
  "Health",
  "BaseArmor",
  "BonusArmor",
  "Multistrike",
  "ResilienceRating",
  "SpellPower",
  "Corruption",
  "DominationSocket",
  "PrismaticSocket",
  "RedSocket",
  "YellowSocket",
  "BlueSocket",
  "MetaSocket",
  "CogwheelSocket",
  "ShaTouchedSocket",
  "ColorlessSocket",
];
const PAWN_UNIGNORABLE = ["Strength", "Agility", "Stamina", "Intellect"];
const PAWN_FOLDS = [
  ["HitRating", "SpellHitRating"],
  ["CritRating", "SpellCritRating"],
  ["HasteRating", "SpellHasteRating"],
];

function pawnWeights({ base, weights, neverUsable }) {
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

export async function readPawnScales(addonsDir) {
  const read = (file) => readLua(addonsDir, "Pawn", file);
  const { __scales } = await readGlobals(
    `${PAWN_STUBS}\n${read("ScaleTemplates.lua")}\n${read("ClassicHawsJon.lua")}`,
    ["__scales"],
  );
  return __scales.map((s) => ({ class: s.class, spec: s.spec, weights: pawnWeights(s) }));
}

export async function readRXPStatWeights(src) {
  const body = bindRxp("StatWeights.lua", readLua(src, "DB", "forever", "StatWeights.lua"));
  const { __weights } = await readGlobals(
    `__rxp = { game = "FOREVER" }\n${body}\n__weights = __rxp.statWeights`,
    ["__weights"],
  );
  return Object.keys(__weights)
    .sort(byCodeUnit)
    .map((key) => {
      const raw = __weights[key];
      const weights = Object.fromEntries(
        Object.entries(raw).filter(
          ([k, v]) => /^(ITEM_MOD_|STAT_|RESISTANCE)/.test(k) && typeof v === "number" && v !== 0,
        ),
      );
      const set = {
        class: raw.Class.trim().toUpperCase(),
        kind: raw.Kind.trim(),
        min: raw.MIN_LEVEL,
        max: raw.MAX_LEVEL,
        title: raw.Title.trim(),
        weights,
      };
      if (raw.Spec) set.spec = raw.Spec.trim();
      return set;
    });
}

export async function readRXPTrainerList(src) {
  const file = join(src, "DB", "forever", "spells.lua");
  if (!existsSync(file)) return null;
  const body = bindRxp("spells.lua", readLua(file));
  const stub =
    '__rxp = { game = "FOREVER", player = { season = 0 } }\nC_Spell = { RequestLoadSpellData = function() end }';
  const { __list } = await readGlobals(`${stub}\n${body}\n__list = __rxp.defaultSpellList`, [
    "__list",
  ]);
  return Object.fromEntries(
    Object.entries(__list ?? {}).filter(([key]) => key === key.toUpperCase()),
  );
}

const escapeRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

function skipQuotedString(src, start) {
  const quote = src[start];
  for (let i = start + 1; i < src.length; i++) {
    if (src[i] === "\\") i++;
    else if (src[i] === quote) return i;
  }
  return src.length;
}

export function tableLiteral(src, name) {
  const start = new RegExp(`${escapeRegex(name)}\\s*=\\s*\\{`).exec(src);
  if (!start) return null;
  const open = start.index + start[0].length - 1;
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    const c = src[i];
    if (c === '"' || c === "'") i = skipQuotedString(src, i);
    else if (c === "{") depth++;
    else if (c === "}" && --depth === 0) return src.slice(open, i + 1);
  }
  return null;
}

const RACE_TOKENS = { "Night Elf": "NightElf" };
const fraction = (v) => Math.round(v * 100) / 10000;

function parseLinePath(numbers) {
  const path = [];
  for (let i = 0; i + 1 < numbers.length; i += 2) {
    if (Number.isFinite(numbers[i]) && Number.isFinite(numbers[i + 1]))
      path.push([fraction(numbers[i]), fraction(numbers[i + 1])]);
  }
  return path;
}

function parseDangerPart(part, zones, seen) {
  const m = /^\s*\.(pin|line)\s+([^,]+),(.*)$/.exec(part);
  if (!m) return { place: null, unresolved: 0 };
  const uiMapId = zones.get(m[2].trim());
  if (uiMapId === undefined) return { place: null, unresolved: 1 };
  const numbers = m[3].split(",").map((s) => Number.parseFloat(s));
  const [x, y] = numbers;
  if (!Number.isFinite(x) || !Number.isFinite(y)) return { place: null, unresolved: 0 };
  const key = `${uiMapId}:${x}:${y}`;
  if (seen.has(key)) return { place: null, unresolved: 0 };
  seen.add(key);
  const path = m[1] === "line" ? parseLinePath(numbers) : [];
  return {
    unresolved: 0,
    place: {
      uiMapId,
      x: fraction(x),
      y: fraction(y),
      ...(m[1] === "line" ? { patrol: true, ...(path.length > 1 ? { path } : {}) } : {}),
    },
  };
}

export function dangerPlaces(location, zones) {
  const places = [];
  const seen = new Set();
  let unresolved = 0;
  for (const part of location.split(/[;\r\n]+/)) {
    const parsed = parseDangerPart(part, zones, seen);
    unresolved += parsed.unresolved;
    if (parsed.place) places.push(parsed.place);
  }
  return { places, unresolved };
}

function addFactionDangers(dangers, faction, byZone, zones) {
  let count = 0;
  let unresolved = 0;
  const mobs = Object.values(byZone)
    .flatMap((zone) => Object.entries(zone))
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  for (const [name, list] of mobs) {
    for (const mob of list) {
      const found = dangerPlaces(mob.Location ?? "", zones);
      unresolved += found.unresolved;
      for (const { uiMapId, ...place } of found.places) {
        const row = { name, min: mob.MinLevel, max: mob.MaxLevel, class: mob.Classification };
        if (mob.Movement) row.move = mob.Movement;
        if (mob.Notes) row.notes = mob.Notes;
        Object.assign(row, place);
        dangers[faction] ??= {};
        dangers[faction][uiMapId] ??= [];
        dangers[faction][uiMapId].push(row);
        count++;
      }
    }
  }
  return { count, unresolved };
}

export async function readRXPDangers(addonsDir) {
  const body = readLua(addonsDir, "RXPGuides", "DB", "forever", "dangerousMobs.lua");
  const last = /^addon\.dangerousMobs = dangerousMobs\[_G\.UnitFactionGroup\("player"\)\]\s*$/m;
  if (!last.test(body))
    throw new Error(
      "RXPGuides dangerousMobs.lua no longer ends by picking the faction; update tools/vendor.mjs",
    );
  const chunk = bindRxp("dangerousMobs.lua", body).replace(last, "__mobs = dangerousMobs");
  const { __mobs } = await readGlobals(`__rxp = { game = "FOREVER" }\n${chunk}`, ["__mobs"]);
  const zones = zoneIds(
    readFileSync(
      join(addonsDir, "QuestieDB", "support", "Forever", "Zones", "areaIdToUiMapId.lua"),
      "utf8",
    ),
  );
  const dangers = {};
  let count = 0;
  let unresolved = 0;
  for (const [faction, byZone] of Object.entries(__mobs ?? {})) {
    const added = addFactionDangers(dangers, faction, byZone, zones);
    count += added.count;
    unresolved += added.unresolved;
  }
  return { dangers, count, unresolved };
}

export async function readRXPEmergency(addonsDir) {
  const file = join(addonsDir, "RXPGuides", "DB", "forever", "db.lua");
  if (!existsSync(file)) return null;
  const db = readFileSync(file, "utf8");
  const literals = ["addon.emergencyItems", "addon.emergencySpells"].map((name) => {
    const text = tableLiteral(db, name);
    if (!text) throw new Error(`RXPGuides db.lua has no ${name} table; update tools/vendor.mjs`);
    return text;
  });
  const { __items, __spells } = await readGlobals(
    `__items = ${literals[0]}\n__spells = ${literals[1]}`,
    ["__items", "__spells"],
  );
  const spells = {};
  for (const [key, list] of Object.entries(__spells)) {
    if (list && Object.keys(list).length) spells[RACE_TOKENS[key] ?? key] = list;
  }
  return { items: __items, spells };
}

const RXP_HEADER = /^local\s+\w+\s*,\s*addon\s*=\s*\.\.\.\s*$/m;

const entries = (t) =>
  Array.isArray(t) ? t.map((v, i) => [String(i + 1), v]) : Object.entries(t ?? {});

const withStoredAxesSwapped = ({ wx, wy, name }) => ({ x: wy, y: wx, name });

function buildFactionFlights(nodes, zoneNodes) {
  const names = Object.fromEntries(
    entries(nodes)
      .filter(([, n]) => n?.name)
      .map(([id, n]) => [id, n.name]),
  );
  const times = Object.fromEntries(Object.values(names).map((name) => [name, {}]));
  for (const [id, node] of entries(nodes)) {
    for (const [to, seconds] of entries(node)) {
      if (to === "name" || typeof seconds !== "number" || !names[to] || !names[id]) continue;
      times[names[id]][names[to]] = seconds;
    }
  }
  const factionZones = {};
  for (const [uiMapId, id] of entries(zoneNodes)) {
    if (names[id]) factionZones[uiMapId] = names[id];
  }
  return { names, times, factionZones };
}

export async function rxpTravel(dir) {
  const chunk = (file) => {
    const body = readLua(dir, file);
    if (!RXP_HEADER.test(body))
      throw new Error(
        `RXPGuides ${file} no longer starts with \`local _, addon = ...\`; update tools/vendor.mjs`,
      );
    return `do\n${body.replace(RXP_HEADER, "local _, addon = nil, __rxp")}\nend`;
  };
  const zonesLiteral = existsSync(join(dir, "db.lua"))
    ? tableLiteral(readFileSync(join(dir, "db.lua"), "utf8"), "addon.FPbyZone")
    : null;
  const { __fp, __healers, __zones } = await readGlobals(
    [
      '__rxp = { game = "FOREVER" }',
      chunk("flightData.lua"),
      chunk("SpiritHealerDB.lua"),
      "__fp = __rxp.FPDB",
      "__healers = __rxp.SpiritHealerWorld",
      `__zones = ${zonesLiteral ?? "{}"}`,
    ].join("\n"),
    ["__fp", "__healers", "__zones"],
  );
  const flights = {};
  const zones = {};
  const healers = {};
  const masters = {};
  for (const [faction, nodes] of entries(__fp)) {
    const { names, times, factionZones } = buildFactionFlights(nodes, __zones?.[faction]);
    masters[faction] = names;
    flights[faction] = times;
    if (Object.keys(factionZones).length) zones[faction] = factionZones;
  }
  for (const [instance, list] of Object.entries(__healers ?? {})) {
    healers[instance] = entries(list).map(([, h]) => withStoredAxesSwapped(h));
  }
  return { flights, zones, healers, masters };
}

function copyLicense(src, dest, source) {
  const file = join(src, "LICENSE");
  if (!existsSync(file)) throw new Error(`${source} has no LICENSE file; update tools/vendor.mjs`);
  mkdirSync(dest, { recursive: true });
  cpSync(file, join(dest, "LICENSE"));
}

const WT_STUB = [
  '__wt = { ClassData = {}, gameVersion = "forever", locale = "enUS", L = { OR = " or " } }',
  "tinsert = table.insert",
  "function __wt.isEra() return false end function __wt.isTBC() return false end function __wt.isForever() return true end",
  "function __wt.forClass(token) __wt.ClassData[token] = __wt.ClassData[token] or {} return __wt.ClassData[token] end",
].join("\n");
const wtBody = (path) =>
  readLua(path).replace(/^local _, wt = \.\.\.$/m, "local _, wt = nil, __wt");
const RANK_FILES = {
  186: "Mining.lua",
  182: "Herbalism.lua",
  393: "Skinning.lua",
  129: "FirstAid.lua",
};

async function whatsTrainingRanks(root) {
  const ranks = {};
  for (const [line, file] of Object.entries(RANK_FILES)) {
    const path = join(root, "Crafting", "Recipes", "Camelot", file);
    if (!existsSync(path)) continue;
    const src = readLua(path);
    const { __recipes } = await readGlobals(
      `local ns = { L = setmetatable({}, { __index = function(_, k) return k end }) }\n${src.replace(/^local _, ns = \.\.\.$/m, "")}\n__recipes = ns.Recipes`,
      ["__recipes"],
    );
    ranks[line] = (__recipes[line] ?? [])
      .filter((r) => r.rank)
      .map((r) => ({
        spell: r.spell,
        skill: r.skill,
        rank: r.rank,
        source: r.source?.[0] ?? "trainer",
        ...(r.cost === undefined ? {} : { cost: r.cost }),
        ...(r.level ? { level: r.level } : {}),
        ...(r.teach === undefined ? {} : { item: r.teach }),
        ...(r.quests
          ? {
              quests: r.quests.map((q) =>
                q.faction ? { id: q.id, faction: q.faction } : { id: q.id },
              ),
            }
          : {}),
      }));
  }
  return ranks;
}

function foldSupersede(path, byClass, data) {
  if (!existsSync(path)) return;
  const { rows = [] } = JSON.parse(readFileSync(path, "utf8"));
  const tokens = new Set([...Object.keys(byClass), ...Object.keys(data.questSpells)]);
  for (const token of tokens) {
    const ids = new Set(Object.keys(data.questSpells[token] ?? {}).map(Number));
    for (const spells of Object.values(byClass[token] ?? {})) for (const s of spells) ids.add(s.id);
    for (const r of rows) {
      if (!ids.has(r.spellId) && !ids.has(r.supersededBy)) continue;
      data.overridden[token] ??= [];
      data.overridden[token].push([r.spellId, r.supersededBy]);
    }
  }
}

function mergeClassData(classes, byClass, data) {
  for (const [token, d] of Object.entries(classes ?? {})) {
    if (d.spellsByLevel) byClass[token] = d.spellsByLevel;
    if (d.overriddenGroups) data.overridden[token] = d.overriddenGroups;
    if (d.petAbilityIds) Object.assign(data.petAbilities, d.petAbilityIds);
    if (d.tomesByLevel)
      data.tomes = {
        byLevel: d.tomesByLevel,
        taught: d.tomeTaughtSpells ?? {},
      };
  }
}

async function readWhatsTrainingWeapons(root, dir) {
  const shared = join(root, "Classes", "WeaponSkills.lua");
  if (!existsSync(shared)) return {};
  const camelot = join(dir, "WeaponSkills.lua");
  const chunk = [
    WT_STUB,
    wtBody(shared),
    existsSync(camelot) ? wtBody(camelot) : "",
    "__skills = __wt.WeaponSkills",
    "__zones = __wt.zoneUiMapIds",
  ].join("\n");
  const { __skills, __zones } = await readGlobals(chunk, ["__skills", "__zones"]);
  const weapons = {};
  for (const [id, s] of Object.entries(__skills)) {
    const trainers = {};
    for (const [side, list] of Object.entries(s.trainers ?? {})) {
      trainers[side] = list
        .filter((t) => !t.groupedOnly)
        .map((t) => ({
          npc: t.npc,
          name: t.name,
          area: t.zone,
          uiMapId: __zones[t.zone],
          x: t.x,
          y: t.y,
        }));
    }
    weapons[id] = {
      classes: s.classes,
      ...(s.level ? { level: s.level } : {}),
      ...(s.cost ? { cost: s.cost } : {}),
      trainers,
    };
  }
  return weapons;
}

export async function readWhatsTraining(addonsDir, supersedePath) {
  const root = join(addonsDir, "WhatsTraining");
  const dir = join(root, "Classes", "Camelot");
  const byClass = {};
  const data = {
    overridden: {},
    petAbilities: {},
    questSpells: {},
    factions: {},
    tomes: {},
    weapons: {},
    ranks: {},
  };
  const files = readdirSync(dir)
    .filter((f) => f.endsWith(".lua") && f !== "WeaponSkills.lua")
    .sort();
  for (const file of files) {
    const out =
      "__out = { classes = __wt.ClassData, quests = __wt.QuestSpells, factions = __wt.TrainerFactions }";
    const { __out } = await readGlobals(`${WT_STUB}\n${wtBody(join(dir, file))}\n${out}`, [
      "__out",
    ]);
    mergeClassData(__out.classes, byClass, data);
    if (__out.quests) data.questSpells = __out.quests;
    if (__out.factions) data.factions = __out.factions;
  }
  data.weapons = await readWhatsTrainingWeapons(root, dir);
  data.ranks = await whatsTrainingRanks(root);
  foldSupersede(supersedePath, byClass, data);
  return { byClass, data };
}

const QUESTIE_STUB = `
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

export async function questiePolicy(questieDir) {
  const read = (...parts) => readLua(questieDir, ...parts);
  const chunk = [
    QUESTIE_STUB,
    phaseLua(questieDir),
    read("Database", "Corrections", "QuestieQuestBlacklist.lua"),
    read("Database", "Corrections", "questTagInfoCorrections.lua"),
    read("Modules", "Auto", "DisallowedIDs.lua"),
    "__blacklist = __modules.QuestieQuestBlacklist:Load()",
    "__modules.QuestieDB.private.InitializeQuestTagInfoCorrections()",
    "__tags = {}",
    "for id, tag in pairs(__modules.QuestieDB.private.questTagCorrections) do __tags[tostring(id)] = tag[1] end",
    "__deny = __modules.AutoQuesting.private",
    "__deny = { npcs = __deny.disallowedNPCs, accept = __deny.disallowedQuests.accept, turnIn = __deny.disallowedQuests.turnIn }",
    "__hide = {}",
    'for id, v in pairs(__blacklist) do if v == true then __hide[tostring(id)] = true elseif v == "HIDE_ON_MAP" then __hide[tostring(id)] = "map" end end',
  ].join("\n");
  const { __hide, __tags, __deny } = await readGlobals(chunk, ["__hide", "__tags", "__deny"]);
  const ids = (o) => Object.fromEntries(Object.keys(o ?? {}).map((id) => [id, true]));
  return {
    blacklist: __hide,
    tags: __tags,
    autoDeny: { npcs: ids(__deny.npcs), accept: ids(__deny.accept), turnIn: ids(__deny.turnIn) },
    supplies: townsfolkSupplies(questieDir),
  };
}

function townsfolkSupplies(questieDir) {
  const file = join(questieDir, "Modules", "QuestieMenu", "Townsfolk.lua");
  if (!existsSync(file)) return { food: [], drink: [] };
  const text = readFileSync(file, "utf8");
  const list = (name) => {
    const m = new RegExp(`local ${name} = \\{(?:[^\\n]*--[^\\n]*\\n)?([\\d,\\s]+)\\}`).exec(text);
    if (!m) throw new Error(`Questie Townsfolk.lua has no ${name} list; update tools/vendor.mjs`);
    return m[1]
      .split(",")
      .map((s) => Number(s.trim()))
      .filter(Boolean);
  };
  return { food: list("food"), drink: list("drink") };
}

const GATHER_KINDS = new Set(["ore", "herb", "container", "fishing"]);
export const GATHER_ICONS = "Interface\\AddOns\\Tauracle\\Vendor\\GatherLite\\icons\\";

async function gatherLabels(src) {
  const file = join(src, "scripts", "locales", "enUS.lua");
  if (!existsSync(file)) return {};
  const body = readLua(file);
  const stub =
    "__L = {}\nLibStub = function() return { NewLocale = function() return __L end } end";
  const { __L } = await readGlobals(`${stub}\n${body}`, ["__L"]);
  return __L ?? {};
}

export async function readGatherObjects(src) {
  const nodesLua = readFileSync(join(src, "scripts", "nodes.lua"), "utf8").replace(
    /^local name, _GatherLite = \.\.\.;?$/m,
    '_GatherLite = { name = "GatherLite" }',
  );
  const { __db } = await readGlobals(`${nodesLua}\n__db = _GatherLite.nodeDB`, ["__db"]);
  const labels = await gatherLabels(src);
  const objects = {};
  for (const node of __db) {
    if (!GATHER_KINDS.has(node.type)) continue;
    const icon = GATHER_ICONS + node.icon.replace(/^Interface\\AddOns\\GatherLite\\icons\\/, "");
    const levels = Array.isArray(node.levels) ? node.levels : [];
    const aliases = (node.aliases ?? []).map((a) => labels[`node.${a}`]).filter(Boolean);
    const object = {
      kind: node.type,
      name: node.name,
      label: labels[`node.${node.name}`] ?? node.name,
    };
    if (aliases.length) object.aliases = aliases;
    if (levels.length) object.minSkill = levels[0];
    if (levels.length === 4) object.levels = levels;
    object.icon = icon;
    for (const id of node.id) objects[id] = object;
  }
  return objects;
}

export async function readGatherNodes(src) {
  const chunk = readFileSync(
    join(src, "plugins", "database", "data", "forever.lua"),
    "utf8",
  ).replace(/^local _, addon = \.\.\.$/m, "local addon = {}");
  if (!/^local addon = \{\}$/m.test(chunk))
    throw new Error(
      "GatherLite forever.lua no longer starts with `local _, addon = ...`; update tools/vendor.mjs",
    );
  const { __nodes } = await readGlobals(`${chunk}\n__nodes = addon.predefined`, ["__nodes"]);
  return __nodes ?? {};
}

export async function vendorGatherLite(addonsDir, outRoot) {
  const src = join(addonsDir, "GatherLite");
  const dest = join(outRoot, "Tauracle", "Vendor", "GatherLite");
  rmSync(dest, { recursive: true, force: true });
  mkdirSync(dest, { recursive: true });
  cpSync(join(src, "icons"), join(dest, "icons"), { recursive: true });
  copyLicense(src, dest, "GatherLite");
  return { source: "GatherLite-Icons", version: "copied" };
}

const MOVED_TO_DATA = [
  ["Pawn"],
  ["RestedXP", "StatWeights.lua"],
  ["RestedXP", "Survival.lua"],
  ["RestedXP", "Travel.lua"],
  ["RestedXP", "Spells.lua"],
  ["Questie"],
];

function removeMovedToData(outRoot) {
  for (const parts of MOVED_TO_DATA)
    rmSync(join(outRoot, "Tauracle", "Vendor", ...parts), { recursive: true, force: true });
}

const SOURCE_TOCS = [
  ["QuestieDB", "QuestieDB_Forever.toc"],
  ["RXPGuides", "RXPGuides.toc"],
  ["Pawn", "Pawn.toc"],
  ["WhatsTraining", "WhatsTraining.toc"],
  ["GatherLite", "GatherLite.toc"],
];

export function installedVersions(addonsDir) {
  return SOURCE_TOCS.map(([id, toc]) => {
    const path = join(addonsDir, id, toc);
    const version = existsSync(path)
      ? (/^## Version:\s*(\S+)/m.exec(readFileSync(path, "utf8"))?.[1] ?? "unknown")
      : "missing";
    return { id, version };
  });
}

export function vendorFiles(addonsDir, outRoot) {
  return [vendorQuestieDB(addonsDir, outRoot), vendorLibs(addonsDir, outRoot)];
}

async function vendorAll(addonsDir, outRoot) {
  removeMovedToData(outRoot);
  return [...vendorFiles(addonsDir, outRoot), await vendorGatherLite(addonsDir, outRoot)];
}

if (import.meta.main) {
  const addonsDir = join(loadConfig().wowRoot, "Interface", "AddOns");
  if (!existsSync(join(addonsDir, "QuestieDB")))
    throw new Error(`QuestieDB is not installed in ${addonsDir}`);
  for (const r of await vendorAll(addonsDir, addonRoot)) printLine(`${r.source} ${r.version}`);
}
