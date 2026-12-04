-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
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
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Display/MapPins.lua
-- loads: addon/Tauracle/Features/Quests/Rules.lua
-- loads: addon/Tauracle/Features/Quests/Service.lua
-- loads: addon/Tauracle/Features/Quests/Pins.lua

-- A quest only the aggregated quest data has carries a start, an end and objectives but no name or level (QuestieDB
-- holds those), so its pins say "quest <id>", as a "Leads to" line does for a quest no source names.
local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New())
local api = ns.ClientApi
api.PlayerLevel = function() return 30 end
api.PlayerFaction = function() return "Horde" end
api.QuestGreenRange = function() return 5 end
api.SkillRank = function() return nil end
api.QuestTagId = function() return nil end
api.Now = function() return 7 end
api.PlayerRaceId = function() return 4 end
api.PlayerClassId = function() return 11 end
api.IsQuestCompleted = function() return false end
api.IsQuestInLog = function() return false end
api.QuestLogIds = function() return { 78 } end
api.IsQuestComplete = function(id) return id == 78 end
api.HasBit = function() return true end
api.QuestRewardMoney = function() return 0 end

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register({ id = "QuestieDB", trust = "verified", probe = function() return true end, provides = { QuestSource = {
  QuestsOn = function() return { { id = 77, starts = { { uiMapId = 1438, x = 0.5, y = 0.25 } } } } end,
  Rules = function() return {} end,
  Quest = function(_, id) return { id = id, starts = {}, ends = { { uiMapId = 1438, x = 0.3, y = 0.4 } } } end,
} } })
registry:Load()
ns.Sources = registry

local function said(pin)
  local out = {}
  for i, line in ipairs(ns.MapPins.TooltipLines({ pin })) do out[i] = line[1] end
  return out
end

describe("Pins of a quest no source names", function()
  for _, case in ipairs({
    { "a quest start", function() return ns.QuestPins:PinsFor(1438)[1] end, { "[?] quest 77" } },
    { "a turn-in", function() return ns.QuestPins:TurnInPinsFor(1438)[1] end, { "[?] quest 78", "Ready to turn in" } },
  }) do
    it(case[1] .. " pin is titled and its tooltip headed by the quest's id", function()
      local pin = case[2]()
      expect({ pin.title, said(pin) }).to_equal({ case[3][1]:sub(5), case[3] })
    end)
  end
end)
