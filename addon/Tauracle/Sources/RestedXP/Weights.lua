local _, ns = ...

local api = ns.ClientApi

local SAME = {
  STAT_SPELLDAMAGE = { "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_POWER_SHORT" },
  ITEM_MOD_SPELL_HEALING_DONE = { "ITEM_MOD_SPELL_HEALING_DONE_SHORT" },
  STAT_SPELLDAMAGE_ARCANE = { "ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_FIRE = { "ITEM_MOD_FIRE_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_NATURE = { "ITEM_MOD_NATURE_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_FROST = { "ITEM_MOD_FROST_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_SHADOW = { "ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT" },
  STAT_SPELLDAMAGE_HOLY = { "ITEM_MOD_HOLY_DAMAGE_DONE_SHORT" },
}
local RANGED = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }
local SPEED_KEY = {
  INVTYPE_2HWEAPON = "ITEM_MOD_CR_SPEED_SHORT_2H",
  INVTYPE_WEAPON = "ITEM_MOD_CR_SPEED_SHORT_MH",
  INVTYPE_WEAPONMAINHAND = "ITEM_MOD_CR_SPEED_SHORT_MH",
  INVTYPE_WEAPONOFFHAND = "ITEM_MOD_CR_SPEED_SHORT_OH",
  INVTYPE_RANGED = "ITEM_MOD_CR_SPEED_SHORT_RANGED",
  INVTYPE_RANGEDRIGHT = "ITEM_MOD_CR_SPEED_SHORT_RANGED",
  INVTYPE_THROWN = "ITEM_MOD_CR_SPEED_SHORT_RANGED",
}

local function names(specs, name)
  for spec in specs:gmatch("[^/]+") do
    if spec == name or spec:sub(1, #name + 1) == name .. " " then return true end
  end
  return false
end

local function setOf(kind)
  local class, level = api.PlayerClass(), api.PlayerLevel()
  if not (class and level) then return nil end
  local scale = ns.Plan:Get().scale
  local name = scale and scale.name and scale.name:match("^[%a ]*%a")
  local classWide, named
  for _, set in ipairs(ns.RXPStatWeights or {}) do
    if set.class == class and set.kind == kind and level >= set.min and level <= set.max then
      if not set.spec then classWide = set end
      if set.spec and name and names(set.spec, name) then named = set end
    end
  end
  return classWide or named
end

local function currentSet() return ns.Plan:Safe() and setOf("Hardcore") or setOf("Speedrun") end

local function amount(item, key)
  local stats = item.stats or {}
  local dps = (item.weapon and item.weapon.speed and item.weapon.speed > 0)
      and (item.weapon.min + item.weapon.max) / item.weapon.speed / 2
    or stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT
  if key == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then return (not RANGED[item.equipLoc]) and dps or nil end
  if key == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT_RANGED" then return RANGED[item.equipLoc] and dps or nil end
  if SPEED_KEY[item.equipLoc] == key then return item.weapon and item.weapon.speed end
  for _, k in ipairs(SAME[key] or { key }) do
    if type(stats[k]) == "number" then return stats[k] end
  end
  return nil
end

local LevelingValue = {}

function LevelingValue:Score(item)
  local set = currentSet()
  if not set then return nil end
  local total = 0
  for key, weight in pairs(set.weights) do
    total = total + weight * (amount(item, key) or 0)
  end
  return total
end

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
    if count == 0 then return false, "no RestedXP stat weights in Tauracle_Data (node tools/data.mjs)" end
    return true, "sets=" .. count
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Weights.lua")
