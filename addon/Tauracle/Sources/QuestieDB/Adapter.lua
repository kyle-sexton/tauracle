-- QuestSource over TauracleQuestieDB (the vendored Tauracle_QuestieDB addon's LibQuestieDB). Questie's conventions:
-- startedBy = { npcIds, objectIds, itemIds }; spawns = { [areaId] = { { x, y }, ... } } in 0-100.
local _, ns = ...

local api = ns.ClientApi

local function db() return api.Global("TauracleQuestieDB") end

-- Spawn points kept per map for one NPC or objective (an even sample), so the quest dump stays small.
local POINTS = 20

local function addPoints(starts, spawns, cap)
  for areaId, points in pairs(spawns or {}) do
    local uiMapId = ns.AreaToUiMap and ns.AreaToUiMap[areaId]
    if uiMapId and uiMapId ~= 0 then
      local stride = cap and math.max(1, math.ceil(#points / cap)) or 1
      for i = 1, #points, stride do
        local p = points[i]
        starts[#starts + 1] = { uiMapId = uiMapId, x = p[1] / 100, y = p[2] / 100 }
      end
    end
  end
end

-- Spawn points of some NPCs, and whether every one of them is elite (cmangos creature_template rank 1-3;
-- 4 is rare only), per QuestieDB src/meta/npcMeta.lua.
local function npcPoints(lib, ids)
  local points, elite = {}, #ids > 0
  for _, npcId in ipairs(ids) do
    addPoints(points, lib.Npc.Get(npcId, "spawns"), POINTS)
    local rank = lib.Npc.Get(npcId, "rank") or 0
    if rank < 1 or rank > 3 then elite = false end
  end
  return points, elite
end

-- QuestieDB objectives = { creatures, objects, items, reputation, killCredits }, each entry { id, text?, count }
-- (killCredits { npcIds, creditId, text?, count }); items are found where their drop NPCs and objects spawn.
local function objectives(lib, id)
  local raw, out = lib.Quest.Get(id, "objectives") or {}, {}
  local function add(kind, objectiveId, name, text, count, points, elite)
    out[#out + 1] = { kind = kind, id = objectiveId, name = name, text = text, count = count, points = points, elite = elite }
  end
  for _, o in ipairs(raw[1] or {}) do
    local points, elite = npcPoints(lib, { o[1] })
    add("creature", o[1], lib.Npc.Get(o[1], "name"), o[2], o[3], points, elite)
  end
  for _, o in ipairs(raw[2] or {}) do
    local points = {}
    addPoints(points, lib.Object.Get(o[1], "spawns"), POINTS)
    add("object", o[1], lib.Object.Get(o[1], "name"), o[2], o[3], points, false)
  end
  for _, o in ipairs(raw[3] or {}) do
    local points, elite = npcPoints(lib, lib.Item.Get(o[1], "npcDrops") or {})
    for _, objectId in ipairs(lib.Item.Get(o[1], "objectDrops") or {}) do
      addPoints(points, lib.Object.Get(objectId, "spawns"), POINTS)
      elite = false
    end
    add("item", o[1], lib.Item.Get(o[1], "name"), o[2], o[3], points, elite)
  end
  for _, o in ipairs(raw[5] or {}) do
    local points, elite = npcPoints(lib, o[1] or {})
    add("creature", o[2], lib.Npc.Get(o[2], "name"), o[3], o[4], points, elite)
  end
  return out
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

--- One quest with `ends` (MapPoint[]): where its finishers (finishedBy = { npcIds, objectIds }) stand; its
--- objectives with their spawns; and its type and flag fields (questFlags, specialFlags, zoneOrSort,
--- requiredSkill, exclusiveTo).
function QuestSource:Quest(id)
  local lib = db()
  if not lib then return nil end
  local q = toQuest(lib, id)
  local finishedBy = lib.Quest.Get(id, "finishedBy") or {}
  q.ends = {}
  for _, npcId in ipairs(finishedBy[1] or {}) do addPoints(q.ends, lib.Npc.Get(npcId, "spawns")) end
  for _, objectId in ipairs(finishedBy[2] or {}) do addPoints(q.ends, lib.Object.Get(objectId, "spawns")) end
  q.objectives = objectives(lib, id)
  q.flags, q.special = lib.Quest.Get(id, "questFlags"), lib.Quest.Get(id, "specialFlags")
  q.sort, q.skill, q.exclusiveTo = lib.Quest.Get(id, "zoneOrSort"), lib.Quest.Get(id, "requiredSkill"), lib.Quest.Get(id, "exclusiveTo")
  return q
end

--- One NPC: levels, rank, which factions it is friendly to ("A", "H", "AH" or nil) and where it spawns.
function QuestSource:Npc(id)
  local lib = db()
  if not lib then return nil end
  local N = lib.Npc
  local name = N.Get(id, "name")
  if name == nil then return nil end
  local points = {}
  addPoints(points, N.Get(id, "spawns"), POINTS)
  return {
    id = id, name = name, minLevel = N.Get(id, "minLevel"), maxLevel = N.Get(id, "maxLevel"), rank = N.Get(id, "rank"),
    friendly = N.Get(id, "friendlyToFaction"), points = points,
  }
end

function QuestSource:NpcIds()
  local lib = db()
  return lib and lib.Npc.GetAllIds() or nil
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
