-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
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
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Survival/Threat.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Fill.lua
-- loads: addon/Tauracle/Features/Route/Pace.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game
local function reset(into)
  game = { into = into or 0 }
  TauracleCharacter = { mode = "fast" }
  TauracleJournal = nil
  ns.Journal:Init()
  ns.Settings:Set("routeGrindFill", true)
  ns.Settings:Set("routeTurnIns", false)
  ns.Settings:Set("routeFlightPaths", false)
  ns.Settings:Set("trainingStops", false)
  ns.Facade.Route.lastId = false
end
local now = 1
api.Now = function() return now end
api.InInstance = function() return false end
api.KnownSpell = function(id) return game.form == id end
api.SkillRank, api.TalentRanks = nil, nil
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return 2 end
api.PlayerXP = function() return game.into, 1000 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.QuestLogIds = function() return {} end
api.MapToWorld = function(_, x, y) return x * 1000, y * 1000, 1 end
api.PlayerWorldPosition = function() return 0, 0, 1 end
api.MapPosFromWorld = function() return nil end
api.HearthReady = function() return false end
api.MapName = function() return "Mulgore" end
api.PlayerMapPosition = function() return 1412, 0, 0 end
api.QuestGreenRange = function() return 5 end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end
reset()
ns.Facade.Quests = { Xp = function(_, q) return q >= 900 and q ~= 901 and 400 or 0 end, Player = function() return {} end, Tag = function() return nil end }

local FAR, KILLS, OFF = 910, 920, 930
local function point(x, y) return { uiMapId = 1412, x = x, y = y } end
local STEPS = {
  { elements = { { kind = "xp", level = 2, xp = 500, text = "Grind to 500" } }, guards = {}, warnings = {}, point = { uiMapId = 1412, zx = 0.5, zy = 0.5 } },
  { elements = { { kind = "accept", questId = 901, text = "Accept Next" } }, guards = {}, warnings = {} },
}
local registry = ns.SourceRegistry.New()
registry:Register({ id = "RestedXP", trust = "verified", probe = function() return true end, provides = {
  RouteSource = { StepsFor = function()
    for i, s in ipairs(STEPS) do s.id, s.guide, s.index, s.variant = "g#" .. i, "g", i, "standard" end
    return STEPS
  end },
  QuestSource = { Quest = function(_, id)
    if id == 900 then return { id = 900, name = "Quest Nine Hundred", level = 2, starts = { point(0.07, 0) }, ends = { point(0.07, 0) }, objectives = {} } end
    if id == FAR then return { id = id, name = "Far", level = 2, starts = { point(0.07, 0) }, ends = { point(0.9, 0) }, objectives = {} } end
    if id == OFF then return { id = id, name = "Off", level = 2, starts = { point(0.28, 0) }, ends = { point(0.28, 0) }, objectives = {} } end
    if id == KILLS then
      return { id = id, name = "Kills", level = 2, starts = { point(0.07, 0) }, ends = { point(0.07, 0) },
        objectives = { { kind = "creature", npcs = { 1 }, required = 8, points = { point(0.07, 0) } } } }
    end
    return nil
  end },
} })
registry:Load()
ns.Sources = registry
ns.GeneratedAggregate = { factions = { Horde = { { name = "1-3 Mulgore", from = 1, to = 3, uiMapId = 1412, steps = {
  { elements = { { kind = "accept", questId = 900, text = "Accept" } }, guards = {}, warnings = {} } } } } } }

local Route = ns.Facade.Route

local function journal(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = { subject = e.subject, data = e.data } end
  end
  return out
end

describe("Route service: a grind step filled with quests", function()
  local function withMobs(spawns, body)
    ns.Mobs = { Near = function() return spawns end,
      Mob = function() return { id = 1, name = "Plainstrider", minLevel = 2, maxLevel = 2, rank = "normal", react = { Horde = "hostile" } } end }
    local size = api.MapSize
    api.MapSize = function() return 1000, 1000 end
    local ok, err = pcall(body)
    ns.Mobs, api.MapSize = nil, size
    assert(ok, err)
  end

  it("weighs a quest against even mobs where none live, as in a city, instead of taking any", function()
    local xp = ns.Facade.Quests.Xp
    withMobs({}, function()
      reset(100)
      ns.Facade.Quests.Xp = function() return 5 end
      local poor = Route:Current().value.id
      reset(100)
      now = now + 1000
      ns.Facade.Quests.Xp = xp
      expect({ poor, Route:Current().value.id }).to_equal({ "g#1", "tauracle:fill:900" })
    end)
    ns.Facade.Quests.Xp = xp
  end)

  it("names the camp's mob only where the arrow goes to the camp, not to the guide's own point", function()
    local camp = {}
    for i = 1, 10 do camp[i] = { npcId = 1, x = 0.3 + i / 1000, y = 0.3 } end
    withMobs(camp, function()
      reset(100)
      local own = { id = "own", elements = STEPS[1].elements, guards = {}, warnings = {}, point = STEPS[1].point }
      local none = { id = "none", elements = STEPS[1].elements, guards = {}, warnings = {} }
      api.MapPosFromWorld = function() return nil end
      expect(string.match(Route:View(own).text, "^400 xp to go") ~= nil).to_equal(true)
      expect(string.match(Route:View(none).text, "^Plainstrider %(level 2%) at the arrow, about %d+ kills") ~= nil).to_equal(true)
      expect(Route:Point(none).x < 0.32).to_equal(true)
      expect(Route:Point(own).x).to_equal(0.5)
    end)
  end)

  local function camps(zones, body)
    local mobs, size, toWorld, position, aggregate = ns.Mobs, api.MapSize, api.MapToWorld, api.PlayerMapPosition, ns.GeneratedAggregate
    local guides = {}
    for uiMapId in pairs(zones.spawns) do guides[#guides + 1] = { name = "zone " .. uiMapId, from = 1, to = 3, uiMapId = uiMapId, steps = {} } end
    table.sort(guides, function(a, b) return a.uiMapId < b.uiMapId end)
    ns.Mobs = { Near = function(_, uiMapId) return zones.spawns[uiMapId] or {} end, Mob = function(_, id) return zones.mobs[id] end }
    api.MapSize = function() return 1000, 1000 end
    api.MapToWorld = function(uiMapId, x, y) return (uiMapId - zones.at) * 1000 + x * 1000, y * 1000, 1 end
    api.PlayerMapPosition = function() return zones.at, 0, 0 end
    ns.GeneratedAggregate = { factions = { Horde = guides } }
    local ok, err = pcall(body)
    ns.Mobs, api.MapSize, api.MapToWorld, api.PlayerMapPosition, ns.GeneratedAggregate = mobs, size, toWorld, position, aggregate
    assert(ok, err)
  end
  local function row(npcId, n, x)
    local out = {}
    for i = 1, n do out[i] = { npcId = npcId, x = x + i / 1000, y = 0.3 } end
    return out
  end
  local function beast(name, level, rank)
    return { name = name, minLevel = level, maxLevel = level, rank = rank or "normal", react = { Horde = "hostile" } }
  end

  it("takes the camp whose trip and grind take the fewest minutes, not the nearest zone's", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    camps({ at = 1400, mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) },
      spawns = { [1401] = row(1, 8, 0.3), [1402] = row(2, 40, 0.3) } }, function()
      reset(100)
      expect(string.match(Route:View(grind).text, "^Plainstrider %(level 2%) at the arrow") ~= nil).to_equal(true)
      expect(Route:Point(grind).uiMapId).to_equal(1402)
    end)
  end)

  it("counts rested experience in a camp's grind, so a short trip weighs more while rested, and again when the pool changes", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local rested, race, pool = api.RestedXP, api.PlayerRaceFile, 0
    api.RestedXP = function() return pool end
    api.PlayerRaceFile = function() return "Orc" end
    local ok, err = pcall(camps, { at = 1420, mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) },
      spawns = { [1421] = row(1, 8, 0.3), [1422] = row(2, 40, 0.3) } }, function()
      reset(100)
      local before = Route:Point(grind).uiMapId
      pool = 100000
      expect({ before, Route:Point(grind).uiMapId }).to_equal({ 1422, 1421 })
    end)
    api.RestedXP, api.PlayerRaceFile = rested, race
    assert(ok, err)
  end)

  it("weighs the player's own zone's camp like another zone's: it loses to a quicker one and wins when it is the quickest", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) }
    camps({ at = 1300, mobs = mobs, spawns = { [1300] = row(1, 8, 0.3), [1301] = row(2, 40, 0.3) } }, function()
      reset(100)
      expect({ Route:Point(grind).uiMapId, string.match(Route:View(grind).text, "^%a+") }).to_equal({ 1301, "Plainstrider" })
    end)
    camps({ at = 1310, mobs = mobs, spawns = { [1310] = row(2, 40, 0.3), [1311] = row(1, 8, 0.3) } }, function()
      reset(100)
      expect({ Route:Point(grind).uiMapId, string.match(Route:View(grind).text, "^%a+") }).to_equal({ 1310, "Plainstrider" })
    end)
  end)

  it("keeps the camp chosen before a flight while the player flies over other zones", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local taxi, where = api.OnTaxi, api.PlayerWorldPosition
    local ok, err = pcall(camps, { at = 1430, mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) },
      spawns = { [1430] = row(2, 40, 0.3), [1431] = row(1, 40, 0.3), [1432] = row(1, 40, 0.3) } }, function()
      reset(100)
      local before = Route:Point(grind).uiMapId
      api.OnTaxi = function() return true end
      api.PlayerMapPosition = function() return 1432, 0.3, 0.3 end
      api.PlayerWorldPosition = function() return 2300, 300, 1 end
      local air = Route:Point(grind).uiMapId
      api.PlayerMapPosition = function() return nil end
      expect({ before, air, Route:Point(grind).uiMapId }).to_equal({ 1431, 1431, 1431 })
    end)
    api.OnTaxi, api.PlayerWorldPosition = taxi, where
    assert(ok, err)
  end)

  it("judges the camp from the flight's landing after a reload in the air, and again when the level changes on the way", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local taxi, where, flights, level = api.OnTaxi, api.PlayerWorldPosition, ns.Flights, api.PlayerLevel
    local landing = { point = { uiMapId = 1442, x = 0.3, y = 0.3 }, world = { x = 2300, y = 300, inst = 1 } }
    local ok, err = pcall(camps, { at = 1440, mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) },
      spawns = { [1440] = row(2, 40, 0.3), [1441] = row(2, 40, 0.3), [1442] = row(1, 40, 0.3) } }, function()
      reset(100)
      api.PlayerLevel = function() return 3 end
      api.OnTaxi = function() return true end
      api.PlayerMapPosition = function() return 1441, 0.3, 0.3 end
      api.PlayerWorldPosition = function() return 1300, 300, 1 end
      ns.Flights = setmetatable({ flying = { to = "Landing" }, Master = function(_, to) return to == "Landing" and landing or nil end }, { __index = function() return function() return {} end end })
      local reloaded = Route:Point(grind).uiMapId
      api.PlayerLevel = function() return 40 end
      expect({ reloaded, (Route:Point(grind) or {}).uiMapId ~= 1442 }).to_equal({ 1442, true })
    end)
    api.OnTaxi, api.PlayerWorldPosition, ns.Flights, api.PlayerLevel = taxi, where, flights, level
    assert(ok, err)
  end)

  it("weighs the landing zone's camp when only the camp here was asked for before takeoff", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local taxi, where, flights, level = api.OnTaxi, api.PlayerWorldPosition, ns.Flights, api.PlayerLevel
    local landing = { point = { uiMapId = 1451, x = 0.3, y = 0.3 }, world = { x = 1300, y = 300, inst = 1 } }
    local ok, err = pcall(camps, { at = 1450, mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) },
      spawns = { [1450] = row(2, 40, 0.3), [1451] = row(1, 40, 0.3) } }, function()
      reset(100)
      api.PlayerLevel = function() return 3 end
      local _, _, st = Route:Window()
      st = st or Route:Context().state
      local ground = st:CampHere()
      api.OnTaxi = function() return true end
      api.PlayerMapPosition = function() return 1452, 0.3, 0.3 end
      api.PlayerWorldPosition = function() return 2300, 300, 1 end
      ns.Flights = setmetatable({ flying = { to = "Landing" }, Master = function(_, to) return to == "Landing" and landing or nil end }, { __index = function() return function() return {} end end })
      expect({ ground, Route:Point(grind).uiMapId }).to_equal({ true, 1451 })
    end)
    api.OnTaxi, api.PlayerWorldPosition, ns.Flights, api.PlayerLevel = taxi, where, flights, level
    assert(ok, err)
  end)

  it("weighs the landing zone's camp when the zone he took off from has none", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local taxi, where, flights, level = api.OnTaxi, api.PlayerWorldPosition, ns.Flights, api.PlayerLevel
    local landing = { point = { uiMapId = 1461, x = 0.3, y = 0.3 }, world = { x = 1300, y = 300, inst = 1 } }
    local ok, err = pcall(camps, { at = 1460, mobs = { beast("Hatchling", 1) },
      spawns = { [1460] = {}, [1461] = row(1, 40, 0.3), [1462] = row(1, 40, 0.3) } }, function()
      reset(100)
      api.PlayerLevel = function() return 3 end
      local _, _, st = Route:Window()
      local ground = (st or Route:Context().state):CampHere()
      api.OnTaxi = function() return true end
      ns.Flights = setmetatable({ flying = { to = "Landing" }, Master = function(_, to) return to == "Landing" and landing or nil end }, { __index = function() return function() return {} end end })
      expect({ ground, Route:Point(grind).uiMapId }).to_equal({ false, 1461 })
    end)
    api.OnTaxi, api.PlayerWorldPosition, ns.Flights, api.PlayerLevel = taxi, where, flights, level
    assert(ok, err)
  end)

  it("looks for no camp from the zone under the plane when the landing is not known", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local taxi, where, level = api.OnTaxi, api.PlayerWorldPosition, api.PlayerLevel
    local ok, err = pcall(camps, { at = 1480, mobs = { beast("Hatchling", 1), beast("Plainstrider", 2) },
      spawns = { [1480] = {}, [1481] = row(1, 40, 0.3), [1484] = row(2, 40, 0.3) } }, function()
      reset(100)
      api.PlayerLevel = function() return 3 end
      local _, _, st = Route:Window()
      local ground = (st or Route:Context().state):CampHere()
      local map, spot = api.PlayerMapPosition, api.PlayerWorldPosition
      api.OnTaxi = function() return true end
      api.PlayerMapPosition = function() return 1484, 0.3, 0.3 end
      api.PlayerWorldPosition = function() return 4300, 300, 1 end
      local air = (Route:Point(grind) or {}).uiMapId
      api.OnTaxi, api.PlayerMapPosition, api.PlayerWorldPosition = function() return false end, map, spot
      expect({ ground, air ~= 1484 and air ~= 1481, Route:Point(grind).uiMapId }).to_equal({ false, true, 1481 })
    end)
    api.OnTaxi, api.PlayerWorldPosition, api.PlayerLevel = taxi, where, level
    assert(ok, err)
  end)

  it("names no camp chosen earlier while the position is hidden on the ground", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    camps({ at = 1470, mobs = { beast("Hatchling", 1) }, spawns = { [1470] = {}, [1471] = row(1, 40, 0.3) } }, function()
      reset(100)
      local before = Route:Point(grind).uiMapId
      api.PlayerMapPosition = function() return nil end
      local none = (Route:Point(grind) or {}).uiMapId ~= 1471
      api.PlayerMapPosition = function() return 1470, nil, nil end
      expect({ before, none, (Route:Point(grind) or {}).uiMapId ~= 1471 }).to_equal({ 1471, true, true })
    end)
  end)

  it("names the two nearest rares beside the camp and counts the rest", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local spawns = row(1, 10, 0.3)
    for i, x in ipairs({ 0.34, 0.305, 0.32, 0.33 }) do spawns[#spawns + 1] = { npcId = i + 1, x = x, y = 0.3 } end
    camps({ at = 1380, mobs = { beast("Plainstrider", 2), beast("Far", 2, "rare"), beast("Near", 2, "rare"), beast("Next", 2, "rare"), beast("Then", 2, "rare") },
      spawns = { [1380] = spawns } }, function()
      reset(100)
      expect(string.match(Route:View(grind).text, "kills; (.- nearby)")).to_equal("Near (level 2 rare), Next (level 2 rare) and 2 more rares nearby")
    end)
  end)

  it("names a rare that stands beside the camp with it", function()
    local grind = { id = "camp", elements = STEPS[1].elements, guards = {}, warnings = {} }
    local spawns = row(1, 10, 0.3)
    spawns[#spawns + 1] = { npcId = 2, x = 0.305, y = 0.3 }
    camps({ at = 1390, mobs = { beast("Plainstrider", 2), beast("Mazzranache", 2, "rare") }, spawns = { [1390] = spawns } }, function()
      reset(100)
      expect(string.match(Route:View(grind).text, "^Plainstrider %(level 2%) at the arrow, about %d+ kills; Mazzranache %(level 2 rare%) nearby") ~= nil)
        .to_equal(true)
    end)
  end)

  it("shows the reachable quest instead of the grind step and keeps the grind step as the guide's", function()
    reset(100)
    local current = Route:Current()
    expect({ current.value.id, current.value.label, current.guided.id, current.inserted })
      .to_equal({ "tauracle:fill:900", "Instead of grinding", "g#1", true })
    expect(current.value.elements[1]).to_equal({ kind = "accept", questId = 900, text = "Instead of grinding: Quest Nine Hundred" })
    expect(current.value.reason).to_equal("needs 500 xp into 2 (400 to go); quests cover 400 xp")
    local logged = journal("route-fill")
    expect({ #logged, logged[1].subject, logged[1].data.step, logged[1].data.offered }).to_equal({ 1, 900, "g#1", 1 })
  end)

  it("quests from the next source instead of the guide's last grind when it takes over 40 kills, and until the next level", function()
    local sources, xp, level = ns.Sources, api.PlayerXP, api.PlayerLevel
    local function step(id, variant, top, element)
      return { id = id, guide = id, index = 1, variant = variant, first = 1, top = top, elements = { element }, guards = {}, warnings = {} }
    end
    local function lists(top)
      return { { value = { step("grind", "standard", top, { kind = "xp", level = 3, text = "Grind to 3" }) }, provenance = { sourceId = "RestedXP" } },
        { value = { step("quest", "aggregate", 9, { kind = "accept", questId = 905, text = "Accept" }) }, provenance = { sourceId = "Aggregate" } } }
    end
    local into, answers = 0, lists(3)
    ns.Sources = setmetatable({ Answers = function() return answers end }, { __index = sources })
    api.PlayerXP = function() return into, 10000 end
    ns.Settings:Set("routeGrindFill", false)
    ns.Plan:Character().route = nil
    local function shown(at, list)
      into, answers = at, list or answers
      return Route:Current().value.id
    end
    local short, long, kept = shown(9000), shown(0), shown(9000)
    ns.Plan:Character().route = nil
    local goesOn = shown(0, lists(4))
    ns.Sources, api.PlayerXP, api.PlayerLevel = sources, xp, level
    reset(100)
    expect({ short, long, kept, goesOn }).to_equal({ "grind", "quest", "quest", "grind" })
  end)

  it("finishes the zone it quests in when the level comes partway, then goes back to the guide", function()
    local sources, mapZone = ns.Sources, api.MapZone
    api.MapZone = function(uiMapId) return uiMapId end
    local function step(id, variant, uiMapId, element)
      return { id = id, guide = id, index = 1, variant = variant, first = 1, top = 9, elements = { element }, guards = {}, warnings = {},
        point = uiMapId and { uiMapId = uiMapId, x = 0.5, y = 0.5 } or nil }
    end
    local here = 1411
    local function lists(uiMapId)
      return { { value = { step("guide", "standard", nil, { kind = "accept", questId = 904, text = "Accept" }) }, provenance = { sourceId = "RestedXP" } },
        { value = { step("own", "aggregate", uiMapId, { kind = "accept", questId = 905, text = "Accept" }) }, provenance = { sourceId = "Aggregate" } } }
    end
    local answers, led = lists(here), {}
    ns.Sources = setmetatable({ Answers = function(_, _, _, ctx) led[#led + 1] = ctx.led return answers end }, { __index = sources })
    local out = {}
    local ok, err = pcall(function()
      ns.Settings:Set("routeGrindFill", false)
      ns.Plan:Character().route = { questsFrom = (api.PlayerLevel() or 1) - 1, questsZone = 1411 }
      out[1] = Route:Current().value.id .. " " .. tostring(ns.Plan:Character().route.lead)
      out[2] = Route:Realignment() == nil
      answers = lists(here + 1000)
      out[3] = Route:Current().value.id
      answers = lists(here)
      out[4] = Route:Current().value.id
      out[5] = led[#led]
      out[6] = ns.Plan:Character().route.questsFrom == nil
      out[7] = ns.Plan:Character().route.lead == nil
    end)
    local holds = ns.ThreatHolds
    ns.ThreatHolds, ns.Plan:Character().route = { warming = true, Held = function() end, HoldKnown = function() return false end }, { questsFrom = (api.PlayerLevel() or 1) - 1, questsZone = 1411, lead = "kept" }
    answers = { answers[1] }
    out[8] = Route:Current() == nil and ns.Plan:Character().route.lead
    local taxi, shown = api.OnTaxi, Route.current
    api.OnTaxi, Route.current, ns.Plan:Character().heldStep = function() return true end, nil, { id = "flown to", elements = {} }
    local flew, why = pcall(Route.Refresh, Route)
    out[9] = (ns.Plan:Character().heldStep or {}).id
    api.OnTaxi, Route.current, ns.Plan:Character().heldStep = taxi, shown, nil
    ns.ThreatHolds = holds
    ns.Sources, api.MapZone = sources, mapZone
    ns.Plan:Character().route = nil
    reset(100)
    assert(ok, err)
    assert(flew, why)
    expect(out).to_equal({ "own own|accept|905", true, "guide", "guide", "RestedXP", true, true, "kept", "flown to" })
  end)

  it("keeps the zone it quests in while the quest log is unread after a login, and lets it go once the log arrives", function()
    local sources, mapZone, after, ids = ns.Sources, api.MapZone, api.After, api.QuestLogIds
    api.MapZone = function(uiMapId) return uiMapId end
    local function step(id, variant, uiMapId, element)
      return { id = id, guide = id, index = 1, variant = variant, first = 1, top = 9, elements = { element }, guards = {}, warnings = {},
        point = uiMapId and { uiMapId = uiMapId, x = 0.5, y = 0.5 } or nil }
    end
    local answers = { { value = { step("guide", "standard", nil, { kind = "accept", questId = 904, text = "Accept" }) }, provenance = { sourceId = "RestedXP" } },
      { value = { step("own", "aggregate", 2411, { kind = "accept", questId = 905, text = "Accept" }) }, provenance = { sourceId = "Aggregate" } } }
    ns.Sources = setmetatable({ Answers = function() return answers end }, { __index = sources })
    local timers = {}
    api.After = function(_, fn) timers[#timers + 1] = fn end
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", true, false)
    local ok, out = pcall(function()
      ns.Settings:Set("routeGrindFill", false)
      ns.Plan:Character().route = { questsFrom = (api.PlayerLevel() or 1) - 1, questsZone = 1411 }
      local seen = { Route:Current().value.id, ns.Plan:Character().route.questsZone }
      api.QuestLogIds = function() return { 904 } end
      seen[3] = Route:Current().value.id
      seen[4] = ns.Plan:Character().route.questsZone or "none"
      return seen
    end)
    api.After, api.QuestLogIds = after, ids
    for _, fn in ipairs(timers) do fn() end
    ns.Sources, api.MapZone = sources, mapZone
    ns.Plan:Character().route = nil
    reset(100)
    assert(ok, out)
    expect(out).to_equal({ "guide", 1411, "guide", "none" })
  end)

  it("shows the grind step when the setting is off", function()
    reset(100)
    ns.Settings:Set("routeGrindFill", false)
    expect(Route:Current().value.id).to_equal("g#1")
  end)

  it("goes on with the guide's order once the target is reached", function()
    reset(500)
    expect(Route:Current().value.id).to_equal("g#2")
  end)

  local function fillLine(quest, setup)
    now = now + 60
    reset(100)
    if setup then setup() end
    local accept = ns.GeneratedAggregate.factions.Horde[1].steps[1].elements[1]
    accept.questId = quest
    Route:Current()
    accept.questId = 900
    local logged = journal("route-fill")
    return logged[#logged].data
  end
  local function perMinute(quest, setup) return fillLine(quest, setup).perMinute end
  local function logged(seconds)
    return function()
      for i = 1, 12 do
        TauracleJournal.entries[i] = { time = now - 1200 + i * seconds, kind = "kill-xp", subject = "Plainstrider",
          data = { mob = "Plainstrider", level = 2, mobLevel = 2, xp = 55 } }
      end
    end
  end

  it("weighs a kill quest by the seconds the character's own kills take", function()
    local default, slow, quick = perMinute(KILLS), perMinute(KILLS, logged(70)), perMinute(KILLS, logged(17))
    expect({ slow < default, default < quick }).to_equal({ true, true })
  end)

  it("weighs a far quest by the speed of the character's form", function()
    local foot = perMinute(FAR)
    local form = perMinute(FAR, function() game.form = 783 end)
    expect(form > foot).to_equal(true)
  end)

  it("measures grinding by the character's own kills too, twice as quick for half the seconds", function()
    local mobs, size = ns.Mobs, api.MapSize
    ns.Mobs = { Near = function() return { { npcId = 1 } } end,
      Mob = function() return { minLevel = 2, maxLevel = 2, rank = "normal", react = { Horde = "hostile" } } end }
    api.MapSize = function() return 1000, 1000 end
    local slow, quick = fillLine(KILLS, logged(60)).rate, fillLine(KILLS, logged(30)).rate
    ns.Mobs, api.MapSize = mobs, size
    expect({ slow, quick }).to_equal({ 55, 110 })
  end)

  describe("a quest in the log", function()
    local function worth(quest, complete, setup)
      now = now + 60
      reset(100)
      if setup then setup() end
      local objectives, isComplete = api.QuestObjectives, api.IsQuestComplete
      api.QuestObjectives = function() return { { fulfilled = 0, required = 8, finished = false } } end
      api.IsQuestComplete = function() return complete end
      local _, weighed = Route:Worth(quest)
      api.QuestObjectives, api.IsQuestComplete = objectives, isComplete
      return weighed.perMinute
    end

    it("is weighed by the character's own kills too", function()
      local slow, quick = worth(KILLS, false, logged(70)), worth(KILLS, false, logged(17))
      expect({ slow > 0, slow < quick }).to_equal({ true, true })
    end)

    it("is reached on foot out of a building before the form counts", function()
      local function form() game.form = 783 end
      local foot, outside = worth(OFF, true), worth(OFF, true, form)
      api.Indoors = function() return true end
      local inside = worth(OFF, true, form)
      api.Indoors = nil
      expect({ foot < outside, inside == foot }).to_equal({ true, true })
    end)
  end)
end)
