-- LevelingValue over RestedXP's level-banded leveling weights (vendored as data: ns.RXPStatWeights, by
-- tools/vendor.mjs). The set is the one for the player's class, level band and goal (Hardcore when the character
-- follows the survival route, else Speedrun) and the plan's spec; RestedXP's code never loads.
local _, ns = ...

local api = ns.ClientApi

-- RestedXP weight keys that are not the game's item stat keys -> the keys the item reader fills.
local SAME = {
  STAT_SPELLDAMAGE = { "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_POWER_SHORT" },
  ITEM_MOD_SPELL_HEALING_DONE = { "ITEM_MOD_SPELL_HEALING_DONE_SHORT" },
  STAT_SPELLDAMAGE_ARCANE = { "ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT" }, STAT_SPELLDAMAGE_FIRE = { "ITEM_MOD_FIRE_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_NATURE = { "ITEM_MOD_NATURE_DAMAGE_DONE_SHORT" }, STAT_SPELLDAMAGE_FROST = { "ITEM_MOD_FROST_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_SHADOW = { "ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT" }, STAT_SPELLDAMAGE_HOLY = { "ITEM_MOD_HOLY_DAMAGE_DONE_SHORT" },
}
local RANGED = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }
local SPEED_KEY = { INVTYPE_2HWEAPON = "ITEM_MOD_CR_SPEED_SHORT_2H", INVTYPE_WEAPON = "ITEM_MOD_CR_SPEED_SHORT_MH",
  INVTYPE_WEAPONMAINHAND = "ITEM_MOD_CR_SPEED_SHORT_MH", INVTYPE_WEAPONOFFHAND = "ITEM_MOD_CR_SPEED_SHORT_OH",
  INVTYPE_RANGED = "ITEM_MOD_CR_SPEED_SHORT_RANGED", INVTYPE_RANGEDRIGHT = "ITEM_MOD_CR_SPEED_SHORT_RANGED", INVTYPE_THROWN = "ITEM_MOD_CR_SPEED_SHORT_RANGED" }

--- The weight set for the player now, or nil: class-wide when RestedXP has one, else the spec the plan's scale
--- name starts with ("Feral (Damage)" -> "Feral Combat"), else the first by name.
local function currentSet()
  local class, level = api.PlayerClass(), api.PlayerLevel()
  if not (class and level) then return nil end
  local kind = ns.Plan:Safe() and "Hardcore" or "Speedrun"
  local scale = ns.Plan:Get().scale
  local word = scale and scale.name and scale.name:match("^(%a+)")
  local classWide, named, first
  for _, set in ipairs(ns.RXPStatWeights or {}) do
    if set.class == class and set.kind == kind and level >= set.min and level <= set.max then
      if not set.spec then classWide = set end
      if set.spec and word and set.spec:match("^(%a+)") == word then named = set end
      if set.spec and (not first or set.spec < first.spec) then first = set end
    end
  end
  return classWide or named or first
end

local function amount(item, key)
  local stats = item.stats or {}
  local dps = (item.weapon and item.weapon.speed and item.weapon.speed > 0)
    and (item.weapon.min + item.weapon.max) / item.weapon.speed / 2 or stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT
  if key == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then return (not RANGED[item.equipLoc]) and dps or nil end
  if key == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT_RANGED" then return RANGED[item.equipLoc] and dps or nil end
  if SPEED_KEY[item.equipLoc] == key then return item.weapon and item.weapon.speed end
  for _, k in ipairs(SAME[key] or { key }) do
    if type(stats[k]) == "number" then return stats[k] end
  end
  return nil
end

local LevelingValue = {}

--- Score for an item on the player's leveling weights, or nil when none apply.
function LevelingValue:Score(item)
  local set = currentSet()
  if not set then return nil end
  local total = 0
  for key, weight in pairs(set.weights) do total = total + weight * (amount(item, key) or 0) end
  return total
end

--- The weight set's name for the tooltip ("Druid Speedrun 10-19 Feral Combat").
function LevelingValue:Label()
  local set = currentSet()
  return set and (set.title .. (set.spec and (" " .. set.spec) or ""))
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.RestedXPWeights = {
  id = "RestedXPWeights",
  trust = "verified",
  provides = { LevelingValue = LevelingValue },
  probe = function()
    local count = #(ns.RXPStatWeights or {})
    if count == 0 then return false, "no RestedXP stat weights vendored" end
    return true, "sets=" .. count
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Weights.lua")
