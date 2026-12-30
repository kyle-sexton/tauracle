local _, ns = ...

local api = ns.ClientApi

local Pins = { ICON = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1" }

local function near(a, b)
  local dx, dy = a.x - b.x, a.y - b.y
  return a.uiMapId == b.uiMapId and dx * dx + dy * dy <= ns.MapPins.MERGE_RADIUS * ns.MapPins.MERGE_RADIUS
end

local function collectPlaces(step, ctx, convert)
  local places = {}
  local waypoints = { step.point }
  for _, p in ipairs(step.points or {}) do
    waypoints[#waypoints + 1] = p
  end
  for i, p in ipairs(waypoints) do
    local point = ns.RoutePort.MapPoint(p, convert)
    if point then
      places[#places + 1] =
        { point = point, label = #waypoints > 1 and tostring(i) or "", title = step.text or step.reason }
    end
  end
  for _, p in ipairs(step.pins or {}) do
    if ns.RouteFilter.Applies(p.filter, ctx) then
      places[#places + 1] =
        { point = { uiMapId = p.uiMapId, x = p.x, y = p.y }, label = "", title = p.label or step.text }
    end
  end
  return places
end

local function isNearAny(pins, point)
  for _, pin in ipairs(pins) do
    if near(pin.point, point) then return true end
  end
  return false
end

local function buildPins(places, provenance)
  local pins = {}
  for _, place in ipairs(places) do
    if not isNearAny(pins, place.point) then
      pins[#pins + 1] = {
        key = "route:" .. #pins + 1,
        point = place.point,
        label = place.label,
        icon = Pins.ICON,
        minimap = true,
        spread = true,
        lines = {
          { "Route step" .. (place.label ~= "" and (" (" .. place.label .. ")") or "") },
          { place.title or "", 1, 1, 1 },
        },
        provenance = provenance,
      }
    end
  end
  return pins
end

local function convertLine(line, convert)
  local points = {}
  for _, xy in ipairs(line.points) do
    if line.space == "world" then
      local x, y = convert(line.instance, xy[1], xy[2], line.uiMapId)
      if x and y then points[#points + 1] = { x, y } end
    else
      points[#points + 1] = { xy[1], xy[2] }
    end
  end
  return #points > 1 and { uiMapId = line.uiMapId, points = points } or nil
end

local function collectLines(step, ctx, convert)
  local lines = {}
  for _, line in ipairs(step.lines or {}) do
    if ns.RouteFilter.Applies(line.filter, ctx) then
      local converted = convertLine(line, convert)
      if converted then lines[#lines + 1] = converted end
    end
  end
  return lines
end

function Pins.For(step, ctx, convert, provenance)
  return buildPins(collectPlaces(step, ctx, convert), provenance), collectLines(step, ctx, convert)
end

function Pins.Later(later, provenance)
  if not (later and later.point) then return {} end
  return {
    {
      key = "route-later:" .. later.questId,
      point = later.point,
      label = "",
      minimap = false,
      spread = true,
      dim = true,
      lines = { { later.title or "Class quest, later" }, { later.text, 1, 1, 1 } },
      provenance = provenance,
    },
  }
end

function Pins:Refresh()
  local route = ns.Facade.Route
  local current = ns.Features:IsOn("routePins") and route and route:Current() or nil
  local pins, lines, later = {}, {}, {}
  if current then
    pins, lines = Pins.For(current.value, route:Context(), api.MapPosFromWorld, current.provenance)
    later = Pins.Later(current.later, current.provenance)
  end
  local first = pins[1] and pins[1].point
  ns.Journal:Append(
    "route-pins",
    current and current.value.id or "none",
    { count = #pins, uiMapId = first and first.uiMapId, x = first and first.x, y = first and first.y }
  )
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
