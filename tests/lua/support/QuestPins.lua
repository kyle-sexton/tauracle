local _, ns = ...

local TestQuestPins = {}
ns.TestQuestPins = TestQuestPins

function TestQuestPins.Use(logId, start, questOf)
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
  api.QuestLogIds = function() return { logId } end
  api.IsQuestComplete = function(id) return id == logId end
  api.HasBit = function() return true end
  api.QuestRewardMoney = function() return 0 end

  TauracleJournal = nil
  ns.Journal:Init()
  local registry = ns.SourceRegistry.New()
  registry:Register({
    id = "QuestieDB",
    trust = "verified",
    probe = function() return true end,
    provides = {
      QuestSource = {
        QuestsOn = function() return { start() } end,
        Rules = function() return {} end,
        Quest = function(_, id) return questOf(id) end,
      },
    },
  })
  registry:Load()
  ns.Sources = registry
end

function TestQuestPins.Said(pin)
  local out = {}
  for i, line in ipairs(ns.MapPins.TooltipLines({ pin })) do
    out[i] = line[1]
  end
  return out
end
