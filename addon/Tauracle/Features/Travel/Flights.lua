local _, ns = ...

local api = ns.ClientApi

local Flights = {}

local function spot(x, y) return math.floor(x * 4096) + math.floor(y * 4096) * 4096 end

function Flights.Stops(nodes, index, legs)
  local bySlot, bySpot = {}, {}
  for _, node in ipairs(nodes) do
    bySlot[node.index] = node.name
    if node.x and node.y then bySpot[spot(node.x, node.y)] = node.name end
  end
  local stops = {}
  for _, leg in ipairs(legs or {}) do
    local name = (leg.slot and bySlot[leg.slot]) or (leg.x and leg.y and bySpot[spot(leg.x, leg.y)])
    if not name then return { bySlot[index] } end
    stops[#stops + 1] = name
  end
  if stops[#stops] ~= bySlot[index] then stops[#stops + 1] = bySlot[index] end
  return stops
end

function Flights.Time(times, from, stops)
  local to = stops and stops[#stops]
  if not (times and from and to) then return nil end
  local function leg(a, b) return (times[a] and times[a][b]) or (times[b] and times[b][a]) end
  local direct = leg(from, to)
  if direct then return direct end
  local total, at = 0, from
  for _, stop in ipairs(stops) do
    local t = leg(at, stop)
    if not t then return nil end
    total, at = total + t, stop
  end
  return total
end

function Flights.Clock(seconds)
  seconds = math.max(0, math.floor(seconds + 0.5))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function record()
  local c = ns.Plan:Character()
  c.flights = type(c.flights) == "table" and c.flights or {}
  c.flights.known = type(c.flights.known) == "table" and c.flights.known or {}
  return c.flights
end

function Flights.Matches(name, location)
  local n, l = string.upper(name), string.upper(location)
  if string.find(n, l, 1, true) then return true end
  local place, zone = string.match(n, "^%s*(.-)%s*,%s*(.-)%s*$")
  place = place or n
  if place ~= "" and string.find(l, place, 1, true) then return true end
  return zone ~= nil and zone ~= "" and string.find(l, zone, 1, true) ~= nil
end

local function times()
  local answer = ns.Sources and ns.Sources:Ask("TravelSource", "FlightTimes", api.PlayerFaction())
  return answer and answer.value
end

function Flights:Knows(location)
  local r = record()
  if not (r.seen and location) then return nil end
  if r.known[location] then return true end
  local matched = false
  for name in pairs(times() or {}) do
    if Flights.Matches(name, location) then
      matched = true
      if r.known[name] then return true end
    end
  end
  if not matched then return nil end
  return false
end

function Flights:Read(nodes)
  local r, added = record(), 0
  r.seen = true
  for _, node in ipairs(nodes) do
    if node.name and (node.kind == "CURRENT" or node.kind == "REACHABLE") and not r.known[node.name] then
      r.known[node.name] = true
      added = added + 1
    end
  end
  return added
end

function Flights:Learned(name, locations)
  local r = record()
  local kept = name and { name } or locations or {}
  if not kept[1] then return nil end
  for _, k in ipairs(kept) do r.known[k] = true end
  ns.Journal:Append("flight-path", kept[1], { seen = r.seen == true, count = #kept })
  return kept[1]
end

local hovered

function Flights:Expect(index)
  if not ns.Features:IsOn("flightTimers") then return nil end
  local nodes = api.TaxiMapNodes()
  local node, from = nil, nil
  for _, n in ipairs(nodes) do
    if n.index == index then node = n end
    if n.kind == "CURRENT" then from = n.name end
  end
  if not (node and node.kind == "REACHABLE") then return nil end
  local seconds = Flights.Time(times(), from, Flights.Stops(nodes, index, api.TaxiLegs(index)))
  hovered = seconds and { to = node.name, from = from, seconds = seconds, at = api.Uptime() } or nil
  return hovered
end

local function onNodeEnter(index)
  local flight = Flights:Expect(index)
  if flight then api.TooltipLine("Flight time " .. Flights.Clock(flight.seconds)) end
end

ns.Events:On("TAXIMAP_OPENED", function()
  api.OnTaxiNodeEnter(onNodeEnter)
  local added = Flights:Read(api.TaxiMapNodes())
  if added > 0 then
    ns.Journal:Append("flight-paths", "taxi-map", { added = added })
    if ns.Facade.Route then ns.Facade.Route:Schedule() end
  end
end)

local function routeFlightPaths()
  local route, out = ns.Facade.Route, {}
  if not route then return out end
  local window, ctx = route:Window()
  for _, item in ipairs(window or {}) do
    for _, e in ipairs(item.step.elements) do
      if e.kind == "fp" and e.location and ns.RouteFilter.Applies(e.filter, ctx) then out[#out + 1] = e.location end
    end
  end
  return out
end

ns.Events:On("UI_INFO_MESSAGE", function(_, message)
  if not message or message ~= api.NewFlightPathText() then return end
  local answer = ns.Sources and ns.Sources:Ask("TravelSource", "FlightMasterIn", api.PlayerFaction(), api.PlayerMapId())
  if Flights:Learned(answer and answer.value, routeFlightPaths()) and ns.Facade.Route then ns.Facade.Route:Schedule() end
end)

local HOVER_TO_FLIGHT = 30

ns.Events:On("PLAYER_CONTROL_LOST", function()
  api.After(1, function()
    if not (hovered and ns.Features:IsOn("flightTimers") and api.OnTaxi()) then return end
    if api.Uptime() - hovered.at > HOVER_TO_FLIGHT then return end
    Flights.flying = { to = hovered.to, from = hovered.from, seconds = hovered.seconds, started = api.Uptime() }
    hovered = nil
    if ns.FlightTimer then ns.FlightTimer:Start(Flights.flying) end
  end)
end)

ns.Events:On("PLAYER_CONTROL_GAINED", function()
  local flight = Flights.flying
  if not flight then return end
  Flights.flying = nil
  if ns.FlightTimer then ns.FlightTimer:Stop() end
  ns.Journal:Append("flight", flight.to, { from = flight.from, expected = flight.seconds, took = math.floor(api.Uptime() - flight.started + 0.5) })
end)

ns.Flights = Flights
ns.Boot:Step("Features\\Travel\\Flights.lua")
