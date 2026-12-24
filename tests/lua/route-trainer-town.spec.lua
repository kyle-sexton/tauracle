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
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

-- QuestieDB places some city trainers on the zone around the city (a Thunder Bluff druid trainer at Mulgore 33.4,
-- 22.1). A training stop names the city the trainer stands in, the hearth bound there reaches it, and the step's place
-- says the map once.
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

local maps = {
  [1411] = { "Durotar", 1, 20000, 0, 10000, 10000 },
  [1454] = { "Orgrimmar", 1, 24000, 1000, 1000, 1000 },
  [1412] = { "Mulgore", 1, 0, 0, 10000, 10000 },
  [1456] = { "Thunder Bluff", 1, 3000, 2000, 1000, 1000 },
  [1420] = { "Tirisfal Glades", 0, 0, 0, 10000, 10000 },
  [1458] = { "Undercity", 0, 6000, 5000, 1000, 1000 },
  [1413] = { "The Barrens", 1, 10000, 0, 10000, 10000 },
  [1443] = { "Desolace", 1, -2000, 0, 3000, 3000 },
}
TauracleData = {
  zones = {
    [14] = { 1411 },
    [1637] = { 1454 },
    [215] = { 1412 },
    [1638] = { 1456 },
    [85] = { 1420 },
    [1497] = { 1458 },
    [17] = { 1413 },
    [405] = { 1443 },
  },
}
api.MapName = function(id) return maps[id] and maps[id][1] end
api.MapToWorld = function(id, x, y)
  local m = maps[id]
  if m then return m[3] + x * m[5], m[4] + y * m[6], m[2] end
end
api.WorldToMap = function(inst, x, y, id)
  local m = maps[id]
  if m and m[2] == inst then return (x - m[3]) / m[5], (y - m[4]) / m[6] end
end
api.AreaName = function() return nil end
api.CreateFrame = function() return fake("Frame") end
api.Global = function(name) return name == "TauracleData" and TauracleData or fake("UIParent") end
api.InCombat = function() return false end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
local class = "WARRIOR"
api.PlayerClass = function() return class end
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
api.PlayerMapId = function() return 1413 end
api.PlayerMapPosition = function() return 1413, 0.5, 0.5 end
api.PlayerWorldPosition = function() return 15000, 5000, 1 end
local bound = "Orgrimmar"
api.HearthReady = function() return true end
api.BindLocation = function() return bound end
api.WorldVector = function() return 0, 10 end
api.IsClassTrainer = function() return false end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()

local npcs = {
  {
    id = 3354,
    name = "Sorek",
    subName = "Warrior Trainer",
    friendly = "H",
    points = { { uiMapId = 1411, x = 0.45, y = 0.15 } },
  },
  {
    id = 3033,
    name = "Turak Runetotem",
    subName = "Druid Trainer",
    friendly = "H",
    points = { { uiMapId = 1412, x = 0.334, y = 0.221 } },
  },
  {
    id = 4567,
    name = "Ursyn Ghull",
    subName = "Mage Trainer",
    friendly = "H",
    points = { { uiMapId = 1420, x = 0.62, y = 0.53 } },
  },
  {
    id = 3173,
    name = "Swart",
    subName = "Shaman Trainer",
    friendly = "H",
    points = { { uiMapId = 1411, x = 0.52, y = 0.44 } },
  },
  {
    id = 262560,
    name = "Hana Lighthoof",
    subName = "Hunter Trainer",
    friendly = "H",
    points = { { uiMapId = 1412, x = 0.05, y = 0.2 } },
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

local cases = {
  { "WARRIOR", "Charge", "Orgrimmar", "Train Charge: hearth to Orgrimmar", 1454, "50.0, 50.0" },
  { "DRUID", "Rip", "Thunder Bluff", "Train Rip: hearth to Thunder Bluff", 1456, "34.0, 21.0" },
  { "MAGE", "Frostbolt", "Undercity", "Train Frostbolt: hearth to Undercity", 1458, "20.0, 30.0" },
  { "SHAMAN", "Earth Shock", "Orgrimmar", "Train at Swart", 1411, "Durotar 52.0, 44.0" },
  { "HUNTER", "Arcane Shot", "Orgrimmar", "Train at Hana Lighthoof", 1412, "Mulgore 5.0, 20.0" },
}

describe("A training stop at a trainer QuestieDB places on the zone around his city", function()
  for _, c in ipairs(cases) do
    it(string.format("names a %s's trainer by the map he stands on: %s", c[1], c[4]), function()
      class, bound = c[1], c[3]
      local stop = Route:Train(c[2])
      expect({ stop and stop.text, stop and stop.point.uiMapId }).to_equal({ c[4], c[5] })
      expect(Route:View(Route:Current().value).where).to_equal(c[6])
      Route:SetChosen(nil)
    end)
  end
end)
