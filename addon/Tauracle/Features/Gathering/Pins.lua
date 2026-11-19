-- Draws the Gathering slice: one pin per node spot on the player's map, on the zone map and (in range) the minimap,
-- each display behind its own switch; while the world map shows another zone, that zone's nodes too. A pin's tooltip
-- names the resource and "Requires <profession> (n)" in its skill-up colour.
local _, ns = ...

local api = ns.ClientApi
local ZONE = 3

local GatheringPins = {}

local function title(node) return node.label or (node.name:gsub("_", " "):gsub("^%l", string.upper)) end

local function lines(node)
  return function()
    local out = { { title(node) } }
    local text, colour = ns.Facade.Gathering:Requirement(node)
    if text then out[#out + 1] = { text, colour[1], colour[2], colour[3] } end
    return out
  end
end

--- The gathering pins for one map; `minimap` puts them on the minimap too.
function GatheringPins:PinsFor(uiMapId, minimap)
  local pins = {}
  local world = ns.Features:IsOn("gatheringWorldMap")
  for _, node in ipairs(ns.Facade.Gathering:NodesOn(uiMapId)) do
    local p = node.point
    pins[#pins + 1] = {
      key = string.format("node:%d:%.3f:%.3f", uiMapId, p.x, p.y),
      point = p, label = "", title = title(node), icon = node.icon, minimap = minimap, world = world,
      lines = lines(node), provenance = node.provenance,
    }
  end
  return pins
end

local function journal(uiMapId, count)
  ns.Journal:Append("gather-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count, minimap = ns.MapPins:MinimapCount("gathering") })
end

function GatheringPins:Refresh()
  local uiMapId = api.PlayerMapId()
  if not uiMapId then return end
  if not ns.Features:IsOn("gatheringPins") then
    return ns.CombatQueue:Run(function()
      ns.MapPins:Replace("gathering", {})
      ns.MapPins:Replace("gathering:view", {})
    end)
  end
  local pins = self:PinsFor(uiMapId, ns.Features:IsOn("gatheringMinimap"))
  ns.CombatQueue:Run(function()
    self.uiMapId, self.refreshing = uiMapId, true
    self.count = ns.MapPins:Replace("gathering", pins)
    self.refreshing = false
    journal(uiMapId, self.count)
  end)
end

--- The nodes of the zone the world map shows, when it is not the player's (nil or the player's map clears them).
function GatheringPins:View(uiMapId)
  local other = uiMapId and uiMapId ~= api.PlayerMapId() and api.MapType(uiMapId) == ZONE
    and ns.Features:IsOn("gatheringPins") and ns.Features:IsOn("gatheringWorldMap")
  local pins = other and self:PinsFor(uiMapId, false) or {}
  ns.CombatQueue:Run(function() ns.MapPins:Replace("gathering:view", pins) end)
end

-- The minimap count changes as the player walks; the Journal keeps it (tools/journal.mjs --kind gather-pins), at
-- most once a minute so the walk does not push other entries out of the capped Journal.
ns.MapPins:OnMinimapCount("gathering", function()
  if GatheringPins.refreshing or not GatheringPins.uiMapId then return end
  local now = api.Now()
  if now - (GatheringPins.journalled or 0) < 60 then return end
  GatheringPins.journalled = now
  journal(GatheringPins.uiMapId, GatheringPins.count)
end)

local function refresh() GatheringPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "SKILL_LINES_CHANGED" }) do
  ns.Events:On(event, refresh)
end
for _, key in ipairs({ "gatheringPins", "gatherOre", "gatherHerb", "gatherContainer", "gatherFishing", "gatheringMinimap",
  "gatheringWorldMap", "gathering.ignored" }) do
  ns.Features:OnChange(key, refresh)
end

if api.WatchWorldMap then
  ns.Events:On("PLAYER_LOGIN", function() api.WatchWorldMap(function(uiMapId) GatheringPins:View(uiMapId) end) end)
end

ns.GatheringPins = GatheringPins
ns.Boot:Step("Features\\Gathering\\Pins.lua")
