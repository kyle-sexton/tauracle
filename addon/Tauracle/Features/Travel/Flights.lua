-- Travel slice, flights: how long a flight takes, on the flight master's map tooltips and as a timer while flying (as
-- RestedXP's flight timers, RXPGuides Timers.lua:183-319, rewritten), and the flight paths this character knows, which
-- complete a route step's `.fp` (Features/Route/Port.lua). Times come from TravelSource (Sources/RestedXP/Travel.lua).
-- Nothing here takes a flight: the flight starts on the player's own click, and the timer starts when the game moves
-- the player onto the taxi.
local _, ns = ...

local api = ns.ClientApi

local Flights = {}

-- Taxi map spots as RXPGuides Timers.lua GetFlightHash keys them, so a leg's end matches its node.
local function spot(x, y) return math.floor(x * 4096) + math.floor(y * 4096) * 4096 end

--- The taxi names of a flight's stops in order, the destination last: each leg's node by its slot, else by where the leg
--- ends; the destination alone when a leg matches no node. nodes = { { index, name, x?, y? } }, legs = ClientApi.TaxiLegs.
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

--- Seconds of a flight from `from` through `stops` (taxi names, the destination last): the direct time either way when
--- known, else the sum of each leg's time either way, else nil. times = { [from] = { [to] = seconds } }.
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

--- "1:05" for 65 seconds.
function Flights.Clock(seconds)
  seconds = math.max(0, math.floor(seconds + 0.5))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- This character's flight paths: TauracleCharacter.flights = { seen = read the flight master's map at least once,
-- known = { [taxi name] = true }, flying? = the flight under way (Flights:Start), kept through a /reload }.
local function record()
  local c = ns.Plan:Character()
  c.flights = type(c.flights) == "table" and c.flights or {}
  c.flights.known = type(c.flights.known) == "table" and c.flights.known or {}
  return c.flights
end

--- Whether a taxi name ("Lakeshire, Redridge") is the flight master a route step's `.fp` names: the name holds the
--- location ("Lakeshire"), or the location holds the name's place or zone ("Redridge Mountains", "The Crossroads",
--- "Stormwind City"). RXPGuides functions.lua fp matches only the first way, which misses the last three.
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

--- Whether the character has the flight path a route step names; nil, so the step never holds the route, until a flight
--- master's map has been read (a path learned before Tauracle kept count), or when no flight master of the faction
--- matches the location.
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

local masters, mastersFaction

--- Notes the paths a flight master's map shows as reachable (and the one the player stands at), and where the player
--- stands (`at`, a world point) as the spot of the flight master they talk to. Returns how many are new.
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

-- Yards: a flight master within SERVE_REACH of a place serves it (about a town across); one within LEARNED_REACH of the
-- spot where the player opened a flight master's map is that flight master. Basis: judgment.
Flights.SERVE_REACH, Flights.LEARNED_REACH = 500, 60

local function yards(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

--- The taxi names each flight master NPC may be. Pure. npcs = { { id, name, zone (its map's name), point, world } },
--- names = { taxi name }, learned = { [taxi name] = world } (Flights:Read's spots). A name matching the NPC's zone
--- (Flights.Matches) is a candidate; a learned spot of a candidate beside the NPC settles it. Returns the npcs, each with
--- `names` (one when settled, several when the data cannot tell them apart, as The Barrens' three); none dropped.
function Flights.Pair(npcs, names, learned)
  local out = {}
  for _, npc in ipairs(npcs) do
    local candidates, settled = {}, nil
    for _, name in ipairs(names) do
      if npc.zone and Flights.Matches(name, npc.zone) then
        candidates[#candidates + 1] = name
        local spot = learned and learned[name]
        if spot and npc.world and spot.inst == npc.world.inst and yards(spot, npc.world) <= Flights.LEARNED_REACH then settled = name end
      end
    end
    if #candidates > 0 then
      out[#out + 1] = { id = npc.id, name = npc.name, zone = npc.zone, point = npc.point, world = npc.world, names = settled and { settled } or candidates }
    end
  end
  return out
end

local LETTER = { Horde = "H", Alliance = "A" }

-- Flight masters off the taxi network, by NPC id: each flies characters of one faction and class from its spot to one
-- taxi node (`to`) through its gossip, with no flight path to learn; `seconds` is the flight's time where known.
-- QuestieDB flags them as flight masters friendly to both factions, so without this they pass for the zone's taxi node.
-- Basis: RXPGuides' Forever guides, Horde-12-22_Barrens.lua (`step << Druid`, .target Bunthen Plainswind, .fly Thunder
-- Bluff) and Alliance-11-20.lua (`step << Druid`, .target Silva Fil'naveth, .fly Teldrassil, .timer 153).
Flights.FIXED = {
  [11798] = { faction = "Horde", class = "DRUID", to = "Thunder Bluff, Mulgore" },
  [11800] = { faction = "Alliance", class = "DRUID", to = "Rut'theran Village, Teldrassil", seconds = 153 },
}

--- Whether flight master `id` flies a character of `faction` and `class` (a FIXED one only its own; any other, all):
--- true, or false and "faction" or "class".
function Flights.Serves(id, faction, class)
  local fixed = Flights.FIXED[id]
  if not fixed then return true end
  if fixed.faction ~= faction then return false, "faction" end
  if fixed.class ~= class then return false, "class" end
  return true
end

-- The faction's FIXED flight masters (one per spawn), and the view of Flights:Masters for one class: `masters` with the
-- FIXED ones serving it, and the rest `barred` (each with `why`, "faction" or "class").
local fixed, view, viewClass, barred = {}, nil, nil, {}

--- The faction's flight masters (QuestieDB NPCs with the flight master flag, one per spawn on a known world point),
--- paired with taxi names (Flights.Pair); read once, again after a new spot is learned. A FIXED one serving this
--- character comes with `to` (and `seconds`) and no taxi names of its own.
function Flights:Masters()
  local faction = api.PlayerFaction()
  if not (masters and mastersFaction == faction) then
    -- The first read walks every NPC; it waits until the login burst has passed (as Features/Quests/Townsfolk.lua).
    if not Flights.ready then return {} end
    local function ask(method, ...)
      local answer = ns.Sources and ns.Sources:Ask("QuestSource", method, ...)
      return answer and answer.value
    end
    local flags = ask("NpcFlags")
    local found = flags and flags.FLIGHT_MASTER and ask("NpcsWithFlags", { FLIGHT_MASTER = flags.FLIGHT_MASTER })
    if not found then return {} end
    local npcs, names = {}, {}
    fixed, view, barred = {}, nil, {}
    for _, npc in ipairs(found.FLIGHT_MASTER or {}) do
      if npc.friendly == nil or npc.friendly == "AH" or npc.friendly == LETTER[faction] then
        for _, p in ipairs(npc.points or {}) do
          local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
          if x then
            local m = { id = npc.id, name = npc.name, zone = api.MapName(p.uiMapId), point = p, world = { x = x, y = y, inst = inst } }
            local list = Flights.FIXED[npc.id] and fixed or npcs
            list[#list + 1] = m
          end
        end
      end
    end
    for name in pairs(times() or {}) do names[#names + 1] = name end
    table.sort(names)
    masters, mastersFaction = Flights.Pair(npcs, names, record().at), faction
  end
  if #fixed == 0 then return masters end
  local class = api.PlayerClass()
  if view and viewClass == class then return view end
  view, viewClass, barred = {}, class, {}
  for i, m in ipairs(masters) do view[i] = m end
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

--- The faction's flight masters (Flights:Masters) none of whose paths the character knows, except one an `ahead`
--- location (a guide step's `.fp`) names: { id, name, town, location (the taxi name, or the zone while the data cannot
--- tell several apart), names (the taxi names it may be), point, world }. None until a flight master's map has been
--- read, as Flights:Knows.
function Flights:Unlearned(ahead)
  local r, out = record(), {}
  if not r.seen then return out end
  for _, m in ipairs(self:Masters()) do
    local skip = m.to ~= nil
    for _, name in ipairs(m.names) do
      skip = skip or r.known[name] == true
      for _, location in ipairs(ahead or {}) do skip = skip or Flights.Matches(name, location) end
    end
    if not skip then
      local one = #m.names == 1 and m.names[1]
      out[#out + 1] = { id = m.id, name = m.name, town = one and string.match(one, "^%s*([^,]-)%s*,") or m.zone,
        location = one or m.zone, names = m.names, point = m.point, world = m.world }
    end
  end
  return out
end

-- Yards: an unlearned flight master this near the player is named on the step frame. Basis:
-- Freewind Post's quest givers (RestedXP's 26-30 Thousand Needles steps 93-97) stand within about 90 yards of Nyse, its
-- flight master; 150 takes in such a town and stays well inside SERVE_REACH's town-across.
Flights.NEAR_REACH = 150

-- Whether one of `locations` (`.fp` locations) names one of the taxi names `names` (Flights.Matches).
local function named(locations, names)
  for _, location in ipairs(locations or {}) do
    for _, name in ipairs(names) do
      if Flights.Matches(name, location) then return true end
    end
  end
  return false
end

-- The `.fp` locations among a step's elements.
local function fpLocations(elements)
  local out = {}
  for _, e in ipairs(elements or {}) do
    if e.kind == "fp" and e.location then out[#out + 1] = e.location end
  end
  return out
end

--- The nearest flight master of `unlearned` (Flights:Unlearned's) on the continent of `player` (a world point) within
--- NEAR_REACH, passing over one whose path the step shown (`elements`) gets and one an `ahead` location (an `.fp` of
--- the guide's steps from here on) names: a path learned before the guide's own step marks that step done, which
--- moves the route past the open steps between (RoutePort.Upcoming). Returns that entry with `yards`, or nil. Pure.
--- Also returns why: "near" (one returned), "step" (the step shown gets the one in reach), "route" (the guide gets it
--- further on), "far" (none in reach), or "none" (none on the continent, or no position); then the nearest weighed
--- and its yards.
function Flights.Nearest(unlearned, player, elements, ahead)
  if not player then return nil, "none" end
  local here = fpLocations(elements)
  local best, bestYards, nearest, nearestYards, held = nil, nil, nil, nil, nil
  for _, m in ipairs(unlearned) do
    if m.world and m.world.inst == player.inst then
      local d = yards(m.world, player)
      local names = m.names or { m.location }
      local why = (d > Flights.NEAR_REACH and "far") or (named(here, names) and "step") or (named(ahead, names) and "route") or nil
      if not why and (not best or d < bestYards) then best, bestYards = m, d end
      if why and why ~= "far" and (not held or d < held.yards) then held = { m = m, yards = d, why = why } end
      if not nearest or d < nearestYards then nearest, nearestYards = m, d end
    end
  end
  if best then
    local near = {}
    for k, v in pairs(best) do near[k] = v end
    near.yards = bestYards
    return near, "near", best, bestYards
  end
  if held then return nil, held.why, held.m, held.yards end
  return nil, nearest and "far" or "none", nearest, nearestYards
end

--- Flights.Nearest over the paths this character lacks; nil and "unread" until a flight master's map has been read.
function Flights:Nearby(player, elements, ahead)
  if not record().seen then return nil, "unread" end
  return Flights.Nearest(self:Unlearned(), player, elements, ahead)
end

--- The step frame's line for a flight master near: "Get the flight path: Nyse, Freewind Post (35 yd)".
function Flights.NearLine(near)
  return string.format("Get the flight path: %s, %s (%d yd)", near.name or "?", near.town or "?", math.floor(near.yards + 0.5))
end

-- Whether every taxi name a flight master may be is a path the character has, by its exact name: Flights:Knows matches a
-- route step's location loosely, so a known Crossroads would vouch for Camp Taurajo in the same zone.
local function known(m)
  local r = record()
  for _, name in ipairs(m.names) do
    if not (r.seen and r.known[name]) then return false end
  end
  return true
end

local function holds(m, name)
  for _, n in ipairs(m.names) do if n == name then return true end end
  return false
end

--- The taxi name of the known flight master serving a place: the nearest settled one within SERVE_REACH of `world`,
--- else the one known path whose name matches `town` (Flights.Matches); nil when none or several.
function Flights:Serving(world, town)
  local best, bestYards
  for _, m in ipairs(world and self:Masters() or {}) do
    local d = m.world.inst == world.inst and yards(m.world, world)
    if d and d <= Flights.SERVE_REACH and #m.names == 1 and known(m) and (not best or d < bestYards) then best, bestYards = m, d end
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

--- The settled flight masters on continent `inst` that are known or a FIXED flight master's `to` there: where a flight
--- there may land.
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

--- The settled flight master named `to`, or nil.
function Flights:Master(to)
  for _, m in ipairs(self:Masters()) do
    if #m.names == 1 and m.names[1] == to then return m end
  end
  return nil
end

-- Straight-line yards a taxi covers in a second, for a flight with no time in the data. Basis: the median over RestedXP's
-- 803 Forever flight times between TaxiNodes positions (quartiles 16.6 and 22.6).
Flights.FLY_SPEED = 19.5

--- Seconds of a flight from flight master `from` (Flights:Masters' entry) to `to` (one, with a world point): a FIXED
--- flight's own time, else the data's time when `from` is settled and the time is known, else the straight line at
--- FLY_SPEED.
function Flights.Seconds(from, to)
  local seconds = from.seconds or (#from.names == 1 and Flights.Time(times(), from.names[1], { to.names[1] })) or nil
  return seconds or yards(from.world, to.world) / Flights.FLY_SPEED
end

--- The flight master nearest the player (world) with a path to taxi name `to`: a FIXED one serving the character whose
--- `to` it is, or one whose paths the character all knows; on the player's continent and the destination's (a
--- continent's flight paths join), not the destination itself; nil when none. Also returns its yards and every flight
--- master weighed: { { m, why } }, why nil for one that could fly there, else "continent", "destination", "route" (a
--- FIXED one flying elsewhere), "unlearned", or a barred FIXED one's "faction" or "class".
function Flights:From(player, to)
  local list, dest = self:Masters(), nil
  for _, m in ipairs(list) do if holds(m, to) then dest = m end end
  local best, bestYards, weighed = nil, nil, {}
  if not (player and to) then return nil, nil, weighed end
  for _, m in ipairs(list) do
    local why
    if m.world.inst ~= player.inst or (dest and dest.world.inst ~= m.world.inst) then why = "continent"
    elseif holds(m, to) then why = "destination"
    elseif m.to then why = m.to ~= to and "route" or nil
    elseif not known(m) then why = "unlearned" end
    weighed[#weighed + 1] = { m = m, why = why }
    if not why then
      local d = yards(m.world, player)
      if not best or d < bestYards then best, bestYards = m, d end
    end
  end
  for _, m in ipairs(barred) do
    weighed[#weighed + 1] = { m = m, why = m.world.inst == player.inst and m.why or "continent" }
  end
  return best, bestYards, weighed
end

--- Notes a path just learned: the flight master of the zone the player stands in (TravelSource FlightMasterIn), else,
--- for a zone with no known flight master, the location each `.fp` of the route's current steps names (as RXPGuides
--- functions.lua fp completes the step when FPbyZone does not know the zone). Returns the name kept, or nil.
function Flights:Learned(name, locations)
  local r = record()
  local kept = name and { name } or locations or {}
  if not kept[1] then return nil end
  for _, k in ipairs(kept) do r.known[k] = true end
  ns.Journal:Append("flight-path", kept[1], { seen = r.seen == true, count = #kept })
  return kept[1]
end

-- The flight the pointer last rested on: { to, seconds, at }; the player clicks a node only while over it.
local hovered

--- The flight to node `index` of the open taxi map, kept as the one about to start: { to, from, seconds, at }, or nil
--- when the node is not reachable or its time unknown. The route's flight automation calls it before it flies.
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
  local px, py, pinst = nil, nil, nil
  if api.PlayerWorldPosition then px, py, pinst = api.PlayerWorldPosition() end
  local added = Flights:Read(api.TaxiMapNodes(), px and { x = px, y = py, inst = pinst } or nil)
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

-- The `.fp` locations of the steps the route acts on now.
local function routeFlightPaths()
  local route, out = ns.Facade.Route, {}
  if not route then return out end
  local window, ctx = route:Window()
  for _, item in ipairs(window or {}) do
    for _, e in ipairs(item.step.elements) do
      if e.kind == "fp" and e.location and ns.RouteFilter.Applies(e.filter, ctx) then out[#out + 1] = e.location end
    end
  end
  -- The route's own "Get the flight path" step.
  local current = route.current
  for _, e in ipairs(current and current.inserted and current.value.elements or {}) do
    if e.kind == "fp" and e.location then out[#out + 1] = e.location end
  end
  return out
end

ns.Events:On("UI_INFO_MESSAGE", function(_, message)
  if not message or message ~= api.NewFlightPathText() then return end
  local answer = ns.Sources and ns.Sources:Ask("TravelSource", "FlightMasterIn", api.PlayerFaction(), api.PlayerMapId())
  if Flights:Learned(answer and answer.value, routeFlightPaths()) and ns.Facade.Route then ns.Facade.Route:Schedule() end
end)

-- A click on a node starts the flight a moment later; the hover that came before it says where to and how long.
local HOVER_TO_FLIGHT = 30

--- Starts the flight { to, from, seconds } now: its timer shows, and it is kept for the character so a /reload on the
--- taxi picks it up again (ClientApi.Uptime runs on through a /reload).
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

-- Loaded on the taxi (a /reload in the air): the flight kept before it, and its timer with the time left.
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
  ns.Journal:Append("flight", flight.to, { from = flight.from, expected = flight.seconds, took = math.floor(api.Uptime() - flight.started + 0.5) })
end)

ns.Flights = Flights
ns.Boot:Step("Features\\Travel\\Flights.lua")
