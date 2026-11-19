-- Draws the Quests slice on the world map: one pin per quest start on the player's current map, and a turn-in
-- pin where each finished quest in the log is handed in (so the route can highlight a turn-in step).
local _, ns = ...

local TURNIN_ICON = "Interface\\GossipFrame\\ActiveQuestIcon"

local QuestPins = {}

function QuestPins:RefreshTurnIns()
  local uiMapId = ns.ClientApi.PlayerMapId()
  if not uiMapId then return end
  if not ns.Features:IsOn("questPins") then
    self.turnInCount = nil
    return ns.CombatQueue:Run(function() ns.MapPins:Replace("turnins", {}) end)
  end
  local pins = {}
  for _, sourced in ipairs(ns.Facade.Quests:TurnInsOn(uiMapId)) do
    local q = sourced.value
    for _, p in ipairs(q.ends) do
      if p.uiMapId == uiMapId then
        pins[#pins + 1] = {
          key = string.format("turnin:%d:%d:%.3f:%.3f", q.id, uiMapId, p.x, p.y),
          point = p, label = "", title = q.name, icon = TURNIN_ICON, provenance = sourced.provenance,
        }
      end
    end
  end
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("turnins", pins)
    if count ~= self.turnInCount then
      self.turnInCount = count
      ns.Journal:Append("turnin-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count })
    end
  end)
end

-- A turn-in failure (a quest-log call this client lacks) must not stop the quest pins.
local refreshTurnIns = ns.ClientApi.Protect("turnin pins", function() QuestPins:RefreshTurnIns() end)

function QuestPins:Refresh()
  local uiMapId = ns.ClientApi.PlayerMapId()
  if not uiMapId then return end
  refreshTurnIns()
  if not ns.Features:IsOn("questPins") then
    return ns.CombatQueue:Run(function() ns.MapPins:Replace("quests", {}) end)
  end
  local pins, sample = {}, nil
  -- A quest that teaches a class spell (Features/Training) says so on its pin.
  local training = ns.Facade.Training
  local teaches = training and training:TeachingQuests() or {}
  for _, sourced in ipairs(ns.Facade.Quests:AvailableOn(uiMapId)) do
    local q = sourced.value
    sample = sample or { id = q.id, level = q.level }
    local spell = teaches[q.id] and (ns.ClientApi.SpellName(teaches[q.id]) or "a class spell")
    for _, p in ipairs(q.starts) do
      if p.uiMapId == uiMapId then
        pins[#pins + 1] = {
          key = string.format("quest:%d:%d:%.3f:%.3f", q.id, uiMapId, p.x, p.y),
          point = p,
          label = tostring(q.level or "?"),
          title = spell and string.format("%s (teaches %s)", q.name, spell) or q.name,
          provenance = sourced.provenance,
        }
      end
    end
  end
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("quests", pins)
    ns.Journal:Append("quest-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count, sample = sample })
  end)
end

local function refresh() QuestPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "QUEST_ACCEPTED", "QUEST_TURNED_IN" }) do
  ns.Events:On(event, refresh)
end
ns.Features:OnChange("questPins", refresh)

-- Quest log updates come in bursts; one turn-in redraw per burst.
ns.Events:On("QUEST_LOG_UPDATE", function()
  if QuestPins.turnInsQueued then return end
  QuestPins.turnInsQueued = true
  ns.ClientApi.After(0.2, function()
    QuestPins.turnInsQueued = false
    refreshTurnIns()
  end)
end)

ns.QuestPins = QuestPins
ns.Boot:Step("Features\\Quests\\Pins.lua")
