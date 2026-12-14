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
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Display/RouteLine.lua
-- loads: addon/Tauracle/Display/Arrow.lua
-- loads: tests/fixtures/route/Route.lua
-- loads: addon/Tauracle/Sources/RestedXP/Adapter.lua
-- loads: addon/Tauracle/Features/Route/Filter.lua
-- loads: addon/Tauracle/Features/Route/Port.lua
-- loads: addon/Tauracle/Features/Route/Service.lua
-- loads: addon/Tauracle/Features/Route/Choices.lua

-- The route service's speed rules on tests/fixtures/route/Route.lua's "1-6 Mulgore" guide (read by hand: #2 accepts 747,
-- #3 accepts 752, #4 and #5 are for warriors, #6 completes with the next, #7 turns in 752 and accepts 753): a quest
-- that leaves the log without a turn-in is abandoned and its accept left; a grey quest is left by the game's rule
-- (level 7, green range 5: grey below 2); each move of the mark journals the steps left and why.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game
local function reset(level)
  game = { done = {}, log = {}, level = level or 1 }
  TauracleCharacter = { mode = "fast" }
  TauracleJournal = nil
  ns.Journal:Init()
  ns.Facade.Route.lastId = false
end
api.Now = function() return 1 end
api.InCombat = function() return false end
api.After = function(_, fn) fn() end
api.PlayerClass = function() return "DRUID" end
api.PlayerRaceFile = function() return "Tauren" end
api.PlayerFaction = function() return "Horde" end
api.PlayerGender = function() return "MALE" end
api.Locale = function() return "enUS" end
api.PlayerLevel = function() return game.level end
api.PlayerXP = function() return 0, 1000 end
api.IsQuestCompleted = function(q) return game.done[q] == true end
api.IsQuestInLog = function(q) return game.log[q] == true end
api.IsQuestComplete = function() return false end
api.QuestObjectiveDone = function() return false end
api.MapPosFromWorld = function() return nil end
api.HearthReady = function() return false end
api.MapName = function() return nil end
api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
api.QuestGreenRange = function() return 5 end
ns.MapPins.renderer = { Clear = function() end, Draw = function() end, Highlight = function() end }
ns.RouteLine.Show = function() end
ns.Arrow.SetTarget = function() end
reset()

local LEVELS = { [747] = 1, [752] = 1, [753] = 3 }
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.RestedXP)
registry:Register({ id = "Levels", trust = "verified", probe = function() return true end, provides = { QuestSource = {
  Quest = function(_, id) return LEVELS[id] and { id = id, name = "Quest " .. id, level = LEVELS[id] } or nil end,
} } })
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route

local function journal(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = { subject = e.subject, data = e.data } end
  end
  return out
end

describe("Fast route service: abandoned quests", function()
  it("keeps a quest that leaves the log without a turn-in as abandoned, journals it, and leaves its accept", function()
    reset(1)
    TauracleCharacter.route = { mark = { standard = { id = "1-6 Mulgore#2" } } }
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#2")
    ns.Events:Dispatch("QUEST_REMOVED", 747)
    expect(TauracleCharacter.route.abandoned).to_equal({ [747] = 1 })
    expect(journal("route-abandon")[1].subject).to_equal("747")
    expect(Route:Current().value.id).to_equal("1-6 Mulgore#3")
  end)

  it("says a quest in the log failed, and offers it again once the player drops it", function()
    reset(1)
    local entries = api.QuestLogEntries
    local fails = true
    api.QuestLogEntries = function() return game.log[747] and { { id = 747, failed = fails } } or {} end
    api.QuestObjectives = function() return {} end
    TauracleCharacter.route = { mark = { standard = { id = "1-6 Mulgore#2" } } }
    game.log[747] = true
    Route.guideKey = "step"
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(Route.guideKey).to_be_nil()
    local escort = { id = "x", elements = { { kind = "complete", questId = 747 }, { kind = "use", text = "Use the flare" } }, guards = {}, warnings = {} }
    expect(Route:View(escort).how).to_equal("You failed Quest 747: abandon it, then take it again")
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#3")
    game.log[747] = nil
    ns.Events:Dispatch("QUEST_REMOVED", 747)
    expect(TauracleCharacter.route.abandoned or {}).to_equal({})
    expect(Route:Current().later.text).to_equal("Later: pick up Quest 747")
    game.log[747], fails = true, false
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(Route:View(escort).how).to_equal("Use the flare")
    game.log[747] = nil
    ns.Events:Dispatch("QUEST_REMOVED", 747)
    expect(TauracleCharacter.route.abandoned).to_equal({ [747] = 1 })
    api.QuestLogEntries = entries
  end)

  it("draws the same step again only when what it says changes", function()
    reset(1)
    local current, show, objectives, shown = Route.Current, ns.RouteLine.Show, api.QuestObjectives, {}
    api.QuestObjectives = function() return { { finished = false } } end
    local step = { id = "two", index = 1, variant = "standard", guards = {}, warnings = {}, elements = {
      { kind = "accept", questId = 753, text = "Accept Quest 753" }, { kind = "turnin", questId = 752, text = "Turn in Quest 752" } } }
    Route.Current = function() return { value = step, steps = { step }, position = 1, start = 1, provenance = { sourceId = "test" } } end
    ns.RouteLine.Show = function(_, view) shown[#shown + 1] = view.text end
    game.log[752] = true
    Route:Refresh()
    Route:Refresh()
    expect(shown).to_equal({ "Accept Quest 753, Finish Quest 752" })
    game.log[752] = nil
    Route:Refresh()
    Route:Refresh()
    expect(shown).to_equal({ "Accept Quest 753, Finish Quest 752", "Accept Quest 753" })
    Route.Current, ns.RouteLine.Show, api.QuestObjectives = current, show, objectives
  end)

  it("never counts a quest turned in, or still in the log, as abandoned", function()
    reset(1)
    -- Quests off the route, so the turn-in kept for the session changes no other case.
    ns.Events:Dispatch("QUEST_TURNED_IN", 9001)
    ns.Events:Dispatch("QUEST_REMOVED", 9001)
    game.log[9002] = true
    ns.Events:Dispatch("QUEST_REMOVED", 9002)
    ns.Events:Dispatch("QUEST_REMOVED", nil)
    expect(TauracleCharacter.route.abandoned or {}).to_equal({})
    expect(journal("route-abandon")).to_equal({})
  end)
end)

describe("Fast route service: the steps left on the way", function()
  it("journals how many steps the walk left as grey, and the first of them, when the mark moves", function()
    reset(7)
    TauracleCharacter.route = { mark = { standard = { id = "1-6 Mulgore#2" } } }
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#7")
    local skip = journal("route-skip")
    expect(#skip).to_equal(1)
    expect(skip[1].data).to_equal({ grey = 2, first = "1-6 Mulgore#2=grey; 1-6 Mulgore#3=grey" })
  end)

  it("journals no skip when the walk left nothing (level 1: nothing grey)", function()
    reset(1)
    TauracleCharacter.route = { mark = { standard = { id = "1-6 Mulgore#2" } } }
    Route:Refresh()
    expect(Route:Mark("standard").id).to_equal("1-6 Mulgore#2")
    expect(journal("route-skip")).to_equal({})
  end)
end)
