-- Quests slice: every quest the player can pick up on a map, at any level (the completionist view).
-- Port it reads (QuestSource, implemented by Sources/*): QuestsOn(uiMapId) -> QuestInfo[]
--   QuestInfo = { id, name, level, requiredLevel, races?, classes?, preQuestSingle?, preQuestGroup?, starts = MapPoint[] }
local _, ns = ...

local api = ns.ClientApi

local function allowedBy(mask, playerBit)
  return mask == nil or mask == 0 or api.HasBit(mask, playerBit)
end

local function anyDone(ids)
  for _, id in ipairs(ids) do if api.IsQuestCompleted(id) then return true end end
  return false
end

local function allDone(ids)
  for _, id in ipairs(ids) do if not api.IsQuestCompleted(id) then return false end end
  return true
end

local function available(q, raceBit, classBit)
  return not api.IsQuestCompleted(q.id)
    and not api.IsQuestInLog(q.id)
    and allowedBy(q.races, raceBit)
    and allowedBy(q.classes, classBit)
    and (q.preQuestSingle == nil or #q.preQuestSingle == 0 or anyDone(q.preQuestSingle))
    and (q.preQuestGroup == nil or allDone(q.preQuestGroup))
end

local Quests = {}

--- Sourced<QuestInfo>[]: the quests on `uiMapId` the player can accept now, in source order.
function Quests:AvailableOn(uiMapId)
  local answer = ns.Sources:Ask("QuestSource", "QuestsOn", uiMapId)
  if not answer then return {} end
  local raceBit = 2 ^ (api.PlayerRaceId() - 1)
  local classBit = 2 ^ (api.PlayerClassId() - 1)
  local out = {}
  for _, q in ipairs(answer.value) do
    if available(q, raceBit, classBit) then out[#out + 1] = { value = q, provenance = answer.provenance } end
  end
  return out
end

ns.Facade:Register("Quests", Quests)
ns.Boot:Step("Features\\Quests\\Service.lua")
