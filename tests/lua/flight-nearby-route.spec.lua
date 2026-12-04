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
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Travel/Flights.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

-- The reported case end to end: Turok, a Horde druid, stands 35 yards from Nyse <Wind Rider Master> at Freewind Post
-- on RestedXP's 26-30 Thousand Needles step 96 (Accept Alien Egg), the guide's own `.fp Freewind Post` two steps on (and,
-- off the route, with no such step): the step frame names the flight master, the arrow points at her when the player
-- asks (the hover panel's button) until the path is learned, and learning it there leaves the route on step 96.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local F = ns.Flights

local frames = {}
local function fake()
  local object = { shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake() end
  object.CreateTexture = function() return fake() end
  return setmetatable(object, { __index = function() return function() end end })
end
api.CreateFrame = function(_, name)
  local frame = fake()
  frames[name or #frames + 1] = frame
  return frame
end
api.Global = function() return fake() end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }

-- Thousand Needles as one map 4400 by 2933 yards on continent 1.
local W, H = 4400, 2933.33
local function toWorld(uiMapId, x, y)
  if uiMapId ~= 1441 then return nil end
  return W * x, H * y, 1
end
local npcs = {
  { id = 4317, name = "Nyse", friendly = "H", points = { { uiMapId = 1441, x = 0.4514, y = 0.4911 } } },
}
local times = { Horde = { ["Freewind Post, Thousand Needles"] = {}, ["Camp Taurajo, The Barrens"] = {}, ["Thunder Bluff, Mulgore"] = {} } }

local function guideStep(index, text, elements, x, y)
  return { id = "26-30 Ashenvale / Thousand Needles#" .. index, guide = "26-30 Ashenvale / Thousand Needles", index = index,
    variant = "standard", text = text, elements = elements, guards = {}, warnings = {},
    point = { zone = "Thousand Needles", zx = x, zy = y, uiMapId = 1441, space = "map" } }
end
local STEP96 = guideStep(96, "Talk to Elu", { { kind = "target", name = "Hagar Lightninghoof" }, { kind = "accept", questId = 4821, text = "Accept Alien Egg" } },
  0.448, 0.491)
local STEP98 = guideStep(98, nil, { { kind = "fp", location = "Freewind Post", text = "Get the Freewind Post flight path" } }, 0.451, 0.492)
local STEP99 = guideStep(99, "Go into the Galak cave", { { kind = "complete", questId = 1197 } }, 0.44, 0.374)
local onRoute = { STEP96, STEP98, STEP99 }
local offRoute = { STEP96, STEP99 }
local steps = onRoute

ns.Sources = {
  Ask = function(_, port, method, faction)
    if port == "QuestSource" and method == "NpcFlags" then return { value = { FLIGHT_MASTER = 8 } } end
    if port == "QuestSource" and method == "NpcsWithFlags" then return { value = { FLIGHT_MASTER = npcs } } end
    if port == "TravelSource" and method == "FlightTimes" then return { value = times[faction] } end
    if port == "TravelSource" and method == "FlightMasterIn" then return { value = "Freewind Post, Thousand Needles" } end
    if port == "SpotSource" then return { value = {} } end
    return nil
  end,
  Answers = function(_, port)
    if port == "RouteSource" then return { { value = steps, provenance = { sourceId = "RestedXP" } } } end
    return {}
  end,
}
F.ready = true

local player
local accepted = {}
api.PlayerWorldPosition = function() return player.x, player.y, player.inst end
api.PlayerMapId = function() return 1441 end
api.PlayerMapPosition = function() return 1441, player.x / W, player.y / H end
api.MapToWorld = toWorld
api.MapPosFromWorld = function() return nil end
api.MapZone = function(id) return id end
api.MapName = function(id) return id == 1441 and "Thousand Needles" or nil end
api.SubZoneText = function() return "Freewind Post" end
api.OnTaxi = function() return false end
api.InCombat = function() return false end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.PlayerClass, api.PlayerRaceFile, api.PlayerFaction = function() return "DRUID" end, function() return "Tauren" end, function() return "Horde" end
api.PlayerGender, api.Locale, api.PlayerLevel = function() return "MALE" end, function() return "enUS" end, function() return 26 end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function(q) return accepted[q] == true end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.QuestObjectives = function() return {} end
api.WorldVector = function() return 0, 10 end
api.NewFlightPathText = function() return "New flight path discovered!" end

local NYSE = { x = W * 0.4514, y = H * 0.4911, inst = 1 }
local LINE = "Get the flight path: Nyse, Freewind Post (35 yd)"
local route = ns.Facade.Route

-- Turok's known paths as his saved variables held them on 2026-12-03, Freewind Post not among them.
local function turok()
  TauracleCharacter = { mode = "fast", flights = { seen = true, known = {
    ["Ratchet, The Barrens"] = true, ["Orgrimmar, Durotar"] = true, ["Crossroads, The Barrens"] = true,
    ["Camp Taurajo, The Barrens"] = true, ["Splintertree"] = true, ["Thunder Bluff, Mulgore"] = true,
    ["Splintertree Post, Ashenvale"] = true, ["Sun Rock Retreat, Stonetalon Mountains"] = true } } }
  TauracleJournal = nil
  ns.Journal:Init()
  accepted = {}
  route.lastId, route.nearby, route.nearbyAimed, route.guideKey = nil, nil, nil, nil
  ns.RouteLine.nearby = nil
end

-- The step frame's compact text, as its font string holds it.
local function frameText() return frames.TauracleRouteLine.text.text end

local function lines()
  local out = {}
  for line in string.gmatch(frameText(), "[^\n]+") do out[#out + 1] = line end
  return out
end
local function has(line)
  for _, l in ipairs(lines()) do if l == line then return true end end
  return false
end
local function nearbyEntries()
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "fp-nearby" then out[#out + 1] = e.subject .. " " .. tostring(e.data.why) .. " " .. tostring(e.data.yards) end
  end
  return out
end

describe("Freewind Post's flight path near Turok", function()
  it("is named on the step frame under step 96, on the route (step 98 gets it) and off it, and the arrow points at Nyse when asked", function()
    for _, list in ipairs({ onRoute, offRoute }) do
      turok()
      steps, player = list, { x = NYSE.x + 35, y = NYSE.y, inst = 1 }
      local current = route:Refresh()
      expect(current.value.id).to_equal("26-30 Ashenvale / Thousand Needles#96")
      expect(has(LINE)).to_equal(true)
      -- The arrow keeps to the step until the player asks for the flight master, and goes back when asked again.
      expect(ns.Arrow.target.leg).to_be_nil()
      expect(route:AimNearby()).to_equal(true)
      local t = ns.Arrow.target
      expect({ t.uiMapId, t.x, t.y, t.leg.name }).to_equal({ 1441, 0.4514, 0.4911, "Flight path: Nyse" })
      expect(route:AimNearby()).to_equal(false)
      expect(ns.Arrow.target.leg).to_be_nil()
      expect(nearbyEntries()).to_equal({ "Nyse near 35" })
    end
  end)

  it("learned at step 96, leaves the route on step 96, then passes step 98 as done", function()
    turok()
    steps, player = onRoute, { x = NYSE.x + 35, y = NYSE.y, inst = 1 }
    accepted[1197] = true
    expect(route:Refresh().value.id).to_equal("26-30 Ashenvale / Thousand Needles#96")
    ns.Events:Dispatch("UI_INFO_MESSAGE", 0, "New flight path discovered!")
    expect(route.current.value.id).to_equal("26-30 Ashenvale / Thousand Needles#96")
    expect(string.find(frameText(), "Get the flight path", 1, true)).to_be_nil()
    accepted[4821] = true
    expect(route:Refresh().value.id).to_equal("26-30 Ashenvale / Thousand Needles#99")
  end)

  it("is not named past the reach, and the arrow keeps to the step", function()
    turok()
    steps, player = offRoute, { x = NYSE.x + 400, y = NYSE.y, inst = 1 }
    route:Refresh()
    expect(string.find(frameText(), "Get the flight path", 1, true)).to_be_nil()
    expect(ns.Arrow.target.leg).to_be_nil()
    expect(nearbyEntries()).to_equal({ "Nyse far 400" })
  end)

  it("follows the player walking up to Nyse, the yards on the line kept current", function()
    turok()
    steps, player = offRoute, { x = NYSE.x + 400, y = NYSE.y, inst = 1 }
    route:Refresh()
    player = { x = NYSE.x + 120, y = NYSE.y, inst = 1 }
    route:Follow()
    expect(has("Get the flight path: Nyse, Freewind Post (120 yd)")).to_equal(true)
    route:AimNearby()
    expect(ns.Arrow.target.leg.name).to_equal("Flight path: Nyse")
    player = { x = NYSE.x + 35, y = NYSE.y, inst = 1 }
    route:Follow()
    expect(has(LINE)).to_equal(true)
    expect(ns.Arrow.target.leg.name).to_equal("Flight path: Nyse")
    -- One journal entry per change of which flight master shows and why, not per step walked.
    expect(nearbyEntries()).to_equal({ "Nyse far 400", "Nyse near 120" })
  end)

  it("is not named twice once the guide's own Freewind Post step is the one shown", function()
    turok()
    steps, player = onRoute, { x = NYSE.x + 35, y = NYSE.y, inst = 1 }
    accepted[4821] = true
    local current = route:Refresh()
    expect(current.value.id).to_equal("26-30 Ashenvale / Thousand Needles#98")
    expect(string.find(frameText(), "Get the flight path:", 1, true)).to_be_nil()
    expect(nearbyEntries()).to_equal({ "Nyse step 35" })
  end)

  it("goes once the path is learned, and the arrow returns to the step", function()
    turok()
    steps, player = offRoute, { x = NYSE.x + 35, y = NYSE.y, inst = 1 }
    route:Refresh()
    expect(has(LINE)).to_equal(true)
    route:AimNearby()
    expect(ns.Arrow.target.leg.name).to_equal("Flight path: Nyse")
    ns.Events:Dispatch("UI_INFO_MESSAGE", 0, "New flight path discovered!")
    expect(TauracleCharacter.flights.known["Freewind Post, Thousand Needles"]).to_equal(true)
    expect(route.current.value.id).to_equal("26-30 Ashenvale / Thousand Needles#96")
    expect(string.find(frameText(), "Get the flight path", 1, true)).to_be_nil()
    expect(ns.Arrow.target.leg).to_be_nil()
    expect(nearbyEntries()).to_equal({ "Nyse near 35", "none none nil" })
  end)

  it("is not named with the route's flight path option off", function()
    turok()
    ns.Settings:Set("routeFlightPaths", false)
    steps, player = offRoute, { x = NYSE.x + 35, y = NYSE.y, inst = 1 }
    route:Refresh()
    expect(string.find(frameText(), "Get the flight path", 1, true)).to_be_nil()
    ns.Settings:Set("routeFlightPaths", true)
  end)
end)
