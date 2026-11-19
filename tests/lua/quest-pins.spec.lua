-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: addon/Tauracle/Features/Quests/Pins.lua

local ns = __addon_ns
local api = ns.ClientApi
api.Now = function() return 7 end
api.InCombat = function() return false end
api.PlayerMapId = function() return 1438 end
api.PlayerRaceId = function() return 4 end
api.PlayerClassId = function() return 11 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.HasBit = function() return true end
local drawn = {}
ns.MapPins.renderer = { Clear = function() drawn = {} end, Draw = function(_, _, pin) drawn[#drawn + 1] = pin end }

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register({ id = "Snapshot", trust = "verified", probe = function() return true end, provides = { QuestSource = {
  QuestsOn = function() return { { id = 2, name = "Sharptalon's Claw", level = 30, starts = { { uiMapId = 1438, x = 0.5, y = 0.25 } } } } end,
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

  it("redraws when the player changes zone", function()
    drawn = {}
    ns.Events:Dispatch("ZONE_CHANGED_NEW_AREA")
    expect(#drawn).to_equal(1)
  end)
end)
