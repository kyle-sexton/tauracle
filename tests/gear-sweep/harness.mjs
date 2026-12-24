import { createReadStream, existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { createInterface } from "node:readline";

import { createEngine, globalAsJson } from "../../tools/lua.mjs";

const root = join(import.meta.dirname, "..", "..");
const at = (...p) => join(root, ...p);

const ITEMS = at("data/forever/store/item.jsonl");
const WEIGHTS = at("addon/Tauracle_Data/Gear.lua");
const PLAN = at("addon/Tauracle/Generated/Plan.lua");
export const missing = [ITEMS, WEIGHTS, PLAN].filter((f) => !existsSync(f));

const FILES = [
  "Core/Boot.lua",
  "Core/Facade.lua",
  "Core/ClientApi/Base.lua",
  "Core/ClientApi/Map.lua",
  "Core/ClientApi/Items.lua",
  "Core/ClientApi/Quests.lua",
  "Core/ClientApi/Spells.lua",
  "Core/ClientApi/Spellbook.lua",
  "Core/ClientApi/Settings.lua",
  "Core/ClientApi/Automation.lua",
  "Core/ClientApi/Frames.lua",
  "Core/Events.lua",
  "Core/CombatQueue.lua",
  "Kernel/Provenance.lua",
  "Kernel/Journal.lua",
  "Kernel/Plan.lua",
  "Kernel/Settings.lua",
  "Kernel/Features.lua",
  "Kernel/SourceRegistry.lua",
  "Adapters/Settings/Memory.lua",
  "Generated/Plan.lua",
  "Sources/Pawn/Adapter.lua",
  "Sources/RestedXP/Weights.lua",
  "Sources/TauracleData/Gear.lua",
  "Features/Gear/Options.lua",
  "Features/Gear/ItemReader.lua",
  "Features/Gear/Service.lua",
  "Features/Gear/Tooltip.lua",
];

const EQUIP_LOC = {
  1: "HEAD",
  2: "NECK",
  3: "SHOULDER",
  4: "BODY",
  5: "CHEST",
  6: "WAIST",
  7: "LEGS",
  8: "FEET",
  9: "WRIST",
  10: "HAND",
  11: "FINGER",
  12: "TRINKET",
  13: "WEAPON",
  14: "SHIELD",
  15: "RANGED",
  16: "CLOAK",
  17: "2HWEAPON",
  19: "TABARD",
  20: "ROBE",
  21: "WEAPONMAINHAND",
  22: "WEAPONOFFHAND",
  23: "HOLDABLE",
  25: "THROWN",
  26: "RANGEDRIGHT",
  28: "RELIC",
};
const API_STAT = {
  Strength: "ITEM_MOD_STRENGTH_SHORT",
  Agility: "ITEM_MOD_AGILITY_SHORT",
  Stamina: "ITEM_MOD_STAMINA_SHORT",
  Intellect: "ITEM_MOD_INTELLECT_SHORT",
  Spirit: "ITEM_MOD_SPIRIT_SHORT",
  Armor: "RESISTANCE0_NAME",
  "Fire Resistance": "RESISTANCE2_NAME",
  "Nature Resistance": "RESISTANCE3_NAME",
  "Frost Resistance": "RESISTANCE4_NAME",
  "Shadow Resistance": "RESISTANCE5_NAME",
  "Arcane Resistance": "RESISTANCE6_NAME",
};
const RANDOM = "<Random additional stats>";
const CLASS_NAME = {
  1: "Warrior",
  2: "Paladin",
  3: "Hunter",
  4: "Rogue",
  5: "Priest",
  7: "Shaman",
  8: "Mage",
  9: "Warlock",
  11: "Druid",
};
const ALL_CLASSES = 0x7fff;
const SKILL_NAME = {
  129: "First Aid",
  164: "Blacksmithing",
  165: "Leatherworking",
  171: "Alchemy",
  182: "Herbalism",
  185: "Cooking",
  186: "Mining",
  197: "Tailoring",
  202: "Engineering",
  333: "Enchanting",
  356: "Fishing",
  393: "Skinning",
  2938: "Blacksmithing",
  2941: "Engineering",
};

/** Whether the store's class mask lets a class wear the item. */
export const forClass = (row, classId) => {
  const mask = row.fields.classes ?? row.fields.extra?.classes ?? 0;
  return !(mask > 0) || (mask & ALL_CLASSES) === ALL_CLASSES || (mask & (1 << (classId - 1))) !== 0;
};

/** One store item as the client would answer for it: equip slot, class, the stats GetItemStats was seen to give
 *  (attributes, armor, resistances, attack power, spell power, damage per second) and its tooltip lines. */
export function clientItem(row) {
  const f = row.fields;
  const e = f.extra ?? {};
  const stats = {};
  const lines = [{ left: f.name }];
  for (const [name, value] of Object.entries(f.stats ?? {})) {
    if (API_STAT[name]) stats[API_STAT[name]] = value;
    else lines.push({ left: `+${value} ${name}` });
  }
  const damage = e.damage ?? (e.dmgmax1 && { min: e.dmgmin1, max: e.dmgmax1 });
  if (damage && e.speed) {
    stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT = Math.fround((damage.min + damage.max) / 2 / e.speed);
    lines.push({
      left: `${damage.min} - ${damage.max} Damage`,
      right: `Speed ${e.speed.toFixed(2)}`,
    });
  }
  if (e.atkpwr) stats.ITEM_MOD_ATTACK_POWER_SHORT = e.atkpwr;
  if (e.splpwr && !e.splheal) stats.ITEM_MOD_SPELL_POWER_SHORT = e.splpwr;
  if (e.rgdatkpwr) stats.ITEM_MOD_RANGED_ATTACK_POWER_SHORT = e.rgdatkpwr;
  if (e.blockamount) lines.push({ left: `${e.blockamount} Block` });
  if (e.unique) lines.push({ left: "Unique" });
  if (!Object.keys(CLASS_NAME).every((id) => forClass(row, id))) {
    lines.push({
      left: `Classes: ${Object.entries(CLASS_NAME)
        .filter(([id]) => forClass(row, id))
        .map(([, name]) => name)
        .join(", ")}`,
    });
  }
  if (SKILL_NAME[e.reqskill])
    lines.push({ left: `Requires ${SKILL_NAME[e.reqskill]} (${e.reqskillrank ?? 1})` });
  if (e.randomEnchantment) lines.push({ left: RANDOM });
  for (const text of e.effects ?? []) lines.push({ left: text });
  if (e.manargn && !(e.effects ?? []).some((t) => /mana per 5/i.test(t)))
    lines.push({ left: `Equip: Restores ${e.manargn} mana per 5 sec.` });
  if (e.healthrgn && !(e.effects ?? []).some((t) => /health (per|every) 5/i.test(t)))
    lines.push({ left: `Equip: Restores ${e.healthrgn} health per 5 sec.` });
  return {
    id: row.id,
    name: f.name,
    loc: EQUIP_LOC[f.slot] ? `INVTYPE_${EQUIP_LOC[f.slot]}` : "",
    class: f.class,
    sub: Math.max(0, f.subclass ?? 0),
    min: f.minLevel ?? 0,
    quality: f.quality ?? 1,
    stats,
    lines,
  };
}

/** The store's items that go in an equipment slot, keyed by id. */
export async function readGearItems() {
  const items = new Map();
  for await (const line of createInterface({ input: createReadStream(ITEMS) })) {
    if (!line.includes('"class":2') && !line.includes('"class":4')) continue;
    const row = JSON.parse(line);
    if ((row.fields.class === 2 || row.fields.class === 4) && EQUIP_LOC[row.fields.slot])
      items.set(row.id, row);
  }
  return items;
}

const toLua = (v) => {
  if (Array.isArray(v)) return `{${v.map(toLua).join(",")}}`;
  if (v && typeof v === "object")
    return `{${Object.entries(v)
      .map(([k, x]) => `[${/^\d+$/.test(k) ? k : JSON.stringify(k)}]=${toLua(x)}`)
      .join(",")}}`;
  return v === null || v === undefined
    ? "nil"
    : typeof v === "string"
      ? JSON.stringify(v)
      : String(v);
};

const CLIENT = String.raw`
DAMAGE_TEMPLATE, SINGLE_DAMAGE_TEMPLATE, DAMAGE_TEMPLATE_WITH_SCHOOL = "%s - %s Damage", "%s Damage", "%s - %s %s Damage"
SPEED, WEAPON_SPEED = "Speed", "Attack Speed"
ITEM_RANDOM_ENCHANT, ITEM_UNIQUE, ITEM_UNIQUE_EQUIPPABLE = "<Random additional stats>", "Unique", "Unique-Equipped"
__items, __worn, __who = {}, {}, {}
local function item(link) return __items[tonumber(string.match(tostring(link), "item:(%d+)") or link)] end
time = function() return 1 end
InCombatLockdown = function() return false end
UnitLevel = function() return __who.level end
UnitName = function() return "Turok" end
UnitClass = function() return __who.className, __who.class, __who.classId end
GetInventoryItemLink = function(_, slot) return __worn[slot] end
GetItemInfo = nil
C_Item = {
  GetItemInfoInstant = function(link) local i = item(link) if i then return i.id, "", "", i.loc, 0, i.class, i.sub end end,
  GetItemInfo = function(link) local i = item(link) if i then return i.name, link, i.quality, 1, i.min, "", "", 1, i.loc, 0, 0, i.class, i.sub end end,
  GetItemStats = function(link) local out = {} for k, v in pairs(item(link).stats) do out[k] = v end return out end,
}
C_TooltipInfo = { GetHyperlink = function(link)
  local out = {}
  for i, l in ipairs(item(link).lines) do out[i] = { leftText = l.left, rightText = l.right } end
  return { lines = out }
end }
Enum = { SpellBookSpellBank = { Player = 0, Pet = 1 } }
C_SpellBook = { IsSpellKnown = function(id) for _, known in ipairs(__who.spells or {}) do if known == id then return true end end return false end,
  GetNumSpellBookSkillLines = function() return 0 end }
C_Spell = { GetSpellInfo = function() end }
CanDualWield = function() return __who.dualWields == true end
C_SkillInfo = { GetSkillLineInfoByID = function(id) local rank = __who.skills and __who.skills[id] if rank then return { rank = rank } end end }
`;

/**
 * The addon's gear slice for one character at a time. `wear({ class, classId, spec, level, worn, skills, spells, dualWields })` dresses the
 * character (worn: slot -> item id or client item) and `judge(ids)` answers per item id { line, verdict }.
 */
export async function gearAdvisor(items) {
  const lua = await createEngine();
  const run = async (file, args) => {
    lua.global.set("__src", readFileSync(at(file), "utf8"));
    await lua.doString(`assert(load(__src, ${JSON.stringify(`@${file}`)}))(${args}); __src = nil`);
  };
  await lua.doString(`${CLIENT}\nTauracleData = {}\n__addon_ns = {}`);
  await run("addon/Tauracle_Data/Gear.lua", '"Tauracle_Data", {}');
  for (const file of FILES) await run(`addon/Tauracle/${file}`, '"Tauracle", __addon_ns');
  await lua.doString(`local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
ns.Sources = ns.SourceRegistry.New()
ns.Sources:Register(ns.SourceAdapters.Pawn)
ns.Sources:Register(ns.SourceAdapters.RestedXPWeights)
ns.Sources:Load()`);
  const given = new Set();
  const give = async (list) => {
    const fresh = list.filter((i) => !given.has(i.id));
    for (const i of fresh) given.add(i.id);
    if (fresh.length)
      await lua.doString(`for _, i in ipairs(${toLua(fresh)}) do __items[i.id] = i end`);
  };
  const known = (id) => {
    const row = items.get(id);
    if (!row) throw new Error(`the store has no gear item ${id}`);
    return clientItem(row);
  };
  return {
    async wear({ worn = {}, spec, ...who }) {
      const list = Object.values(worn).map((w) => (typeof w === "number" ? known(w) : w));
      await give(list);
      const links = Object.fromEntries(
        Object.keys(worn).map((slot, i) => [slot, `item:${list[i].id}::::::`]),
      );
      await lua.doString(`__who, __worn = ${toLua({ className: CLASS_NAME[who.classId], ...who })}, ${toLua(links)}
TauracleCharacter = { spec = ${spec} } __addon_ns.ItemReader.Reset()`);
    },
    async judge(ids) {
      await give(ids.map(known));
      await lua.doString(`__out = {}
for _, id in ipairs(${toLua(ids)}) do
  local v = Tauracle.Gear:EvaluateItem("item:" .. id .. "::::::")
  __out["i" .. id] = v and { line = (__addon_ns.GearTooltip.Line(v)), verdict = v }
end`);
      const out = await globalAsJson(lua, "__out");
      return new Map(ids.map((id) => [id, out[`i${id}`]]));
    },
    close: () => lua.global.close(),
  };
}
