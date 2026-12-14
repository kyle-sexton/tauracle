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
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Sources/Quests/Port.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua
-- loads: addon/Tauracle/Features/Quests/Dump.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

local ns = __addon_ns
local api = ns.ClientApi

local quests = {
  [2] = { name = "Probe quest, no starter" },
  [10] = { name = "Kill boars", questLevel = 5, requiredLevel = 3, startedBy = { { 100 } }, finishedBy = { { 100 } },
    objectives = { { { 300, nil, 8 } } } },
  [11] = { name = "Elsewhere", questLevel = 30, requiredLevel = 25, startedBy = { { 101 } }, finishedBy = { { 101 } } },
}
local npcs = {
  [100] = { name = "Quest giver", friendlyToFaction = "AH", spawns = { [215] = { { 50, 50 } } } },
  [101] = { name = "Far giver", friendlyToFaction = "AH", spawns = { [17] = { { 10, 10 } } } },
  [300] = { name = "Boar", minLevel = 4, maxLevel = 5, rank = 0, spawns = { [215] = { { 40, 40 } } } },
  [301] = { name = "Horde guard", minLevel = 55, maxLevel = 55, rank = 1, friendlyToFaction = "H", spawns = { [215] = { { 45, 45 } } } },
  [302] = { name = "Ghost", rank = 0 },
}
local function entity(rows)
  return {
    Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function() local ids = {} for id in pairs(rows) do ids[#ids + 1] = id end table.sort(ids) return ids end,
  }
end
TauracleQuestieDB = { Quest = entity(quests), Npc = entity(npcs), Object = entity({}), Item = entity({}) }
api.Global = function(name) return _G[name] end
TauracleData = { zones = { [215] = { 1412 }, [17] = { 1413 }, [1] = { 0 } } }

local printed, frames = {}, {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }
api.After = function(_, fn) frames[#frames + 1] = fn end
api.Now = function() return 100 end
local function runFrames()
  local n = 0
  while #frames > 0 do
    table.remove(frames, 1)()
    n = n + 1
  end
  return n
end

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.QuestieDB)
registry:Load()
ns.Sources = registry

describe("Quest dump", function()
  it("writes every map's quests and every NPC not friendly to both factions to TauracleDump, one batch per frame", function()
    TauracleDump = nil
    ns.QuestDump:Start()
    expect(TauracleDump.state).to_equal("running")
    local ticks = runFrames()
    expect(ticks >= 3).to_equal(true)
    expect(TauracleDump.state).to_equal("done")
    expect(TauracleDump.schema).to_equal(1)
    expect(TauracleDump.maps[1412].quests).to_equal({ 10 })
    expect(TauracleDump.maps[1413].quests).to_equal({ 11 })
    expect(TauracleDump.maps[1412].npcs).to_equal({ 300, 301 })
    expect(TauracleDump.quests[10].objectives[1].points).to_equal({ { uiMapId = 1412, x = 0.4, y = 0.4 } })
    expect(TauracleDump.quests[10].ends).to_equal({ { uiMapId = 1412, x = 0.5, y = 0.5 } })
    expect(TauracleDump.npcs[301]).to_equal({ id = 301, name = "Horde guard", minLevel = 55, maxLevel = 55, rank = 1, friendly = "H",
      points = { { uiMapId = 1412, x = 0.45, y = 0.45 } } })
    expect(TauracleDump.npcs[100]).to_be_nil()
    expect(TauracleDump.npcs[302]).to_be_nil()
    expect(TauracleDump.rows).to_equal(4)
    expect(string.find(printed[#printed], "2 quests, 2 NPCs on 2 maps", 1, true) ~= nil).to_equal(true)
  end)

  it("never writes to the Journal", function()
    for _, entry in ipairs(TauracleJournal.entries) do expect(string.find(entry.kind, "dump", 1, true)).to_be_nil() end
  end)

  it("refuses a second dump while one runs", function()
    ns.QuestDump:Start()
    local before = #frames
    ns.QuestDump:Start()
    expect(#frames).to_equal(before)
    expect(string.find(printed[#printed], "already running", 1, true) ~= nil).to_equal(true)
    runFrames()
  end)

  it("clears an acknowledged dump at the next login, and any other at the second", function()
    TauracleDump = { schema = 1, ack = true }
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    expect(TauracleDump).to_be_nil()
    TauracleDump = { schema = 1, state = "done" }
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    expect(TauracleDump.state).to_equal("done")
    ns.Events:Dispatch("ADDON_LOADED", "AnotherAddon")
    expect(TauracleDump.state).to_equal("done")
    ns.Events:Dispatch("ADDON_LOADED", "Tauracle")
    expect(TauracleDump).to_be_nil()
  end)
end)
