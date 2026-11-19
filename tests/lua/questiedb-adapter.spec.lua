-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua

local ns = __addon_ns

-- A stand-in for LibQuestieDB with QuestieDB's field names and Questie's conventions:
-- startedBy = { npcIds, objectIds, itemIds }; spawns = { [areaId] = { { x, y }, ... } } in 0-100.
local quests = {
  [2] = { name = "Sharptalon's Claw", questLevel = 30, requiredLevel = 20, startedBy = { { 100 } }, finishedBy = { { 101 }, { 200 } },
    questFlags = 64, specialFlags = 1, zoneOrSort = 141, requiredSkill = { 186, 50 }, exclusiveTo = { 4 },
    objectives = { { { 300, "Kill Sharptalon", 1 } }, { { 200, nil, 2 } }, { { 400, nil, 3 } }, nil, { { { 301, 302 }, 303, "Help a wisp", 1 } } } },
  [3] = { name = "Object start", questLevel = 4, requiredLevel = 1, startedBy = { nil, { 200 } }, requiredRaces = 8 },
  [4] = { name = "Elsewhere", questLevel = 9, requiredLevel = 5, startedBy = { { 101 } } },
}
local npcs = {
  [100] = { name = "Starter", spawns = { [141] = { { 50, 25 } } }, friendlyToFaction = "AH" },
  [101] = { spawns = { [1] = { { 10, 10 } } } },
  [300] = { name = "Sharptalon", minLevel = 31, maxLevel = 32, rank = 1, spawns = { [141] = { { 40, 40 } } } },
  [301] = { name = "Wisp", rank = 0, spawns = { [141] = { { 1, 2 } } } },
  [302] = { name = "Elder Wisp", rank = 2, spawns = { [141] = { { 3, 4 } } } },
  [303] = { name = "Wisp credit" },
  [310] = { name = "Crowd", minLevel = 5, maxLevel = 6, rank = 0, friendlyToFaction = "A", spawns = { [141] = {} } },
}
for i = 1, 45 do npcs[310].spawns[141][i] = { i, i } end
local objects = { [200] = { name = "Chest", spawns = { [141] = { { 20, 80 }, { 21, 81 } } } } }
local items = { [400] = { name = "Claw", npcDrops = { 300 }, objectDrops = {} } }
local function entity(rows)
  return {
    Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function() local ids = {} for id in pairs(rows) do ids[#ids + 1] = id end table.sort(ids) return ids end,
  }
end
TauracleQuestieDB = { contractVersion = 4, Quest = entity(quests), Npc = entity(npcs), Object = entity(objects), Item = entity(items) }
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

  it("gives one quest's objectives with their spawns, elite when every source creature is elite, rare-only not", function()
    local o = adapter.provides.QuestSource:Quest(2).objectives
    expect(#o).to_equal(4)
    expect(o[1]).to_equal({ kind = "creature", id = 300, name = "Sharptalon", text = "Kill Sharptalon", count = 1, elite = true,
      points = { { uiMapId = 1438, x = 0.4, y = 0.4 } } })
    expect(o[2]).to_equal({ kind = "object", id = 200, name = "Chest", count = 2, elite = false,
      points = { { uiMapId = 1438, x = 0.2, y = 0.8 }, { uiMapId = 1438, x = 0.21, y = 0.81 } } })
    expect(o[3].kind).to_equal("item")
    expect(o[3].name).to_equal("Claw")
    expect(o[3].elite).to_equal(true)
    expect(o[3].points).to_equal({ { uiMapId = 1438, x = 0.4, y = 0.4 } })
    expect(o[4].id).to_equal(303)
    expect(o[4].elite).to_equal(false)
    expect(#o[4].points).to_equal(2)
  end)

  it("gives one quest's type and flag fields", function()
    local q = adapter.provides.QuestSource:Quest(2)
    expect({ q.flags, q.special, q.sort, q.skill, q.exclusiveTo }).to_equal({ 64, 1, 141, { 186, 50 }, { 4 } })
    expect(adapter.provides.QuestSource:Quest(3).objectives).to_equal({})
  end)

  it("gives an NPC's levels, rank, friendliness and at most 20 spawn points per map", function()
    local qs = adapter.provides.QuestSource
    local npc = qs:Npc(300)
    expect(npc).to_equal({ id = 300, name = "Sharptalon", minLevel = 31, maxLevel = 32, rank = 1, points = { { uiMapId = 1438, x = 0.4, y = 0.4 } } })
    local crowd = qs:Npc(310)
    expect(crowd.friendly).to_equal("A")
    expect(#crowd.points <= 20).to_equal(true)
    expect(#crowd.points >= 15).to_equal(true)
    expect(qs:Npc(9999)).to_be_nil()
    expect(qs:NpcIds()).to_equal({ 100, 101, 300, 301, 302, 303, 310 })
  end)

  it("fails the probe when the copy is missing", function()
    local saved = TauracleQuestieDB
    TauracleQuestieDB = nil
    expect(adapter.probe()).to_equal(false)
    TauracleQuestieDB = saved
  end)
end)
