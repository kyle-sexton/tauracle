local _, ns = ...
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi

local game, player = {}, {}
local function fill(target, values)
  for k in pairs(target) do
    target[k] = nil
  end
  for k, v in pairs(values) do
    target[k] = v
  end
end
local function reset(level, class, race)
  fill(game, { done = {}, log = {}, objectives = {}, level = level or 1, xp = 0, accepted = {} })
  fill(player, { class = class or "DRUID", race = race or "Tauren", faction = "Horde", map = 1413 })
end
reset()
api.Now = function() return 1 end
api.PlayerClass = function() return player.class end
api.PlayerRaceFile = function() return player.race end
api.PlayerFaction = function() return player.faction end
api.PlayerLevel = function() return game.level end
api.PlayerXP = function() return game.xp, 1000 end
api.IsQuestCompleted = function(q) return game.done[q] == true end
api.IsQuestInLog = function(q) return game.log[q] == true end
api.QuestObjectiveDone = function(q, i) return game.objectives[q .. ":" .. i] == true end
api.QuestObjectiveCount = function(q)
  if not game.log[q] then return nil end
  return (game.counts or {})[q] or 0
end
api.MapSize = function() return 1000, 1000 end
api.QuestObjectives = function() return {} end
api.QuestLogIds = function() return {} end
api.KnownSpell = function(id) return player.knows == id end
api.PlayerMapPosition = function() return player.map, 0.5, 0.5 end
local continents = { [1413] = 1414, [1442] = 1414, [1439] = 1414, [1411] = 1414, [1429] = 1415 }
api.MapContinent = function(uiMapId) return continents[uiMapId] end
api.MapZone = function(uiMapId) return uiMapId end
api.MapToWorld = function() return nil end
api.Print = function() end
ns.Notices = { Say = function() end }

TauracleCharacter = { mode = "fast" }
TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register(ns.SourceAdapters.Aggregate)
registry:Register(ns.SourceAdapters.RestedXP)
local pays = {}
registry:Register({
  id = "Pay",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = { Xp = function(_, q) return pays[q] ~= false and { xp = pays[q] or 20000, level = 60 } or nil end },
  },
})
registry:Load()
ns.Sources = registry

local Route = ns.Facade.Route

local function act(step)
  local ctx = Route:Context()
  if not ns.RouteFilter.Applies(step.filter, ctx) then return end
  for _, e in ipairs(step.elements) do
    if e.kind == "accept" then
      game.log[e.questId] = true
      game.accepted[e.questId] = true
    elseif e.kind == "complete" then
      game.objectives[e.questId .. ":" .. (e.objective or 1)] = true
    elseif e.kind == "turnin" then
      game.log[e.questId] = nil
      game.done[e.questId] = true
    end
  end
end

local function withAggregate(route, body, zones)
  local saved = ns.GeneratedAggregate
  ns.GeneratedAggregate = route
  for id, continent in pairs(zones or {}) do
    continents[id] = continent
  end
  local function finish(ok, ...)
    for id in pairs(zones or {}) do
      continents[id] = nil
    end
    ns.GeneratedAggregate = saved
    if not ok then error((...), 0) end
    return ...
  end
  return finish(pcall(body))
end

local function routeState(done, log, level)
  return {
    Level = function() return level end,
    Complete = function() return false end,
    Objective = function() return false end,
    Done = function(_, q) return (done or {})[q] == true end,
    InLog = function(_, q) return (log or {})[q] == true end,
  }
end

ns.TestRouteAggregate = {
  game = game,
  player = player,
  continents = continents,
  pays = pays,
  reset = reset,
  act = act,
  withAggregate = withAggregate,
  routeState = routeState,
}
