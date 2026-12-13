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
ns.Settings:Use(ns.SettingsAdapters.Memory.New({}), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local clock = 1000
api.Now = function() return clock end
api.InCombat = function() return false end
api.PlayerLevel = function() return 5 end
api.PlayerMapId = function() return 1429 end
api.QuestPoi = function() return nil end
local errors = {}
api.OnError = function(where, message) errors[#errors + 1] = where .. ": " .. message end
local timers = {}
api.After = function(seconds, fn) timers[#timers + 1] = { seconds = seconds, fn = fn } end
TauracleJournal = nil
TauracleCharacter = nil
ns.Journal:Init()

-- The game's quest log as C_QuestLog.GetInfo and GetQuestObjectives return it on a client that has them.
local rows, objectives, complete, failed = {}, {}, {}, {}
C_QuestLog = {
  GetNumQuestLogEntries = function() return #rows end,
  GetInfo = function(i) return rows[i] end,
  GetQuestObjectives = function(questId) return objectives[questId] end,
  IsComplete = function(questId) return complete[questId] == true end,
  IsFailed = function(questId) return failed[questId] == true end,
}

local function header(title) return { title = title, isHeader = true, questID = 0 } end
local function quest(id, title, level) return { title = title, level = level, questID = id, isHeader = false } end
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

local function runTimers()
  local due = timers
  timers = {}
  for _, t in ipairs(due) do t.fn() end
end

describe("ClientApi.QuestLogEntries", function()
  it("lists each quest in the log with its title, level and state, headers left out", function()
    rows = { header("Mulgore"), quest(747, "The Hunt Begins", 2), quest(750, "The Hunt Continues", 3), quest(752, "A Humble Task", 2) }
    complete, failed = { [747] = true }, { [752] = true }
    expect(api.QuestLogEntries()).to_equal({
      { id = 747, title = "The Hunt Begins", level = 2, complete = true, failed = false },
      { id = 750, title = "The Hunt Continues", level = 3, complete = false, failed = false },
      { id = 752, title = "A Humble Task", level = 2, complete = false, failed = true },
    })
  end)

  it("reads GetQuestLogTitle where C_QuestLog.GetInfo is missing: 1 is complete, -1 failed", function()
    local saved = C_QuestLog.GetInfo
    C_QuestLog.GetInfo = nil
    local titles = {
      { "Mulgore", 0, nil, true, false, nil, 0, 0 },
      { "The Hunt Begins", 2, nil, false, false, 1, 0, 747 },
      { "The Hunt Continues", 3, nil, false, false, nil, 0, 750 },
      { "A Humble Task", 2, nil, false, false, -1, 0, 752 },
    }
    C_QuestLog.GetNumQuestLogEntries = function() return #titles end
    GetQuestLogTitle = function(i)
      local t = titles[i]
      return t[1], t[2], t[3], t[4], t[5], t[6], t[7], t[8]
    end
    expect(api.QuestLogEntries()).to_equal({
      { id = 747, title = "The Hunt Begins", level = 2, complete = true, failed = false },
      { id = 750, title = "The Hunt Continues", level = 3, complete = false, failed = false },
      { id = 752, title = "A Humble Task", level = 2, complete = false, failed = true },
    })
    C_QuestLog.GetInfo = saved
    C_QuestLog.GetNumQuestLogEntries = function() return #rows end
    GetQuestLogTitle = nil
  end)
end)

describe("The live quest log saved for the character", function()
  it("saves every quest in the log with its objectives on login", function()
    rows = { header("Mulgore"), quest(747, "The Hunt Begins", 2), quest(752, "A Humble Task", 2) }
    complete, failed = { [752] = true }, {}
    objectives[747] = { row("Plainstrider Meat: 3/7", "item", 3, 7), row("Plainstrider Feather: 7/7", "item", 7, 7) }
    objectives[752] = {}
    ns.Events:Dispatch("PLAYER_LOGIN")
    expect(table.concat(errors, "; ")).to_equal("")
    expect(TauracleCharacter.questLog).to_equal({ at = 1000, quests = {
      { id = 747, title = "The Hunt Begins", level = 2, complete = false, failed = false, objectives = {
        { text = "Plainstrider Meat", done = false, have = 3, need = 7 },
        { text = "Plainstrider Feather", done = true, have = 7, need = 7 } } },
      { id = 752, title = "A Humble Task", level = 2, complete = true, failed = false, objectives = {} },
    } })
  end)

  it("journals the first log as every quest added", function()
    expect(#entries("quest-log")).to_equal(1)
    expect(entries("quest-log")[1].data).to_equal({ count = 2, added = "747,752", removed = "" })
  end)

  it("writes at most once a second, then once more when the second is up", function()
    rows = { header("Mulgore"), quest(747, "The Hunt Begins", 2), quest(752, "A Humble Task", 2), quest(750, "The Hunt Continues", 3) }
    objectives[750] = { row("Prairie Wolf Paw: 0/6", "item", 0, 6) }
    ns.Events:Dispatch("QUEST_ACCEPTED", 3, 750)
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(#TauracleCharacter.questLog.quests).to_equal(2)
    expect(#timers).to_equal(1)
    expect(timers[1].seconds).to_equal(1)
    clock = 1001
    runTimers()
    expect(TauracleCharacter.questLog.at).to_equal(1001)
    expect(#TauracleCharacter.questLog.quests).to_equal(3)
    expect(TauracleCharacter.questLog.quests[3].id).to_equal(750)
    expect(entries("quest-log")[2].data).to_equal({ count = 3, added = "750", removed = "" })
  end)

  it("replaces the saved log, so a turned-in quest is gone, and journals its removal", function()
    clock = 1005
    rows = { header("Mulgore"), quest(747, "The Hunt Begins", 2), quest(750, "The Hunt Continues", 3) }
    ns.Events:Dispatch("QUEST_TURNED_IN", 752, 0, 0)
    local ids = {}
    for i, q in ipairs(TauracleCharacter.questLog.quests) do ids[i] = q.id end
    expect(ids).to_equal({ 747, 750 })
    expect(TauracleCharacter.questLog.at).to_equal(1005)
    expect(#entries("quest-log")).to_equal(3)
    expect(entries("quest-log")[3].data).to_equal({ count = 2, added = "", removed = "752" })
  end)

  it("journals nothing when only progress changed", function()
    clock = 1010
    objectives[747] = { row("Plainstrider Meat: 7/7", "item", 7, 7), row("Plainstrider Feather: 7/7", "item", 7, 7) }
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(TauracleCharacter.questLog.quests[1].objectives[1]).to_equal({ text = "Plainstrider Meat", done = true, have = 7, need = 7 })
    expect(#entries("quest-log")).to_equal(3)
    expect(table.concat(errors, "; ")).to_equal("")
  end)
end)

describe("the finished quests", function()
  local finished
  local function login()
    runTimers()
    TauracleCharacter = nil
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD")
    runTimers()
  end

  it("are saved in order a few seconds after login", function()
    finished = { 5151, 747, 750 }
    C_QuestLog.GetAllCompletedQuestIDs = function() return finished end
    clock = 5000
    login()
    expect(TauracleCharacter.questsDone).to_equal({ at = 5000, ids = { 747, 750, 5151 } })
  end)

  it("are saved again after a turn-in", function()
    login()
    finished = { 5151, 747, 750, 861 }
    ns.Events:Dispatch("QUEST_TURNED_IN", 861, 100, 0)
    runTimers()
    expect(TauracleCharacter.questsDone.ids).to_equal({ 747, 750, 861, 5151 })
  end)

  it("keep the saved list when the game answers with none", function()
    login()
    finished = {}
    ns.Events:Dispatch("QUEST_TURNED_IN", 861, 100, 0)
    runTimers()
    expect(#TauracleCharacter.questsDone.ids).to_equal(4)
  end)

  it("are left unsaved on a client without the call", function()
    C_QuestLog.GetAllCompletedQuestIDs = nil
    login()
    expect(TauracleCharacter.questsDone).to_equal(nil)
    expect(table.concat(errors, "; ")).to_equal("")
  end)
end)
