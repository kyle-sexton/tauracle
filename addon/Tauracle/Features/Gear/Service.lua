-- Gear slice: is this item an upgrade for the character's plan, and which quest reward to take.
-- Port it reads (ItemValue, implemented by Sources/*): Score(stats) -> number?
-- It advises only: it never equips, selects or loots anything.
local _, ns = ...

local api = ns.ClientApi

-- Equip location -> the inventory slots it competes for.
local SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 },
  INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 },
  INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_SHIELD = { 17 },
  INVTYPE_RANGED = { 18 }, INVTYPE_RELIC = { 18 },
}
local ARMOR, WEAPON = 4, 2

local function contains(list, value)
  for _, v in ipairs(list or {}) do if v == value then return true end end
  return false
end

local function usable(info)
  local allowed = ns.Plan:Get().usable or {}
  if info.classId == ARMOR then return contains(allowed.armor, info.subclassId) end
  if info.classId == WEAPON then return contains(allowed.weapons, info.subclassId) end
  return true
end

local function score(link)
  return ns.Sources:Ask("ItemValue", "Score", api.ItemStats(link))
end

local Gear = {}

--- ItemVerdict for an equippable item, or nil for anything that is not gear.
function Gear:EvaluateItem(link)
  local info = api.ItemInfo(link)
  local slots = info and SLOTS[info.equipLoc]
  if not slots then return nil end
  local plan = ns.Plan:Get()
  local verdict = { itemId = info.itemId, scale = plan.scale and plan.scale.name, usable = usable(info), isUpgrade = false }
  local answer = score(link)
  if not answer then return verdict end
  verdict.score, verdict.provenance = answer.value, answer.provenance
  -- Compare with the weakest item in the slots this one competes for; an empty slot scores 0.
  local weakest
  for _, slot in ipairs(slots) do
    local equipped = api.EquippedLink(slot)
    local value = equipped and score(equipped)
    local s = value and value.value or 0
    if not weakest or s < weakest then weakest = s end
  end
  verdict.equippedScore = weakest
  verdict.isUpgrade = verdict.usable and answer.value > weakest
  return verdict
end

--- RewardPick for a quest's reward choices, or nil when none is usable gear with a score.
function Gear:ChooseReward(questId, links)
  local best
  for index, link in ipairs(links) do
    local v = self:EvaluateItem(link)
    if v and v.usable and v.score then
      local gain = v.score - (v.equippedScore or 0)
      if not best or gain > best.gain then
        best = { questId = questId, index = index, itemId = v.itemId, gain = gain, provenance = v.provenance }
      end
    end
  end
  if best then
    ns.Journal:Append("reward-pick", "quest:" .. tostring(questId), { index = best.index, itemId = best.itemId, gain = best.gain })
  end
  return best
end

ns.Facade:Register("Gear", Gear)
ns.Boot:Step("Features\\Gear\\Service.lua")
