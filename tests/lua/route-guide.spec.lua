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
-- loads: tests/fixtures/route/Route.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local Guide = ns.RouteGuide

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
    expect({ p.kind, p.text }).to_equal({ "crossing", "Walk into Zone Two (2 zones to go)" })
    expect(p.arrow).to_equal({ instance = 1, x = 100, y = 0 })
    expect(plan({ zone = 2 }).text).to_equal("Walk into Zone Three")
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

-- The route line spec's world: the fixture route's first step, frames that remember text and shown state.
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
    Guide.Plan = function() return { kind = "crossing", arrow = { instance = 1, x = 5, y = 6 }, text = "Walk into The Barrens", key = "b" } end
    ns.Facade.Route:Refresh()
    expect(ns.Arrow.target).to_equal({ instance = 1, x = 5, y = 6 })
    expect(ns.Arrow.frame.text.text).to_equal("Step 2 \194\183 20 yd")
    expect(ns.RouteLine.frame.text.text).to_equal("|cffffd1002|r \194\183 Accept 747\n|cffffd100First:|r Walk into The Barrens")
    expect(steps()).to_equal(before)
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
    expect(ns.Arrow.target).to_equal({ uiMapId = 1412, x = 0.52, y = 0.31 })
    expect(ns.RouteLine.frame.text.text).to_equal("|cffffd1002|r \194\183 Accept 747\n|cffffd100First:|r Run back to your corpse")
    expect(ns.Arrow.frame.text.text).to_equal("10 yd")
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
