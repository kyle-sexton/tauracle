local _, ns = ...

local api = ns.ClientApi

local SLOTS = {
  INVTYPE_HEAD = { 1 },
  INVTYPE_NECK = { 2 },
  INVTYPE_SHOULDER = { 3 },
  INVTYPE_CHEST = { 5 },
  INVTYPE_ROBE = { 5 },
  INVTYPE_WAIST = { 6 },
  INVTYPE_LEGS = { 7 },
  INVTYPE_FEET = { 8 },
  INVTYPE_WRIST = { 9 },
  INVTYPE_HAND = { 10 },
  INVTYPE_FINGER = { 11, 12 },
  INVTYPE_TRINKET = { 13, 14 },
  INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16, 17 },
  INVTYPE_2HWEAPON = { 16 },
  INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 },
  INVTYPE_HOLDABLE = { 17 },
  INVTYPE_SHIELD = { 17 },
  INVTYPE_RANGED = { 18 },
  INVTYPE_RANGEDRIGHT = { 18 },
  INVTYPE_THROWN = { 18 },
  INVTYPE_RELIC = { 18 },
}
local ONE_HAND = {
  INVTYPE_WEAPON = true,
  INVTYPE_WEAPONMAINHAND = true,
  INVTYPE_WEAPONOFFHAND = true,
  INVTYPE_SHIELD = true,
  INVTYPE_HOLDABLE = true,
}
local MAIN_HAND, OFF_HAND = 16, 17
local ARMOR, WEAPON = 4, 2
local WAND = 19
local WEAPON_SKILL = {
  [0] = { 44, "Axes" },
  [1] = { 172, "Two-Handed Axes" },
  [2] = { 45, "Bows" },
  [3] = { 46, "Guns" },
  [4] = { 54, "Maces" },
  [5] = { 160, "Two-Handed Maces" },
  [6] = { 229, "Polearms" },
  [7] = { 43, "Swords" },
  [8] = { 55, "Two-Handed Swords" },
  [10] = { 136, "Staves" },
  [13] = { 473, "Fist Weapons" },
  [15] = { 173, "Daggers" },
  [16] = { 176, "Thrown" },
  [18] = { 226, "Crossbows" },
  [WAND] = { 228, "Wands" },
}
local THRESHOLD = 0.005

local RANGED = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }
local MELEE =
  { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_2HWEAPON = true }
local ABILITIES = {
  { spell = 75, slots = RANGED, types = { 2, 3, 18 }, needs = "Auto Shot needs a bow, gun or crossbow" },
  { spell = 1329, slots = MELEE, types = { 15 }, needs = "Mutilate needs daggers" },
}

local PROFESSION = {
  Alchemy = 171,
  Blacksmithing = 164,
  Cooking = 185,
  Enchanting = 333,
  Engineering = 202,
  ["First Aid"] = 129,
  Fishing = 356,
  Herbalism = 182,
  Leatherworking = 165,
  Mining = 186,
  Skinning = 393,
  Tailoring = 197,
}

local function contains(list, value)
  for _, v in ipairs(list or {}) do
    if v == value then return true end
  end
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

local function bestArmorFrom(info)
  if info.classId ~= ARMOR or info.subclassId < 1 or info.subclassId > 4 then return 1 end
  local best = ns.GeneratedPlan and ns.GeneratedPlan.bestArmor
  local from = best and best[api.PlayerClass()]
  if not from then return 1 end
  return from[info.subclassId]
end

local function judge(verdict, better, from)
  if better and from > (api.PlayerLevel() or 1) then
    verdict.fromLevel = from
  else
    verdict.isUpgrade = better
  end
  return verdict
end

local function untrained(info)
  local skill = info.classId == WEAPON and WEAPON_SKILL[info.subclassId]
  if not skill or api.SkillRank(skill[1]) then return nil end
  for _, other in pairs(WEAPON_SKILL) do
    if api.SkillRank(other[1]) then return skill[2] end
  end
  return nil
end

local function neededElsewhere(info)
  for _, a in ipairs(ABILITIES) do
    if a.slots[info.equipLoc] and not contains(a.types, info.subclassId) and api.KnowsSpell(a.spell) then
      return a.needs
    end
  end
  return nil
end

local function forClass(marks)
  local class = marks.classes and api.PlayerClassName()
  return not class or marks.classes:find(class, 1, true) ~= nil
end

local function wears(itemId, equipLoc)
  for _, slot in ipairs(SLOTS[equipLoc]) do
    local link = api.EquippedLink(slot)
    local info = link and api.ItemInfo(link)
    if info and info.itemId == itemId then return true end
  end
  return false
end

local function missingSkill(marks)
  local line = marks.skill and PROFESSION[marks.skill]
  local rank = line and api.SkillRank(line)
  if not line or (rank or 0) >= marks.rank then return nil end
  return string.format("it requires %s (%d)", marks.skill, marks.rank), rank ~= nil or nil
end

local function wrongHandedness(equipLoc)
  if not (ONE_HAND[equipLoc] or equipLoc == "INVTYPE_2HWEAPON") then return false end
  local held = api.EquippedLink(MAIN_HAND) or api.EquippedLink(OFF_HAND)
  local info = held and api.ItemInfo(held)
  if not info then return false end
  if info.equipLoc == "INVTYPE_2HWEAPON" then return ONE_HAND[equipLoc] == true end
  return equipLoc == "INVTYPE_2HWEAPON"
end

local function slotsFor(equipLoc, eitherHand)
  if equipLoc == "INVTYPE_WEAPON" and not (eitherHand and api.CanDualWield()) then return { MAIN_HAND } end
  return SLOTS[equipLoc]
end

local function offHandScore(item)
  if item.classId ~= WEAPON then return nil end
  return ns.Sources:Ask("ItemValue", "OffHandScore", item)
end

local function worn(slots, scoreOf)
  local held = {}
  for _, slot in ipairs(slots) do
    local link = api.EquippedLink(slot)
    if link then
      local item = ns.ItemReader.Read(unenchanted(link))
      if not item then return nil end
      local value = scoreOf(item)
      held[#held + 1] = { value = value and value.value or 0, link = link, item = item }
    end
  end
  return held
end

local function wandDps(item)
  if item.classId ~= WEAPON or item.subclassId ~= WAND or ask("CountsRangedDamage") then return nil end
  return ns.ItemReader.Scored(item).DPS or item.stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT
end

local function settled(v)
  if v.notYet then return false end
  if not v.usable or v.equipped or v.trinket or v.wrongArmor or v.needs then return true end
  if v.effect or v.random or (v.dps or 0) > (v.wornDps or 0) then return false end
  return not v.wrongHand or v.score <= v.equippedScore
end

local function weigh(verdict, value, held, slots, required)
  verdict.score = value
  if #held < #slots then
    verdict.emptySlot, verdict.equippedScore = true, 0
    return judge(verdict, value > 0, required)
  end
  local weakest = held[1]
  for _, h in ipairs(held) do
    if h.value < weakest.value then weakest = h end
  end
  verdict.equippedScore, verdict.versus = weakest.value, api.ItemName(weakest.link)
  verdict.wornEffect, verdict.wornDps = weakest.item.marks.effect, wandDps(weakest.item)
  if weakest.value > 0 then verdict.percent = (value - weakest.value) / weakest.value end
  return judge(verdict, value - weakest.value > math.abs(weakest.value) * THRESHOLD, required)
end

local Gear = {}

local function applyPreChecks(verdict, info, item, spare)
  local marks = item.marks
  verdict.usable = verdict.usable and forClass(marks) and (spare ~= nil or ask("CanUse", item) ~= false)
  verdict.effect, verdict.random, verdict.standing = marks.effect, marks.random, marks.standing
  if not verdict.usable then return true end
  local armorFrom = bestArmorFrom(info)
  if not armorFrom or armorFrom > (api.PlayerLevel() or 1) then
    verdict.wrongArmor, verdict.armorFrom = true, armorFrom
    return true
  end
  if not wears(info.itemId, info.equipLoc) then
    verdict.needs, verdict.notYet = missingSkill(marks)
  end
  if verdict.needs then return true end
  if info.equipLoc == "INVTYPE_TRINKET" or info.equipLoc == "INVTYPE_RELIC" then
    verdict.trinket, verdict.relic = true, info.equipLoc == "INVTYPE_RELIC" or nil
    for _, slot in ipairs(SLOTS[info.equipLoc]) do
      if not api.EquippedLink(slot) then verdict.emptySlot = true end
    end
    return true
  end
  return false
end

local function alreadyEquipped(item, held, heldOff)
  for _, side in ipairs({ held, heldOff or {} }) do
    for _, h in ipairs(side) do
      if h.item.link == item.link or (item.marks.unique and h.item.itemId == item.itemId) then return true end
    end
  end
  return false
end

local function finishWrongHand(verdict, info, held)
  verdict.wrongHand, verdict.equipLoc, verdict.equippedScore, verdict.versus =
    true, info.equipLoc, 0, api.ItemName(held[1].link)
  for _, h in ipairs(held) do
    verdict.equippedScore, verdict.wornEffect =
      verdict.equippedScore + h.value, verdict.wornEffect or h.item.marks.effect
  end
  return verdict
end

local function weighCandidate(verdict, info, value, off, held, heldOff, slots, required)
  if not off then return weigh(verdict, value, held, slots, required) end
  if info.equipLoc ~= "INVTYPE_WEAPONOFFHAND" then
    weigh(verdict, value, held, slots, required)
    if verdict.isUpgrade or verdict.fromLevel or info.equipLoc == "INVTYPE_WEAPONMAINHAND" then return verdict end
    verdict.versus, verdict.percent, verdict.emptySlot, verdict.wornEffect = nil, nil, nil, nil
  end
  verdict.offHand = true
  return weigh(verdict, off.value, heldOff, { OFF_HAND }, required)
end

local function compareEquipped(verdict, info, item, answer, leveling, spare, required)
  verdict.train = untrained(info)
  local noDualWield = info.equipLoc == "INVTYPE_WEAPONOFFHAND" and not api.CanDualWield()
  if noDualWield then verdict.train = "Dual Wield" end
  local off = spare and not leveling and api.CanDualWield() and spare or nil
  local wrongHand = wrongHandedness(info.equipLoc)
  local eitherHand = ask("CanDualWield") ~= false or (leveling and spare ~= nil)
  local slots = wrongHand and { MAIN_HAND, OFF_HAND } or slotsFor(info.equipLoc, eitherHand)
  local held = worn(slots, score)
  if not held then
    verdict.pending = true
    return verdict
  end
  if wrongHand then return finishWrongHand(verdict, info, held) end
  if noDualWield then
    verdict.notYet = true
    return verdict
  end
  local heldOff = off and worn({ OFF_HAND }, offHandScore)
  if off and not heldOff then
    verdict.pending = true
    return verdict
  end
  if alreadyEquipped(item, held, heldOff) then
    verdict.equipped = true
    return verdict
  end
  verdict.needs = neededElsewhere(info)
  if verdict.needs then return verdict end
  verdict.dps = wandDps(item)
  return weighCandidate(verdict, info, answer.value, off, held, heldOff, slots, required)
end

local function evaluate(link)
  local info = api.ItemInfo(link)
  if not (info and SLOTS[info.equipLoc]) then return nil end
  local plan = ns.Plan:Get()
  local verdict =
    { itemId = info.itemId, scale = plan.scale and plan.scale.name, usable = planAllows(info), isUpgrade = false }
  local item, required = ns.ItemReader.Read(unenchanted(link)), api.ItemMinLevel(link)
  if not (item and required) then
    verdict.pending = true
    return verdict
  end
  local answer, leveling = score(item)
  if not answer then return verdict end
  verdict.score, verdict.provenance = answer.value, answer.provenance
  if leveling then
    local label = ns.Sources:Ask("LevelingValue", "Label")
    verdict.scale = label and label.value or verdict.scale
  end
  local spare = MELEE[info.equipLoc] and info.equipLoc ~= "INVTYPE_2HWEAPON" and offHandScore(item) or nil
  if applyPreChecks(verdict, info, item, spare) then return verdict end
  return compareEquipped(verdict, info, item, answer, leveling, spare, required)
end

function Gear:EvaluateItem(link)
  local verdict = evaluate(link)
  if verdict and verdict.score and not verdict.pending then verdict.unsettled = not settled(verdict) or nil end
  return verdict
end

local function beats(v, gain, advice)
  if not advice.best then return true end
  if (v.fromLevel == nil) ~= (advice.bestFrom == nil) then return v.fromLevel == nil end
  return gain > advice.bestGain
end

function Gear:AdviseRewards(questId, links)
  local advice = { questId = questId, upgrades = {}, trinkets = {}, unsettled = {} }
  local priciest, price, open = nil, 0, {}
  for index, link in ipairs(links) do
    local v = self:EvaluateItem(link)
    if v and v.trinket then advice.trinkets[#advice.trinkets + 1] = index end
    open[index] = v and v.unsettled or false
    if v and (v.isUpgrade or v.fromLevel) then
      local gain = v.score - v.equippedScore
      advice.upgrades[#advice.upgrades + 1] =
        { index = index, itemId = v.itemId, percent = v.percent, fromLevel = v.fromLevel }
      if beats(v, gain, advice) then
        advice.best, advice.bestGain, advice.bestFrom, advice.bestTrain = index, gain, v.fromLevel, v.train
      end
    end
    local sells = api.ItemSellPrice(link) or 0
    if sells > price then
      priciest, price = index, sells
    end
  end
  for index, unsettled in ipairs(open) do
    if unsettled and index ~= advice.best then advice.unsettled[#advice.unsettled + 1] = index end
  end
  if #advice.upgrades == 0 and #advice.trinkets == 0 then advice.vendor = priciest end
  ns.Journal:Append("reward-pick", "quest:" .. tostring(questId), {
    best = advice.best,
    bestFrom = advice.bestFrom,
    train = advice.bestTrain,
    upgrades = #advice.upgrades,
    vendor = advice.vendor,
    trinkets = #advice.trinkets,
    unsettled = advice.unsettled,
  })
  return advice
end

ns.Facade:Register("Gear", Gear)
ns.Boot:Step("Features\\Gear\\Service.lua")
