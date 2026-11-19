-- Gear slice: is this item an upgrade for the character's plan, and which quest rewards to mark.
-- Ports it reads (implemented by Sources/*): ItemValue Score(item) -> number?, CanUse(item) -> boolean?,
-- CanDualWield() -> boolean?; LevelingValue Score(item) -> number? when the player picks leveling weights.
-- The comparison follows Pawn's observed rules (deep dive Pawn.md 1.7). It advises only: it never equips, selects or loots.
local _, ns = ...

local api = ns.ClientApi

-- Equip location -> the inventory slots it competes for.
local SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
  INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
  INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_SHIELD = { 17 },
  INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
local ONE_HAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local MAIN_HAND, OFF_HAND = 16, 17
local ARMOR, WEAPON = 4, 2
-- An upgrade must beat what it replaces by at least 0.5%, so rounding never reads as an upgrade.
local THRESHOLD = 1.005
-- Forever: plate (warriors, paladins) and mail (hunters, shamans) become the class's best armor at level 40.
local BEST_ARMOR_LEVEL = 40

local function contains(list, value)
  for _, v in ipairs(list or {}) do if v == value then return true end end
  return false
end

local function planAllows(info)
  local allowed = ns.Plan:Get().usable or {}
  -- Every class wears cloaks, which the game files as cloth; a plan's armor list names what it wears elsewhere.
  if info.equipLoc == "INVTYPE_CLOAK" then return true end
  if info.classId == ARMOR then return contains(allowed.armor, info.subclassId) end
  if info.classId == WEAPON then return contains(allowed.weapons, info.subclassId) end
  return true
end

--- The link without its enchant and gems, so neither side of a comparison counts them.
local function unenchanted(link)
  return (link:gsub("(item:%-?%d+):%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*", "%1:::::"))
end

local function score(item)
  if ns.Features:IsOn("gearLevelingWeights") then
    local leveling = ns.Sources:Ask("LevelingValue", "Score", item)
    if leveling then return leveling, true end
  end
  return ns.Sources:Ask("ItemValue", "Score", item), false
end

local function ask(method, ...)
  local answer = ns.Sources:Ask("ItemValue", method, ...)
  if answer == nil then return nil end
  return answer.value
end

--- False when the armor is a type the class grows into later (plate and mail before BEST_ARMOR_LEVEL).
local function bestArmorType(info)
  if info.classId ~= ARMOR or info.subclassId < 1 or info.subclassId > 4 then return true end
  local class, sub, level = api.PlayerClass(), info.subclassId, api.PlayerLevel() or 1
  if class == "MAGE" or class == "PRIEST" or class == "WARLOCK" then return sub == 1 end
  if class == "DRUID" or class == "ROGUE" then return sub <= 2 end
  if class == "HUNTER" or class == "SHAMAN" then return sub <= 2 or (sub == 3 and level >= BEST_ARMOR_LEVEL) end
  if class == "WARRIOR" or class == "PALADIN" then return sub ~= 4 or level >= BEST_ARMOR_LEVEL end
  return true
end

--- True when the weapon in hand rules this one out: no one-hander with a two-hander equipped, and the reverse.
local function wrongHandedness(equipLoc)
  if not (ONE_HAND[equipLoc] or equipLoc == "INVTYPE_2HWEAPON") then return false end
  local held = api.EquippedLink(MAIN_HAND) or api.EquippedLink(OFF_HAND)
  local info = held and api.ItemInfo(held)
  if not info then return false end
  if info.equipLoc == "INVTYPE_2HWEAPON" then return ONE_HAND[equipLoc] == true end
  return equipLoc == "INVTYPE_2HWEAPON"
end

local function slotsFor(equipLoc)
  if equipLoc == "INVTYPE_WEAPON" and ask("CanDualWield") == false then return { MAIN_HAND } end
  return SLOTS[equipLoc]
end

local Gear = {}

--- ItemVerdict for an equippable item, or nil for anything that is not gear. Fields: itemId, scale, usable,
--- isUpgrade, score, equippedScore, percent ((new - old) / old), versus (the compared item's name), and at most
--- one of pending (item data not loaded yet), trinket, equipped, wrongArmor, wrongHand, emptySlot.
function Gear:EvaluateItem(link)
  local info = api.ItemInfo(link)
  if not (info and SLOTS[info.equipLoc]) then return nil end
  local plan = ns.Plan:Get()
  local verdict = { itemId = info.itemId, scale = plan.scale and plan.scale.name, usable = planAllows(info), isUpgrade = false }
  local item = ns.ItemReader.Read(unenchanted(link))
  if not item then verdict.pending = true return verdict end
  local answer, leveling = score(item)
  if not answer then return verdict end
  verdict.score, verdict.provenance = answer.value, answer.provenance
  if leveling then
    local label = ns.Sources:Ask("LevelingValue", "Label")
    verdict.scale = label and label.value or verdict.scale
  end
  verdict.usable = verdict.usable and ask("CanUse", item) ~= false
  if info.equipLoc == "INVTYPE_TRINKET" then verdict.trinket = true return verdict end
  if not verdict.usable then return verdict end
  if not bestArmorType(info) then verdict.wrongArmor = true return verdict end
  if wrongHandedness(info.equipLoc) then verdict.wrongHand = true return verdict end

  local slots, held = slotsFor(info.equipLoc), {}
  for _, slot in ipairs(slots) do
    local link2 = api.EquippedLink(slot)
    if link2 then
      local other = ns.ItemReader.Read(unenchanted(link2))
      if not other then verdict.pending = true return verdict end
      if other.link == item.link then verdict.equipped = true return verdict end
      local value = score(other)
      held[#held + 1] = { value = value and value.value or 0, link = link2 }
    end
  end
  if #held < #slots then
    verdict.emptySlot, verdict.equippedScore = true, 0
    verdict.isUpgrade = answer.value > 0
    return verdict
  end
  local weakest = held[1]
  for _, h in ipairs(held) do if h.value < weakest.value then weakest = h end end
  verdict.equippedScore, verdict.versus = weakest.value, api.ItemName(weakest.link)
  verdict.isUpgrade = answer.value > weakest.value * THRESHOLD
  if weakest.value > 0 then verdict.percent = (answer.value - weakest.value) / weakest.value end
  return verdict
end

--- RewardAdvice for a quest's reward choices: every usable upgrade (index, percent), the best of them, the choice
--- that sells for most when none is an upgrade (never when a choice is a trinket), and the trinket choices.
function Gear:AdviseRewards(questId, links)
  local advice = { questId = questId, upgrades = {}, trinkets = {} }
  local priciest, price = nil, 0
  for index, link in ipairs(links) do
    local v = self:EvaluateItem(link)
    if v and v.trinket then advice.trinkets[#advice.trinkets + 1] = index end
    if v and v.isUpgrade then
      local gain = v.percent or math.huge
      advice.upgrades[#advice.upgrades + 1] = { index = index, itemId = v.itemId, percent = v.percent }
      if not advice.best or gain > advice.bestGain then advice.best, advice.bestGain = index, gain end
    end
    local sells = api.ItemSellPrice(link) or 0
    if sells > price then priciest, price = index, sells end
  end
  if #advice.upgrades == 0 and #advice.trinkets == 0 then advice.vendor = priciest end
  ns.Journal:Append("reward-pick", "quest:" .. tostring(questId), {
    best = advice.best, upgrades = #advice.upgrades, vendor = advice.vendor, trinkets = #advice.trinkets,
  })
  return advice
end

ns.Facade:Register("Gear", Gear)
ns.Boot:Step("Features\\Gear\\Service.lua")
