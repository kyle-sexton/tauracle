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
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: tests/fixtures/route/Route.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Walk.lua
-- loads: addon/Tauracle/Features/Route/StopRules.lua
-- loads: addon/Tauracle/Features/Route/State.lua
-- loads: addon/Tauracle/Features/Route/Trips.lua
-- loads: addon/Tauracle/Features/Route/Aim.lua
-- loads: addon/Tauracle/Features/Route/Stops.lua
-- loads: addon/Tauracle/Features/Route/View.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua
-- loads: addon/Tauracle/Features/Route/Pins.lua

-- An Orc Warrior on the Durotar route clicks a trainer spell in the Training tab: the route, and its arrow, lead to
-- the nearest Warrior Trainer QuestieDB knows until a class trainer's window opens.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local function fake(kind)
  local object = { kind = kind, shown = false }
  object.SetText = function(self, text) self.text = text end
  object.Show = function(self) self.shown = true end
  object.Hide = function(self) self.shown = false end
  object.CreateFontString = function() return fake("FontString") end
  object.CreateTexture = function() return fake("Texture") end
  return setmetatable(object, {
    __index = function()
      return function() end
    end,
  })
end
api.CreateFrame = function() return fake("Frame") end
api.Global = function() return fake("UIParent") end
api.InCombat = function() return false end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "WARRIOR" end
api.PlayerRaceFile = function() return "Orc" end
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
api.MapName = function(id) return ({ [1411] = "Durotar", [1454] = "Orgrimmar" })[id] end
api.PlayerMapPosition = function() return 1411, 0.5, 0.5 end
api.PlayerWorldPosition = function() return 0, 0, 1 end
api.MapToWorld = function(uiMapId, x, y) return (uiMapId == 1454 and 2000 or 0) + x * 1000, y * 1000, 1 end
api.HearthReady = function() return false end
api.BindLocation = function() return "Razor Hill" end
api.WorldVector = function() return 0, 10 end
local classTrainer = true
api.IsClassTrainer = function() return classTrainer end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()

local npcs = {
  {
    id = 3153,
    name = "Frang",
    subName = "Warrior Trainer",
    friendly = "H",
    points = { { uiMapId = 1411, x = 0.42, y = 0.69 } },
  },
  {
    id = 3354,
    name = "Sorek",
    subName = "Warrior Trainer",
    friendly = "H",
    points = { { uiMapId = 1454, x = 0.80, y = 0.32 } },
  },
  {
    id = 5885,
    name = "Deino",
    subName = "Mage Trainer",
    friendly = "H",
    points = { { uiMapId = 1411, x = 0.50, y = 0.50 } },
  },
  {
    id = 913,
    name = "Lyria Du Lac",
    subName = "Warrior Trainer",
    friendly = "A",
    points = { { uiMapId = 1411, x = 0.50, y = 0.51 } },
  },
}
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Load()
local ask = registry.Ask
registry.Ask = function(self, port, method, ...)
  if port == "QuestSource" and method == "NpcFlags" then return { value = { TRAINER = 16 } } end
  if port == "QuestSource" and method == "NpcsWithFlags" then return { value = { TRAINER = npcs } } end
  return ask(self, port, method, ...)
end
ns.Sources = registry

local Route = ns.Facade.Route
api.WatchWorldMap = function() end
ns.Events:Dispatch("PLAYER_LOGIN")

local function lastStep()
  local found
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == "route-step" then found = e end
  end
  return found
end

describe("A trainer spell clicked in the Training tab", function()
  it(
    "puts the nearest friendly trainer of the player's class ahead of the route, and points the arrow at him",
    function()
      Route:Refresh()
      local guided = Route:Current().value.id
      expect(Route:Train("Charge").id).to_equal("tauracle:chosen-train:3153")
      local current = Route:Current()
      expect({ current.value.text, current.inserted, current.guided.id }).to_equal({ "Train at Frang", true, guided })
      expect(ns.Arrow.target).to_equal({ uiMapId = 1411, x = 0.42, y = 0.69 })
      expect(ns.Notices:Recent()[1].text).to_equal("Tauracle: next step: Train at Frang.")
    end
  )

  it("pins him on the map, and journals his place as the step's, beside the player's", function()
    local pins = ns.MapPins.layers.route or {}
    expect(#pins > 0 and pins[1].point or false).to_equal({ uiMapId = 1411, x = 0.42, y = 0.69 })
    local e = lastStep()
    expect({ e.subject, e.data.uiMapId, e.data.x, e.data.y, e.data.at }).to_equal({
      "tauracle:chosen-train:3153",
      1411,
      0.42,
      0.69,
      "1411:0.500,0.500",
    })
  end)

  it("keeps him as the step through a /reload, from the character's saved state", function()
    local function copy(t)
      if type(t) ~= "table" then return t end
      local out = {}
      for k, v in pairs(t) do
        out[copy(k)] = copy(v)
      end
      return out
    end
    TauracleCharacter, Route.chosen = copy(TauracleCharacter), nil
    expect(Route:Current().value.id).to_equal("tauracle:chosen-train:3153")
  end)

  it("keeps the arrow on him through the route's refreshes", function()
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    ns.Events:Dispatch("ZONE_CHANGED")
    Route:Follow()
    expect(ns.Arrow.target).to_equal({ uiMapId = 1411, x = 0.42, y = 0.69 })
  end)

  it(
    "stays through a profession trainer's window, and goes back to the guide's step once a class trainer's opens",
    function()
      classTrainer = false
      ns.Events:Dispatch("TRAINER_SHOW")
      expect(Route:Current().value.id).to_equal("tauracle:chosen-train:3153")
      classTrainer = true
      ns.Events:Dispatch("TRAINER_SHOW")
      expect(Route:Current().inserted).to_be_nil()
      local t = ns.Arrow.target
      expect(t ~= nil and t.x == 0.42 and t.y == 0.69).to_equal(false)
    end
  )

  it(
    "shows though the training stop at that trainer was skipped, and a skip of it lets it go and forgets the skip",
    function()
      local skipped = ns.RouteChoices:Skipped()
      skipped["tauracle:train:3153"] = true
      expect(Route:Train("Charge").id).to_equal("tauracle:chosen-train:3153")
      expect(ns.RouteChoices:Skip(Route:Current().value)).to_equal(true)
      Route:Refresh()
      expect(Route:Current().inserted).to_be_nil()
      expect({ skipped["tauracle:train:3153"], skipped["tauracle:chosen-train:3153"] }).to_equal({ true, nil })
      expect(Route:Train("Charge").id).to_equal("tauracle:chosen-train:3153")
      skipped["tauracle:train:3153"] = nil
      ns.Events:Dispatch("TRAINER_SHOW")
    end
  )

  it("says the arrow cannot point at the trainer while the route shows no step", function()
    ns.Settings:Set("routeLine", false)
    expect(Route:Train("Charge")).to_be_nil()
    expect(ns.Notices:Recent()[1].text).to_equal(
      "Tauracle: the route shows no step now (switched off, ended, or the trainer's zone set aside), so the arrow cannot point at your trainer."
    )
    expect(Route:Chosen()).to_be_nil()
    ns.Settings:Set("routeLine", true)
  end)
end)
