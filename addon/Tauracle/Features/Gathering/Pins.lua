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

--- The gathering pins for one map; `minimap` puts them on the minimap too. With gatheringNearRoute on, a node outside
--- the window round the route and the player (Gathering.InWindow) is a minimap pin only. Returns the pins and how many
--- show on the zone map (one per spot).
function GatheringPins:PinsFor(uiMapId, minimap)
  local pins, onWorld, counted = {}, 0, {}
  local gathering = ns.Facade.Gathering
  local world = ns.Features:IsOn("gatheringWorldMap")
  local anchors = world and ns.Features:IsOn("gatheringNearRoute") and gathering:Anchors() or nil
  for _, node in ipairs(gathering:NodesOn(uiMapId)) do
    local p = node.point
    local key = string.format("node:%d:%.3f:%.3f", uiMapId, p.x, p.y)
    local here = world and (not anchors or gathering.InWindow(node, anchors, api.YardsBetween))
    if here and not counted[key] then onWorld, counted[key] = onWorld + 1, true end
    pins[#pins + 1] = {
      key = key,
      point = p, label = "", title = title(node), icon = node.icon, minimap = minimap, world = here,
      lines = lines(node), provenance = node.provenance,
    }
  end
  return pins, onWorld
end

local function journal(uiMapId, count)
  ns.Journal:Append("gather-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count, world = GatheringPins.world,
    minimap = ns.MapPins:MinimapCount("gathering") })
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
  local pins, onWorld = self:PinsFor(uiMapId, ns.Features:IsOn("gatheringMinimap"))
  ns.CombatQueue:Run(function()
    self.uiMapId, self.refreshing, self.world = uiMapId, true, onWorld
    self.count = ns.MapPins:Replace("gathering", pins)
    self.refreshing = false
    journal(uiMapId, self.count)
  end)
end

--- The nodes of the zone the world map shows, when it is not the player's (nil or the player's map clears them).
--- Opened on the player's map, the player's own pins are drawn again, so the window round the player follows the walk.
function GatheringPins:View(uiMapId)
  local own = uiMapId ~= nil and uiMapId == api.PlayerMapId()
  if own and ns.Features:IsOn("gatheringNearRoute") then self:Refresh() end
  local other = uiMapId and not own and api.MapType(uiMapId) == ZONE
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
  "gatheringWorldMap", "gatheringNearRoute", "gatheringHideGrey", "gathering.ignored" }) do
  ns.Features:OnChange(key, refresh)
end

-- The window moves with the route: a new step draws the pins again (the route slice loads after this one).
ns.Events:On("PLAYER_LOGIN", function()
  local route = ns.Facade.Route
  if route and route.OnStep then route:OnStep(refresh) end
  if api.WatchWorldMap then api.WatchWorldMap(function(uiMapId) GatheringPins:View(uiMapId) end) end
end)

ns.GatheringPins = GatheringPins
ns.Boot:Step("Features\\Gathering\\Pins.lua")
