local _, ns = ...

local api, Route, State = ns.ClientApi, ns.Facade.Route, ns.RouteState
local ask = State.Ask

local function zoneOf(uiMapId) return uiMapId and (api.MapZone(uiMapId) or uiMapId) end

local function world(point)
  if not point then return nil end
  local x, y, inst = api.MapToWorld(point.uiMapId, point.x, point.y)
  return x and { x = x, y = y, inst = inst } or nil
end

local function yardsBetween(a, b)
  if not (a and b and a.inst == b.inst) then return math.huge end
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function indoors() return api.Indoors and api.Indoors() or nil end

local function legSeconds(yards, inside)
  local P, run = ns.RoutePace, Route.WALK_SPEED
  if not P then return yards / run end
  return P.Seconds(yards, P:Live(run), run, inside, P.BUILDS[api.PlayerRaceFile and api.PlayerRaceFile()])
end

local function secondsFrom(from)
  return function(step)
    local w = world(Route:Point(step))
    if not (from and w and w.inst == from.inst) then return nil end
    return legSeconds(yardsBetween(w, from), from.indoors)
  end
end

local function landingMaster()
  local F = ns.Flights
  return F and F.flying and F.flying.to and F:Master(F.flying.to)
end

local function origin()
  if api.OnTaxi and api.OnTaxi() then
    local m = landingMaster()
    if not m then return nil end
    return { x = m.world.x, y = m.world.y, inst = m.world.inst, zone = zoneOf(m.point and m.point.uiMapId), sub = "" }
  end
  local px, py, pinst = api.PlayerWorldPosition()
  if not px then return nil end
  return { x = px, y = py, inst = pinst, zone = zoneOf(api.PlayerMapId()), sub = api.SubZoneText(), indoors = indoors() }
end

local travel
local function travelData()
  if travel then return travel end
  travel = { ports = {}, crossings = {} }
  for _, p in ipairs(ask("SpotSource", "Ports", api.PlayerFaction()) or {}) do
    p.world = world(p.point)
    if p.world then travel.ports[#travel.ports + 1] = p end
  end
  for _, c in ipairs(ask("SpotSource", "Crossings") or {}) do
    c.world = world(c.point)
    if c.world then travel.crossings[#travel.crossings + 1] = c end
  end
  local joined, docked = {}, {}
  for _, c in ipairs(travel.crossings) do
    joined[c.a .. ":" .. c.b], joined[c.b .. ":" .. c.a] = true, true
  end
  for _, c in ipairs(ask("TravelSource", "Roads") or {}) do
    c.world = world(c.point)
    if c.world and not joined[c.a .. ":" .. c.b] then travel.crossings[#travel.crossings + 1] = c end
  end
  for _, p in ipairs(travel.ports) do
    docked[p.name] = true
  end
  for _, p in ipairs(ask("TravelSource", "Boats") or {}) do
    p.world = world(p.point)
    if p.world and not docked[p.name] then travel.ports[#travel.ports + 1] = p end
  end
  for _, p in ipairs(travel.ports) do
    p.zone = zoneOf(p.point.uiMapId)
  end
  return travel
end

local paths, pathsLevel = {}, nil
local function roadTo(fromZone, toZone)
  local level = api.PlayerLevel and api.PlayerLevel()
  if pathsLevel ~= level then
    paths, pathsLevel = {}, level
  end
  local key = tostring(fromZone) .. ":" .. tostring(toZone)
  if not paths[key] then
    local crossings = travelData().crossings
    local path, past = ns.RouteGuide.Path(crossings, fromZone, toZone, Route.Shut)
    paths[key] = {
      path = path,
      past = past and path ~= nil,
      none = #crossings > 0 and not path and fromZone ~= nil and toZone ~= nil and fromZone ~= toZone,
    }
  end
  return paths[key]
end

Route.RIDE_SECONDS, Route.PAST_SECONDS, Route.ROADLESS_SECONDS = 300, 3600, 36000

function Route.Shut(uiMapId)
  local floor = ns.Zones and ns.Zones.Floor and ns.Zones:Floor(uiMapId)
  return floor ~= nil and floor > (api.PlayerLevel() or 60) + ns.RoutePort.REALIGN_RED
end

local function walkSeconds(from, fromZone, to, toZone, inside)
  local road = roadTo(fromZone, toZone)
  return legSeconds(ns.RouteGuide.WalkYards(nil, from, fromZone, to, toZone, road.path), inside)
    + (road.past and Route.PAST_SECONDS or road.none and Route.ROADLESS_SECONDS or 0)
end

local CAPITALS = { 1453, 1454, 1455, 1456, 1457, 1458 }

local function onMap(w, uiMapId)
  local x, y = api.WorldToMap(w.inst, w.x, w.y, uiMapId)
  return x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 and { uiMapId = uiMapId, x = x, y = y } or nil
end

local function playerPoint()
  local px, py, pinst = api.PlayerWorldPosition()
  return px and { x = px, y = py, inst = pinst, indoors = indoors() } or nil
end

Route.WALK_SPEED, Route.FLY_FROM = 7, 800

local function masterZone(m) return zoneOf(m.point and m.point.uiMapId) end

local WEIGHED =
  { chosen = 1, slower = 2, destination = 3, route = 4, unlinked = 5, unlearned = 6, class = 7, faction = 8 }

local function townIn(name) return string.match(name, "^%s*([^,]-)%s*,") end

local function travelSeconds(a, b)
  if not (a and b) or a.inst ~= b.inst then return nil end
  local walk, F = legSeconds(yardsBetween(a, b), a.indoors), ns.Flights
  if not F or walk < Route.FLY_FROM / Route.WALK_SPEED then return walk end
  local landing, near
  for _, l in ipairs(F:Landings(a.inst)) do
    local d = yardsBetween(l.world, b)
    if not near or d < near then
      landing, near = l, d
    end
  end
  local from = landing and F:From(a, landing.names[1])
  if not from then return walk end
  return math.min(
    walk,
    legSeconds(yardsBetween(from.world, a), a.indoors) + legSeconds(near) + F.Seconds(from, landing)
  )
end

local function weighedLine(standing)
  local list = {}
  for _, s in pairs(standing) do
    if WEIGHED[s.why] then list[#list + 1] = s end
  end
  table.sort(list, function(a, b)
    if WEIGHED[a.why] ~= WEIGHED[b.why] then return WEIGHED[a.why] < WEIGHED[b.why] end
    return a.name < b.name
  end)
  local parts = {}
  for i, s in ipairs(list) do
    parts[i] = s.name .. "=" .. s.why
  end
  return table.concat(parts, "; ")
end

local function recordStanding(standing, master, why)
  local s = standing[master.id]
  if not s or WEIGHED[why] and (not WEIGHED[s.why] or WEIGHED[why] < WEIGHED[s.why]) then
    standing[master.id] = { name = master.name, why = why }
  end
end

local function walkLeg(from, fromZone, to, toZone) return walkSeconds(from, fromZone, to, toZone, from.indoors) end

local function bestFlightOption(player, target, there, landings, direct)
  local F, here = ns.Flights, player.zone
  local chosen, dest, best, standing = nil, nil, direct, {}
  for _, landing in ipairs(landings) do
    local from, _, weighed = F:From(player, landing.names[1])
    for _, w in ipairs(weighed or {}) do
      recordStanding(standing, w.m, w.why or "slower")
    end
    if from then
      local seconds = walkLeg(player, here, from.world, masterZone(from))
        + F.Seconds(from, landing)
        + walkLeg(landing.world, masterZone(landing), target, there)
      if seconds < best then
        chosen, dest, best = from, landing, seconds
      end
    end
  end
  if chosen then recordStanding(standing, chosen, "chosen") end
  return chosen, dest, best, standing
end

function Route:Flight(step, point)
  local player, target = origin(), world(point)
  if not (player and target and ns.Flights and ns.RouteGuide and target.inst == player.inst) then return nil end
  local there = zoneOf(point.uiMapId)
  local direct = walkLeg(player, player.zone, target, there)
  if direct < Route.FLY_FROM / Route.WALK_SPEED and step.trip ~= "fly" then return nil, direct end
  local F = ns.Flights
  local landings = step.fly and step.fly.to and { F:Master(step.fly.to) } or F:Landings(player.inst)
  local m, dest, best, standing = bestFlightOption(player, target, there, landings, direct)
  self.flightChoice = { step = step.id, masters = weighedLine(standing) }
  if not m then return nil, best end
  local place = #m.names == 1 and townIn(m.names[1]) or m.zone or "?"
  local to = dest.names[1]
  return {
    kind = "flight",
    to = to,
    zone = masterZone(m),
    arrow = { instance = m.world.inst, x = m.world.x, y = m.world.y },
    text = string.format("Fly to %s from %s, %s", (step.fly and step.fly.town) or townIn(to) or to, m.name, place),
    key = string.format("flight:%s:%s:%.1f:%.1f", tostring(m.id), to, m.world.x, m.world.y),
  },
    best
end

local function townOf(m) return m.names[1] and (townIn(m.names[1]) or m.names[1]) or m.zone or "?" end

local function tripOver(point, lacking)
  local player, target = origin(), world(point)
  local F, data, masters, seen = ns.Flights, travelData(), {}, {}
  for _, p in ipairs(F and data.ports or {}) do
    for _, m in ipairs(seen[p.world.inst] and {} or F:Landings(p.world.inst)) do
      if not m.to then masters[#masters + 1] = { m = m, world = m.world, zone = masterZone(m) } end
    end
    for _, m in ipairs(seen[p.world.inst] and {} or F:Masters()) do
      if m.to and m.world.inst == p.world.inst then
        masters[#masters + 1] = { m = m, world = m.world, zone = masterZone(m) }
      end
    end
    seen[p.world.inst] = true
  end
  for _, m in ipairs(lacking or {}) do
    masters[#masters + 1] = { m = m, world = m.world, zone = masterZone(m), lacking = true }
  end
  return ns.RouteGuide.Voyage({
    player = player,
    zone = player.zone,
    target = target,
    targetZone = zoneOf(point.uiMapId),
    ports = data.ports,
    masters = masters,
    ride = Route.RIDE_SECONDS,
    fly = function(a, b)
      local to = b.m.names[1]
      local flies = to and not b.lacking and (a.m.to == to or not a.m.to and a.m.names[1] ~= to and F:Flies(a.m, to))
      return flies and F.Seconds(a.m, b.m) or math.huge
    end,
    walk = function(a, b) return walkSeconds(a.world, a.zone, b.world, b.zone, a.world.indoors) end,
  })
end

Route.LEARN_SAVES = 120

function Route:LearnStop(point, lacking)
  local player = origin()
  local F = ns.Flights
  local settled = {}
  for _, f in ipairs(lacking or {}) do
    local m = f.world and player and f.world.inst == player.inst and #(f.names or {}) == 1 and F:Master(f.names[1])
    if m then settled[#settled + 1] = m end
  end
  if not (point and settled[1] and world(point) and ns.RouteGuide) then return nil end
  local now = tripOver(point)
  if not now or now.seconds <= Route.RIDE_SECONDS then return nil end
  local with = tripOver(point, settled)
  local first = with and with.first
  if not (first and first.lacking) or now.seconds - with.seconds < Route.LEARN_SAVES then return nil end
  return first.m.id, now.seconds - with.seconds
end

function Route:Voyage(point, seconds)
  local player, target = origin(), world(point)
  if not (player and target and ns.RouteGuide) then return nil end
  if player.inst == target.inst and (seconds or 0) <= Route.RIDE_SECONDS then return nil end
  local F, trip = ns.Flights, tripOver(point)
  if not (trip and trip.dock) or (player.inst == target.inst and trip.seconds >= seconds) then return nil end
  local function leg(w, text, zone)
    return {
      kind = trip.to and "flight" or "dock",
      zone = zone,
      arrow = { instance = w.inst, x = w.x, y = w.y },
      text = text,
      key = string.format("voyage:%s:%s:%.1f:%.1f", trip.dock.name, trip.landing.name, w.x, w.y),
    }
  end
  local ship = trip.dock.kind or "boat"
  if trip.to then
    local m = trip.master.m
    local to = m.to and F:Master(m.to) or trip.to.m
    local dock = townOf(to) ~= trip.dock.name and " at " .. trip.dock.name or ""
    local plan = leg(
      m.world,
      string.format(
        "Fly to %s from %s, %s, then take the %s%s to %s",
        townOf(to),
        m.name,
        townOf(m),
        ship,
        dock,
        trip.landing.name
      ),
      masterZone(m)
    )
    plan.to = to.names[1]
    return plan
  end
  return leg(
    trip.dock.world,
    string.format("Take the %s at %s to %s", ship, trip.dock.name, trip.landing.name),
    trip.dock.zone
  )
end

function Route:WalkFirst(planned)
  local player, zone = origin(), planned.zone
  if not (player and zone and player.zone and player.zone ~= zone) then return end
  local path = {}
  for _, leg in ipairs(roadTo(player.zone, zone).path or {}) do
    path[#path + 1] = leg
  end
  local function gap(w) return math.sqrt((w.x - player.x) ^ 2 + (w.y - player.y) ^ 2) end
  while path[1] and gap(path[1].crossing.world) <= ns.RouteGuide.CROSSED do
    table.remove(path, 1)
  end
  local first = path[1] and path[1].crossing.world
  if not first then return end
  planned.arrow = { instance = first.inst, x = first.x, y = first.y }
  planned.text = ns.RouteGuide.Walk(path, api.MapName)
    .. ", then "
    .. string.lower(string.sub(planned.text, 1, 1))
    .. string.sub(planned.text, 2)
  planned.key = string.format("%s:walk:%.1f:%.1f", planned.key, first.x, first.y)
end

function Route:Plan(point, spot)
  local guide = ns.RouteGuide
  local input = { step = point, spot = spot, target = world(point) or spot, zoneName = api.MapName }
  local from = origin()
  if from then
    input.player = { x = from.x, y = from.y, inst = from.inst }
    local data = travelData()
    input.ports, input.crossings, input.shut = data.ports, data.crossings, Route.Shut
    input.zone, input.sub = from.zone, from.sub
    input.targetZone = point and zoneOf(point.uiMapId)
    if spot and spot.sub then input.entrance = ns.QuestSpots:Entrance(spot.sub, spot) end
  end
  return guide.Plan(input)
end

ns.RouteTrips = {
  ZoneOf = zoneOf,
  World = world,
  YardsBetween = yardsBetween,
  OnMap = onMap,
  CAPITALS = CAPITALS,
  PlayerPoint = playerPoint,
  Origin = origin,
  LandingMaster = landingMaster,
  TravelSeconds = travelSeconds,
  SecondsFrom = secondsFrom,
}
ns.Boot:Step("Features\\Route\\Trips.lua")
