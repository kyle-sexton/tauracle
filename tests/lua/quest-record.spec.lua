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
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Observed.lua

local ns = __addon_ns
local api = ns.ClientApi
local account = {}
ns.Settings:Use(ns.SettingsAdapters.Memory.New(account), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local clock = 1000
api.Now = function() return clock end
api.InCombat = function() return false end
TauracleJournal = nil
ns.Journal:Init()

-- The game's quest log as C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestsOnMap return it: objective rows
-- { text, type, finished, numFulfilled, numRequired } with the progress written into the text ("Name: 3/8"), and
-- map rows { questID, x, y }. Quests from both factions and several classes.
local log, objectives, onMap, mapId = {}, {}, {}, 1429
C_QuestLog = {
  GetQuestObjectives = function(questId) return objectives[questId] end,
  GetQuestsOnMap = function(uiMapId) return onMap[uiMapId] end,
}
api.QuestLogIds = function() return log end
api.PlayerMapId = function() return mapId end

local function row(text, kind, done, required)
  return { text = text, type = kind, finished = done >= required, numFulfilled = done, numRequired = required }
end

local function entries(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = e end
  end
  return out
end

local function stored() return account._observedQuests end

describe("ClientApi.QuestObjectives", function()
  it("gives each objective's type and text beside the counts it already gave", function()
    objectives[33] = { row("Tough Wolf Meat: 3/8", "item", 3, 8), row("Talk to Guard Thomas", "event", 0, 1) }
    expect(api.QuestObjectives(33)).to_equal({
      { fulfilled = 3, required = 8, finished = false, type = "item", text = "Tough Wolf Meat: 3/8" },
      { fulfilled = 0, required = 1, finished = false, type = "event", text = "Talk to Guard Thomas" },
    })
  end)
end)

describe("ClientApi.QuestPoi", function()
  local cases = {
    { name = "the quest's row on the map", rows = { { questID = 7, x = 0.1, y = 0.2 }, { questID = 33, x = 0.42, y = 0.66 } },
      want = { uiMapId = 1429, x = 0.42, y = 0.66 } },
    { name = "nil when the quest has no row on the map", rows = { { questID = 7, x = 0.1, y = 0.2 } }, want = nil },
    { name = "nil when the map has no rows", rows = nil, want = nil },
  }
  for _, case in ipairs(cases) do
    it(case.name, function()
      onMap[1429] = case.rows
      expect(api.QuestPoi(33, 1429)).to_equal(case.want)
    end)
  end

  it("nil when this client lacks C_QuestLog.GetQuestsOnMap, or no map is known", function()
    onMap[1429] = { { questID = 33, x = 0.42, y = 0.66 } }
    expect(api.QuestPoi(33, nil)).to_be_nil()
    local getter = C_QuestLog.GetQuestsOnMap
    C_QuestLog.GetQuestsOnMap = nil
    expect(api.QuestPoi(33, 1429)).to_be_nil()
    C_QuestLog.GetQuestsOnMap = getter
  end)
end)

describe("The game's record of each quest in the log", function()
  -- Each step changes the log, then scans; `want` is the stored record for `quest`, `journal` the quest-observed
  -- entries the scan added.
  local steps = {
    { name = "stores a quest the first time it is in the log, progress cut from the text, with its map point",
      run = function()
        log, mapId = { 33 }, 1429
        objectives[33] = { row("Tough Wolf Meat: 0/8", "item", 0, 8) }
        onMap[1429] = { { questID = 33, x = 0.42, y = 0.66 } }
      end,
      quest = 33,
      want = { questId = 33, objectives = { { type = "item", text = "Tough Wolf Meat", numRequired = 8 } },
        poi = { uiMapId = 1429, x = 0.42, y = 0.66 }, seenAt = 1000 },
      journal = { { subject = "33", data = { objectives = 1, poi = true, changed = false } } } },
    { name = "leaves the record alone when only progress changed",
      run = function()
        clock = 1100
        objectives[33] = { row("Tough Wolf Meat: 5/8", "item", 5, 8) }
      end,
      quest = 33,
      want = { questId = 33, objectives = { { type = "item", text = "Tough Wolf Meat", numRequired = 8 } },
        poi = { uiMapId = 1429, x = 0.42, y = 0.66 }, seenAt = 1000 },
      journal = {} },
    { name = "records again when the objective list differs from the stored one",
      run = function()
        clock = 1200
        mapId = 1411
        onMap[1411] = { { questID = 33, x = 0.5, y = 0.25 } }
        objectives[33] = { row("Tough Wolf Meat: 5/10", "item", 5, 10), row("Gnoll Paw: 0/4", "item", 0, 4) }
      end,
      quest = 33,
      want = { questId = 33, objectives = { { type = "item", text = "Tough Wolf Meat", numRequired = 10 },
        { type = "item", text = "Gnoll Paw", numRequired = 4 } }, poi = { uiMapId = 1411, x = 0.5, y = 0.25 }, seenAt = 1200 },
      journal = { { subject = "33", data = { objectives = 2, poi = true, changed = true } } } },
    { name = "stores no map point on a client without C_QuestLog.GetQuestsOnMap",
      run = function()
        clock = 1300
        log = { 33, 30 }
        objectives[30] = { row("Pendant of the Sea Lion: 0/1", "item", 0, 1) }
        C_QuestLog.GetQuestsOnMap = nil
      end,
      quest = 30,
      want = { questId = 30, objectives = { { type = "item", text = "Pendant of the Sea Lion", numRequired = 1 } }, seenAt = 1300 },
      journal = { { subject = "30", data = { objectives = 1, poi = false, changed = false } } } },
    { name = "stores a quest with no objectives (talk to someone) as an empty list",
      run = function()
        clock = 1400
        log = { 33, 30, 4641 }
        objectives[4641] = {}
      end,
      quest = 4641,
      want = { questId = 4641, objectives = {}, seenAt = 1400 },
      journal = { { subject = "4641", data = { objectives = 0, poi = false, changed = false } } } },
  }
  for _, step in ipairs(steps) do
    it(step.name, function()
      step.run()
      local before = #entries("quest-observed")
      ns.Events:Dispatch("QUEST_LOG_UPDATE")
      expect(stored()[step.quest]).to_equal(step.want)
      local added = {}
      for i = before + 1, #entries("quest-observed") do
        local e = entries("quest-observed")[i]
        added[#added + 1] = { subject = e.subject, data = e.data }
      end
      expect(added).to_equal(step.journal)
    end)
  end

  it("keeps at most CAP quests, dropping the one seen longest ago", function()
    local cap = ns.QuestObserved.CAP
    ns.QuestObserved.CAP = 3
    for id in pairs(stored()) do stored()[id] = nil end
    for q = 1, 4 do
      clock = 2000 + q
      log = { 100 + q }
      objectives[100 + q] = { row("Thing: 0/1", "item", 0, 1) }
      ns.QuestObserved:Scan()
    end
    local ids = {}
    for id in pairs(stored()) do ids[#ids + 1] = id end
    table.sort(ids)
    expect(ids).to_equal({ 102, 103, 104 })
    ns.QuestObserved.CAP = cap
  end)
end)
