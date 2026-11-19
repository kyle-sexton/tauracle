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
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: addon/Tauracle/Features/Quests/Pins.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 7 end
api.InCombat = function() return false end
api.PlayerMapId = function() return 1438 end
api.PlayerRaceId = function() return 4 end
api.PlayerClassId = function() return 11 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.QuestLogIds = function() return { 5, 6 } end
api.After = function(_, fn) fn() end
api.IsQuestComplete = function(id) return id == 5 end
api.HasBit = function() return true end
local drawn, turnins = {}, {}
ns.MapPins.renderer = {
  Clear = function(_, layer) if layer == "turnins" then turnins = {} else drawn = {} end end,
  Draw = function(_, layer, pin) local list = layer == "turnins" and turnins or drawn list[#list + 1] = pin end,
}

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register({ id = "Snapshot", trust = "verified", probe = function() return true end, provides = { QuestSource = {
  QuestsOn = function() return { { id = 2, name = "Sharptalon's Claw", level = 30, starts = { { uiMapId = 1438, x = 0.5, y = 0.25 } } } } end,
  Quest = function(_, id) return { id = id, name = "Quest " .. id, level = 7, starts = {}, ends = { { uiMapId = 1438, x = 0.3, y = 0.4 }, { uiMapId = 1, x = 0, y = 0 } } } end,
} } })
registry:Load()
ns.Sources = registry

describe("Quest pins", function()
  it("draws a pin per quest start on the player's map, labelled with the quest level", function()
    ns.QuestPins:Refresh()
    expect(#drawn).to_equal(1)
    expect(drawn[1].label).to_equal("30")
    expect(drawn[1].title).to_equal("Sharptalon's Claw")
  end)

  it("records what it drew in the Journal", function()
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("quest-pins")
    expect(last.data).to_equal({ uiMapId = 1438, count = 1, sample = { id = 2, level = 30 } })
  end)

  it("names on its pin the class spell a quest teaches (Features/Training)", function()
    api.SpellName = function(id) return id == 5487 and "Bear Form" or nil end
    ns.Facade.Training = { TeachingQuests = function() return { [2] = 5487 } end }
    ns.QuestPins:Refresh()
    expect(drawn[1].title).to_equal("Sharptalon's Claw (teaches Bear Form)")
    ns.Facade.Training = nil
    ns.QuestPins:Refresh()
    expect(drawn[1].title).to_equal("Sharptalon's Claw")
  end)

  it("draws a turn-in pin on this map for each quest in the log that is ready to turn in", function()
    ns.QuestPins:RefreshTurnIns()
    expect(#turnins).to_equal(1)
    expect(turnins[1].key).to_equal("turnin:5:1438:0.300:0.400")
    expect(turnins[1].title).to_equal("Quest 5")
  end)

  it("redraws the turn-in pins when the quest log changes", function()
    turnins = {}
    ns.Events:Dispatch("QUEST_LOG_UPDATE")
    expect(#turnins).to_equal(1)
  end)

  it("still draws the quest pins when the turn-in pins fail", function()
    local logIds = api.QuestLogIds
    api.QuestLogIds = function() error("no quest log API") end
    drawn = {}
    ns.QuestPins:Refresh()
    api.QuestLogIds = logIds
    expect(#drawn).to_equal(1)
  end)

  it("redraws when the player changes zone", function()
    drawn = {}
    ns.Events:Dispatch("ZONE_CHANGED_NEW_AREA")
    expect(#drawn).to_equal(1)
  end)

  it("clears the quest and turn-in pins when its switch is off, and draws them again when on", function()
    ns.Features:Set("questPins", false)
    expect(#drawn).to_equal(0)
    expect(#turnins).to_equal(0)
    ns.Features:Set("questPins", true)
    expect(#drawn).to_equal(1)
    expect(#turnins).to_equal(1)
  end)
end)
