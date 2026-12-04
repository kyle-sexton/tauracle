-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Observed.lua

-- D44: each turn-in journals what the quest paid beside what Tauracle predicted, so the dungeon multiplier and any
-- other gap can be confirmed from the Journal (node tools/journal.mjs --kind quest-xp).
local ns = __addon_ns
local api = ns.ClientApi
local account = {}
ns.Settings:Use(ns.SettingsAdapters.Memory.New(account), ns.Settings.CombatDeferred, ns.Settings.Journaled)
api.Now = function() return 1000 end
api.InCombat = function() return false end
api.MaxLevel = function() return 60 end
local level = 27
api.PlayerLevel = function() return level end
api.QuestLogEntries = function() return {} end
TauracleJournal = nil
ns.Journal:Init()

-- QuestieDB's Forever QuestXP rows: { quest level, base XP }.
local rows = { [6921] = { level = 27, xp = 2750 }, [30] = { level = 16, xp = 880 } }
ns.Sources = { Ask = function(_, port, method, id)
  if port == "QuestSource" and method == "Xp" and rows[id] then return { value = rows[id] } end
end }

local function entries(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = { subject = e.subject, data = e.data } end
  end
  return out
end

describe("quest-xp: what a turn-in paid", function()
  it("journals the quest, its level, the player's level, Tauracle's figure and the reward the game reports", function()
    -- Amongst the Ruins, 12/4 01:03:23: "Experience gained: 6550" at level 27.
    ns.Events:Dispatch("QUEST_TURNED_IN", 6921, 6550, 0)
    level = 26
    -- Trial of the Sea Lion, 12/3 21:08:13: 440 at level 26.
    ns.Events:Dispatch("QUEST_TURNED_IN", 30, 440, 0)
    expect(entries("quest-xp")).to_equal({
      { subject = "6921", data = { id = 6921, level = 27, playerLevel = 27, predicted = 2750, actual = 6550 } },
      { subject = "30", data = { id = 30, level = 16, playerLevel = 26, predicted = 440, actual = 440 } },
    })
  end)

  it("still journals a quest no source has a row for, without a level or a prediction", function()
    -- The Befouled Element 1918 paid 550 and has no QuestXP row.
    ns.Events:Dispatch("QUEST_TURNED_IN", 1918, 550, 0)
    local list = entries("quest-xp")
    expect(list[#list]).to_equal({ subject = "1918", data = { id = 1918, playerLevel = 26, actual = 550 } })
  end)

  it("skips a turn-in that paid nothing", function()
    local before = #entries("quest-xp")
    ns.Events:Dispatch("QUEST_TURNED_IN", 6921, 0, 0)
    expect(#entries("quest-xp")).to_equal(before)
  end)
end)

describe("quest-observed after login", function()
  local log, objectives, loaded = { 6442 }, {}, {}
  C_QuestLog = { GetQuestObjectives = function(id) return objectives[id] end }
  api.QuestLogIds = function() return log end
  api.PlayerMapId = function() return 1440 end
  local function store() return account._observedQuests end
  local function row(text, kind) return { text = text, type = kind, finished = false, numFulfilled = 9, numRequired = 20 } end

  it("records a quest once, and not again for the half-loaded objectives the game gives at login", function()
    HaveQuestData = function(id) return loaded[id] == true end
    loaded[6442] = true
    objectives[6442] = { row("Wrathtail Head: 9/20", "item") }
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(#entries("quest-observed")).to_equal(1)
    -- Login: the quest's data is not cached yet, then the item's name is missing, then its type.
    loaded[6442] = false
    objectives[6442] = { row(": 9/20", "item") }
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    loaded[6442] = true
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    objectives[6442] = { row("Wrathtail Head: 9/20", nil) }
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    objectives[6442] = { row("Wrathtail Head: 9/20", "item") }
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(#entries("quest-observed")).to_equal(1)
    expect(store()[6442].objectives).to_equal({ { type = "item", text = "Wrathtail Head", numRequired = 20 } })
    HaveQuestData = nil
  end)
end)
