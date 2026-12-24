-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua
-- loads: addon/Tauracle/Display/FlightTimer.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 1 end
api.InCombat = function() return false end
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
TauracleCharacter = {}
TauracleJournal = nil
ns.Journal:Init()
local F, Guide = ns.Flights, ns.RouteGuide

local function last(kind)
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == kind then return e end
  end
  return nil
end

local times = {
  ["Alpha, Zone One"] = { ["Bravo, Zone Two"] = 95 },
  ["Bravo, Zone Two"] = { ["Charlie, Zone Three"] = 60 },
  ["Charlie, Zone Three"] = {},
  ["Delta, Zone Four"] = {},
  ["The Crossroads, The Barrens"] = {},
}
local nodes = {
  { index = 1, name = "Alpha, Zone One", kind = "CURRENT", x = 0.1, y = 0.2 },
  { index = 2, name = "Bravo, Zone Two", kind = "REACHABLE", x = 0.5, y = 0.5 },
  { index = 3, name = "Charlie, Zone Three", kind = "REACHABLE", x = 0.9, y = 0.1 },
  { index = 4, name = "Delta, Zone Four", kind = "NONE", x = 0.3, y = 0.8 },
}

describe("A flight's time", function()
  it("is the direct time either way between the two flight masters", function()
    expect(F.Time(times, "Alpha, Zone One", { "Bravo, Zone Two" })).to_equal(95)
    expect(F.Time(times, "Bravo, Zone Two", { "Alpha, Zone One" })).to_equal(95)
  end)

  it("is the sum of its legs when no direct time is known, and unknown when a leg is", function()
    expect(F.Time(times, "Alpha, Zone One", { "Bravo, Zone Two", "Charlie, Zone Three" })).to_equal(155)
    expect(F.Time(times, "Alpha, Zone One", { "Charlie, Zone Three" })).to_be_nil()
    expect(F.Time(times, "Alpha, Zone One", { "Delta, Zone Four", "Charlie, Zone Three" })).to_be_nil()
    expect(F.Time(nil, "Alpha, Zone One", { "Bravo, Zone Two" })).to_be_nil()
  end)

  it("names its stops from each leg's node slot, else from where the leg ends on the taxi map", function()
    expect(F.Stops(nodes, 3, { { slot = 2 }, { x = 0.9, y = 0.1 } })).to_equal({
      "Bravo, Zone Two",
      "Charlie, Zone Three",
    })
    expect(F.Stops(nodes, 3, {})).to_equal({ "Charlie, Zone Three" })
    expect(F.Stops(nodes, 3, { { x = 0.33, y = 0.33 }, { slot = 3 } })).to_equal({ "Charlie, Zone Three" })
  end)

  it("reads as minutes and seconds, and the timer counts down to arriving", function()
    expect({ F.Clock(65), F.Clock(9), F.Clock(600) }).to_equal({ "1:05", "0:09", "10:00" })
    local flight = { to = "Camp Taurajo, The Barrens", seconds = 100, started = 10 }
    expect(ns.FlightTimer.Text(flight, 45)).to_equal("Flight to Camp Taurajo: 1:05")
    expect(ns.FlightTimer.Text(flight, 111)).to_equal("Flight to Camp Taurajo: arriving")
  end)
end)

describe("The flight timer on the flight master's map and in flight", function()
  local enter, tooltip, now, started = nil, {}, 100, nil
  api.OnTaxiNodeEnter = function(fn)
    enter = fn
    return true
  end
  api.TaxiMapNodes = function() return nodes end
  api.TaxiLegs = function(index) return index == 3 and { { slot = 2 }, { slot = 3 } } or { { slot = index } } end
  api.TooltipLine = function(text) tooltip[#tooltip + 1] = text end
  api.Uptime = function() return now end
  api.After = function(_, fn) fn() end
  api.OnTaxi = function() return true end
  api.PlayerFaction = function() return "Horde" end
  ns.Sources = ns.SourceRegistry.New()
  ns.Sources:Register({
    id = "Travel",
    trust = "unverified",
    probe = function() return true end,
    provides = {
      TravelSource = {
        FlightTimes = function(_, faction) return faction == "Horde" and times or nil end,
        FlightMasterIn = function(_, _, uiMapId) return uiMapId == 1413 and "The Crossroads, The Barrens" or nil end,
      },
    },
  })
  ns.Sources:Load()
  ns.FlightTimer = { Start = function(_, flight) started = flight end, Stop = function() started = false end }

  it("adds the time to a reachable node's tooltip, summing the legs of a flight with stops", function()
    ns.Events:Dispatch("TAXIMAP_OPENED")
    enter(2)
    enter(3)
    enter(4)
    expect(tooltip).to_equal({ "Flight time 1:35", "Flight time 2:35" })
  end)

  it(
    "counts down the flight the player last pointed at once the game puts them on the taxi, and journals how long it took",
    function()
      enter(3)
      ns.Events:Dispatch("PLAYER_CONTROL_LOST")
      expect({ started.to, started.from, started.seconds, started.started }).to_equal({
        "Charlie, Zone Three",
        "Alpha, Zone One",
        155,
        100,
      })
      now = 262
      ns.Events:Dispatch("PLAYER_CONTROL_GAINED")
      expect(started).to_equal(false)
      expect(last("flight").data).to_equal({ from = "Alpha, Zone One", expected = 155, took = 162 })
    end
  )

  it("shows nothing with the switch off", function()
    ns.Settings:Set("flightTimers", false)
    tooltip = {}
    enter(2)
    expect(tooltip).to_equal({})
    ns.Settings:Set("flightTimers", true)
  end)
end)

describe("The get-flight-path step", function()
  local ctx = { class = "DRUID", race = "Tauren", faction = "Horde", level = 10, game = "FOREVER" }
  local state = {
    Done = function(_, q) return q == 10 end,
    InLog = function() return false end,
    Complete = function() return false end,
    Objective = function() return false end,
    Level = function() return 10 end,
    Xp = function() return 0, 1000 end,
    KnowsFlight = function(_, location) return F:Knows(location) end,
  }
  local steps = {
    { id = "g#1", elements = { { kind = "accept", questId = 10 } } },
    { id = "g#2", elements = { { kind = "fp", location = "Crossroads", text = "Get the Crossroads flight path" } } },
    { id = "g#3", elements = { { kind = "accept", questId = 11 } } },
  }
  local function current() return ns.RoutePort.Current(steps, ctx, state).id end
  TauracleCharacter = {}
  ns.Facade:Register(
    "Route",
    { Schedule = function() end, Window = function() return { { step = steps[2], part = 1 } }, ctx end }
  )

  it("does not hold the route before the character's flight paths have been read once", function()
    expect(F:Knows("Crossroads")).to_be_nil()
    expect(current()).to_equal("g#3")
  end)

  it("is the step to do once the flight master's map showed the path is not known", function()
    ns.Events:Dispatch("TAXIMAP_OPENED")
    expect(TauracleCharacter.flights.known).to_equal({
      ["Alpha, Zone One"] = true,
      ["Bravo, Zone Two"] = true,
      ["Charlie, Zone Three"] = true,
    })
    expect(F:Knows("Crossroads")).to_equal(false)
    expect(F:Knows("charlie")).to_equal(true)
    expect(current()).to_equal("g#2")
  end)

  it("is done when the game says a new flight path is learned in the zone of the Crossroads flight master", function()
    api.NewFlightPathText = function() return "New flight path discovered!" end
    api.PlayerMapId = function() return 1413 end
    ns.Events:Dispatch("UI_INFO_MESSAGE", 1, "Some other message")
    expect(F:Knows("Crossroads")).to_equal(false)
    ns.Events:Dispatch("UI_INFO_MESSAGE", 1, "New flight path discovered!")
    expect(F:Knows("Crossroads")).to_equal(true)
    expect(last("flight-path").subject).to_equal("The Crossroads, The Barrens")
    expect(current()).to_equal("g#3")
  end)

  it("takes the route's own flight path names when the zone's flight master is unknown", function()
    TauracleCharacter.flights = { seen = true, known = {} }
    api.PlayerMapId = function() return 9999 end
    ns.Events:Dispatch("UI_INFO_MESSAGE", 1, "New flight path discovered!")
    expect(TauracleCharacter.flights.known).to_equal({ Crossroads = true })
    expect(current()).to_equal("g#3")
  end)

  it(
    "matches a step that names the flight master's zone or a longer place, and never holds the route for a name no flight master has",
    function()
      expect(F.Matches("Lakeshire, Redridge", "Redridge Mountains")).to_equal(true)
      expect(F.Matches("Stormwind, Elwynn", "Stormwind City")).to_equal(true)
      expect(F.Matches("Crossroads, The Barrens", "The Crossroads")).to_equal(true)
      expect(F.Matches("Rut'theran Village, Teldrassil", "Teldrassil")).to_equal(true)
      expect(F.Matches("Ratchet, The Barrens", "Crossroads")).to_equal(false)
      times["Lakeshire, Redridge"] = {}
      TauracleCharacter.flights = { seen = true, known = { ["Alpha, Zone One"] = true } }
      steps[2].elements[1].location = "Redridge Mountains"
      expect(current()).to_equal("g#2")
      TauracleCharacter.flights.known["Lakeshire, Redridge"] = true
      expect(current()).to_equal("g#3")
      steps[2].elements[1].location = "Nowhere Keep"
      TauracleCharacter.flights.known = {}
      expect(F:Knows("Nowhere Keep")).to_be_nil()
      expect(current()).to_equal("g#3")
    end
  )
end)

describe("The arrow when the player is dead", function()
  local corpse = { uiMapId = 1412, x = 0.4, y = 0.6 }
  local healers = { { x = 100, y = 0, name = "Far Field" }, { x = 30, y = 40, name = "Near Field" } }
  local player = { x = 0, y = 0, inst = 1 }

  it("points at the corpse for a ghost, and at nothing while alive or with no corpse spot", function()
    local p = Guide.Death({ ghost = true, corpse = corpse, player = player, healers = healers })
    expect({ p.kind, p.arrow, p.text, p.death }).to_equal({ "corpse", corpse, "Run back to your corpse", true })
    expect(Guide.Death({ ghost = false, corpse = corpse })).to_be_nil()
    expect(Guide.Death({ ghost = true, player = player, healers = healers })).to_be_nil()
  end)

  it("points at the nearest spirit healer on the player's world on a step that asks to die, else the corpse", function()
    local p = Guide.Death({ ghost = true, deathskip = true, corpse = corpse, player = player, healers = healers })
    expect({ p.kind, p.arrow, p.text }).to_equal({
      "healer",
      { instance = 1, x = 30, y = 40 },
      "Come back at the spirit healer, Near Field",
    })
    expect(Guide.Death({ ghost = true, deathskip = true, corpse = corpse, player = player, healers = {} }).kind).to_equal(
      "corpse"
    )
  end)
end)

describe("Flight masters and the flight to a far step", function()
  local w = function(x, y, inst) return { x = x, y = y, inst = inst or 1 } end
  local names = {
    "Camp Taurajo, The Barrens",
    "Crossroads, The Barrens",
    "Ratchet, The Barrens",
    "Thunder Bluff, Mulgore",
    "Stormwind, Elwynn",
    "Orgrimmar, Durotar",
  }
  local npcs = {
    { id = 10378, name = "Omusa Thunderhorn", zone = "The Barrens", world = w(0, 0) },
    { id = 3615, name = "Devrak", zone = "The Barrens", world = w(0, 2000) },
    { id = 2995, name = "Tal", zone = "Thunder Bluff", world = w(-1500, 0) },
    { id = 3310, name = "Doras", zone = "Orgrimmar", world = w(3000, 4000) },
    { id = 352, name = "Dungar Longdrink", zone = "Stormwind City", world = w(0, 0, 0) },
  }

  it("pairs each with the taxi names of its zone, one when a spot learned at its map is beside it", function()
    local paired = F.Pair(npcs, names, { ["Camp Taurajo, The Barrens"] = w(10, 5) })
    expect(paired[1].names).to_equal({ "Camp Taurajo, The Barrens" })
    expect(paired[2].names).to_equal({ "Camp Taurajo, The Barrens", "Crossroads, The Barrens", "Ratchet, The Barrens" })
    expect({ paired[3].names, paired[4].names, paired[5].names }).to_equal({
      { "Thunder Bluff, Mulgore" },
      { "Orgrimmar, Durotar" },
      { "Stormwind, Elwynn" },
    })
  end)

  it("settles each by the taxi node it stands at, in a zone with several and before any map was read", function()
    local paired = F.Pair(npcs, names, {}, {
      ["Camp Taurajo, The Barrens"] = w(4, 3),
      ["Crossroads, The Barrens"] = w(0, 2010),
      ["Ratchet, The Barrens"] = w(-2400, 300),
    })
    expect({ paired[1].names, paired[2].names }).to_equal({
      { "Camp Taurajo, The Barrens" },
      { "Crossroads, The Barrens" },
    })
  end)

  it("keeps the spot where the player opened a flight master's map", function()
    TauracleCharacter = {}
    F:Read({
      { name = "Camp Taurajo, The Barrens", kind = "CURRENT" },
      { name = "Thunder Bluff, Mulgore", kind = "REACHABLE" },
    }, w(3, 4))
    expect(TauracleCharacter.flights.at).to_equal({ ["Camp Taurajo, The Barrens"] = w(3, 4) })
  end)

  local masters = F.Pair(npcs, names, { ["Camp Taurajo, The Barrens"] = w(10, 5) })
  local real = F.Masters
  local function with(known, fn)
    F.Masters = function() return masters end
    TauracleCharacter = { flights = { seen = true, known = known } }
    fn()
    F.Masters = real
  end

  it("names the known flight master serving a place, and the nearest known one with a path from the player", function()
    with(
      { ["Camp Taurajo, The Barrens"] = true, ["Thunder Bluff, Mulgore"] = true, ["Orgrimmar, Durotar"] = true },
      function()
        expect(F:Serving(w(-1400, 100), "Thunder Bluff")).to_equal("Thunder Bluff, Mulgore")
        expect(F:Serving(w(-9000, 0), "Thunder Bluff")).to_equal("Thunder Bluff, Mulgore")
        expect(F:Serving(w(-9000, 0), "Nowhere")).to_be_nil()
        local m, yards = F:From(w(30, 40), "Thunder Bluff, Mulgore")
        expect({ m.name, yards }).to_equal({ "Omusa Thunderhorn", 50 })
        expect(F:From(w(0, 1900), "Thunder Bluff, Mulgore").name).to_equal("Omusa Thunderhorn")
        expect(F:From(w(-1500, 10), "Thunder Bluff, Mulgore").name).to_equal("Omusa Thunderhorn")
        expect(F:From(w(0, 0, 0), "Thunder Bluff, Mulgore")).to_be_nil()
        local landed = {}
        for i, master in ipairs(F:Landings(1)) do
          landed[i] = master.name
        end
        expect(landed).to_equal({ "Omusa Thunderhorn", "Tal", "Doras" })
      end
    )
    with({}, function() expect(F:From(w(30, 40), "Thunder Bluff, Mulgore")).to_be_nil() end)
  end)

  it("times a flight by the data, else by the straight line", function()
    times["Camp Taurajo, The Barrens"] = { ["Thunder Bluff, Mulgore"] = 100 }
    expect(F.Seconds(masters[1], masters[3])).to_equal(100)
    expect(F.Seconds(masters[3], masters[4])).to_equal(math.sqrt(4500 ^ 2 + 4000 ^ 2) / F.FLY_SPEED)
  end)

  it("times a flight from a flight master the data cannot name at the taxis' measured speed, not at a guess", function()
    local crossroads = {
      names = { "Camp Taurajo, The Barrens", "Crossroads, The Barrens", "Ratchet, The Barrens" },
      world = w(-2596.08, -441.8),
    }
    local bluff = { names = { "Thunder Bluff, Mulgore" }, world = w(29.71, -1197.21) }
    expect(math.floor(F.Seconds(crossroads, bluff) + 0.5)).to_equal(140)
  end)
end)
