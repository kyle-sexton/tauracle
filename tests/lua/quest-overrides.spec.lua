-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Sources/Quests/Port.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua
-- loads: tests/lua/support/QuestieDb.lua

local ns = __addon_ns

local quests = {
  [9] = {
    name = "Old Claws",
    questLevel = 10,
    startedBy = { { 100 } },
    finishedBy = { { 101 } },
    objectives = { { { 301 } }, nil, { { 400 } } },
  },
  [10] = { name = "Lost Thing", questLevel = 10, objectives = { nil, nil, { { 401 } } } },
}
local npcs = {
  [100] = { name = "Giver", spawns = { [141] = { { 50, 50 } } } },
  [101] = { name = "Taker", spawns = { [141] = { { 60, 60 } } } },
  [300] = { name = "Clawed Beast", rank = 0, spawns = { [141] = { { 40, 40 } } } },
  [301] = { name = "Wisp", rank = 0, spawns = { [141] = { { 10, 10 } } } },
  [310] = { name = "New Giver", rank = 0, spawns = { [130] = { { 20, 30 } } } },
}
local objects = { [200] = { name = "Chest", spawns = { [130] = { { 29, 29 } } } } }
local items = {
  [400] = { name = "Claw", npcDrops = { 300 }, objectDrops = {} },
  [401] = { name = "Trinket", npcDrops = {}, objectDrops = {} },
}
TauracleQuestieDB = ns.TestQuestieDb(quests, npcs, objects, items)
ns.ClientApi.Global = function(name) return _G[name] end
TauracleData = { zones = { [141] = { 1438 }, [130] = { 1421 } } }

local source = ns.SourceAdapters.QuestieDB.provides.QuestSource

local function quest(id, overrides)
  ns.GeneratedQuests = overrides
  return source:Quest(id)
end

local function objectiveIds(q)
  local out = {}
  for i, o in ipairs(q.objectives) do
    out[i] = o.kind .. ":" .. tostring(o.id)
  end
  return out
end

local function find(q, id)
  for _, o in ipairs(q.objectives) do
    if o.id == id then return o end
  end
end

local SILVERPINE = { uiMapId = 1421, x = 0.296, y = 0.294 }
local NEW_ITEM = { kind = "item", id = 500, name = "Shiny Thing", count = 1 }

local CASES = {
  {
    kind = "objectives",
    case = "present: the list is the override's, in its order, a known objective keeping QuestieDB's spawns",
    quest = 9,
    overrides = {
      [9] = {
        objectives = { { kind = "item", id = 400, name = "Sharp Claw", count = 3 }, NEW_ITEM },
        location = { ["item:500"] = { SILVERPINE } },
      },
    },
    check = function(q)
      expect(objectiveIds(q)).to_equal({ "item:400", "item:500" })
      expect({ find(q, 400).name, find(q, 400).count, #find(q, 400).points }).to_equal({ "Sharp Claw", 3, 1 })
    end,
  },
  {
    kind = "objectives",
    case = "absent: QuestieDB's list as it is",
    quest = 9,
    overrides = nil,
    check = function(q) expect(objectiveIds(q)).to_equal({ "creature:301", "item:400" }) end,
  },
  {
    kind = "objectives",
    case = "QuestieDB-missing: a new objective has no spawns, so no pin",
    quest = 10,
    overrides = { [10] = { objectives = { NEW_ITEM } } },
    check = function(q)
      expect(objectiveIds(q)).to_equal({ "item:500" })
      expect({ find(q, 500).name, find(q, 500).kind, #find(q, 500).points }).to_equal({ "Shiny Thing", "item", 0 })
    end,
  },
  {
    kind = "objectives",
    case = "a list that leaves an objective with no spawns, where QuestieDB places every one of its own: QuestieDB's list, with the override's spots",
    quest = 9,
    overrides = {
      [9] = {
        objectives = { { kind = "npc", id = 301, name = "Wisp", count = 6 }, NEW_ITEM },
        location = { ["npc:301"] = { SILVERPINE } },
      },
    },
    check = function(q)
      expect(objectiveIds(q)).to_equal({ "creature:301", "item:400" })
      expect({ find(q, 301).points, find(q, 400).points }).to_equal({
        { SILVERPINE },
        { { uiMapId = 1438, x = 0.4, y = 0.4 } },
      })
    end,
  },
  {
    kind = "objectives",
    case = "an npc objective is a kill (creature), matched to QuestieDB's by id",
    quest = 9,
    overrides = { [9] = { objectives = { { kind = "npc", id = 301, name = "Wisp", count = 6 } } } },
    check = function(q)
      expect(objectiveIds(q)).to_equal({ "creature:301" })
      expect({ find(q, 301).count, #find(q, 301).points, find(q, 301).npcs }).to_equal({ 6, 1, { 301 } })
    end,
  },
  {
    kind = "location",
    case = "present: the objective's spots are the override's alone",
    quest = 9,
    overrides = { [9] = { location = { ["item:400"] = { SILVERPINE } } } },
    check = function(q) expect(find(q, 400).points).to_equal({ SILVERPINE }) end,
  },
  {
    kind = "location",
    case = "absent: QuestieDB's spawns of the item's droppers",
    quest = 9,
    overrides = { [9] = { location = { ["npc:301"] = { SILVERPINE } } } },
    check = function(q)
      expect(find(q, 400).points).to_equal({ { uiMapId = 1438, x = 0.4, y = 0.4 } })
      expect(find(q, 301).points).to_equal({ SILVERPINE })
    end,
  },
  {
    kind = "location",
    case = "QuestieDB-missing: a new objective takes the override's spot",
    quest = 9,
    overrides = { [9] = { objectives = { NEW_ITEM }, location = { ["item:500"] = { SILVERPINE } } } },
    check = function(q) expect(find(q, 500).points).to_equal({ SILVERPINE }) end,
  },
  {
    kind = "location",
    case = "an empty spot list leaves no pin, not QuestieDB's spawns",
    quest = 9,
    overrides = { [9] = { location = { ["item:400"] = {} } } },
    check = function(q) expect(find(q, 400).points).to_equal({}) end,
  },
  {
    kind = "itemSource",
    case = "present: the item comes from the override's objects and NPCs",
    quest = 9,
    overrides = { [9] = { itemSource = { [400] = { { kind = "object", id = 200, name = "Chest" } } } } },
    check = function(q)
      local o = find(q, 400)
      expect({ o.npcs, o.objects, o.mobs }).to_equal({
        {},
        { { id = 200, name = "Chest", points = { { uiMapId = 1421, x = 0.29, y = 0.29 } } } },
        nil,
      })
    end,
  },
  {
    kind = "itemSource",
    case = "absent: QuestieDB's droppers",
    quest = 9,
    overrides = nil,
    check = function(q) expect({ find(q, 400).npcs, find(q, 400).objects }).to_equal({ { 300 }, nil }) end,
  },
  {
    kind = "itemSource",
    case = "QuestieDB-missing: a new item's dropper, with its spawns as the mob to kill",
    quest = 10,
    overrides = {
      [10] = {
        objectives = { NEW_ITEM },
        itemSource = { [500] = { { kind = "npc", id = 300, name = "Clawed Beast" } } },
      },
    },
    check = function(q)
      local o = find(q, 500)
      expect({ o.npcs, o.objects, o.mobs }).to_equal({
        { 300 },
        nil,
        { { name = "Clawed Beast", points = { { uiMapId = 1438, x = 0.4, y = 0.4 } } } },
      })
    end,
  },
  {
    kind = "start",
    case = "present: starts and starter are the override's",
    quest = 9,
    overrides = { [9] = { start = { kind = "npc", id = 310, name = "New Giver", points = { SILVERPINE } } } },
    check = function(q) expect({ q.starts, q.starters }).to_equal({ { SILVERPINE }, { 310 } }) end,
  },
  {
    kind = "start",
    case = "absent: QuestieDB's starter and its spawn",
    quest = 9,
    overrides = nil,
    check = function(q)
      expect({ q.starts, q.starters }).to_equal({ { { uiMapId = 1438, x = 0.5, y = 0.5 } }, { 100 } })
    end,
  },
  {
    kind = "start",
    case = "QuestieDB-missing: an override with no spot takes its NPC's spawns; an NPC nobody places, none",
    quest = 9,
    overrides = { [9] = { start = { kind = "npc", id = 310, name = "New Giver", points = {} } } },
    check = function(q)
      expect({ q.starts, q.starters }).to_equal({ { { uiMapId = 1421, x = 0.2, y = 0.3 } }, { 310 } })
      ns.GeneratedQuests = { [9] = { start = { kind = "npc", id = 999, name = "Nobody", points = {} } } }
      expect(source:Quest(9).starts).to_equal({})
    end,
  },
  {
    kind = "start",
    case = "an item: its spots, no starter, and the item named as what starts it",
    quest = 9,
    overrides = {
      [9] = {
        start = {
          kind = "item",
          id = 1307,
          name = "Gold Pickup Schedule",
          from = { { kind = "npc", id = 97, name = "Riverpaw Runt" } },
          points = { SILVERPINE },
        },
      },
    },
    check = function(q)
      expect({ q.starts, q.starters, q.startItems }).to_equal({ { SILVERPINE }, {}, { 1307 } })
      expect(q.startItem).to_equal({
        id = 1307,
        name = "Gold Pickup Schedule",
        from = { { kind = "npc", id = 97, name = "Riverpaw Runt" } },
      })
    end,
  },
  {
    kind = "start",
    case = "an item no source places: where QuestieDB has it drop, never an NPC of the item's id",
    quest = 9,
    overrides = { [9] = { start = { kind = "item", id = 400, name = "Claw", points = {} } } },
    check = function(q)
      expect({ q.starts, q.starters }).to_equal({ { { uiMapId = 1438, x = 0.4, y = 0.4 } }, {} })
      expect(q.startItem).to_equal({
        id = 400,
        name = "Claw",
        from = { { kind = "npc", id = 300, name = "Clawed Beast" } },
      })
    end,
  },
  {
    kind = "end",
    case = "present: ends and finisher are the override's",
    quest = 9,
    overrides = { [9] = { ["end"] = { kind = "object", id = 200, name = "Chest", points = { SILVERPINE } } } },
    check = function(q) expect({ q.ends, q.finishers }).to_equal({ { SILVERPINE }, {} }) end,
  },
  {
    kind = "end",
    case = "absent: QuestieDB's finisher and its spawn",
    quest = 9,
    overrides = nil,
    check = function(q) expect({ q.ends, q.finishers }).to_equal({ { { uiMapId = 1438, x = 0.6, y = 0.6 } }, { 101 } }) end,
  },
  {
    kind = "end",
    case = "QuestieDB-missing: an override with no spot takes its object's spawns",
    quest = 9,
    overrides = { [9] = { ["end"] = { kind = "object", id = 200, name = "Chest", points = {} } } },
    check = function(q) expect(q.ends).to_equal({ { uiMapId = 1421, x = 0.29, y = 0.29 } }) end,
  },
}

describe("QuestieDB port with the aggregated quest data", function()
  for _, c in ipairs(CASES) do
    it(c.kind .. ", " .. c.case, function() c.check(quest(c.quest, c.overrides)) end)
  end

  it("a quest QuestieDB lacks takes its objectives, start and end from the overrides alone", function()
    local q = quest(50, {
      [50] = {
        objectives = { NEW_ITEM },
        location = { ["item:500"] = { SILVERPINE } },
        start = { kind = "npc", id = 310, name = "New Giver", points = { SILVERPINE } },
      },
    })
    expect({ objectiveIds(q), find(q, 500).points, q.starts, q.ends }).to_equal({
      { "item:500" },
      { SILVERPINE },
      { SILVERPINE },
      {},
    })
  end)

  it("lists a quest on the map its overridden start stands on, and no longer on QuestieDB's", function()
    ns.GeneratedQuests = { [9] = { start = { kind = "npc", id = 310, name = "New Giver", points = { SILVERPINE } } } }
    local on = source:QuestsOn(1421)
    expect({ #on, on[1].id, on[1].starts }).to_equal({ 1, 9, { SILVERPINE } })
    expect(source:QuestsOn(1438)).to_equal(nil)
  end)

  it("a quest an NPC starts by the override keeps no item or object QuestieDB starts it with", function()
    local start = { [11] = { start = { kind = "npc", id = 310, name = "New Giver", points = { SILVERPINE } } } }
    for _, startedBy in ipairs({ { {}, {}, { 400 } }, { {}, { 200 } } }) do
      quests[11] = { name = "Found Thing", startedBy = startedBy }
      local q = quest(11, start)
      expect({ q.starters, q.startItems, q.startObject }).to_equal({ { 310 }, {}, nil })
    end
    quests[11] = nil
  end)

  it("a quest QuestieDB gives no start names the override's NPC with its spots, the other faction's too", function()
    local faction = ns.ClientApi.PlayerFaction
    ns.ClientApi.PlayerFaction = function() return "Horde" end
    npcs[311] = { name = "Far Giver", friendlyToFaction = "A" }
    local q = quest(10, { [10] = { start = { kind = "npc", id = 311, name = "Far Giver", points = { SILVERPINE } } } })
    ns.ClientApi.PlayerFaction, npcs[311] = faction, nil
    expect({ q.starts, q.starters }).to_equal({ { SILVERPINE }, { 311 } })
  end)
end)
