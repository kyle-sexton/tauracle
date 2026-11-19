-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua

local ns = __addon_ns

-- A stand-in for LibQuestieDB with QuestieDB's field names and Questie's conventions:
-- startedBy = { npcIds, objectIds, itemIds }; spawns = { [areaId] = { { x, y }, ... } } in 0-100.
local quests = {
  [2] = { name = "Sharptalon's Claw", questLevel = 30, requiredLevel = 20, startedBy = { { 100 } }, finishedBy = { { 101 }, { 200 } } },
  [3] = { name = "Object start", questLevel = 4, requiredLevel = 1, startedBy = { nil, { 200 } }, requiredRaces = 8 },
  [4] = { name = "Elsewhere", questLevel = 9, requiredLevel = 5, startedBy = { { 101 } } },
}
local npcs = { [100] = { spawns = { [141] = { { 50, 25 } } } }, [101] = { spawns = { [1] = { { 10, 10 } } } } }
local objects = { [200] = { spawns = { [141] = { { 20, 80 }, { 21, 81 } } } } }
local function entity(rows)
  return {
    Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function() local ids = {} for id in pairs(rows) do ids[#ids + 1] = id end table.sort(ids) return ids end,
  }
end
TauracleQuestieDB = { contractVersion = 4, Quest = entity(quests), Npc = entity(npcs), Object = entity(objects) }
ns.ClientApi.Global = function(name) return _G[name] end
ns.AreaToUiMap = { [141] = 1438, [1] = 1426 }

local adapter = ns.SourceAdapters.QuestieDB

describe("QuestieDB adapter", function()
  it("probes by decoding quest 2 and reports its name", function()
    local ok, detail = adapter.probe()
    expect(ok).to_equal(true)
    expect(detail).to_equal("quest:2 name=Sharptalon's Claw")
  end)

  it("lists the quests whose starters stand on a map, with points converted to 0-1", function()
    local list = adapter.provides.QuestSource:QuestsOn(1438)
    expect(#list).to_equal(2)
    expect(list[1].id).to_equal(2)
    expect(list[1].level).to_equal(30)
    expect(list[1].starts).to_equal({ { uiMapId = 1438, x = 0.5, y = 0.25 } })
    expect(list[2].id).to_equal(3)
    expect(list[2].races).to_equal(8)
    expect(#list[2].starts).to_equal(2)
  end)

  it("returns nil for a map with no starters, so another source can answer", function()
    expect(adapter.provides.QuestSource:QuestsOn(9999)).to_be_nil()
  end)

  it("gives one quest with its turn-in points from finishedBy, NPCs and objects", function()
    local q = adapter.provides.QuestSource:Quest(2)
    expect(q.ends).to_equal({ { uiMapId = 1426, x = 0.1, y = 0.1 }, { uiMapId = 1438, x = 0.2, y = 0.8 }, { uiMapId = 1438, x = 0.21, y = 0.81 } })
  end)

  it("fails the probe when the copy is missing", function()
    local saved = TauracleQuestieDB
    TauracleQuestieDB = nil
    expect(adapter.probe()).to_equal(false)
    TauracleQuestieDB = saved
  end)
end)
