-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Sources/Quests/Port.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua
-- loads: tests/lua/support/QuestieDBEntity.lua

local ns = __addon_ns

local quests = {
  [2] = {
    name = "Sharptalon's Claw",
    questLevel = 30,
    requiredLevel = 20,
    startedBy = { { 100 } },
    finishedBy = { { 101 }, { 200 } },
    questFlags = 64,
    specialFlags = 1,
    zoneOrSort = 141,
    requiredSkill = { 186, 50 },
    exclusiveTo = { 4 },
    objectives = {
      { { 300, "Kill Sharptalon", 1 } },
      { { 200, nil, 2 } },
      { { 400, nil, 3 } },
      nil,
      { { { 301, 302 }, 303, "Help a wisp", 1 } },
    },
  },
  [3] = { name = "Object start", questLevel = 4, requiredLevel = 1, startedBy = { nil, { 200 } }, requiredRaces = 8 },
  [4] = { name = "Elsewhere", questLevel = 9, requiredLevel = 5, startedBy = { { 101 } } },
  [5] = {
    name = "Claws First",
    questLevel = 12,
    requiredLevel = 10,
    startedBy = { { 100, 310 } },
    requiredMaxLevel = 20,
    requiredSpell = -133,
    disabledByQuest = 11,
    availableUntilCompleted = 12,
    nextQuestInChain = 6,
    parentQuest = 7,
    breadcrumbForQuestId = 8,
    breadcrumbs = { 9 },
    childQuests = { 10 },
    reputationReward = { { 76, 250 } },
    objectives = { { { 300, nil, 1 } }, nil, { { 400, nil, 5 } }, { 76, 3000 }, nil, { { 133, "Cast it" } } },
    triggerEnd = { "Find the camp", { [141] = { { 60, 60 } } } },
    extraObjectives = { { { [141] = { { 70, 70 } } }, "event", "Use the totem", 2 }, { nil, "slay", "Unplaced", 1 } },
  },
  [6] = {
    name = "Betrayal from Within",
    questLevel = 25,
    preQuestSingle = { 4, 5 },
    preQuestGroup = { 3 },
    exclusiveTo = { 7 },
    objectives = { nil, nil, { { 401, nil, 1 } } },
  },
  [7] = { name = "Found a Note", questLevel = 8, startedBy = { nil, nil, { 401 } } },
  [8] = { name = "No Quest Beside It", parentQuest = 0 },
}
local npcs = {
  [100] = {
    name = "Starter",
    spawns = { [141] = { { 50, 25 } } },
    friendlyToFaction = "AH",
    waypoints = { [141] = { { { 50, 25 }, { 52, 25 }, { 52, 30 } } }, [9999] = { { { 1, 1 } } } },
  },
  [101] = { spawns = { [1] = { { 10, 10 } } } },
  [300] = { name = "Sharptalon", minLevel = 31, maxLevel = 32, rank = 1, spawns = { [141] = { { 40, 40 } } } },
  [301] = { name = "Wisp", rank = 0, spawns = { [141] = { { 1, 2 } } } },
  [302] = { name = "Elder Wisp", rank = 2, spawns = { [141] = { { 3, 4 } } } },
  [303] = { name = "Wisp credit", questStarts = { 5 }, questEnds = { 2, 5 } },
  [310] = { name = "Crowd", minLevel = 5, maxLevel = 6, rank = 0, friendlyToFaction = "A", spawns = { [141] = {} } },
}
for i = 1, 45 do
  npcs[310].spawns[141][i] = { i, i }
end
npcs[311] = { name = "Swarm", minLevel = 5, maxLevel = 6, rank = 0, spawns = { [141] = {} } }
for i = 1, 2000 do
  npcs[311].spawns[141][i] = { 10 + (i % 50) * 0.3, 10 + math.floor(i / 50) * 0.3 }
end
npcs[311].spawns[141][2001] = { 90, 90 }
local objects = { [200] = { name = "Chest", spawns = { [141] = { { 20, 80 }, { 21, 81 } } } } }
local items = {
  [400] = { name = "Claw", npcDrops = { 300 }, objectDrops = {} },
  [401] = { name = "Journal", objectDrops = { 200 } },
}
local entity = ns.QuestieDBEntity
local support = {
  QuestXP = { db = { [5] = { 12, 875 } } },
  QuestieClassicItemDrops = {
    wowheadData = "return { [400] = { [300] = 35.5 } }",
    cmangosData = "return { [400] = { [300] = 20, [301] = 4 } }",
  },
}
TauracleQuestieDB = {
  contractVersion = 4,
  Quest = entity(quests),
  Npc = entity(npcs),
  Object = entity(objects),
  Item = entity(items),
  ObjectiveFirst = { itemObjectiveFirst = { [5] = true } },
  Support = { Get = function(name) return support[name] end },
}
ns.ClientApi.Global = function(name) return _G[name] end
TauracleData = { zones = { [141] = { 1438 }, [1] = { 1426 } } }

local adapter = ns.SourceAdapters.QuestieDB
local source = adapter.provides.QuestSource

describe("QuestieDB adapter", function()
  it("probes by decoding quest 2 and reports its name", function()
    local ok, detail = adapter.probe()
    expect(ok).to_equal(true)
    expect(detail).to_equal("quest:2 name=Sharptalon's Claw")
  end)

  it("lists the quests whose starters stand on a map, with points converted to 0-1", function()
    local list = source:QuestsOn(1438)
    expect(#list).to_equal(4)
    expect(list[4].id).to_equal(7)
    expect(list[1].id).to_equal(2)
    expect(list[1].level).to_equal(30)
    expect(list[1].starts).to_equal({ { uiMapId = 1438, x = 0.5, y = 0.25 } })
    expect(list[2].id).to_equal(3)
    expect(list[2].races).to_equal(8)
    expect(#list[2].starts).to_equal(2)
  end)

  it(
    "returns nil for a map with no starters, so another source can answer",
    function() expect(source:QuestsOn(9999)).to_be_nil() end
  )

  it("gives one quest with its turn-in points from finishedBy, NPCs and objects", function()
    local q = source:Quest(2)
    expect({ q.starters, q.finishers }).to_equal({ { 100 }, { 101 } })
    expect(q.ends).to_equal({
      { uiMapId = 1426, x = 0.1, y = 0.1 },
      { uiMapId = 1438, x = 0.2, y = 0.8 },
      { uiMapId = 1438, x = 0.21, y = 0.81 },
    })
  end)

  it(
    "gives one quest's objectives with their spawns, elite when every source creature is elite, rare-only not",
    function()
      local o = source:Quest(2).objectives
      expect(#o).to_equal(4)
      expect(o[1]).to_equal({
        kind = "creature",
        id = 300,
        name = "Sharptalon",
        text = "Kill Sharptalon",
        elite = true,
        points = { { uiMapId = 1438, x = 0.4, y = 0.4 } },
        npcs = { 300 },
      })
      expect(o[2]).to_equal({
        kind = "object",
        id = 200,
        name = "Chest",
        elite = false,
        points = { { uiMapId = 1438, x = 0.2, y = 0.8 }, { uiMapId = 1438, x = 0.21, y = 0.81 } },
      })
      expect(o[3].kind).to_equal("item")
      expect(o[3].name).to_equal("Claw")
      expect(o[3].elite).to_equal(true)
      expect(o[3].points).to_equal({ { uiMapId = 1438, x = 0.4, y = 0.4 } })
      expect(o[4].id).to_equal(303)
      expect({ o[3].npcs, o[4].npcs }).to_equal({ { 300 }, { 301, 302 } })
      expect(o[4].elite).to_equal(false)
      expect(#o[4].points).to_equal(2)
    end
  )

  it(
    "names the objects that hold a collect objective's item, with their spawns, and none for an item only NPCs drop",
    function()
      local o = source:Quest(6).objectives[1]
      expect(o.objects).to_equal({
        {
          id = 200,
          name = "Chest",
          points = { { uiMapId = 1438, x = 0.2, y = 0.8 }, { uiMapId = 1438, x = 0.21, y = 0.81 } },
        },
      })
      expect({ o.npcs, #o.points }).to_equal({ {}, 2 })
      expect(source:Quest(2).objectives[3].objects).to_be_nil()
    end
  )

  it(
    "names each mob that drops a collect objective's item, with its own spawns, and none for an item from objects only",
    function()
      expect(source:Quest(2).objectives[3].mobs).to_equal({
        { name = "Sharptalon", points = { { uiMapId = 1438, x = 0.4, y = 0.4 } } },
      })
      expect(source:Quest(6).objectives[1].mobs).to_be_nil()
    end
  )

  it("gives one quest's type and flag fields", function()
    local q = source:Quest(2)
    expect({ q.flags, q.special, q.sort, q.skill, q.exclusiveTo }).to_equal({ 64, 1, 141, { 186, 50 }, { 4 } })
    expect(source:Quest(3).objectives).to_equal({})
  end)

  it("gives an NPC's levels, rank, friendliness and its spawns one per map cell, at most 200 per map", function()
    local npc = source:Npc(300)
    expect(npc).to_equal({
      id = 300,
      name = "Sharptalon",
      minLevel = 31,
      maxLevel = 32,
      rank = 1,
      points = { { uiMapId = 1438, x = 0.4, y = 0.4 } },
    })
    local crowd = source:Npc(310)
    expect(crowd.friendly).to_equal("A")
    expect(#crowd.points).to_equal(45)
    local swarm = source:Npc(311).points
    expect(#swarm <= 200).to_equal(true)
    expect(#swarm >= 50).to_equal(true)
    local lone = false
    for _, p in ipairs(swarm) do
      lone = lone or (p.x == 0.9 and p.y == 0.9)
    end
    expect(lone).to_equal(true)
    expect(npc.paths).to_be_nil()
    expect(source:Npc(100).paths).to_equal({
      { uiMapId = 1438, points = { { 0.5, 0.25 }, { 0.52, 0.25 }, { 0.52, 0.3 } } },
    })
    expect(source:Npc(9999)).to_be_nil()
    expect(source:NpcIds()).to_equal({ 100, 101, 300, 301, 302, 303, 310, 311 })
  end)

  it(
    "gives a vendor-sold collect objective the spawns of the vendors the player can use, and the placeless objectives whole",
    function()
      local saved = ns.ClientApi.PlayerFaction
      ns.ClientApi.PlayerFaction = function() return "Horde" end
      quests[20] = {
        name = "Shopping",
        objectives = { nil, nil, { { 402, "Buy it" } }, { 76, 3000 }, nil, { { 133, "Cast it" } } },
      }
      items[402] = { name = "Flour", vendors = { 320, 321 } }
      npcs[320] = { name = "Baker", friendlyToFaction = "H", spawns = { [141] = { { 30, 30 } } } }
      npcs[321] = { name = "Other Baker", friendlyToFaction = "A", spawns = { [141] = { { 70, 70 } } } }
      local o = source:Quest(20).objectives
      quests[20], items[402], npcs[320], npcs[321], ns.ClientApi.PlayerFaction = nil, nil, nil, nil, saved
      expect(o).to_equal({
        {
          kind = "item",
          id = 402,
          name = "Flour",
          text = "Buy it",
          elite = false,
          npcs = {},
          vendors = { 320 },
          points = { { uiMapId = 1438, x = 0.3, y = 0.3 } },
        },
        { kind = "reputation", id = 76, elite = false, points = {} },
        { kind = "spell", id = 133, text = "Cast it", elite = false, points = {} },
      })
    end
  )

  it(
    "orders objectives as the game does: QuestieDB's ObjectiveFirst moves the item to the front; reputation, spell and event follow",
    function()
      local o = source:Quest(5).objectives
      local kinds = {}
      for i, x in ipairs(o) do
        kinds[i] = x.kind
      end
      expect(kinds).to_equal({ "item", "creature", "reputation", "spell", "event" })
      expect(o[3].id).to_equal(76)
      expect({ o[5].text, o[5].points }).to_equal({ "Find the camp", { { uiMapId = 1438, x = 0.6, y = 0.6 } } })
      expect(source:Quest(2).objectives[4].kind).to_equal("killcredit")
    end
  )

  it(
    "gives the extra objectives that have spawns, each with the game's objective index",
    function()
      expect(source:Quest(5).extraObjectives).to_equal({
        { kind = "extra", text = "Use the totem", index = 2, points = { { uiMapId = 1438, x = 0.7, y = 0.7 } } },
      })
    end
  )

  it("gives the fields the eligibility rules read, with each starter's friendliness", function()
    local r = source:Rules(5)
    expect({
      r.maxLevel,
      r.nextInChain,
      r.parent,
      r.breadcrumbFor,
      r.breadcrumbs,
      r.children,
      r.reputation,
      r.starterFactions,
      r.spell,
      r.disabledBy,
      r.untilDone,
    }).to_equal({ 20, 6, 7, 8, { 9 }, { 10 }, { { 76, 250 } }, { "AH", "A" }, -133, 11, 12 })
  end)

  it("gives a quest's base experience, an NPC's quests and an item's drop rate, Wowhead's before cmangos'", function()
    expect(source:Xp(5)).to_equal({ level = 12, xp = 875 })
    expect(source:Xp(2)).to_be_nil()
    expect(source:NpcQuests(303)).to_equal({ starts = { 5 }, ends = { 2, 5 } })
    expect(source:NpcQuests(9999)).to_be_nil()
    expect({ source:DropRate(400, 300), source:DropRate(400, 301), source:DropRate(400, 302) }).to_equal({ 35.5, 4 })
  end)

  it("gives the quests that come before a quest, with its name, and nil for a quest it does not know", function()
    expect(source:Prerequisites(6)).to_equal({
      name = "Betrayal from Within",
      single = { 4, 5 },
      group = { 3 },
      exclusive = { 7 },
    })
    expect(source:Prerequisites(4)).to_equal({ name = "Elsewhere", single = {}, group = {}, exclusive = {} })
    expect(source:Prerequisites(9999)).to_be_nil()
  end)

  it(
    "names the quest that must be in the log, and none where the data says 0",
    function()
      expect({ source:Prerequisites(5).parent, source:Prerequisites(8).parent or "none" }).to_equal({ 7, "none" })
    end
  )

  it("lists the quests a quest opens: its next in chain and every quest that names it as a prerequisite", function()
    expect(source:Followers(5)).to_equal({ 6 })
    expect(source:Followers(3)).to_equal({ 6 })
    expect(source:Followers(4)).to_equal({ 6 })
    expect(source:Followers(6)).to_equal({})
  end)

  it("names the items that start a quest", function()
    expect(source:Quest(7).startItems).to_equal({ 401 })
    expect(source:Quest(4).startItems).to_equal({})
  end)

  it("places a quest an item starts where the item comes from, naming the item and its source", function()
    local q = source:Quest(7)
    expect(q.starts).to_equal({ { uiMapId = 1438, x = 0.2, y = 0.8 }, { uiMapId = 1438, x = 0.21, y = 0.81 } })
    expect(q.startItem).to_equal({
      id = 401,
      name = "Journal",
      from = { { kind = "object", id = 200, name = "Chest" } },
    })
    expect(source:Quest(2).startItem).to_be_nil()
  end)

  it("fails the probe when the copy is missing", function()
    local saved = TauracleQuestieDB
    TauracleQuestieDB = nil
    expect(adapter.probe()).to_equal(false)
    TauracleQuestieDB = saved
  end)
end)
