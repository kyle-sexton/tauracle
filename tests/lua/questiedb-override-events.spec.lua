-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Sources/Quests/Port.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua
-- loads: addon/Tauracle/Sources/TauracleData/Adapter.lua

local ns = __addon_ns

-- A stand-in for LibQuestieDB (Questie's conventions: objectives = { creatures, objects, items, reputation,
-- killCredits, spells }, triggerEnd = { text, spawns }, spawns in 0-100 per area). Quest 9 has one objective of every
-- kind QuestieDB stores by id, then its event (go to the camp at 70, 70).
local quests = {
  [9] = { name = "Old Claws", questLevel = 10, startedBy = { { 100 } }, finishedBy = { { 101 } },
    objectives = { { { 301 } }, { { 200 } }, { { 400 } }, { 69, 3000 }, { { { 301 }, 302 } }, { { 8000, "Cast it" } } },
    triggerEnd = { "Find the camp", { [141] = { { 70, 70 } } } } },
}
local npcs = {
  [100] = { name = "Giver", spawns = { [141] = { { 50, 50 } } } },
  [101] = { name = "Taker", spawns = { [141] = { { 60, 60 } } } },
  [300] = { name = "Clawed Beast", rank = 0, spawns = { [141] = { { 40, 40 } } } },
  [301] = { name = "Wisp", rank = 0, spawns = { [141] = { { 10, 10 } } } },
  [302] = { name = "Wisp Credit", rank = 0 },
  [310] = { name = "New Giver", rank = 0, spawns = { [130] = { { 20, 30 } } } },
}
local objects = { [200] = { name = "Chest", spawns = { [130] = { { 29, 29 } } } } }
local items = { [400] = { name = "Claw", npcDrops = { 300 }, objectDrops = {} } }
local function entity(rows)
  return {
    Get = function(id, key) return rows[id] and rows[id][key] end,
    GetAllIds = function() local ids = {} for id in pairs(rows) do ids[#ids + 1] = id end table.sort(ids) return ids end,
  }
end
TauracleQuestieDB = { Quest = entity(quests), Npc = entity(npcs), Object = entity(objects), Item = entity(items) }
ns.ClientApi.Global = function(name) return _G[name] end
TauracleData = { zones = { [141] = { 1438 }, [130] = { 1421 } } }

local source = ns.SourceAdapters.QuestieDB.provides.QuestSource
local CAMP = { { uiMapId = 1438, x = 0.7, y = 0.7 } }
local SILVERPINE = { uiMapId = 1421, x = 0.296, y = 0.294 }

local function quest(id, overrides)
  ns.GeneratedQuests = overrides
  return source:Quest(id)
end

local function kinds(q)
  local out = {}
  for i, o in ipairs(q.objectives) do out[i] = o.kind .. ":" .. tostring(o.id) end
  return out
end

-- The consensus kind of each objective an override names by id, the id QuestieDB knows it by, and the kind the port
-- gives it.
local WINNERS = {
  { kind = "npc", id = 301, port = "creature" },
  { kind = "object", id = 200, port = "object" },
  { kind = "item", id = 400, port = "item" },
  { kind = "reputation", id = 69, port = "reputation" },
  { kind = "npc", id = 302, port = "killcredit" },
  { kind = "spell", id = 8000, port = "spell" },
}

describe("QuestieDB port: an objectives override keeps QuestieDB's event objective it lists by text", function()
  for _, w in ipairs(WINNERS) do
    it(w.kind .. ":" .. w.id .. " then the event: the event keeps QuestieDB's text and spawns, in the override's place", function()
      local q = quest(9, { [9] = { objectives = { { kind = "event", name = "Find the camp" }, { kind = w.kind, id = w.id, name = "X", count = 2 } } } })
      expect(kinds(q)).to_equal({ "event:nil", w.port .. ":" .. w.id })
      expect({ q.objectives[1].text, q.objectives[1].points }).to_equal({ "Find the camp", CAMP })
    end)
  end

  it("an event the override names that QuestieDB lacks is new, with no spawns", function()
    local q = quest(9, { [9] = { objectives = { { kind = "item", id = 400 }, { kind = "event", name = "Escort the scout" } } } })
    expect(kinds(q)).to_equal({ "item:400", "event:nil" })
    expect({ q.objectives[2].text, q.objectives[2].points }).to_equal({ "Escort the scout", {} })
  end)

  it("an override without the event drops it (the game listed the whole quest)", function()
    expect(kinds(quest(9, { [9] = { objectives = { { kind = "item", id = 400 } } } }))).to_equal({ "item:400" })
  end)
end)

-- Quests 77-79 exist only in the aggregated quest data; built into the index once, with quest 9 from QuestieDB.
local ONLY = {
  [77] = { start = { kind = "npc", id = 310, name = "New Giver", points = { SILVERPINE } } },
  [78] = { start = { kind = "npc", id = 310, name = "New Giver", points = {} },
    objectives = { { kind = "item", id = 400, name = "Claw" } } },
  [79] = { objectives = { { kind = "item", id = 400, name = "Claw" } } },
}

local function on(uiMapId)
  ns.GeneratedQuests = ONLY
  local ids, byId = {}, {}
  for _, q in ipairs(source:QuestsOn(uiMapId) or {}) do ids[#ids + 1], byId[q.id] = q.id, q end
  table.sort(ids)
  return ids, byId
end

describe("QuestieDB port: the quest index holds quests only the aggregated quest data has", function()
  for _, c in ipairs({
    { "a start with its own spot, and one placed where its NPC spawns, list on that map", 1421, { 77, 78 } },
    { "QuestieDB's quest still lists where its starter spawns; a quest with no start lists nowhere", 1438, { 9 } },
  }) do
    it(c[1], function() expect((on(c[2]))).to_equal(c[3]) end)
  end

  it("an index entry carries the override's start spots and starter", function()
    local _, byId = on(1421)
    expect({ byId[77].starts, byId[78].starts, byId[78].starters }).to_equal({ { SILVERPINE }, { { uiMapId = 1421, x = 0.2, y = 0.3 } }, { 310 } })
  end)
end)
