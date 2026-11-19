-- QuestSource over TauracleQuestieDB (the vendored Tauracle_QuestieDB addon's LibQuestieDB). Questie's conventions:
-- startedBy = { npcIds, objectIds, itemIds }; spawns = { [areaId] = { { x, y }, ... } } in 0-100.
local _, ns = ...

local api = ns.ClientApi

local function db() return api.Global("TauracleQuestieDB") end

local function addPoints(starts, spawns)
  for areaId, points in pairs(spawns or {}) do
    local uiMapId = ns.AreaToUiMap and ns.AreaToUiMap[areaId]
    if uiMapId and uiMapId ~= 0 then
      for _, p in ipairs(points) do starts[#starts + 1] = { uiMapId = uiMapId, x = p[1] / 100, y = p[2] / 100 } end
    end
  end
end

local function toQuest(lib, id)
  local Q = lib.Quest
  local startedBy = Q.Get(id, "startedBy") or {}
  local starts = {}
  for _, npcId in ipairs(startedBy[1] or {}) do addPoints(starts, lib.Npc.Get(npcId, "spawns")) end
  for _, objectId in ipairs(startedBy[2] or {}) do addPoints(starts, lib.Object.Get(objectId, "spawns")) end
  return {
    id = id,
    name = Q.Get(id, "name"),
    level = Q.Get(id, "questLevel"),
    requiredLevel = Q.Get(id, "requiredLevel"),
    races = Q.Get(id, "requiredRaces"),
    classes = Q.Get(id, "requiredClasses"),
    preQuestSingle = Q.Get(id, "preQuestSingle"),
    preQuestGroup = Q.Get(id, "preQuestGroup"),
    starts = starts,
  }
end

-- Built once on first use: uiMapId -> QuestInfo[] (each quest listed with only its starts on that map).
local byMap

local function buildIndex(lib)
  byMap = {}
  for _, id in ipairs(lib.Quest.GetAllIds()) do
    local q = toQuest(lib, id)
    local perMap = {}
    for _, point in ipairs(q.starts) do
      local list = perMap[point.uiMapId]
      if not list then
        list = {}
        perMap[point.uiMapId] = list
      end
      list[#list + 1] = point
    end
    for uiMapId, points in pairs(perMap) do
      local entry = {}
      for k, v in pairs(q) do entry[k] = v end
      entry.starts = points
      local mapList = byMap[uiMapId] or {}
      byMap[uiMapId] = mapList
      mapList[#mapList + 1] = entry
    end
  end
end

local QuestSource = {}

function QuestSource:QuestsOn(uiMapId)
  local lib = db()
  if not lib then return nil end
  if not byMap then buildIndex(lib) end
  return byMap[uiMapId]
end

--- One quest with `ends` (MapPoint[]): where its finishers (finishedBy = { npcIds, objectIds }) stand.
function QuestSource:Quest(id)
  local lib = db()
  if not lib then return nil end
  local q = toQuest(lib, id)
  local finishedBy = lib.Quest.Get(id, "finishedBy") or {}
  q.ends = {}
  for _, npcId in ipairs(finishedBy[1] or {}) do addPoints(q.ends, lib.Npc.Get(npcId, "spawns")) end
  for _, objectId in ipairs(finishedBy[2] or {}) do addPoints(q.ends, lib.Object.Get(objectId, "spawns")) end
  return q
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.QuestieDB = {
  id = "QuestieDB",
  trust = "verified",
  provides = { QuestSource = QuestSource },
  probe = function()
    local lib = db()
    if not lib or not lib.Quest then return false, "LibQuestieDB not loaded" end
    local name = lib.Quest.Get(2, "name")
    if type(name) ~= "string" or name == "" then return false, "quest:2 has no name" end
    return true, "quest:2 name=" .. name
  end,
}
ns.Boot:Step("Sources\\QuestieDB\\Adapter.lua")
