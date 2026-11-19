-- Reads an item for the Gear slice: { link, itemId, equipLoc, classId, subclassId, stats, weapon }.
-- `stats` holds the game's item stat keys (ITEM_MOD_*); the tooltip lines add what that API leaves out: weapon damage
-- range and speed (`weapon`), and "Equip:" bonuses under the key the game would use, only when the key is missing.
local _, ns = ...

local api = ns.ClientApi

local SPELL_DAMAGE, HEALING = "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE_SHORT"
local RESISTS = { "RESISTANCE2_NAME", "RESISTANCE3_NAME", "RESISTANCE4_NAME", "RESISTANCE5_NAME", "RESISTANCE6_NAME" }
local SCHOOL = {
  Fire = "ITEM_MOD_FIRE_DAMAGE_DONE_SHORT", Frost = "ITEM_MOD_FROST_DAMAGE_DONE_SHORT", Shadow = "ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT",
  Nature = "ITEM_MOD_NATURE_DAMAGE_DONE_SHORT", Arcane = "ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT", Holy = "ITEM_MOD_HOLY_DAMAGE_DONE_SHORT",
}
-- Keys the game may report one bonus under: a bonus counts as present when any of them is.
local SAME = {
  ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = { "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_POWER_SHORT" },
  ITEM_MOD_POWER_REGEN0_SHORT = { "ITEM_MOD_POWER_REGEN0_SHORT", "ITEM_MOD_MANA_REGENERATION_SHORT" },
}

-- English "Equip:" texts of the Forever client (enUS); other locales read only what the stat API returns.
local NUMBER = "([%d%.]+)"
local EQUIP = {
  { "^Equip: Increases healing done by spells and effects by up to " .. NUMBER .. "%.$", { HEALING } },
  { "^Equip: Increases healing done by magical spells and effects by up to " .. NUMBER .. "%.$", { HEALING } },
  { "^Equip: Increases damage and healing done by magical spells and effects by up to " .. NUMBER .. "%.$", { SPELL_DAMAGE, HEALING } },
  { "^Equip: Increases damage done by magical spells and effects by up to " .. NUMBER .. "%.$", { SPELL_DAMAGE } },
  { "^Equip: Improves your chance to hit with all spells and attacks by " .. NUMBER .. "%%%.$", { "ITEM_MOD_HIT_RATING_SHORT" } },
  { "^Equip: Improves your chance to hit by " .. NUMBER .. "%%%.$", { "ITEM_MOD_HIT_RATING_SHORT" } },
  { "^Equip: Improves your chance to hit with spells by " .. NUMBER .. "%%%.$", { "ITEM_MOD_HIT_SPELL_RATING_SHORT" } },
  { "^Equip: Improves your chance to get a critical strike with all spells and attacks by " .. NUMBER .. "%%%.$", { "ITEM_MOD_CRIT_RATING_SHORT" } },
  { "^Equip: Improves your chance to get a critical strike by " .. NUMBER .. "%%%.$", { "ITEM_MOD_CRIT_RATING_SHORT" } },
  { "^Equip: Improves your chance to get a critical strike with spells by " .. NUMBER .. "%%%.$", { "ITEM_MOD_CRIT_SPELL_RATING_SHORT" } },
  { "^Equip: Increases your attack speed and casting speed by " .. NUMBER .. "%%%.$", { "ITEM_MOD_HASTE_RATING_SHORT" } },
  { "^Equip: Reduces chance to be Dodged or Parried by " .. NUMBER .. "%%%.$", { "ITEM_MOD_EXPERTISE_RATING_SHORT" } },
  { "^Equip: Your spells pierce " .. NUMBER .. " Magical Resistance%.$", { "ITEM_MOD_SPELL_PENETRATION_SHORT" } },
  { "^Equip: Decreases the magical resistances of your spell targets by " .. NUMBER .. "%.$", { "ITEM_MOD_SPELL_PENETRATION_SHORT" } },
  { "^Equip: Increases the [Bb]lock [Vv]alue of your shield by " .. NUMBER .. "%.$", { "ITEM_MOD_BLOCK_VALUE_SHORT" } },
  { "^Equip: Increased Defense %+" .. NUMBER .. "%.$", { "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT" } },
  { "^Equip: Increases your chance to dodge an attack by " .. NUMBER .. "%%%.$", { "ITEM_MOD_DODGE_RATING_SHORT" } },
  { "^Equip: Increases your chance to parry an attack by " .. NUMBER .. "%%%.$", { "ITEM_MOD_PARRY_RATING_SHORT" } },
  { "^Equip: Increases your chance to block attacks with a shield by " .. NUMBER .. "%%%.$", { "ITEM_MOD_BLOCK_RATING_SHORT" } },
  { "^Equip: Restores " .. NUMBER .. " mana per 5 sec%.$", { "ITEM_MOD_POWER_REGEN0_SHORT" } },
  { "^Equip: Restores " .. NUMBER .. " health per 5 sec%.$", { "ITEM_MOD_HEALTH_REGEN_SHORT" } },
  { "^Equip: %+" .. NUMBER .. " Attack Power%.$", { "ITEM_MOD_ATTACK_POWER_SHORT" } },
  { "^Equip: %+" .. NUMBER .. " ranged Attack Power%.$", { "ITEM_MOD_RANGED_ATTACK_POWER_SHORT" } },
  { "^Equip: %+" .. NUMBER .. " Attack Power in Cat, Bear, Dire Bear, and Moonkin forms only%.$", { "ITEM_MOD_FERAL_ATTACK_POWER_SHORT" } },
  { "^%+" .. NUMBER .. " All Resistances$", RESISTS },
}
local SCHOOL_DAMAGE = "^Equip: Increases damage done by (%a+) spells and effects by up to " .. NUMBER .. "%.$"

local DEFAULT_FORMATS = { damage = "%s - %s Damage", singleDamage = "%s Damage", schoolDamage = "%s - %s %s Damage", speed = "Speed" }

-- A game format string ("%s - %s Damage") as an anchored Lua pattern; `captures` lists each placeholder's pattern.
local function toPattern(format, captures)
  local marked = format:gsub("%%%d?%$?[sd]", "\1")
  marked = marked:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
  local i = 0
  return "^" .. marked:gsub("\1", function() i = i + 1 return captures[i] end) .. "$"
end

-- "1,80" is a decimal comma (weapon speeds have two decimals); "1,234" groups thousands.
local function number(text)
  if not text then return nil end
  if text:match("^%d+,%d%d?$") then return tonumber((text:gsub(",", "."))) end
  return tonumber((text:gsub(",", "")))
end

local function patternsFor(formats)
  local f = {}
  for k, v in pairs(DEFAULT_FORMATS) do f[k] = (formats and formats[k]) or v end
  return {
    damage = toPattern(f.damage, { "([%d%.,]+)", "([%d%.,]+)" }),
    schoolDamage = toPattern(f.schoolDamage, { "([%d%.,]+)", "([%d%.,]+)", "%a+" }),
    singleDamage = toPattern(f.singleDamage, { "([%d%.,]+)" }),
    speed = "^" .. f.speed:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") .. " ([%d%.,]+)$",
  }
end

local function present(stats, key)
  for _, k in ipairs(SAME[key] or { key }) do if stats[k] ~= nil then return true end end
  return false
end

local ItemReader = {}

--- Adds to `stats` (game stat keys) what the tooltip `lines` show and the stat API left out; returns the weapon
--- { min, max, speed } when the lines carry a damage range and speed. `formats` are ClientApi.ItemTextFormats().
function ItemReader.FromLines(lines, stats, formats)
  local p = patternsFor(formats)
  local found, weapon = {}, {}
  for _, line in ipairs(lines or {}) do
    local left, right = line.left or "", line.right or ""
    local lo, hi = left:match(p.damage)
    if not lo then lo, hi = left:match(p.schoolDamage) end
    if not lo then lo = left:match(p.singleDamage) hi = lo end
    if lo and not weapon.min then weapon.min, weapon.max = number(lo), number(hi) end
    local speed = right:match(p.speed)
    if speed then weapon.speed = number(speed) end
    for _, row in ipairs(EQUIP) do
      local value = left:match(row[1])
      if value then
        for _, key in ipairs(row[2]) do found[key] = (found[key] or 0) + number(value) end
        break
      end
    end
    local school, amount = left:match(SCHOOL_DAMAGE)
    if school and SCHOOL[school] then found[SCHOOL[school]] = (found[SCHOOL[school]] or 0) + number(amount) end
  end
  for key, value in pairs(found) do
    if not present(stats, key) then stats[key] = value end
  end
  if weapon.min and weapon.speed then return weapon end
  return nil
end

local cache = {}

--- The item for `link`, or nil while the game has not loaded it (no verdict until it does). Cached per link.
function ItemReader.Read(link)
  if cache[link] then return cache[link] end
  local info = api.ItemInfo(link)
  if not info or not api.ItemLoaded(link) then return nil end
  local stats = api.ItemStats(link)
  if not stats then return nil end
  local item = { link = link, itemId = info.itemId, equipLoc = info.equipLoc, classId = info.classId, subclassId = info.subclassId, stats = stats }
  item.weapon = ItemReader.FromLines(api.ItemTooltipLines(link), stats, api.ItemTextFormats())
  cache[link] = item
  return item
end

--- The link without its enchant and gems, so neither side of a comparison counts them.
function ItemReader.Unenchanted(link)
  return (link:gsub("(item:%-?%d+):%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*", "%1:::::"))
end

--- The stats the Gear slice scores for a read item: the game's keys plus the tooltip's Equip bonuses, and for a
--- weapon MIN_DAMAGE, MAX_DAMAGE, SPEED and DPS. A copy, so the cached item stays as read.
function ItemReader.Scored(item)
  local out = {}
  for k, v in pairs(item.stats) do out[k] = v end
  local w = item.weapon
  if w then
    out.MIN_DAMAGE, out.MAX_DAMAGE, out.SPEED = w.min, w.max, w.speed
    if w.speed > 0 then out.DPS = (w.min + w.max) / 2 / w.speed end
  end
  return out
end

--- Forgets cached items (a spec's tests reuse links with new stats).
function ItemReader.Reset() cache = {} end

ns.ItemReader = ItemReader
ns.Boot:Step("Features\\Gear\\ItemReader.lua")
