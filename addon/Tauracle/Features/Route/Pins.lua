-- Route slice, on the map: the current route step's places as pins on the world map and minimap, numbered in the
-- guide's order when it has several waypoints, with the guide's own `.pin` marks, and its `.line` paths on the world
-- map (RestedXP's guide pins and lines, RXPGuides map.lua:551-1003, rewritten). One pin per place (T16): a place within
-- the merge radius of one already marked is left out. Under the routePins switch.
local _, ns = ...

local api = ns.ClientApi

local Pins = { ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1" }

local function near(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return a.uiMapId == b.uiMapId and dx * dx + dy * dy <= ns.MapPins.MERGE_RADIUS * ns.MapPins.MERGE_RADIUS
end

--- The pins and lines of a step for MapPins: its waypoints (`point`, then `points`) and `.pin` marks, each a MapPoint
--- through convert(instance, x, y, uiMapId) for a world point (Port.MapPoint), and its `.line` paths that apply to `ctx`.
--- `provenance` is the route source's. The pins spread to every zone map holding their spot and the continent (MapPins),
--- so a step in a city (a trainer in Thunder Bluff) shows on the zone around it too. Returns pins, lines.
function Pins.For(step, ctx, convert, provenance)
  local places = {}
  local waypoints = { step.point }
  for _, p in ipairs(step.points or {}) do waypoints[#waypoints + 1] = p end
  for i, p in ipairs(waypoints) do
    local point = ns.RoutePort.MapPoint(p, convert)
    if point then places[#places + 1] = { point = point, label = #waypoints > 1 and tostring(i) or "", title = step.text or step.reason } end
  end
  for _, p in ipairs(step.pins or {}) do
    if ns.RouteFilter.Applies(p.filter, ctx) then
      places[#places + 1] = { point = { uiMapId = p.uiMapId, x = p.x, y = p.y }, label = "", title = p.label or step.text }
    end
  end
  local pins = {}
  for _, place in ipairs(places) do
    local taken = false
    for _, pin in ipairs(pins) do taken = taken or near(pin.point, place.point) end
    if not taken then
      pins[#pins + 1] = { key = "route:" .. #pins + 1, point = place.point, label = place.label, icon = Pins.ICON, minimap = true, spread = true,
        lines = { { "Route step" .. (place.label ~= "" and (" (" .. place.label .. ")") or "") }, { place.title or "", 1, 1, 1 } },
        provenance = provenance }
    end
  end
  local lines = {}
  for _, line in ipairs(step.lines or {}) do
    if ns.RouteFilter.Applies(line.filter, ctx) then
      local points = {}
      for _, xy in ipairs(line.points) do
        if line.space == "world" then
          local x, y = convert(line.instance, xy[1], xy[2], line.uiMapId)
          if x and y then points[#points + 1] = { x, y } end
        else
          points[#points + 1] = { xy[1], xy[2] }
        end
      end
      if #points > 1 then lines[#lines + 1] = { uiMapId = line.uiMapId, points = points } end
    end
  end
  return pins, lines
end

--- The pin of the class quest the route leaves for later (Route:Current's `later`, RoutePort.Priority) at its quest
--- giver (or finisher), dimmed, on the world map only; {} with none or no point known.
function Pins.Later(later, provenance)
  if not (later and later.point) then return {} end
  return { { key = "route-later:" .. later.questId, point = later.point, label = "", minimap = false, spread = true, dim = true,
    lines = { { later.title or "Class quest, later" }, { later.text, 1, 1, 1 } }, provenance = provenance } }
end

--- Marks the current route step, and the class quest left for later, on the maps, or clears the marks (no step, or the
--- switch off).
function Pins:Refresh()
  local route = ns.Facade.Route
  local current = ns.Features:IsOn("routePins") and route and route:Current() or nil
  local pins, lines, later = {}, {}, {}
  if current then
    pins, lines = Pins.For(current.value, route:Context(), api.MapPosFromWorld, current.provenance)
    later = Pins.Later(current.later, current.provenance)
  end
  local first = pins[1] and pins[1].point
  ns.Journal:Append("route-pins", current and current.value.id or "none", { count = #pins,
    uiMapId = first and first.uiMapId, x = first and first.x, y = first and first.y })
  ns.CombatQueue:Run(function()
    ns.MapPins:Replace("route", pins)
    ns.MapPins:Replace("route:later", later)
    ns.MapPins:SetLines("route", lines)
  end)
end

ns.Events:On("PLAYER_LOGIN", function()
  local route = ns.Facade.Route
  if route then route:OnStep(function() Pins:Refresh() end) end
end)
ns.Features:OnChange("routePins", function() Pins:Refresh() end)

ns.RoutePins = Pins
ns.Boot:Step("Features\\Route\\Pins.lua")
