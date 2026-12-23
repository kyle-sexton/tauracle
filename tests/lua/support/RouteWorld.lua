local _, ns = ...

local RouteWorld = {}

function RouteWorld.Step(t)
  t.elements, t.guards, t.warnings = t.elements or {}, t.guards or {}, t.warnings or {}
  return t
end

function RouteWorld.Stub()
  local api = ns.ClientApi
  api.Now = function() return 1 end
  api.After = function() end
  api.PlayerClass = function() return "DRUID" end
  api.PlayerRaceFile = function() return "Tauren" end
  api.PlayerFaction = function() return "Horde" end
  api.PlayerGender = function() return "MALE" end
  api.Locale = function() return "enUS" end
  api.PlayerLevel = function() return 5 end
  api.PlayerXP = function() return 0, 1000 end
  api.PlayerMapPosition = function() return 1412, 0.5, 0.5 end
  api.MapPosFromWorld = function() return nil end
  api.IsQuestCompleted = function(q) return q == 100 end
  api.IsQuestInLog = function() return false end
  api.IsQuestComplete = function() return false end
  api.QuestObjectiveDone = function() return false end
  api.BoundAt = function() return false end
end

function RouteWorld.Start()
  TauracleCharacter, TauracleJournal = { mode = "fast" }, nil
  ns.Journal:Init()
  local registry = ns.SourceRegistry.New()
  registry:Register(ns.SourceAdapters.RestedXP)
  registry:Load()
  ns.Sources = registry
end

ns.RouteWorld = RouteWorld
