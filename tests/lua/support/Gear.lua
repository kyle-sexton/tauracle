local _, ns = ...
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local api = ns.ClientApi
api.Now = function() return 1 end
api.PlayerName = function() return "Turok" end
api.InCombat = function() return false end

local IGNORE = -1000000
ns.PawnScales = {
  [11] = { [2] = { Strength = 2, Agility = 1, Stamina = 0.5, MeleeDps = 4, IsWand = IGNORE }, [3] = { Stamina = 1 } },
  [3] = { [2] = { Agility = 1, MeleeDps = 2, RangedDps = 6 } },
  [1] = { [2] = { Strength = 2, MeleeDps = 4, MeleeMinDamage = 1, MeleeMaxDamage = 1 } },
  [7] = { [1] = { Strength = 1, MeleeDps = 3, IsOffHand = IGNORE } },
  [8] = { [3] = { Intellect = 1 } },
  [4] = {
    [2] = { Agility = 1, MeleeDps = 6, IsOffHand = IGNORE },
    [0] = { Agility = 1, MeleeDps = 1, MeleeSpeed = -20, SpeedBaseline = 2, IsShield = IGNORE },
  },
}
local ANY_ARMOR, ANY_WEAPON = { 0, 1, 2, 3, 4, 6 }, { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 15, 16, 18, 19 }
local function plan(class, spec, name, armor)
  return {
    scale = { class = class, spec = spec, name = name },
    usable = { armor = armor or ANY_ARMOR, weapons = ANY_WEAPON },
    sourcePriority = { ItemValue = { Score = { "Pawn" } } },
  }
end
ns.GeneratedPlan = {
  defaults = { [11] = 2, [3] = 2, [1] = 2, [7] = 1, [8] = 3, [4] = 2 },
  plans = {
    [11] = { [2] = plan(11, 2, "Feral (Damage)", { 0, 1, 2, 8 }), [3] = plan(11, 3, "Feral (Tank)", { 0, 1, 2 }) },
    [3] = { [2] = plan(3, 2, "Marksmanship") },
    [1] = { [2] = plan(1, 2, "Fury") },
    [7] = { [1] = plan(7, 1, "Enhancement", { 0, 2, 3, 6 }) },
    [8] = { [3] = plan(8, 3, "Frost", { 0, 1 }) },
    [4] = { [2] = plan(4, 2, "Combat", { 0, 1, 2 }) },
  },
}

local CLASS = { [11] = "DRUID", [3] = "HUNTER", [1] = "WARRIOR", [7] = "SHAMAN", [8] = "MAGE", [4] = "ROGUE" }
local player = { classId = 11, level = 30, dualWields = true, skills = {}, knows = {}, sellPrice = {} }
api.PlayerClassId = function() return player.classId end
api.PlayerClass = function() return CLASS[player.classId] end
api.PlayerClassName = function() return (CLASS[player.classId]:lower():gsub("^%l", string.upper)) end
api.PlayerLevel = function() return player.level end
api.CanDualWield = function() return player.dualWields end
api.SkillRank = function(line) return player.skills[line] end
api.KnowsSpell = function(id) return player.knows[id] == true end

local A, W = 4, 2
local items = {
  [1] = { name = "Chest", loc = "INVTYPE_CHEST", class = A, sub = 2, stats = { ITEM_MOD_AGILITY_SHORT = 4 } },
  [2] = {
    name = "Better Chest",
    loc = "INVTYPE_CHEST",
    class = A,
    sub = 2,
    stats = { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 3 },
  },
  [3] = { name = "Mail Chest", loc = "INVTYPE_CHEST", class = A, sub = 3, stats = { ITEM_MOD_STRENGTH_SHORT = 50 } },
  [4] = {
    name = "Staff",
    loc = "INVTYPE_2HWEAPON",
    class = W,
    sub = 10,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10.5 },
  },
  [5] = { name = "Potion", loc = "", class = 0, sub = 1, stats = {} },
  [6] = {
    name = "Later Chest",
    loc = "INVTYPE_CHEST",
    class = A,
    sub = 2,
    stats = { ITEM_MOD_AGILITY_SHORT = 6 },
    min = 35,
  },
  [10] = { name = "Neck", loc = "INVTYPE_NECK", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 100 } },
  [11] = { name = "Neck +0.4%", loc = "INVTYPE_NECK", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 100.4 } },
  [12] = { name = "Neck +0.6%", loc = "INVTYPE_NECK", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 100.6 } },
  [20] = { name = "Ring A", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 20 } },
  [21] = { name = "Ring B", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 10 } },
  [22] = { name = "Ring C", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 15 } },
  [23] = { name = "Ring D", loc = "INVTYPE_FINGER", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 9 } },
  [30] = { name = "Trinket", loc = "INVTYPE_TRINKET", class = A, sub = 0, stats = { ITEM_MOD_AGILITY_SHORT = 50 } },
  [40] = {
    name = "Unloaded Boots",
    loc = "INVTYPE_FEET",
    class = A,
    sub = 2,
    stats = { ITEM_MOD_AGILITY_SHORT = 5 },
    unloaded = true,
  },
  [41] = {
    name = "Unloaded Cloak",
    loc = "INVTYPE_CLOAK",
    class = A,
    sub = 1,
    stats = { ITEM_MOD_AGILITY_SHORT = 1 },
    unloaded = true,
  },
  [42] = { name = "Cloak", loc = "INVTYPE_CLOAK", class = A, sub = 1, stats = { ITEM_MOD_AGILITY_SHORT = 5 } },
  [43] = { name = "Cloth Robe", loc = "INVTYPE_ROBE", class = A, sub = 1, stats = { ITEM_MOD_STRENGTH_SHORT = 5 } },
  [45] = {
    name = "Wand",
    loc = "INVTYPE_RANGEDRIGHT",
    class = W,
    sub = 19,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20 },
  },
  [50] = {
    name = "Gun",
    loc = "INVTYPE_RANGEDRIGHT",
    class = W,
    sub = 3,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 7.5 },
  },
  [51] = { name = "Bow", loc = "INVTYPE_RANGED", class = W, sub = 2, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 } },
  [52] = {
    name = "Throwing Axe",
    loc = "INVTYPE_THROWN",
    class = W,
    sub = 16,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 4 },
  },
  [53] = {
    name = "Crossbow",
    loc = "INVTYPE_RANGEDRIGHT",
    class = W,
    sub = 18,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 6 },
  },
  [55] = { name = "Hunter Mail", loc = "INVTYPE_CHEST", class = A, sub = 3, stats = { ITEM_MOD_AGILITY_SHORT = 9 } },
  [60] = {
    name = "Greatsword",
    loc = "INVTYPE_2HWEAPON",
    class = W,
    sub = 8,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10 },
  },
  [61] = {
    name = "Sword",
    loc = "INVTYPE_WEAPON",
    class = W,
    sub = 7,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20 },
  },
  [62] = { name = "Mace", loc = "INVTYPE_WEAPON", class = W, sub = 4, stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 } },
  [63] = {
    name = "Poleaxe",
    loc = "INVTYPE_2HWEAPON",
    class = W,
    sub = 1,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 30 },
  },
  [64] = {
    name = "Ranged Sword",
    loc = "INVTYPE_WEAPON",
    class = W,
    sub = 7,
    stats = {},
    lines = { { left = "Ranged Sword" }, { left = "10 - 20 Damage", right = "Speed 2.00" } },
  },
  [65] = {
    name = "Off-hand Blade",
    loc = "INVTYPE_WEAPONOFFHAND",
    class = W,
    sub = 7,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 20 },
  },
  [66] = { name = "Shield", loc = "INVTYPE_SHIELD", class = A, sub = 6, stats = { ITEM_MOD_STRENGTH_SHORT = 1 } },
  [67] = {
    name = "Slow Sword",
    loc = "INVTYPE_WEAPON",
    class = W,
    sub = 7,
    stats = {},
    lines = { { left = "27 - 33 Damage", right = "Speed 3.00" } },
  },
  [68] = {
    name = "Fast Dagger",
    loc = "INVTYPE_WEAPON",
    class = W,
    sub = 15,
    stats = {},
    lines = { { left = "10 - 14 Damage", right = "Speed 1.50" } },
  },
  [69] = {
    name = "Left Blade",
    loc = "INVTYPE_WEAPONOFFHAND",
    class = W,
    sub = 7,
    stats = {},
    lines = { { left = "8 - 10 Damage", right = "Speed 1.50" } },
  },
  [80] = {
    name = "Hunter Cape",
    loc = "INVTYPE_CLOAK",
    class = A,
    sub = 1,
    stats = { ITEM_MOD_AGILITY_SHORT = 9 },
    lines = { { left = "Classes: Hunter, Rogue" } },
  },
  [81] = {
    name = "Green Goggles",
    loc = "INVTYPE_HEAD",
    class = A,
    sub = 1,
    stats = { ITEM_MOD_AGILITY_SHORT = 9 },
    lines = { { left = "Requires Engineering (150)" } },
  },
  [82] = {
    name = "Outrider's Ring",
    loc = "INVTYPE_FINGER",
    class = A,
    sub = 0,
    stats = { ITEM_MOD_AGILITY_SHORT = 9 },
    lines = { { left = "Requires Warsong Outriders - Honored" } },
  },
  [83] = {
    name = "Gnomish Charm",
    loc = "INVTYPE_TRINKET",
    class = A,
    sub = 0,
    stats = {},
    lines = { { left = "Requires Engineering (150)" } },
  },
  [84] = {
    name = "Wrench",
    loc = "INVTYPE_WEAPON",
    class = W,
    sub = 4,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 50 },
    lines = { { left = "Requires Engineering (150)" } },
  },
  [85] = {
    name = "Sprocket",
    loc = "INVTYPE_HOLDABLE",
    class = A,
    sub = 0,
    stats = {},
    lines = { { left = "Requires Engineering (150)" }, { left = "Use: Throws a spark." } },
  },
  [87] = {
    name = "Maul",
    loc = "INVTYPE_2HWEAPON",
    class = W,
    sub = 5,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 30 },
  },
  [88] = {
    name = "Left Blade +0.04",
    loc = "INVTYPE_WEAPONOFFHAND",
    class = W,
    sub = 7,
    stats = { ITEM_MOD_AGILITY_SHORT = 0.04 },
    lines = { { left = "27 - 33 Damage", right = "Speed 3.00" } },
  },
  [89] = {
    name = "Left Blade +0.06",
    loc = "INVTYPE_WEAPONOFFHAND",
    class = W,
    sub = 7,
    stats = { ITEM_MOD_AGILITY_SHORT = 0.06 },
    lines = { { left = "27 - 33 Damage", right = "Speed 3.00" } },
  },
  [86] = {
    name = "Libram",
    loc = "INVTYPE_RELIC",
    class = A,
    sub = 7,
    stats = {},
    lines = { { left = "Classes: Paladin" } },
  },
  [70] = {
    name = "Proc Chest",
    loc = "INVTYPE_CHEST",
    class = A,
    sub = 2,
    stats = { ITEM_MOD_AGILITY_SHORT = 1 },
    lines = { { left = "Equip: When struck in combat has a 5% chance to heal you." } },
  },
  [71] = {
    name = "Suffix Chest",
    loc = "INVTYPE_CHEST",
    class = A,
    sub = 2,
    stats = {},
    lines = { { left = "<Random additional stats>" } },
  },
  [72] = {
    name = "Unique Ring",
    loc = "INVTYPE_FINGER",
    class = A,
    sub = 0,
    stats = { ITEM_MOD_AGILITY_SHORT = 8 },
    lines = { { left = "Unique" } },
  },
  [73] = {
    name = "Idol",
    loc = "INVTYPE_RELIC",
    class = A,
    sub = 8,
    stats = {},
    lines = { { left = "Equip: Reduces the mana cost of your shapeshifts by 40" } },
  },
  [74] = {
    name = "Weak Wand",
    loc = "INVTYPE_RANGEDRIGHT",
    class = W,
    sub = 19,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 15.2, ITEM_MOD_INTELLECT_SHORT = 5 },
  },
  [75] = {
    name = "Strong Wand",
    loc = "INVTYPE_RANGEDRIGHT",
    class = W,
    sub = 19,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 31 },
  },
  [76] = {
    name = "Orb",
    loc = "INVTYPE_HOLDABLE",
    class = A,
    sub = 0,
    stats = {},
    lines = { { left = "Use: Increase your run speed by 60% for 10 sec." } },
  },
  [77] = {
    name = "Proc Mace",
    loc = "INVTYPE_WEAPON",
    class = W,
    sub = 4,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 },
    lines = { { left = "Chance on hit: Wounds the target for 30 damage." } },
  },
  [78] = {
    name = "Suffix Blade",
    loc = "INVTYPE_WEAPONMAINHAND",
    class = W,
    sub = 7,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 },
    lines = { { left = "<Random additional stats>" } },
  },
  [79] = {
    name = "Proc Maul",
    loc = "INVTYPE_2HWEAPON",
    class = W,
    sub = 5,
    stats = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5 },
    lines = { { left = "Chance on hit: Wounds the target for 30 damage." } },
  },
}
local function link(id, enchant, suffix)
  return "item:" .. id .. ":" .. (enchant or "") .. "::::" .. ":" .. (suffix or "")
end
local function rec(l) return items[tonumber(l:match("item:(%d+)"))] end
api.ItemInfo = function(l)
  local r = rec(l)
  return r and { itemId = tonumber(l:match("item:(%d+)")), equipLoc = r.loc, classId = r.class, subclassId = r.sub }
end
api.ItemLoaded = function(l) return not rec(l).unloaded end
api.ItemStats = function(l)
  local out = {}
  for k, v in pairs(rec(l).stats) do
    out[k] = v
  end
  if l:match("^item:%d+:55:") then out.ITEM_MOD_STAMINA_SHORT = (out.ITEM_MOD_STAMINA_SHORT or 0) + 10 end
  return out
end
api.ItemTooltipLines = function(l) return rec(l).lines or {} end
api.ItemTextFormats = function() return {} end
api.ItemName = function(l) return rec(l).name end
api.ItemMinLevel = function(l) return not rec(l).unloaded and (rec(l).min or 0) or nil end
api.ItemSellPrice = function(l) return player.sellPrice[tonumber(l:match("item:(%d+)"))] end
local equipped = {}
api.EquippedLink = function(slot) return equipped[slot] end
local function wear(set)
  equipped = {}
  for slot, id in pairs(set) do
    equipped[slot] = type(id) == "string" and id or link(id)
  end
  ns.ItemReader.Reset()
end

TauracleJournal, TauracleCharacter = nil, nil
ns.Journal:Init()
ns.RXPStatWeights = {
  {
    class = "DRUID",
    kind = "Speedrun",
    min = 1,
    max = 60,
    title = "Druid Speedrun 1-60",
    weights = { ITEM_MOD_STRENGTH_SHORT = 10 },
  },
  {
    class = "ROGUE",
    kind = "Speedrun",
    min = 1,
    max = 60,
    title = "Rogue Speedrun 1-60",
    weights = { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1 },
  },
}
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.Pawn)
registry:Register(ns.SourceAdapters.RestedXPWeights)
registry:Load()
ns.Sources = registry
local G = Tauracle.Gear
local function as(class, lvl)
  player.classId, player.level = class, lvl or 30
  ns.ItemReader.Reset()
end
local function judge(id) return G:EvaluateItem(link(id)) end

ns.TestGear = {
  player = player,
  link = link,
  wear = wear,
  as = as,
  judge = judge,
}
