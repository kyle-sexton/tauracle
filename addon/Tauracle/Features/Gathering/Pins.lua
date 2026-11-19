-- Draws the Gathering slice on the world map and minimap: one pin per node spot on the player's map.
local _, ns = ...

local GatheringPins = {}

local function title(name) return (name:gsub("_", " "):gsub("^%l", string.upper)) end

function GatheringPins:Refresh()
  local uiMapId = ns.ClientApi.PlayerMapId()
  if not uiMapId then return end
  if not ns.Features:IsOn("gatheringPins") then
    return ns.CombatQueue:Run(function() ns.MapPins:Replace("gathering", {}) end)
  end
  local pins = {}
  for _, node in ipairs(ns.Facade.Gathering:NodesOn(uiMapId)) do
    local p = node.point
    pins[#pins + 1] = {
      key = string.format("node:%d:%.3f:%.3f", uiMapId, p.x, p.y),
      point = p, label = "", title = title(node.name), icon = node.icon, minimap = true,
      provenance = node.provenance,
    }
  end
  ns.CombatQueue:Run(function()
    local count = ns.MapPins:Replace("gathering", pins)
    ns.Journal:Append("gather-pins", "map:" .. uiMapId, { uiMapId = uiMapId, count = count })
  end)
end

local function refresh() GatheringPins:Refresh() end
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "SKILL_LINES_CHANGED" }) do
  ns.Events:On(event, refresh)
end
ns.Features:OnChange("gatheringPins", refresh)

ns.GatheringPins = GatheringPins
ns.Boot:Step("Features\\Gathering\\Pins.lua")
