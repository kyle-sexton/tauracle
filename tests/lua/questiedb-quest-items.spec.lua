-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Sources/Quests/Port.lua
-- loads: addon/Tauracle/Sources/QuestieDB/Adapter.lua

local ns = __addon_ns

-- QuestieDB's field shapes (src/meta/questMeta.lua, src/meta/normalize.lua): sourceItemId a number,
-- requiredSourceItems a list, objectives[3] item objectives { itemId, text }, objectives[6] spell objectives
-- { spellId, text, itemId }; item startQuest a quest id.
local quests = {
  [4763] = { name = "The Blackwood Corrupted", sourceItemId = 12346, requiredSourceItems = { 12346, 12347 },
    objectives = { nil, nil, { { 12347, "Filled Cleansing Bowl" } }, nil, nil, { { 16378, "Cleanse", 12348 } } } },
  [6981] = { name = "The Glowing Shard" },
  [881] = { name = "Echeyakee" },
}
local items = { [10441] = { startQuest = 6981 }, [10327] = {} }
local function entity(rows) return { Get = function(id, key) return rows[id] and rows[id][key] end } end
TauracleQuestieDB = { Quest = entity(quests), Item = entity(items) }
ns.ClientApi.Global = function(name) return _G[name] end
local source = ns.SourceAdapters.QuestieDB.provides.QuestSource

describe("QuestieDB quest items", function()
  it("lists the quest's given items, then its item objectives, then the item a spell objective casts with, each once", function()
    expect(source:QuestItems(4763)).to_equal({ { itemId = 12346, role = "source" }, { itemId = 12347, role = "source" },
      { itemId = 12348, role = "spell" } })
    expect(source:QuestItems(881)).to_equal({})
  end)

  it("names the quest an item starts, and none for an item that starts nothing", function()
    expect({ source:ItemStartsQuest(10441), source:ItemStartsQuest(10327), source:QuestName(6981) })
      .to_equal({ 6981, nil, "The Glowing Shard" })
  end)
end)
