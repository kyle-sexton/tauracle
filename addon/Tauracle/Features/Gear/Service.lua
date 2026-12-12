local _, ns = ...

local api = ns.ClientApi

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
local THRESHOLD = 1.005

local function contains(list, value)
  for _, v in ipairs(list or {}) do if v == value then return true end end
  return false
end

local function planAllows(info)
  local allowed = ns.Plan:Get().usable or {}
  if info.equipLoc == "INVTYPE_CLOAK" then return true end
  if info.classId == ARMOR then return contains(allowed.armor, info.subclassId) end
  if info.classId == WEAPON then return contains(allowed.weapons, info.subclassId) end
  return true
end

local function unenchanted(link) return ns.ItemReader.Unenchanted(link) end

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

--- The level from which the class counts the armor's type among its best, nil for a type it never wears
--- (Generated/Plan.lua bestArmor, from data/research/best-armor.json: class -> subclass id -> level).
local function bestArmorFrom(info)
  if info.classId ~= ARMOR or info.subclassId < 1 or info.subclassId > 4 then return 1 end
  local best = ns.GeneratedPlan and ns.GeneratedPlan.bestArmor
  local from = best and best[api.PlayerClass()]
  if not from then return 1 end
  return from[info.subclassId]
end

local function judge(verdict, better, from)
  if better and from > (api.PlayerLevel() or 1) then verdict.fromLevel = from else verdict.isUpgrade = better end
  return verdict
end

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

function Gear:EvaluateItem(link)
  local info = api.ItemInfo(link)
  if not (info and SLOTS[info.equipLoc]) then return nil end
  local plan = ns.Plan:Get()
  local verdict = { itemId = info.itemId, scale = plan.scale and plan.scale.name, usable = planAllows(info), isUpgrade = false }
  local item, required = ns.ItemReader.Read(unenchanted(link)), api.ItemMinLevel(link)
  if not (item and required) then verdict.pending = true return verdict end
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
  local armorFrom = bestArmorFrom(info)
  if not armorFrom then verdict.wrongArmor = true return verdict end
  if armorFrom > (api.PlayerLevel() or 1) then verdict.wrongArmor = true end
  if wrongHandedness(info.equipLoc) then verdict.wrongHand = true return verdict end
  local from = math.max(required, armorFrom)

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
    return judge(verdict, answer.value > 0, from)
  end
  local weakest = held[1]
  for _, h in ipairs(held) do if h.value < weakest.value then weakest = h end end
  verdict.equippedScore, verdict.versus = weakest.value, api.ItemName(weakest.link)
  if weakest.value > 0 then verdict.percent = (answer.value - weakest.value) / weakest.value end
  return judge(verdict, answer.value > weakest.value * THRESHOLD, from)
end

local function beats(v, gain, advice)
  if not advice.best then return true end
  if (v.fromLevel == nil) ~= (advice.bestFrom == nil) then return v.fromLevel == nil end
  return gain > advice.bestGain
end

function Gear:AdviseRewards(questId, links)
  local advice = { questId = questId, upgrades = {}, trinkets = {} }
  local priciest, price = nil, 0
  for index, link in ipairs(links) do
    local v = self:EvaluateItem(link)
    if v and v.trinket then advice.trinkets[#advice.trinkets + 1] = index end
    if v and (v.isUpgrade or v.fromLevel) then
      local gain = v.percent or math.huge
      advice.upgrades[#advice.upgrades + 1] = { index = index, itemId = v.itemId, percent = v.percent }
      if beats(v, gain, advice) then advice.best, advice.bestGain, advice.bestFrom = index, gain, v.fromLevel end
    end
    local sells = api.ItemSellPrice(link) or 0
    if sells > price then priciest, price = index, sells end
  end
  if #advice.upgrades == 0 and #advice.trinkets == 0 then advice.vendor = priciest end
  ns.Journal:Append("reward-pick", "quest:" .. tostring(questId), {
    best = advice.best, bestFrom = advice.bestFrom, upgrades = #advice.upgrades, vendor = advice.vendor, trinkets = #advice.trinkets,
  })
  return advice
end

ns.Facade:Register("Gear", Gear)
ns.Boot:Step("Features\\Gear\\Service.lua")
