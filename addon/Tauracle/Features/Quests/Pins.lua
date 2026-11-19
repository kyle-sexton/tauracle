-- Draws the Quests slice on the world map: one pin per quest start on the player's current map.
local _, ns = ...

local QuestPins = {}

function QuestPins:Refresh()
  local uiMapId = ns.ClientApi.PlayerMapId()
  if not uiMapId then return end
  local pins, sample = {}, nil
  for _, sourced in ipairs(ns.Facade.Quests:AvailableOn(uiMapId)) do
    local q = sourced.value
    sample = sample or { id = q.id, level = q.level }
    for _, p in ipairs(q.starts) do
      if p.uiMapId == uiMapId then
        pins[#pins + 1] = {
          key = string.format("quest:%d:%d:%.3f:%.3f", q.id, uiMapId, p.x, p.y),
          point = p,
          label = tostring(q.level or "?"),
          title = q.name,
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

ns.QuestPins = QuestPins
ns.Boot:Step("Features\\Quests\\Pins.lua")
