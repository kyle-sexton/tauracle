-- Learns spots from the player's own play, as Next Step does (Core.lua's objective and sub-zone watchers): when an
-- objective in the quest log turns finished, where the player stands is that objective's spot (Features/Quests/Spots.lua);
-- when the sub-zone turns into a cave's name, where the player stands is that cave's entrance. The first look at a
-- quest only notes its objectives, so a quest taken already done teaches nothing. Nothing is learned in an instance.
local _, ns = ...

local api = ns.ClientApi

local Learn = { seen = {}, sub = nil }

local function here()
  local x, y, inst = api.PlayerWorldPosition()
  if not x then return nil end
  return { x = x, y = y, inst = inst }
end

--- Records objective `index` of `questId` as done here; verifies the shared spots here, and tells the objective pins
--- and the sharing.
function Learn:Finished(questId, index)
  local point = here()
  if not point then return nil end
  local sub = api.SubZoneText()
  local spot = ns.QuestSpots:Record(questId, index, point, sub)
  if not spot then return nil end
  local key = ns.QuestSpots.Key(questId, index)
  ns.Journal:Append("spot-learned", key, { inst = spot.inst, x = spot.x, y = spot.y, sub = spot.sub, n = spot.n })
  -- Where the player stands, not the averaged spot, verifies the shared spots there.
  if ns.QuestShare then ns.QuestShare:Completed(key, point) end
  if ns.QuestObjectives then ns.QuestObjectives:Refresh() end
  if ns.QuestSync then ns.QuestSync:Offer({ questId = questId, index = index, inst = spot.inst, x = spot.x, y = spot.y, sub = spot.sub }) end
  return spot
end

--- Compares each quest's objectives with the last look and records the ones that turned finished (outside instances;
--- inside one the look is still taken, so nothing done there is recorded on the way out).
function Learn:Scan()
  local seen, inside = {}, api.InInstance()
  for _, questId in ipairs(api.QuestLogIds()) do
    local before, now = self.seen[questId], {}
    for i, o in ipairs(api.QuestObjectives(questId)) do
      now[i] = o.finished
      if not inside and before and before[i] == false and o.finished then self:Finished(questId, i) end
    end
    seen[questId] = now
  end
  self.seen = seen
end

--- Records a cave entrance when the sub-zone turns into a cave's name.
function Learn:SubZone()
  local sub = api.SubZoneText()
  if sub == self.sub then return end
  local was = self.sub
  self.sub = sub
  if was == nil or api.InInstance() or not ns.QuestSpots.IsCaveName(sub) or ns.QuestSpots.IsCaveName(was) then return end
  local point = here()
  if point and ns.QuestSpots:RecordEntrance(sub, point) then
    ns.Journal:Append("cave-learned", sub, { inst = point.inst, x = point.x, y = point.y })
  end
end

local scan = api.Protect("spot learning", function() Learn:Scan() end)
local subZone = api.Protect("cave learning", function() Learn:SubZone() end)
ns.Events:On("QUEST_LOG_UPDATE", scan)
ns.Events:On("PLAYER_ENTERING_WORLD", function()
  Learn.sub = nil
  subZone()
end)
for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }) do ns.Events:On(event, subZone) end

ns.QuestLearn = Learn
ns.Boot:Step("Features\\Quests\\Learn.lua")
