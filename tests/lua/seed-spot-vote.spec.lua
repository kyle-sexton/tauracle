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
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Sources/NextStep/Adapter.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1000 end
api.InCombat = function() return false end
api.WorldToMap = function(inst, x, y, uiMapId)
  if inst ~= 1 or uiMapId ~= 1413 or x < 0 or x > 1000 or y < 0 or y > 1000 then return nil end
  return x / 1000, y / 1000
end
api.MapToWorld = function(uiMapId, x, y)
  if uiMapId == 1413 then return x * 1000, y * 1000, 1 end
end

TauracleData = { zones = { [17] = { 1413 } } }
ns.NextStepSeed = {
  version = "test",
  spots = {
    ["70:o1"] = { x = 500, y = 500, inst = 1, zone = 17 },
    ["70:o2"] = { x = 500, y = 500, inst = 1, zone = 17 },
    ["70:o3"] = { x = 500, y = 500, inst = 1, zone = 17 },
    ["70:o4"] = { x = 500, y = 500, inst = 1, zone = 17 },
  },
  entrances = {},
  notes = {},
  ports = {},
  crossings = {},
}

local P = function(x, y) return { uiMapId = 1413, x = x, y = y } end
local quests = {
  [70] = {
    id = 70,
    name = "Stew",
    objectives = {
      { kind = "creature", id = 1, name = "Vulture", points = { P(0.6, 0.6) } },
      { kind = "item", id = 2, name = "Eye", points = {}, npcs = { 9 } },
      { kind = "event", text = "Reach the farm", points = {} },
      { kind = "creature", id = 3, name = "Boar", points = { P(0.1, 0.1) } },
    },
  },
}
local npcs = { [9] = { id = 9, name = "Murloc", points = { P(0.9, 0.1) } } }
ns.SourceAdapters.FakeQuests = {
  id = "FakeQuests",
  trust = "verified",
  probe = function() return true, "ok" end,
  provides = {
    QuestSource = { Quest = function(_, id) return quests[id] end, Npc = function(_, id) return npcs[id] end },
  },
}

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.NextStep)
registry:Register(ns.SourceAdapters.FakeQuests)
registry:Load()
ns.Sources = registry

describe("Next Step's seed spot against the quest data", function()
  it("stands when it lies within SEED_YARDS of a place the data gives the objective", function()
    local spot, origin = ns.QuestSpots:Best(70, 1)
    expect({ spot.x, spot.y, origin }).to_equal({ 500, 500, "seed" })
  end)

  it("is dropped when every data place, the item's drop NPCs included, is farther", function()
    expect(ns.QuestSpots:Best(70, 2)).to_be_nil()
    expect(ns.QuestSpots:Best(70, 4)).to_be_nil()
  end)

  it("stands when the data has no place to weigh it against", function()
    local _, origin = ns.QuestSpots:Best(70, 3)
    expect(origin).to_equal("seed")
  end)
end)
