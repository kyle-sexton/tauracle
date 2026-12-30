local _, ns = ...

local api = ns.ClientApi

local Flights = {}

local function ask(port, method, ...)
  local answer = ns.Sources and ns.Sources:Ask(port, method, ...)
  return answer and answer.value
end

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

local function times() return ask("TravelSource", "FlightTimes", api.PlayerFaction()) end

local function places() return ask("TravelSource", "FlightPlaces", api.PlayerFaction()) end

function Flights:Knows(location)
  local r = record()
  if not (r.seen and location) then return nil end
  if r.known[location] then return true end
  local matched, all = false, times() or {}
  if all[location] then return false end
  for name in pairs(all) do
    if Flights.Matches(name, location) then
      matched = true
      if r.known[name] then return true end
    end
  end
  if not matched then return nil end
  return false
end

local masters, mastersFaction

function Flights:Read(nodes, at)
  local r, added = record(), 0
  r.seen = true
  for _, node in ipairs(nodes) do
    if node.name and (node.kind == "CURRENT" or node.kind == "REACHABLE") and not r.known[node.name] then
      r.known[node.name] = true
      added = added + 1
    end
    if at and node.kind == "CURRENT" and node.name then
      r.at = type(r.at) == "table" and r.at or {}
      r.at[node.name], masters = { x = at.x, y = at.y, inst = at.inst }, nil
    end
  end
  return added
end

Flights.SERVE_REACH, Flights.LEARNED_REACH = 500, 60

local function yards(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

function Flights.Pair(npcs, names, learned, nodes)
  local out = {}
  local function beside(place, npc)
    return place and npc.world and place.inst == npc.world.inst and yards(place, npc.world) <= Flights.LEARNED_REACH
  end
  for _, npc in ipairs(npcs) do
    local candidates, settled = {}, nil
    for _, name in ipairs(names) do
      local stands = beside(nodes and nodes[name], npc)
      if stands or (npc.zone and Flights.Matches(name, npc.zone)) then
        candidates[#candidates + 1] = name
        if stands or beside(learned and learned[name], npc) then settled = name end
      end
    end
    if #candidates > 0 then
      out[#out + 1] = {
        id = npc.id,
        name = npc.name,
        zone = npc.zone,
        point = npc.point,
        world = npc.world,
        names = settled and { settled } or candidates,
      }
    end
  end
  return out
end

local LETTER = { Horde = "H", Alliance = "A" }

Flights.FIXED = {
  [11798] = { faction = "Horde", class = "DRUID", to = "Thunder Bluff, Mulgore" },
  [11800] = { faction = "Alliance", class = "DRUID", to = "Rut'theran Village, Teldrassil", seconds = 153 },
}

function Flights.Serves(id, faction, class)
  local fixed = Flights.FIXED[id]
  if not fixed then return true end
  if fixed.faction ~= faction then return false, "faction" end
  if fixed.class ~= class then return false, "class" end
  return true
end

local fixed, view, viewClass, barred = {}, nil, nil, {}

local function loadMasters(faction)
  if not (Flights.ready or ns.GeneratedRoute) then return false end
  local flags = ask("QuestSource", "NpcFlags")
  local found = flags
    and flags.FLIGHT_MASTER
    and ask("QuestSource", "NpcsWithFlags", { FLIGHT_MASTER = flags.FLIGHT_MASTER })
  if not found then return false end
  local npcs, names = {}, {}
  fixed, view, barred = {}, nil, {}
  for _, npc in ipairs(found.FLIGHT_MASTER or {}) do
    if npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[faction] then
      for _, p in ipairs(npc.points or {}) do
        local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
        if x then
          local m = {
            id = npc.id,
            name = npc.name,
            zone = api.MapName(p.uiMapId),
            point = p,
            world = { x = x, y = y, inst = inst },
          }
          local list = Flights.FIXED[npc.id] and fixed or npcs
          list[#list + 1] = m
        end
      end
    end
  end
  for name in pairs(times() or {}) do
    names[#names + 1] = name
  end
  table.sort(names)
  masters, mastersFaction = Flights.Pair(npcs, names, record().at, places()), faction
  return true
end

local function fixedView(faction, class)
  if view and viewClass == class then return view end
  view, viewClass, barred = {}, class, {}
  for i, m in ipairs(masters) do
    view[i] = m
  end
  for _, m in ipairs(fixed) do
    local serves, why = Flights.Serves(m.id, faction, class)
    local route = Flights.FIXED[m.id]
    local entry = { id = m.id, name = m.name, zone = m.zone, point = m.point, world = m.world, names = {} }
    if serves then
      entry.to, entry.seconds = route.to, route.seconds
      view[#view + 1] = entry
    else
      entry.why = why
      barred[#barred + 1] = entry
    end
  end
  return view
end

function Flights:Masters()
  local faction = api.PlayerFaction()
  if not (masters and mastersFaction == faction) and not loadMasters(faction) then return {} end
  if #fixed == 0 then return masters end
  return fixedView(faction, api.PlayerClass())
end

function Flights:Unlearned(ahead)
  local r, out = record(), {}
  if not r.seen then return out end
  for _, m in ipairs(self:Masters()) do
    local skip = m.to ~= nil
    for _, name in ipairs(m.names) do
      skip = skip or r.known[name] == true
      for _, location in ipairs(ahead or {}) do
        skip = skip or Flights.Matches(name, location)
      end
    end
    if not skip then
      local one = #m.names == 1 and m.names[1]
      out[#out + 1] = {
        id = m.id,
        name = m.name,
        town = one and string.match(one, "^%s*([^,]-)%s*,") or m.zone,
        location = one or m.zone,
        names = m.names,
        point = m.point,
        world = m.world,
      }
    end
  end
  return out
end

Flights.NEAR_REACH = 150

local function named(locations, names)
  for _, location in ipairs(locations or {}) do
    for _, name in ipairs(names) do
      if Flights.Matches(name, location) then return true end
    end
  end
  return false
end

local function fpLocations(elements)
  local out = {}
  for _, e in ipairs(elements or {}) do
    if e.kind == "fp" and e.location then out[#out + 1] = e.location end
  end
  return out
end

local function copyNear(best, bestYards)
  local near = {}
  for k, v in pairs(best) do
    near[k] = v
  end
  near.yards = bestYards
  return near
end

local function nearReason(m, d, here)
  if d > Flights.NEAR_REACH then return "far" end
  if named(here, m.names or { m.location }) then return "step" end
  return nil
end

function Flights.Nearest(unlearned, player, elements)
  if not player then return nil, "none" end
  local here = fpLocations(elements)
  local best, bestYards, nearest, nearestYards, held = nil, nil, nil, nil, nil
  for _, m in ipairs(unlearned) do
    if m.world and m.world.inst == player.inst then
      local d = yards(m.world, player)
      local why = nearReason(m, d, here)
      if not why and (not best or d < bestYards) then
        best, bestYards = m, d
      end
      if why == "step" and (not held or d < held.yards) then held = { m = m, yards = d } end
      if not nearest or d < nearestYards then
        nearest, nearestYards = m, d
      end
    end
  end
  if best then return copyNear(best, bestYards), "near", best, bestYards end
  if held then return nil, "step", held.m, held.yards end
  return nil, nearest and "far" or "none", nearest, nearestYards
end

function Flights:Nearby(player, elements)
  if not record().seen then return nil, "unread" end
  return Flights.Nearest(self:Unlearned(), player, elements)
end

function Flights.NearLine(near)
  return string.format(
    "Get the flight path: %s, %s (%d yd)",
    near.name or "?",
    near.town or "?",
    math.floor(near.yards + 0.5)
  )
end

local function known(m)
  local r = record()
  for _, name in ipairs(m.names) do
    if not (r.seen and r.known[name]) then return false end
  end
  return true
end

local function holds(m, name)
  for _, n in ipairs(m.names) do
    if n == name then return true end
  end
  return false
end

function Flights:Serving(world, town)
  local best, bestYards
  for _, m in ipairs(world and self:Masters() or {}) do
    local d = m.world.inst == world.inst and yards(m.world, world)
    if d and d <= Flights.SERVE_REACH and #m.names == 1 and known(m) and (not best or d < bestYards) then
      best, bestYards = m, d
    end
  end
  if best then return best.names[1] end
  local found
  for name in pairs(town and record().known or {}) do
    if Flights.Matches(name, town) then
      if found then return nil end
      found = name
    end
  end
  return found
end

function Flights:Landings(inst)
  local out, list, fixedTo = {}, self:Masters(), {}
  for _, m in ipairs(list) do
    if m.to and m.world.inst == inst then fixedTo[m.to] = true end
  end
  for _, m in ipairs(list) do
    if m.world.inst == inst and #m.names == 1 and (known(m) or fixedTo[m.names[1]]) then out[#out + 1] = m end
  end
  return out
end

function Flights:Master(to)
  for _, m in ipairs(self:Masters()) do
    if #m.names == 1 and m.names[1] == to then return m end
  end
  return nil
end

Flights.FLY_SPEED = 19.5

function Flights.Seconds(from, to)
  local seconds = from.seconds or (#from.names == 1 and Flights.Time(times(), from.names[1], { to.names[1] })) or nil
  return seconds or yards(from.world, to.world) / Flights.FLY_SPEED
end

function Flights.Linked(nodes, learned, from, to)
  if not (nodes and nodes[from] and nodes[to]) then return true end
  local queue, seen, head = { from }, { [from] = true }, 1
  while queue[head] do
    for _, name in ipairs(nodes[queue[head]] and nodes[queue[head]].links or {}) do
      if name == to then return learned[to] == true end
      if learned[name] and not seen[name] then
        seen[name], queue[#queue + 1] = true, name
      end
    end
    head = head + 1
  end
  return false
end

function Flights:Flies(from, to) return Flights.Linked(places(), record().known, from.names[1], to) end

local function fromReason(m, player, dest, to, nodes, learned)
  if m.world.inst ~= player.inst or (dest and dest.world.inst ~= m.world.inst) then return "continent" end
  if holds(m, to) then return "destination" end
  if m.to then return m.to ~= to and "route" or nil end
  if not known(m) then return "unlearned" end
  if #m.names == 1 and not Flights.Linked(nodes, learned, m.names[1], to) then return "unlinked" end
  return nil
end

function Flights:From(player, to)
  local list, dest = self:Masters(), nil
  for _, m in ipairs(list) do
    if holds(m, to) then dest = m end
  end
  local best, bestYards, weighed = nil, nil, {}
  if not (player and to) then return nil, nil, weighed end
  local nodes, learned = places(), record().known
  for _, m in ipairs(list) do
    local why = fromReason(m, player, dest, to, nodes, learned)
    weighed[#weighed + 1] = { m = m, why = why }
    if not why then
      local d = yards(m.world, player)
      if not best or d < bestYards then
        best, bestYards = m, d
      end
    end
  end
  for _, m in ipairs(barred) do
    weighed[#weighed + 1] = { m = m, why = m.world.inst == player.inst and m.why or "continent" }
  end
  return best, bestYards, weighed
end

function Flights:At(player)
  for _, m in ipairs(player and self:Masters() or {}) do
    if #m.names == 1 and m.world.inst == player.inst and yards(m.world, player) <= Flights.LEARNED_REACH then
      return m.names[1]
    end
  end
  return nil
end

function Flights:Learned(name, locations)
  local r = record()
  local kept = name and { name } or locations or {}
  if not kept[1] then return nil end
  for _, k in ipairs(kept) do
    r.known[k] = true
  end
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

local function playerWorld()
  if not api.PlayerWorldPosition then return nil end
  local x, y, inst = api.PlayerWorldPosition()
  return x and { x = x, y = y, inst = inst } or nil
end

ns.Events:On("TAXIMAP_OPENED", function()
  api.OnTaxiNodeEnter(onNodeEnter)
  local added = Flights:Read(api.TaxiMapNodes(), playerWorld())
  if added > 0 then
    ns.Journal:Append("flight-paths", "taxi-map", { added = added })
    if ns.Facade.Route then ns.Facade.Route:Schedule() end
  end
end)

ns.Events:On("PLAYER_ENTERING_WORLD", function()
  api.After(5, function()
    Flights.ready = true
    if ns.Facade.Route then ns.Facade.Route:Schedule() end
  end)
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
  local current = route.current
  for _, location in ipairs(fpLocations(current and current.inserted and current.value.elements)) do
    out[#out + 1] = location
  end
  return out
end

ns.Events:On("UI_INFO_MESSAGE", function(_, message)
  if not message or message ~= api.NewFlightPathText() then return end
  local inZone = ask("TravelSource", "FlightMasterIn", api.PlayerFaction(), api.PlayerMapId())
  if Flights:Learned(Flights:At(playerWorld()) or inZone, routeFlightPaths()) and ns.Facade.Route then
    ns.Facade.Route:Schedule()
  end
end)

local HOVER_TO_FLIGHT = 30

function Flights:Start(flight)
  Flights.flying = { to = flight.to, from = flight.from, seconds = flight.seconds, started = api.Uptime() }
  record().flying = Flights.flying
  if ns.FlightTimer then ns.FlightTimer:Start(Flights.flying) end
end

ns.Events:On("PLAYER_CONTROL_LOST", function()
  api.After(1, function()
    if not (hovered and ns.Features:IsOn("flightTimers") and api.OnTaxi()) then return end
    if api.Uptime() - hovered.at > HOVER_TO_FLIGHT then return end
    local flight = hovered
    hovered = nil
    Flights:Start(flight)
  end)
end)

ns.Events:On("PLAYER_ENTERING_WORLD", function()
  local r = record()
  local kept = r.flying
  if type(kept) == "table" and kept.to and kept.seconds and kept.started and api.OnTaxi() then
    Flights.flying = kept
    if ns.FlightTimer and ns.Features:IsOn("flightTimers") then ns.FlightTimer:Start(kept) end
  else
    r.flying = nil
  end
end)

ns.Events:On("PLAYER_CONTROL_GAINED", function()
  local flight = Flights.flying
  record().flying = nil
  if not flight then return end
  Flights.flying = nil
  if ns.FlightTimer then ns.FlightTimer:Stop() end
  ns.Journal:Append(
    "flight",
    flight.to,
    { from = flight.from, expected = flight.seconds, took = math.floor(api.Uptime() - flight.started + 0.5) }
  )
end)

ns.Flights = Flights
ns.Boot:Step("Features\\Travel\\Flights.lua")
