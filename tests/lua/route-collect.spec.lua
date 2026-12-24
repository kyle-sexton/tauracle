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
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/Guide.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local function fake()
  local object = { shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.IsShown = function(self) return self.shown end
  object.CreateFontString = function() return fake() end
  object.CreateTexture = function() return fake() end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function() return fake() end
api.Global = function() return fake() end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }

local W, H = 5000, 3333
local KOLKAR, HOOF = { uiMapId = 1411, x = 0.499, y = 0.811 }, { uiMapId = 1411, x = 0.45, y = 0.5 }
local QUESTS = {
  [786] = {
    id = 786,
    name = "Thwarting Kolkar Aggression",
    level = 8,
    objectives = { { kind = "object", id = 3190, name = "Attack Plan", points = { KOLKAR } } },
  },
  [850] = {
    id = 850,
    name = "Kolkar Leaders",
    level = 11,
    objectives = { { kind = "item", id = 5022, name = "Barak's Head", points = { HOOF } } },
  },
}
ns.Sources = {
  Ask = function(_, port, method, id)
    if port == "QuestSource" and method == "Quest" then return QUESTS[id] and { value = QUESTS[id] } or nil end
    if port == "SpotSource" then return { value = {} } end
    return nil
  end,
  Answers = function() return {} end,
}
local bags = {}
api.ItemCount = function(item) return bags[item] or 0 end
api.MapToWorld = function(uiMapId, x, y)
  if uiMapId == 1411 then return W * x, H * y, 1 end
end
api.MapPosFromWorld = function() return nil end
api.PlayerWorldPosition = function() return W * 0.56, H * 0.73, 1 end
api.PlayerMapId = function() return 1411 end
api.MapZone = function(id) return id end
api.MapName = function() return "Durotar" end
api.PlayerClass, api.PlayerRaceFile, api.PlayerFaction =
  function() return "SHAMAN" end, function() return "Orc" end, function() return "Horde" end
api.PlayerGender, api.Locale, api.PlayerLevel =
  function() return "MALE" end, function() return "enUS" end, function() return 9 end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return true end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.QuestObjectives = function() return {} end
api.Now = function() return 1 end
api.QuestGreenRange = function() return 5 end
api.HostileTarget = function() return false end
TauracleCharacter = { mode = "fast" }
ns.Journal:Init()

local route = ns.Facade.Route
local VENDOR = { zone = "Durotar", zx = 0.5647, zy = 0.7312, uiMapId = 1411, space = "map" }
local function step(element)
  return {
    id = "6-10 Durotar#14",
    guide = "6-10 Durotar",
    index = 14,
    variant = "standard",
    elements = { element },
    guards = {},
    warnings = {},
    point = VENDOR,
    text = "Talk to Trayexir. Buy a [Walking Stick] from him",
  }
end
local ctx = { class = "SHAMAN", race = "Orc", faction = "Horde", level = 9, variant = "standard" }

describe("A route step that collects an item", function()
  it(
    "aims at the guide's point when the item is no objective of the quest it names",
    function()
      expect(route:Aim(step({ kind = "complete", questId = 786, objective = 1, item = 2495, count = 1 }), ctx)).to_be_nil()
    end
  )

  it("aims where the item drops when it is the quest's objective", function()
    local aim = route:Aim(step({ kind = "complete", questId = 850, objective = 1, item = 5022, count = 1 }), ctx)
    expect({ aim.point.x, aim.point.y }).to_equal({ HOOF.x, HOOF.y })
  end)

  it("is done once the bags hold the count, the quest's objective still open", function()
    local element = { kind = "complete", questId = 786, objective = 1, item = 2495, count = 1 }
    local st = {
      Done = function() return false end,
      InLog = function() return true end,
      Complete = function() return false end,
      Objective = function() return false end,
      Level = function() return 9 end,
      Items = function(_, i) return bags[i] end,
    }
    expect(ns.RoutePort.Element(element, ctx, st)).to_equal("open")
    bags[2495] = 1
    expect(ns.RoutePort.Element(element, ctx, st)).to_equal("done")
    bags[2495] = nil
  end)
end)

describe("Step text for quests already finished", function()
  local NPCS = {
    [3139] = { id = 3139, name = "Gar'Thok", points = {} },
    [3140] = { id = 3140, name = "Lar Prowltusk", points = {} },
  }
  local done = {}
  local function text(words, elements, extra)
    local s = { id = "x#1", guide = "x", index = 1, elements = elements, guards = {}, warnings = {}, text = words }
    for k, v in pairs(extra or {}) do
      s[k] = v
    end
    return route:View(s, ctx, nil, nil, nil, true).text
  end
  local function with(fn)
    local completed, ask, q786, q850 = api.IsQuestCompleted, ns.Sources.Ask, QUESTS[786], QUESTS[850]
    QUESTS[786].finishers, QUESTS[850].finishers = { 3140 }, { 3139 }
    api.IsQuestCompleted = function(q) return done[q] == true end
    api.IsQuestComplete = function() return true end
    ns.Sources.Ask = function(self, port, method, id)
      if method == "Npc" then return NPCS[id] and { value = NPCS[id] } or nil end
      return ask(self, port, method, id)
    end
    fn()
    api.IsQuestCompleted, ns.Sources.Ask, q786.finishers, q850.finishers = completed, ask, nil, nil
    api.IsQuestComplete = function() return false end
  end
  local BOTH = {
    { kind = "target", name = "Lar Prowltusk" },
    { kind = "turnin", questId = 786, text = "Turn in Thwarting Kolkar Aggression" },
    { kind = "target", name = "Gar'Thok" },
    { kind = "turnin", questId = 850, text = "Turn in Kolkar Leaders" },
  }

  it("sends the player to no NPC whose quests on the step are done", function()
    with(function()
      expect(
        string.find(
          text("Talk to Lar Prowltusk Talk to Gar'Thok", BOTH),
          "Talk to Lar Prowltusk Talk to Gar'Thok",
          1,
          true
        )
      ).to_equal(1)
      done[786] = true
      local shown = text("Talk to Lar Prowltusk Talk to Gar'Thok", BOTH)
      expect(string.find(shown, "Lar Prowltusk", 1, true)).to_be_nil()
      expect(string.find(shown, "Talk to Gar'Thok", 1, true)).to_equal(1)
      expect(
        string.find(text("Talk to Lar Prowltusk on the beach", BOTH), "Talk to Lar Prowltusk on the beach", 1, true)
      ).to_equal(1)
      done[786] = nil
    end)
  end)

  it("keeps the guide's advice for another quest only while that quest is in the log and unfinished", function()
    local advice = { advice = { { text = "Try to have 5-6 eggs before starting.", questIds = { 786 } } } }
    local collect = { { kind = "complete", questId = 850, objective = 1, text = "Barak's Head" } }
    expect(string.find(text("Start it when ready.", collect, advice), "Try to have 5-6 eggs", 1, true) ~= nil).to_equal(
      true
    )
    with(function() expect(string.find(text("Start it when ready.", collect, advice), "eggs", 1, true)).to_be_nil() end)
  end)
end)

describe("A turn-in whose quest is not finished", function()
  local log = { { fulfilled = 0, required = 1, finished = false } }
  local before = api.QuestObjectives
  local function with(fn)
    local count = api.QuestObjectiveCount
    api.QuestObjectives = function() return log end
    api.QuestObjectiveCount = function() return #log end
    fn()
    api.QuestObjectives, api.QuestObjectiveCount = before, count
  end
  local function turnin(extra)
    local e = { kind = "turnin", questId = 850, text = "Turn in Kolkar Leaders" }
    for k, v in pairs(extra or {}) do
      e[k] = v
    end
    return step(e)
  end
  local function withOpenTurnin(body)
    local done = api.IsQuestComplete
    api.IsQuestComplete = function(q) return q == 786 end
    local s = turnin()
    s.elements[2] = { kind = "turnin", questId = 786, text = "Turn in Thwarting Kolkar Aggression" }
    body(s)
    api.IsQuestComplete = done
  end

  it("leads to the kill and reads Finish on the step shown", function()
    with(function()
      local s = turnin()
      local aim = route:Aim(s, ctx)
      expect({ aim.point.x, aim.point.y, aim.name }).to_equal({ HOOF.x, HOOF.y, "Barak's Head" })
      local view = route:View(s, ctx, nil, nil, nil, true)
      expect(view.text).to_equal("Talk to Trayexir. Buy a [Walking Stick] from him - Finish Kolkar Leaders")
      local look = {
        status = function() return "unfinished" end,
        xp = function() end,
        name = function() end,
        waits = function() end,
        inLog = function() return true end,
        objectives = function() return 1 end,
        progress = function() return "", 0, 1 end,
      }
      expect(ns.RouteLine.Describe(s, view, look).action).to_equal("Finish Kolkar Leaders")
      view = route:View(s, ctx)
      expect(view.text).to_equal("Talk to Trayexir. Buy a [Walking Stick] from him - Turn in Kolkar Leaders")
      expect(ns.RouteLine.Describe(s, view, look).action).to_equal("Turn in Kolkar Leaders")
    end)
  end)

  it("names two unfinished quests of one name once", function()
    with(function()
      local s = turnin()
      s.elements[2] = { kind = "turnin", questId = 786, text = "Turn in Kolkar Leaders" }
      expect(route:View(s, ctx, nil, nil, nil, true).text).to_equal(
        "Talk to Trayexir. Buy a [Walking Stick] from him - Finish Kolkar Leaders"
      )
    end)
  end)

  it(
    "keeps a turn-in the guide leaves when the quest is not finished, and one with nothing left to do, as a turn-in",
    function()
      with(function()
        expect(route:Aim(turnin({ skipIfIncomplete = true }), ctx)).to_be_nil()
        log[1].finished = true
        expect(route:View(turnin(), ctx, nil, nil, nil, true).text).to_equal(
          "Talk to Trayexir. Buy a [Walking Stick] from him - Turn in Kolkar Leaders"
        )
        log[1].finished = false
      end)
    end
  )

  it("leaves out the place of the NPC who takes it while the arrow leads to the kill", function()
    with(function()
      expect(route:View(turnin(), ctx, nil, nil, nil, true).where).to_be_nil()
      expect(route:View(turnin(), ctx).where).to_equal("Durotar 56.5, 73.1")
      local points = QUESTS[850].objectives[1].points
      QUESTS[850].objectives[1].points = {}
      expect(route:View(turnin(), ctx, nil, nil, nil, true).where).to_equal("Durotar 56.5, 73.1")
      QUESTS[850].objectives[1].points = points
      withOpenTurnin(
        function(s) expect(route:View(s, ctx, nil, nil, nil, true).where).to_equal("Durotar 56.5, 73.1") end
      )
    end)
  end)

  it("leaves the arrow to what the step can do now", function()
    with(function()
      withOpenTurnin(function(s) expect(route:Aim(s, ctx)).to_be_nil() end)
    end)
  end)
end)
