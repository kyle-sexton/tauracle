-- ItemValue over Pawn's Forever stat scales (vendored as data: ns.PawnScales[classId][specId], merged by
-- tools/vendor.mjs the way Pawn merges them at login). The plan names the scale for the character; this adapter turns
-- an item (Features/Gear/ItemReader.lua) into the stat names Pawn weighs and sums them.
local _, ns = ...

local IGNORE = -1000000

-- The game's item stat keys -> Pawn's stat names, as Pawn pairs them (UIStrings.lua:34-89 in the installed Pawn).
-- Spell hit, crit and haste keep their own names: the Forever scales fold them into hit, crit and haste, so an item
-- that reports both counts once, as in Pawn.
local STAT = {
  ITEM_MOD_STRENGTH_SHORT = "Strength", ITEM_MOD_AGILITY_SHORT = "Agility", ITEM_MOD_STAMINA_SHORT = "Stamina",
  ITEM_MOD_INTELLECT_SHORT = "Intellect", ITEM_MOD_SPIRIT_SHORT = "Spirit", RESISTANCE0_NAME = "Armor",
  ITEM_MOD_HIT_RATING_SHORT = "HitRating", ITEM_MOD_HIT_SPELL_RATING_SHORT = "SpellHitRating",
  ITEM_MOD_CRIT_RATING_SHORT = "CritRating", ITEM_MOD_CRIT_SPELL_RATING_SHORT = "SpellCritRating",
  ITEM_MOD_HASTE_RATING_SHORT = "HasteRating", ITEM_MOD_HASTE_SPELL_RATING_SHORT = "SpellHasteRating",
  ITEM_MOD_EXPERTISE_RATING_SHORT = "ExpertiseRating", ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT = "ArmorPenetration",
  ITEM_MOD_SPELL_PENETRATION_SHORT = "SpellPenetration",
  ITEM_MOD_ATTACK_POWER_SHORT = "Ap", ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "Rap", ITEM_MOD_FERAL_ATTACK_POWER_SHORT = "FeralAp",
  ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "SpellDamage", ITEM_MOD_SPELL_POWER_SHORT = "SpellDamage",
  ITEM_MOD_SPELL_HEALING_DONE_SHORT = "Healing",
  ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "DefenseRating", ITEM_MOD_DODGE_RATING_SHORT = "DodgeRating",
  ITEM_MOD_PARRY_RATING_SHORT = "ParryRating", ITEM_MOD_BLOCK_RATING_SHORT = "BlockRating",
  ITEM_MOD_BLOCK_VALUE_SHORT = "BlockValue",
  ITEM_MOD_POWER_REGEN0_SHORT = "Mp5", ITEM_MOD_MANA_REGENERATION_SHORT = "Mp5", ITEM_MOD_HEALTH_REGEN_SHORT = "Hp5",
  RESISTANCE2_NAME = "FireResist", RESISTANCE3_NAME = "NatureResist", RESISTANCE4_NAME = "FrostResist",
  RESISTANCE5_NAME = "ShadowResist", RESISTANCE6_NAME = "ArcaneResist",
  ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = "FireSpellDamage", ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = "ShadowSpellDamage",
  ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = "NatureSpellDamage", ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT = "ArcaneSpellDamage",
  ITEM_MOD_FROST_DAMAGE_DONE_SHORT = "FrostSpellDamage", ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = "HolySpellDamage",
}

-- Which slot-specific weapon stats an item's damage counts as, by where it is worn.
local WEAPON_SLOTS = {
  INVTYPE_WEAPONMAINHAND = { "MainHand", "Melee" }, INVTYPE_WEAPON = { "OneHand", "Melee" },
  INVTYPE_WEAPONOFFHAND = { "OffHand", "Melee" }, INVTYPE_2HWEAPON = { "TwoHand", "Melee" },
  INVTYPE_RANGED = { "Ranged" }, INVTYPE_RANGEDRIGHT = { "Ranged" }, INVTYPE_THROWN = { "Ranged" },
}
-- Item type markers a scale can rule out (an ignore weight means the class cannot use the item).
local SLOT_MARK = { INVTYPE_WEAPONOFFHAND = "IsOffHand", INVTYPE_HOLDABLE = "IsFrill", INVTYPE_SHIELD = "IsShield", INVTYPE_RELIC = "IsRelic" }
local WEAPON, ARMOR = 2, 4
local WEAPON_MARK = {
  [0] = "IsAxe", [1] = "Is2HAxe", [2] = "IsBow", [3] = "IsGun", [4] = "IsMace", [5] = "Is2HMace", [6] = "IsPolearm",
  [7] = "IsSword", [8] = "Is2HSword", [9] = "IsWarglaive", [10] = "IsStaff", [13] = "IsFist", [15] = "IsDagger",
  [16] = "IsThrown", [18] = "IsCrossbow", [19] = "IsWand",
}
local ARMOR_MARK = { [1] = "IsCloth", [2] = "IsLeather", [3] = "IsMail", [4] = "IsPlate", [6] = "IsShield" }

local function add(out, stat, value) if value then out[stat] = (out[stat] or 0) + value end end

--- The item as Pawn's stat names and amounts.
local function pawnStats(item)
  local out = {}
  for key, value in pairs(item.stats or {}) do
    if STAT[key] and type(value) == "number" then add(out, STAT[key], value) end
  end
  local w = item.weapon
  local dps = (w and w.speed and w.speed > 0) and (w.min + w.max) / w.speed / 2 or (item.stats or {}).ITEM_MOD_DAMAGE_PER_SECOND_SHORT
  local slots = WEAPON_SLOTS[item.equipLoc]
  if slots and dps then
    add(out, "Dps", dps)
    for _, prefix in ipairs(slots) do
      if prefix ~= "OffHand" or dps > 0 then
        add(out, prefix .. "Dps", dps)
        if w then
          add(out, prefix .. "Speed", w.speed)
          add(out, prefix .. "MinDamage", w.min)
          add(out, prefix .. "MaxDamage", w.max)
        end
      end
    end
    if w then add(out, "Speed", w.speed) add(out, "MinDamage", w.min) add(out, "MaxDamage", w.max) end
  end
  if SLOT_MARK[item.equipLoc] then out[SLOT_MARK[item.equipLoc]] = 1 end
  local mark = (item.classId == WEAPON and WEAPON_MARK[item.subclassId]) or (item.classId == ARMOR and ARMOR_MARK[item.subclassId])
  if mark then out[mark] = 1 end
  return out
end

local SPEEDS = { Speed = true, MeleeSpeed = true, MainHandSpeed = true, OffHandSpeed = true, OneHandSpeed = true, TwoHandSpeed = true, RangedSpeed = true }

local function weights()
  local scale = ns.Plan:Get().scale
  return scale and ns.PawnScales and ns.PawnScales[scale.class] and ns.PawnScales[scale.class][scale.spec]
end

local ItemValue = {}

--- Score for an item on the plan's scale (0 when the scale says the class can't use it), or nil with no Pawn scale.
function ItemValue:Score(item)
  local w = weights()
  if not w then return nil end
  local total = 0
  for stat, amount in pairs(pawnStats(item)) do
    local weight = w[stat]
    if weight then
      if weight <= IGNORE then return 0 end
      if SPEEDS[stat] and w.SpeedBaseline then amount = amount - w.SpeedBaseline end
      total = total + weight * amount
    end
  end
  return total
end

--- Whether the plan's scale lets the class use the item: false when the item carries a stat it ignores.
function ItemValue:CanUse(item)
  local w = weights()
  if not w then return nil end
  for stat in pairs(pawnStats(item)) do
    if w[stat] and w[stat] <= IGNORE then return false end
  end
  return true
end

--- Whether the plan's scale lets a one-hand weapon go in the off hand (Forever shamans and some tank scales cannot).
function ItemValue:CanDualWield()
  local w = weights()
  if not w then return nil end
  return not (w.IsOffHand and w.IsOffHand <= IGNORE)
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.Pawn = {
  id = "Pawn",
  trust = "verified",
  provides = { ItemValue = ItemValue },
  probe = function()
    local count = 0
    for _ in pairs(ns.PawnScales or {}) do count = count + 1 end
    if count == 0 then return false, "no Pawn scales vendored" end
    return true, "classes=" .. count
  end,
}
ns.Boot:Step("Sources\\Pawn\\Adapter.lua")
