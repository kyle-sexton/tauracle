-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: tests/fixtures/route/Route.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local Guide = ns.RouteGuide
api.MapZone = function(id) return id end

local w = function(x, y, inst) return { x = x, y = y, inst = inst } end
local names = { [1] = "Zone One", [2] = "Zone Two", [3] = "Zone Three" }
local crossings = { { a = 1, b = 2, world = w(100, 0, 1) }, { a = 2, b = 3, world = w(200, 0, 1) }, { a = 7, b = 8, world = w(5, 5, 1) } }
local ports = {
  { name = "Far Dock", kind = "boat", to = { "Landing" }, world = w(900, 0, 1) },
  { name = "Near Dock", kind = "zeppelin", to = { "Landing" }, world = w(50, 0, 1) },
  { name = "Landing", kind = "zeppelin", to = { "Near Dock", "Far Dock" }, world = w(0, 0, 0) },
}
local function plan(overrides)
  local input = { step = { uiMapId = 3, x = 0.5, y = 0.5 }, target = w(300, 0, 1), player = w(0, 0, 1), zone = 3, targetZone = 3,
    sub = "Field", ports = ports, crossings = crossings, zoneName = function(id) return names[id] end }
  for k, v in pairs(overrides or {}) do input[k] = v end
  return Guide.Plan(input)
end

describe("The route arrow's target", function()
  it("is the dock with the least walking when the step is on another continent", function()
    local p = plan({ target = w(10, 10, 0) })
    expect({ p.kind, p.text }).to_equal({ "dock", "Take the zeppelin at Near Dock to Landing" })
    expect(p.arrow).to_equal({ instance = 1, x = 50, y = 0 })
  end)

  it("is the first zone crossing on the fewest-zones walk to the step's zone", function()
    local p = plan({ zone = 1 })
    expect({ p.kind, p.text }).to_equal({ "crossing", "Walk into Zone Two, then Zone Three" })
    expect(p.arrow).to_equal({ instance = 1, x = 100, y = 0 })
    expect(plan({ zone = 2 }).text).to_equal("Walk into Zone Three")
    expect(plan({ zone = 1 }).into).to_equal("Zone Two")
  end)

  it("moves on to the next crossing, then the step, once the player stands at a crossing, before the zone changes", function()
    -- At Zone One's crossing into Zone Two (100, 0), still in Zone One: the next leg is the crossing into Zone Three.
    local p = plan({ zone = 1, player = w(95, 0, 1) })
    expect({ p.kind, p.text, p.into, p.arrow }).to_equal({ "crossing", "Walk into Zone Three", "Zone Three", { instance = 1, x = 200, y = 0 } })
    -- At the last crossing (a step just past the border, as Kaya's turn-in by the Barrens-Stonetalon crossing): the step.
    p = plan({ zone = 2, player = w(205, 0, 1) })
    expect({ p.kind, p.arrow }).to_equal({ "step", { uiMapId = 3, x = 0.5, y = 0.5 } })
  end)

  it("names each zone of the walk, up to three, and counts the rest after the first", function()
    local chain = {}
    for i = 1, 4 do chain[i] = { a = i, b = i + 1, world = w(i * 100, 0, 1) } end
    local named = function(id) return "Z" .. id end
    expect(plan({ zone = 1, targetZone = 4, crossings = chain, zoneName = named }).text).to_equal("Walk into Z2, then Z3, then Z4")
    expect(plan({ zone = 1, targetZone = 5, crossings = chain, zoneName = named }).text).to_equal("Walk into Z2 (3 more zones after it)")
    expect(plan({ zone = 1, targetZone = 3, crossings = chain, zoneName = function() return nil end }).text)
      .to_equal("Walk into the next zone (1 more zone after it)")
  end)

  it("is the step itself when no crossing joins the two zones", function()
    local p = plan({ zone = 9 })
    expect({ p.kind, p.arrow }).to_equal({ "step", { uiMapId = 3, x = 0.5, y = 0.5 } })
  end)

  it("is a cave's entrance while the player is not in the cave the step's spot is in, then the step", function()
    local cave = { spot = { x = 300, y = 0, inst = 1, sub = "Fake Cave" }, entrance = w(250, 5, 1) }
    local p = plan(cave)
    expect({ p.kind, p.text, p.arrow }).to_equal({ "cave", "Enter Fake Cave here first", { instance = 1, x = 250, y = 5 } })
    cave.sub = "Fake Cave"
    expect(plan(cave).kind).to_equal("step")
    expect(plan({ spot = { x = 1, y = 1, inst = 1, sub = "Crossroads" }, entrance = w(2, 2, 1) }).kind).to_equal("step")
  end)

  it("is the learned spot for a step with no place of its own", function()
    local p = plan({ step = false, target = w(300, 0, 1), spot = { x = 300, y = 0, inst = 1 } })
    expect({ p.kind, p.arrow }).to_equal({ "step", { instance = 1, x = 300, y = 0 } })
  end)
end)

describe("The yards walked between two places", function()
  it("go through each zone crossing on the way, else straight", function()
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 1, w(300, 0, 1), 3)).to_equal(300)
    -- Zone One to Zone Two through the crossing at (100, 0): 100 there, then the hypotenuse of 100 by 100.
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 1, w(0, 100, 1), 2)).to_equal(100 + math.sqrt(20000))
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 2, w(0, 100, 1), 2)).to_equal(100)
    expect(Guide.WalkYards(crossings, w(0, 0, 1), 9, w(0, 100, 1), 2)).to_equal(100)
  end)
end)

describe("Where the arrow aims inside a step", function()
  local function at(x, y) return { point = { uiMapId = 1413, x = x / 1000, y = y / 1000 }, world = w(x, y, 1), name = "Razormane Stalker" } end

  it("is the NPC's nearest spawn, or the nearest point of the path it walks", function()
    local a = Guide.Aim({ kind = "npc", places = { at(500, 0), at(100, 0) }, player = w(0, 0, 1) })
    expect({ a.mode, a.point.x }).to_equal({ "npc", 0.1 })
    a = Guide.Aim({ kind = "npc", path = true, places = { at(300, 0), at(320, 0), at(340, 0) }, player = w(330, 0, 1) })
    expect({ a.mode, a.point.x }).to_equal({ "path", 0.32 })
  end)

  it("is the nearest spawn still needed, then leads on beyond the one in front of a player with no enemy targeted", function()
    local places = { at(20, 0), at(90, 0), at(300, 0) }
    local a = Guide.Aim({ kind = "area", places = places, player = w(500, 0, 1) })
    expect({ a.mode, a.point.x, a.area }).to_equal({ "spawn", 0.3, false })
    a = Guide.Aim({ kind = "area", places = places, player = w(0, 0, 1) })
    expect({ a.point.x, a.area, a.name }).to_equal({ 0.09, true, "Razormane Stalker" })
    a = Guide.Aim({ kind = "area", places = places, player = w(0, 0, 1), hostile = true })
    expect({ a.point.x, a.area }).to_equal({ 0.02, true })
  end)

  it("leads on only to a spawn in the zone of the one the player stands in, and takes the guide's zone over a city map above it", function()
    local function in_(zone, x) local p = at(x, 0) p.zone, p.point.uiMapId = zone, zone return p end
    local a = Guide.Aim({ kind = "area", places = { in_(1458, 10), in_(1453, 9000) }, player = w(0, 0, 1) })
    expect({ a.point.uiMapId, a.area }).to_equal({ 1458, true })
    a = Guide.Aim({ kind = "area", places = { in_(1458, 10), in_(1453, 9000), in_(1458, 600) }, player = w(0, 0, 1) })
    expect(a.point.x).to_equal(0.6)
    a = Guide.Aim({ kind = "area", zone = 1420, places = { in_(1458, 300), in_(1420, 320), in_(1420, 900) }, player = w(0, 0, 1) })
    expect({ a.point.uiMapId, a.point.x }).to_equal({ 1420, 0.32 })
    a = Guide.Aim({ kind = "npc", zone = 1420, places = { in_(1458, 300), in_(1420, 400) }, player = w(0, 0, 1) })
    expect(a.point.uiMapId).to_equal(1458)
  end)

  it("takes any place when the player's position is unknown or on another continent", function()
    expect(Guide.Aim({ kind = "npc", places = { at(5, 5) } }).point.x).to_equal(0.005)
    expect(Guide.Aim({ kind = "npc", places = { at(5, 5) }, player = w(0, 0, 0) }).point.x).to_equal(0.005)
  end)

  local function walk(...)
    local line = {}
    for i, xy in ipairs({ ... }) do line[i] = { point = { uiMapId = 1413, x = xy[1] / 1000, y = xy[2] / 1000 }, world = w(xy[1], xy[2], 1), name = "Gann Stonespire" } end
    return { line }
  end
  local four = walk({ 0, 0 }, { 30, 0 }, { 60, 0 }, { 90, 0 })
  local function yardsTo(a, x, y) return math.sqrt((a.point.x * 1000 - x) ^ 2 + (a.point.y * 1000 - y) ^ 2) end

  it("follows a patrol path point by point once the player reaches it, never aiming at the ground under the player", function()
    local trail, seen = nil, {}
    for x = -60, 70, 2 do
      local a = Guide.Aim({ kind = "npc", places = four[1], lines = four, player = w(x, 3, 1), trail = trail })
      trail = a.trail
      if a.mode == "trail" then expect(yardsTo(a, x, 3) > Guide.LOOP_RADIUS).to_equal(true) end
      local label = a.mode .. ":" .. a.at
      if seen[#seen] ~= label then seen[#seen + 1] = label end
    end
    expect(seen).to_equal({ "path:1", "trail:2", "trail:3", "trail:4" })
  end)

  it("walks back from the end of an open path, wraps a closed one, and lets go once the player leaves it", function()
    local a = Guide.Aim({ kind = "npc", lines = four, player = w(85, 0, 1), trail = { line = 1, at = 4, dir = 1 } })
    expect({ a.mode, a.at, a.trail.dir }).to_equal({ "trail", 3, -1 })
    local ring = walk({ 0, 0 }, { 40, 0 }, { 40, 40 }, { 0, 10 })
    a = Guide.Aim({ kind = "npc", lines = ring, player = w(0, 12, 1), trail = { line = 1, at = 4, dir = 1 } })
    expect({ a.mode, a.at }).to_equal({ "trail", 2 })
    a = Guide.Aim({ kind = "npc", lines = four, player = w(30, 100, 1), trail = { line = 1, at = 3, dir = 1 } })
    expect({ a.mode, a.at, a.trail }).to_equal({ "path", 2, nil })
  end)

  it("stops advancing while the patrolling NPC is in sight", function()
    local a = Guide.Aim({ kind = "npc", lines = four, player = w(28, 0, 1), trail = { line = 1, at = 2, dir = 1 }, sight = true })
    expect({ a.mode, a.at, a.trail.at }).to_equal({ "sight", 2, 2 })
    expect(Guide.Aim({ kind = "npc", lines = four, player = w(-60, 0, 1), sight = true }).mode).to_equal("sight")
  end)

  it("walks the guide's waypoints with no places, looping back to the first for an area", function()
    local loop = { at(0, 0), at(100, 0), at(200, 0) }
    local a = Guide.Aim({ loop = loop, at = 1, player = w(500, 0, 1) })
    expect({ a.mode, a.at, a.count }).to_equal({ "loop", 1, 3 })
    expect(Guide.Aim({ loop = loop, at = 1, player = w(5, 0, 1) }).at).to_equal(2)
    expect(Guide.Aim({ loop = loop, at = 3, player = w(200, 5, 1) }).at).to_equal(3)
    expect(Guide.Aim({ loop = loop, at = 3, player = w(200, 5, 1), wrap = true }).at).to_equal(1)
    expect(Guide.Aim({ loop = { at(0, 0) } })).to_be_nil()
    expect(Guide.Aim({})).to_be_nil()
  end)
end)

local frames = {}
local function fake(kind)
  local object = { kind = kind, shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, { __index = function() return function() end end })
end
api.CreateFrame = function(_, name)
  local frame = fake("Frame")
  frame.name = name
  frames[#frames + 1] = frame
  return frame
end
api.Global = function() return fake("UIParent") end
api.InCombat = function() return false end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return 1 end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.MapPosFromWorld = function() return nil end
api.MapName = function() return "Mulgore" end
api.PlayerMapPosition = function() return nil end
api.WorldVector = function() return 0, 10 end
api.WorldVectorAt = function() return 0, 20 end
api.OnTaxi = function() return false end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
ns.Sources = registry

local function steps()
  local n = 0
  for _, e in ipairs(TauracleJournal.entries) do if e.kind == "route-step" then n = n + 1 end end
  return n
end

describe("The route line and arrow", function()
  it("follow a new target or travel leg with no new step, and journal no new step for it", function()
    local real = Guide.Plan
    Guide.Plan = function() return { kind = "step", arrow = { uiMapId = 1412, x = 0.4, y = 0.7 }, key = "a" } end
    ns.Facade.Route.lastId = nil
    ns.Facade.Route:Refresh()
    local before = steps()
    expect(ns.Arrow.target).to_equal({ uiMapId = 1412, x = 0.4, y = 0.7 })
    Guide.Plan = function() return { kind = "crossing", arrow = { instance = 1, x = 5, y = 6 }, text = "Walk into The Barrens", key = "b",
      into = "The Barrens" } end
    ns.Facade.Route:Refresh()
    expect(ns.Arrow.target).to_equal({ instance = 1, x = 5, y = 6, leg = { kind = "crossing", name = "The Barrens" } })
    expect(ns.Arrow.frame.text.text).to_equal("The Barrens \194\183 20 yd")
    expect(ns.RouteLine.frame.text.text).to_equal("|cffffd1002|r \194\183 Accept 747\n|cffffd100First:|r Walk into The Barrens")
    expect(steps()).to_equal(before)
    Guide.Plan = real
    local logged
    for _, e in ipairs(TauracleJournal.entries) do if e.kind == "route-step" then logged = e end end
    expect(logged.data.arrow).to_equal("1412:0.400,0.700")
  end)

  it("label the arrow by the flight master, dock or crossing it points at for the travel leg, and by the step otherwise", function()
    local real = Guide.Plan
    Guide.Plan = function() return { kind = "flight", arrow = { instance = 1, x = 5, y = 6 }, text = "Fly to Thunder Bluff from Devrak, The Barrens", key = "f" } end
    ns.Facade.Route:Refresh()
    local flight = ns.Arrow.frame.text.text
    Guide.Plan = function() return { kind = "dock", arrow = { instance = 1, x = 5, y = 7 }, text = "Take the zeppelin at Orgrimmar to Undercity", key = "d" } end
    ns.Facade.Route:Refresh()
    local dock = ns.Arrow.frame.text.text
    Guide.Plan = function() return { kind = "crossing", arrow = { instance = 1, x = 5, y = 8 }, text = "Walk into The Barrens", key = "w",
      into = "The Barrens" } end
    ns.Facade.Route:Refresh()
    local walk = ns.Arrow.frame.text.text
    Guide.Plan = function() return { kind = "step", arrow = { instance = 1, x = 5, y = 9 }, key = "s" } end
    ns.Facade.Route:Refresh()
    local step = ns.Arrow.frame.text.text
    Guide.Plan = real
    expect({ flight, dock, walk, step }).to_equal({ "Flight master \194\183 20 yd", "Dock \194\183 20 yd", "The Barrens \194\183 20 yd",
      "Step 2 \194\183 20 yd" })
  end)

  it("keep the step the player took off with while on a taxi, and pick the step again once landed", function()
    local route, real, taxi = ns.Facade.Route, ns.Facade.Route.Current, api.OnTaxi
    local took = route:Refresh()
    local other = { value = { id = "tauracle:turnin:6523", elements = {}, warnings = {}, text = "Turn in: Protect Kaya" }, steps = {}, provenance = took.provenance }
    route.Current = function() return other end
    api.OnTaxi = function() return true end
    local ok, aloft = pcall(function() return route:Refresh().value.id end)
    api.OnTaxi = function() return false end
    local ok2, landed = pcall(function() return route:Refresh().value.id end)
    route.Current, api.OnTaxi = real, taxi
    route:Refresh()
    expect({ ok, aloft, ok2, landed }).to_equal({ true, took.value.id, true, "tauracle:turnin:6523" })
  end)

  it("let go of the step the player took off with, on the taxi, once he skips it or does it, and through a /reload too, but not of a flight it takes", function()
    local route, real, taxi, inLog, choices = ns.Facade.Route, ns.Facade.Route.Current, api.OnTaxi, api.IsQuestInLog, ns.RouteChoices
    local took = route:Refresh()
    local function other()
      return { value = { id = "tauracle:turnin:6523", elements = {}, warnings = {}, text = "Turn in: Protect Kaya" }, steps = {}, provenance = took.provenance }
    end
    local skipped = {}
    ns.RouteChoices = { Skipped = function() return skipped end, Excluded = function() return nil end }
    local q = took.value.elements[1].questId
    local ok, out = pcall(function()
      local seen = {}
      route.Current = other
      api.OnTaxi = function() return true end
      seen[1] = route:Refresh().value.id
      skipped[ns.RoutePort.Key(took.value)] = true
      seen[2] = route:Refresh().value.id
      skipped = {}
      api.OnTaxi = function() return false end
      route.Current = real
      route:Refresh()
      route.Current = other
      api.OnTaxi = function() return true end
      seen[3] = route:Refresh().value.id
      api.IsQuestInLog = function(id) return id == q end
      seen[4] = route:Refresh().value.id
      api.IsQuestInLog = inLog
      ns.Plan:Character().heldStep, route.current, route.lastId = took.value, nil, nil
      seen[5] = route:Refresh().value.id
      ns.Plan:Character().heldStep, route.current, route.lastId = took.value, nil, nil
      skipped[ns.RoutePort.Key(took.value)] = true
      seen[6] = route:Refresh().value.id
      skipped = {}
      local flight = { id = "flown", elements = { { kind = "fp", location = "Camp Taurajo" }, { kind = "fly", location = "Thunder Bluff" } }, warnings = {}, text = "Fly to Thunder Bluff" }
      local knows = ns.Flights
      ns.Flights = setmetatable({ Knows = function() return true end }, { __index = knows })
      ns.Plan:Character().heldStep, route.current, route.lastId = flight, nil, nil
      seen[7] = route:Refresh().value.id
      flight.elements[2].filter = "Warrior"
      ns.Plan:Character().heldStep, route.current, route.lastId = flight, nil, nil
      seen[8] = route:Refresh().value.id
      ns.Flights = knows
      return seen
    end)
    route.Current, api.OnTaxi, api.IsQuestInLog, ns.RouteChoices = real, taxi, inLog, choices
    ns.Plan:Character().heldStep = nil
    route:Refresh()
    assert(ok, out)
    expect(out).to_equal({ took.value.id, "tauracle:turnin:6523", took.value.id, "tauracle:turnin:6523", took.value.id, "tauracle:turnin:6523", "flown", "tauracle:turnin:6523" })
  end)

  it("keep the step the player took off with through a /reload on the taxi, and pick the step again once landed", function()
    local route, real, taxi = ns.Facade.Route, ns.Facade.Route.Current, api.OnTaxi
    local took = route:Refresh()
    api.OnTaxi = function() return true end
    route:Refresh()
    -- A /reload: the route starts over with nothing in memory, still on the taxi, the player's place in the air nearer
    -- another step.
    route.current, route.lastId = nil, nil
    -- A new table each time, as Route:Current builds one.
    route.Current = function()
      return { value = { id = "tauracle:turnin:1483", elements = {}, warnings = {}, text = "Turn in: Ziz Fizziks" }, steps = took.steps,
        position = took.position, provenance = took.provenance }
    end
    local ok, aloft = pcall(function() return route:Refresh() end)
    api.OnTaxi = function() return false end
    local ok2, landed = pcall(function() return route:Refresh().value.id end)
    route.Current, api.OnTaxi = real, taxi
    route:Refresh()
    expect({ ok, aloft.value.id, aloft.position, ok2, landed }).to_equal({ true, took.value.id, took.position, true, "tauracle:turnin:1483" })
  end)

  it("name the hearth or flight as the travel leg of a stop reached that way, not the walk", function()
    local real = Guide.Plan
    Guide.Plan = function() return { kind = "crossing", arrow = { instance = 1, x = 5, y = 6 }, text = "Walk into Mulgore", key = "c" } end
    local stop = { id = "tauracle:train:3034", elements = {}, travel = "Use your hearthstone: it is bound in Thunder Bluff",
      point = { uiMapId = 1456, zx = 0.771, zy = 0.27 } }
    expect(ns.Facade.Route:Guide(stop).text).to_equal("Use your hearthstone: it is bound in Thunder Bluff")
    stop.travel = nil
    expect(ns.Facade.Route:Guide(stop).text).to_equal("Walk into Mulgore")
    Guide.Plan = real
  end)

  it("fly a far step from the nearest flight master with a path, and walk once landed or with no known path", function()
    local real, pos, toWorld, flights = Guide.Plan, api.PlayerWorldPosition, api.MapToWorld, ns.Flights
    local mapId, zone, sub = api.PlayerMapId, api.MapZone, api.SubZoneText
    api.PlayerMapId, api.MapZone, api.SubZoneText = function() return 1413 end, function(id) return id end, function() return '' end
    Guide.Plan = function() return { kind = "crossing", arrow = { instance = 1, x = 5, y = 6 }, text = "Walk into Mulgore", key = "c" } end
    local at = { -1500, 300 }
    api.PlayerWorldPosition = function() return at[1], at[2], 1 end
    -- Sheal Runetotem in Thunder Bluff, 1500 yards west of Camp Taurajo's flight master.
    api.MapToWorld = function(uiMapId) if uiMapId == 1456 then return -1500, 0, 1 end end
    local taurajo = { id = 10378, name = "Omusa Thunderhorn", names = { "Camp Taurajo, The Barrens" }, world = { x = 0, y = 10, inst = 1 } }
    local tal = { id = 2995, name = "Tal", names = { "Thunder Bluff, Mulgore" }, world = { x = -1500, y = 50, inst = 1 } }
    ns.Flights = { Master = function(_, to) return to == "Thunder Bluff, Mulgore" and tal or nil end, Landings = function() return { tal } end,
      From = function(_, player, to)
        if to ~= "Thunder Bluff, Mulgore" or player.x < -1000 then return nil end
        return taurajo, math.sqrt((player.x - taurajo.world.x) ^ 2 + (player.y - taurajo.world.y) ^ 2)
      end, Seconds = function() return 100 end }
    local stop = { id = "tauracle:train:3034", variant = "inserted", elements = {}, trip = "fly", travel = "Fly to Thunder Bluff from a flight master (you know its flight path)",
      fly = { to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" }, point = { uiMapId = 1456, zx = 0.771, zy = 0.27 } }
    at = { 5, 0 }
    local p = ns.Facade.Route:Guide(stop)
    expect({ p.kind, p.text, p.to, p.arrow }).to_equal({ "flight", "Fly to Thunder Bluff from Omusa Thunderhorn, Camp Taurajo",
      "Thunder Bluff, Mulgore", { instance = 1, x = 0, y = 10 } })
    -- A guide step 1500 yards off, with no stop behind it: the known flight master nearest it.
    local step = { id = "g#9", elements = {}, point = { uiMapId = 1456, zx = 0.771, zy = 0.27 } }
    expect(ns.Facade.Route:Guide(step).text).to_equal("Fly to Thunder Bluff from Omusa Thunderhorn, Camp Taurajo")
    -- Landed in Thunder Bluff: the walk to the trainer, which says where the stop is.
    at = { -1400, 0 }
    expect(ns.Facade.Route:Guide(stop).text).to_equal("Walk into Mulgore (the stop is at Mulgore 77.1, 27.0)")
    -- A stop reached by hearth keeps the hearth, though a flight would serve it too.
    at = { 5, 0 }
    local hearth = { id = "tauracle:train:3033", variant = "inserted", elements = {}, trip = "hearth", travel = "Use your hearthstone: it is bound in Thunder Bluff",
      fly = { to = "Thunder Bluff, Mulgore", town = "Thunder Bluff" }, point = { uiMapId = 1456, zx = 0.771, zy = 0.27 } }
    expect(ns.Facade.Route:Guide(hearth).text).to_equal("Use your hearthstone: it is bound in Thunder Bluff")
    -- Walking beats the flight master's detour.
    at = { 500, 0 }
    ns.Flights.Seconds = function() return 1000 end
    expect(ns.Facade.Route:Guide(step).text).to_equal("Walk into Mulgore")
    Guide.Plan, api.PlayerWorldPosition, api.MapToWorld, ns.Flights = real, pos, toWorld, flights
    api.PlayerMapId, api.MapZone, api.SubZoneText = mapId, zone, sub
  end)

  it("say on the step frame why the flight automation took no flight, until the flight master's map closes", function()
    local real = Guide.Plan
    Guide.Plan = function() return { kind = "crossing", arrow = { instance = 1, x = 5, y = 6 }, text = "Walk into Mulgore", key = "c" } end
    local route = ns.Facade.Route
    route.current = { value = { id = "tauracle:train:3034" } }
    route:FlightNote("No flight taken: no path you know from this flight master goes to Thunder Bluff")
    local stop = { id = "tauracle:train:3034", elements = {}, point = { uiMapId = 1456, zx = 0.771, zy = 0.27 } }
    expect(route:Guide(stop).text).to_equal("No flight taken: no path you know from this flight master goes to Thunder Bluff")
    ns.Events:Dispatch("TAXIMAP_CLOSED")
    expect(route:Guide(stop).text).to_equal("Walk into Mulgore")
    Guide.Plan = real
  end)

  it("point at the corpse while the player is a ghost, under its own switch, and back at the step once alive", function()
    local real = Guide.Plan
    Guide.Plan = function() return { kind = "step", arrow = { uiMapId = 1412, x = 0.4, y = 0.7 }, key = "a" } end
    local ghost = true
    api.PlayerGhost = function() return ghost end
    api.CorpsePoint = function() return { uiMapId = 1412, x = 0.52, y = 0.31 } end
    api.PlayerWorldPosition = function() return nil end
    ns.Settings:Set("routeArrow", false)
    ns.Events:Dispatch("PLAYER_ALIVE")
    expect(ns.Arrow.target).to_equal({ uiMapId = 1412, x = 0.52, y = 0.31, leg = { kind = "corpse" } })
    expect(ns.RouteLine.frame.text.text).to_equal("|cffffd1002|r \194\183 Accept 747\n|cffffd100First:|r Run back to your corpse")
    expect(ns.Arrow.frame.text.text).to_equal("Corpse \194\183 10 yd")
    ns.Settings:Set("deathArrow", false)
    expect(ns.Arrow.target).to_be_nil()
    ns.Settings:Set("deathArrow", true)
    ns.Settings:Set("routeArrow", true)
    ghost = false
    ns.Events:Dispatch("PLAYER_UNGHOST")
    expect(ns.Arrow.target).to_equal({ uiMapId = 1412, x = 0.4, y = 0.7 })
    Guide.Plan = real
  end)
end)

describe("The route arrow on QuestieDB's places", function()
  local npcs = {
    [3341] = { id = 3341, name = "Gann Stonespire", points = { { uiMapId = 1413, x = 0.459, y = 0.770 } },
      paths = { { uiMapId = 1413, points = { { 0.459, 0.770 }, { 0.459, 0.790 }, { 0.459, 0.810 } } } } },
    [10] = { id = 10, name = "Someone Else", points = { { uiMapId = 1413, x = 0.1, y = 0.1 } } },
    [20] = { id = 20, name = "Brine", points = { { uiMapId = 1413, x = 0.434, y = 0.774 } } },
    [3392] = { id = 3392, name = "Prospector Khazgorm", points = { { uiMapId = 1413, x = 0.47, y = 0.86 } },
      paths = { { uiMapId = 1413, points = { { 0.47, 0.86 }, { 0.48, 0.86 }, { 0.49, 0.86 } } } } },
  }
  local function at(x, y) return { uiMapId = 1413, x = x, y = y } end
  local crate = { id = 9, name = "Khazgorm's Crate", points = { at(0.48, 0.86), at(0.50, 0.86) } }
  local quests = {
    [843] = { id = 843, name = "Gann's Reclamation", starters = { 10, 3341 }, finishers = {} },
    [1534] = { id = 1534, name = "Call of Water", starters = { 20 }, finishers = {} },
    [893] = { id = 893, name = "Weapons of Choice", starters = {}, finishers = {}, objectives = {
      { name = "Razormane Backstabber", points = { { uiMapId = 1413, x = 0.40, y = 0.80 }, { uiMapId = 1413, x = 0.44, y = 0.80 } } },
      { name = "Charred Razormane Wand", points = { { uiMapId = 1413, x = 0.430, y = 0.788 } } },
      { name = "Razormane War Shield", points = { { uiMapId = 1413, x = 0.45, y = 0.85 } } },
    } },
    [894] = { id = 894, name = "Harpies Threaten", starters = {}, finishers = {}, objectives = {
      { kind = "creature", name = "Bloodfury Harpy", points = { at(0.30, 0.30) } },
      { kind = "creature", name = "Bloodfury Slayer", points = { at(0.31, 0.30) } },
      { kind = "item", name = "Harpy Feather", points = { at(0.32, 0.30) } },
      { kind = "killcredit", name = "Bloodfury Ambusher", points = { at(0.33, 0.30) } },
      { kind = "item", name = "Harpy Talon", npcs = { 4022, 4023 }, points = { at(0.34, 0.30), at(0.35, 0.30), at(0.36, 0.30) },
        mobs = { { name = "Bloodfury Roguefeather", points = { at(0.34, 0.30), at(0.35, 0.30) } }, { name = "Bloodfury Wind Witch", points = { at(0.36, 0.30) } } } },
      { kind = "item", name = "Harpy Totem", npcs = {}, objects = { { id = 1, name = "Totem", points = { at(0.37, 0.30) } } }, points = { at(0.37, 0.30) } },
    } },
    -- Khazgorm's Journal three ways: on a crate, dropped by the patrolling prospector, and a random drop.
    [845] = { id = 845, name = "On a Crate", starters = {}, finishers = {}, objectives = {
      { kind = "item", id = 5006, name = "Khazgorm's Journal", npcs = {}, objects = { crate }, points = crate.points } } },
    [846] = { id = 846, name = "From the Prospector", starters = {}, finishers = {}, objectives = {
      { kind = "item", id = 5006, name = "Khazgorm's Journal", npcs = { 3392 }, points = { at(0.47, 0.86) } } } },
    [847] = { id = 847, name = "Plainstrider Menace", starters = {}, finishers = {}, objectives = {
      { kind = "item", id = 5087, name = "Plainstrider Beak", npcs = { 10, 20 }, points = { at(0.1, 0.1), at(0.434, 0.774) } } } },
  }
  local fake = { id = "FakeQuestie", trust = "verified", probe = function() return true, "ok" end, provides = { QuestSource = {
    Npc = function(_, id) return npcs[id] end,
    Quest = function(_, id) return quests[id] end,
    Prerequisites = function() return nil end,
  } } }
  local saved = {}
  local function stub(name, fn) saved[name] = saved[name] or api[name]; api[name] = fn end
  local function world(uiMapId, x, y) return x * 10000, y * 10000, 1 end
  local function use(px, py)
    stub("MapToWorld", world)
    stub("PlayerWorldPosition", function() return px, py, 1 end)
    stub("PlayerMapId", function() return 1413 end)
    stub("MapZone", function() return 1413 end)
    stub("SubZoneText", function() return "" end)
  end
  local real = ns.Sources
  local function sources()
    local registry = ns.SourceRegistry.New()
    registry:Register(fake)
    registry:Load()
    ns.Sources = registry
  end
  local function restore()
    for name, fn in pairs(saved) do api[name] = fn end
    saved = {}
    ns.Sources = real
  end
  local gann = { id = "gann", elements = { { kind = "target", name = "Gann Stonespire" }, { kind = "accept", questId = 843, text = "Accept Gann's Reclamation" } },
    guards = {}, warnings = {}, point = { uiMapId = 1413, zx = 0.46, zy = 0.762, space = "map" }, text = "Talk to Gann Stonespire" }
  local weapons = { id = "weapons", elements = { { kind = "complete", questId = 893, objective = 1 }, { kind = "complete", questId = 893, objective = 2 },
    { kind = "complete", questId = 893, objective = 3 } }, guards = {}, warnings = {}, point = { uiMapId = 1413, zx = 0.434, zy = 0.788, space = "map" },
    text = "Kill mobs in the area for Weapons of Choice" }

  it("aims a talk step at the named NPC's patrol path, nearest point first, then follows his walk", function()
    sources()
    stub("UnitInSight", function() return nil end)
    use(4590, 6000)
    local plan = ns.Facade.Route:Guide(gann)
    expect({ plan.kind, plan.arrow.x, plan.arrow.y, plan.arrow.trail }).to_equal({ "step", 0.459, 0.77, true })
    expect(plan.path).to_equal(npcs[3341].paths)
    expect(plan.aimBrief).to_equal("Gann Stonespire walks a path, following it")
    expect(plan.aim).to_equal("Gann Stonespire walks a path: the arrow points at its nearest point until you reach it, then leads along its walk; the line on the map shows the rest")
    use(4590, 8090)
    plan = ns.Facade.Route:Guide(gann)
    expect({ plan.arrow.x, plan.arrow.y, string.sub(plan.key, -6) }).to_equal({ 0.459, 0.79, ":trail" })
    expect(plan.aim).to_equal("Gann Stonespire walks a path: the arrow leads along its walk, point 2 of 3; the line on the map shows the rest")
    restore()
  end)

  it("says the patrolling NPC is in sight, and names TAUR_Target's button only where the combat setup put it", function()
    sources()
    use(4590, 8090)
    stub("UnitInSight", function(name) return name == "Gann Stonespire" and "nameplate" or nil end)
    stub("MacroSlot", function() return nil end)
    local plan = ns.Facade.Route:Guide(gann)
    expect({ plan.aimBrief, plan.arrow.sight, string.sub(plan.key, -6) }).to_equal({ "Gann Stonespire in sight", true, ":sight" })
    expect(plan.aim).to_equal("Gann Stonespire in sight (its nameplate shows): the arrow stays on its path")
    ns.Facade.CombatSetup = { SLOTS = { 61, 4 }, ClassPages = function() return {} end,
      SlotLabel = function(slot) return slot == 4 and "Main bar 4" or "?" end }
    stub("MacroSlot", function(name, slots) return name == "TAUR_Target" and slots[2] or nil end)
    stub("UnitInSight", function() return "target" end)
    plan = ns.Facade.Route:Guide(gann)
    expect(plan.aimBrief).to_equal("Gann Stonespire in sight, TAUR_Target on Main bar 4")
    expect(plan.aim).to_equal("Gann Stonespire in sight (you have it targeted): the arrow stays on its path; TAUR_Target on Main bar 4 targets it")
    stub("MacroSlot", function() return nil end)
    expect(ns.Facade.Route:Guide(gann).aimBrief).to_equal("Gann Stonespire in sight")
    ns.Facade.CombatSetup = nil
    restore()
  end)

  it("aims at QuestieDB's spawn of a standing NPC, and at the guide's point with no QuestieDB data", function()
    sources()
    use(0, 0)
    local brine = { id = "brine", elements = { { kind = "accept", questId = 1534 } }, guards = {}, warnings = {}, point = { uiMapId = 1413, zx = 0.5, zy = 0.5, space = "map" } }
    local plan = ns.Facade.Route:Guide(brine)
    expect({ plan.arrow.x, plan.arrow.y, plan.aim, plan.path }).to_equal({ 0.434, 0.774, nil, nil })
    brine.elements[1].questId = 7777
    expect(ns.Facade.Route:Guide(brine).arrow).to_equal({ uiMapId = 1413, x = 0.5, y = 0.5 })
    restore()
  end)

  it("aims an area step at the nearest spawn of an objective still needed, and leads on once the player is in the area", function()
    sources()
    stub("IsQuestInLog", function(q) return q == 893 end)
    stub("QuestObjectives", function() return { { finished = false }, { finished = true }, { finished = false } } end)
    stub("HostileTarget", function() return false end)
    use(4300, 7880)
    local plan = ns.Facade.Route:Guide(weapons)
    expect({ plan.arrow.x, plan.arrow.y, plan.arrow.area }).to_equal({ 0.44, 0.8, nil })
    expect(plan.aim).to_equal("Arrow: the nearest Razormane Backstabber you still need")
    use(4400, 7990)
    plan = ns.Facade.Route:Guide(weapons)
    expect({ plan.arrow.x, plan.arrow.y, plan.arrow.area }).to_equal({ 0.4, 0.8, true })
    expect(string.sub(plan.key, -5)).to_equal(":area")
    expect(plan.aim).to_equal("In the area: the arrow leads on to Razormane Backstabber you still need")
    stub("HostileTarget", function() return true end)
    expect(ns.Facade.Route:Guide(weapons).arrow.x).to_equal(0.44)
    restore()
  end)

  it("lists the mobs a step asks to kill: open creature, kill-credit and mob-dropped loot objectives the quest log does not show finished", function()
    sources()
    local finished = {}
    stub("IsQuestInLog", function(q) return q == 894 end)
    stub("QuestObjectives", function()
      local log = {}
      for i = 1, 6 do log[i] = { finished = finished[i] } end
      return log
    end)
    local function names(step)
      local out = {}
      for i, k in ipairs(ns.Facade.Route:Kills(step)) do out[i] = k.name .. ":" .. #k.points end
      return out
    end
    local harpies = { id = "harpies", elements = { { kind = "complete", questId = 894 } }, guards = {}, warnings = {} }
    local cases = {
      { "every kill objective open", {}, harpies,
        { "Bloodfury Harpy:1", "Bloodfury Slayer:1", "Bloodfury Ambusher:1", "Bloodfury Roguefeather:2", "Bloodfury Wind Witch:1" } },
      { "a kill objective done", { [2] = true }, harpies,
        { "Bloodfury Harpy:1", "Bloodfury Ambusher:1", "Bloodfury Roguefeather:2", "Bloodfury Wind Witch:1" } },
      { "the mob-dropped loot done", { [5] = true }, harpies, { "Bloodfury Harpy:1", "Bloodfury Slayer:1", "Bloodfury Ambusher:1" } },
      { "every kill objective done", { true, true, nil, true, true }, harpies, {} },
      { "the element names the mob-dropped loot", {}, { id = "loot", elements = { { kind = "complete", questId = 894, objective = 5 } }, guards = {}, warnings = {} },
        { "Bloodfury Roguefeather:2", "Bloodfury Wind Witch:1" } },
      { "the element names loot from objects only", {}, { id = "totem", elements = { { kind = "complete", questId = 894, objective = 6 } }, guards = {}, warnings = {} }, {} },
      { "the element names loot with no drop data", {}, { id = "feather", elements = { { kind = "complete", questId = 894, objective = 3 } }, guards = {}, warnings = {} }, {} },
      { "the element names one objective", {}, { id = "one", elements = { { kind = "complete", questId = 894, objective = 2 } }, guards = {}, warnings = {} },
        { "Bloodfury Slayer:1" } },
      { "the quest not in the log", {}, { id = "other", elements = { { kind = "complete", questId = 893 } }, guards = {}, warnings = {} }, {} },
      { "an accept only", {}, { id = "accept", elements = { { kind = "accept", questId = 894 } }, guards = {}, warnings = {} }, {} },
    }
    for _, case in ipairs(cases) do
      finished = case[2]
      expect(case[1] .. " = " .. table.concat(names(case[3]), ", ")).to_equal(case[1] .. " = " .. table.concat(case[4], ", "))
    end
    restore()
  end)

  local function collect(q)
    return { id = "collect" .. q, elements = { { kind = "complete", questId = q } }, guards = {}, warnings = {},
      point = { uiMapId = 1413, zx = 0.46, zy = 0.85, space = "map" }, text = "Get Khazgorm's Journal" }
  end
  local function inLog(q)
    stub("IsQuestInLog", function(id) return id == q end)
    stub("QuestObjectives", function() return { { finished = false } } end)
    stub("HostileTarget", function() return false end)
    stub("UnitInSight", function() return nil end)
  end

  it("aims a collect step at the nearest object that holds the item, by the object's name", function()
    sources()
    inLog(845)
    use(4700, 8600)
    local plan = ns.Facade.Route:Guide(collect(845))
    expect({ plan.arrow.x, plan.arrow.y, plan.aim }).to_equal({ 0.48, 0.86, "Arrow: the nearest Khazgorm's Crate, for Khazgorm's Journal" })
    restore()
  end)

  it("aims at the one NPC that drops the item, following his patrol when he walks one", function()
    sources()
    inLog(846)
    use(4700, 8000)
    local plan = ns.Facade.Route:Guide(collect(846))
    expect({ plan.arrow.x, plan.arrow.y, plan.arrow.trail }).to_equal({ 0.47, 0.86, true })
    expect(plan.path).to_equal(npcs[3392].paths)
    expect(plan.aimBrief).to_equal("Prospector Khazgorm walks a path, following it")
    restore()
  end)

  it("keeps a random drop on the nearest spawn of the mobs that drop it", function()
    sources()
    inLog(847)
    use(4300, 7700)
    local plan = ns.Facade.Route:Guide(collect(847))
    expect({ plan.arrow.x, plan.arrow.y, plan.aim }).to_equal({ 0.434, 0.774, "Arrow: the nearest Plainstrider Beak you still need" })
    restore()
  end)

  it("walks the guide's waypoints in a loop for an area step QuestieDB has no spawns for", function()
    stub("IsQuestInLog", function(q) return q == 7778 end)
    stub("QuestObjectives", function() return {} end)
    use(4040, 8080)
    local loop = { id = "loop", elements = { { kind = "complete", questId = 7778 } }, guards = {}, warnings = {},
      point = { uiMapId = 1413, zx = 0.434, zy = 0.788, space = "map" },
      points = { { uiMapId = 1413, zx = 0.404, zy = 0.808, space = "map" }, { uiMapId = 1413, zx = 0.438, zy = 0.835, space = "map" } } }
    local plan = ns.Facade.Route:Guide(loop)
    expect({ plan.arrow.x, plan.aim }).to_equal({ 0.434, "Arrow: guide waypoint 1 of 3" })
    use(4340, 7880)
    expect(ns.Facade.Route:Guide(loop).aim).to_equal("Arrow: guide waypoint 2 of 3")
    use(4380, 8350)
    expect(ns.Facade.Route:Guide(loop).aim).to_equal("Arrow: guide waypoint 2 of 3")
    use(4040, 8080)
    expect(ns.Facade.Route:Guide(loop).aim).to_equal("Arrow: guide waypoint 3 of 3")
    use(4380, 8350)
    expect(ns.Facade.Route:Guide(loop).aim).to_equal("Arrow: guide waypoint 1 of 3")
    restore()
  end)
end)
