-- ItemValue over Pawn's Forever stat scales (vendored as data: ns.PawnScales[classId][specId]).
-- The plan names the scale for the character; this adapter turns item stats into one score.
local _, ns = ...

-- Item stat keys the game returns -> Pawn's stat names.
local STAT = {
  ITEM_MOD_STRENGTH_SHORT = "Strength",
  ITEM_MOD_AGILITY_SHORT = "Agility",
  ITEM_MOD_STAMINA_SHORT = "Stamina",
  ITEM_MOD_INTELLECT_SHORT = "Intellect",
  ITEM_MOD_SPIRIT_SHORT = "Spirit",
  ITEM_MOD_ATTACK_POWER_SHORT = "Ap",
  ITEM_MOD_FERAL_ATTACK_POWER_SHORT = "FeralAp",
  ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "MeleeDps",
  ITEM_MOD_CRIT_RATING_SHORT = "CritRating",
  ITEM_MOD_HIT_RATING_SHORT = "HitRating",
  ITEM_MOD_HASTE_RATING_SHORT = "HasteRating",
  ITEM_MOD_MANA_REGENERATION_SHORT = "Mp5",
  ITEM_MOD_SPELL_POWER_SHORT = "SpellDamage",
  RESISTANCE0_NAME = "Armor",
}

local ItemValue = {}

--- Score for raw item stats on the plan's scale, or nil when the plan names no Pawn scale.
function ItemValue:Score(stats)
  local scale = ns.Plan:Get().scale
  local weights = scale and ns.PawnScales and ns.PawnScales[scale.class] and ns.PawnScales[scale.class][scale.spec]
  if not weights then return nil end
  local total = 0
  for key, value in pairs(stats) do
    local weight = weights[STAT[key]]
    if weight and weight > 0 then total = total + weight * value end
  end
  return total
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
