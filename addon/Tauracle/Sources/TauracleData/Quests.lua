local _, ns = ...

local api = ns.ClientApi

local function quests()
  local data = api.Global("TauracleData")
  return type(data) == "table" and type(data.quests) == "table" and data.quests or nil
end

local faction
local function playerFaction()
  if not faction then faction = api.PlayerFaction() end
  return faction
end

local positions = setmetatable({}, { __mode = "k" })
local function position(d, kind, field)
  local byKind = positions[d]
  if not byKind then
    byKind = {}
    for k, names in pairs(d.fields) do
      byKind[k] = {}
      for i, name in ipairs(names) do
        byKind[k][name] = i
      end
    end
    positions[d] = byKind
  end
  return byKind[kind][field]
end

local function factionRows(d, kind)
  local f = playerFaction()
  local byFaction = f and d.factions and d.factions[f]
  return byFaction and byFaction[kind]
end

local rows = setmetatable({}, { __mode = "k" })
local function row(d, kind, id)
  local source = d[kind][id]
  if type(source) ~= "string" then return source end
  local loaded = rows[d]
  if not loaded then
    loaded = {}
    rows[d] = loaded
  end
  local byKind = loaded[kind]
  if not byKind then
    byKind = setmetatable({}, { __mode = "v" })
    loaded[kind] = byKind
  end
  local t = byKind[id]
  if not t then
    t = (loadstring or load)("return " .. source)()
    byKind[id] = t
  end
  return t
end

local function value(d, kind, id, i)
  local own = factionRows(d, kind)
  local r = own and own[id]
  if r and r[i] ~= nil then return r[i] end
  r = row(d, kind, id)
  return r and r[i]
end

local decoded = setmetatable({}, { __mode = "k" })
local function digitValues(d)
  if not decoded[d] then
    local values = {}
    for i = 1, string.len(d.digits) do
      values[string.byte(d.digits, i)] = i - 1
    end
    decoded[d] = values
  end
  return decoded[d]
end

local function unpackPoints(d, packed)
  local values, base, offset, out = digitValues(d), string.len(d.digits), d.offset, {}
  for i = 1, string.len(packed), 4 do
    local a, b, c, e = string.byte(packed, i, i + 3)
    out[#out + 1] = { (values[a] * base + values[b] - offset) / 10, (values[c] * base + values[e] - offset) / 10 }
  end
  return out
end

local UNPACK = {
  spawns = function(d, byMap)
    local out = {}
    for uiMapId, packed in pairs(byMap) do
      out[uiMapId] = unpackPoints(d, packed)
    end
    return out
  end,
  waypoints = function(d, byMap)
    local out = {}
    for uiMapId, list in pairs(byMap) do
      out[uiMapId] = {}
      for i, packed in ipairs(list) do
        out[uiMapId][i] = unpackPoints(d, packed)
      end
    end
    return out
  end,
}

local idLists = {}

local function entity(kind)
  local E = {}
  function E.Get(id, field)
    local d = quests()
    local i = d and position(d, kind, field)
    if not i then return nil end
    local v = value(d, kind, id, i)
    if v ~= nil and UNPACK[field] then return UNPACK[field](d, v) end
    return v
  end
  function E.GetAllIds()
    local d = quests()
    if not d then return {} end
    local key = kind .. ":" .. tostring(playerFaction())
    if idLists[key] and idLists[key].from == d then return idLists[key].ids end
    local ids, seen = {}, {}
    for id in pairs(d[kind]) do
      ids[#ids + 1], seen[id] = id, true
    end
    for id in pairs(factionRows(d, kind) or {}) do
      if not seen[id] then ids[#ids + 1] = id end
    end
    table.sort(ids)
    idLists[key] = { from = d, ids = ids }
    return ids
  end
  return E
end

local library = {
  Quest = entity("quest"),
  Npc = entity("npc"),
  Object = entity("object"),
  Item = entity("item"),
  UiMap = function(uiMapId) return uiMapId end,
}
library.ObjectiveCounts = function(id) return library.Quest.Get(id, "objectiveCounts") end
library.ItemRewardOf = function(id) return library.Item.Get(id, "rewardOf") end
library.QuestMaps = function(id, field) return library.Quest.Get(id, field) end

local function lib()
  local d = quests()
  if not d then return nil end
  library.Enum = { npcFlags = d.npcFlags }
  library.ObjectiveFirst = d.first
  return library
end

local QuestSource = ns.QuestPort.New(lib)

function QuestSource:Xp(id)
  local xpRow = lib() and library.Quest.Get(id, "xp")
  if xpRow then return { level = xpRow[1], xp = xpRow[2] } end
  return nil
end

function QuestSource:DropRate(itemId, npcId)
  local d = quests()
  local byNpc = d and d.drops[itemId]
  return byNpc and byNpc[npcId] or nil
end

ns.SourceAdapters.TauracleData.provides.QuestSource = QuestSource
ns.Boot:Step("Sources\\TauracleData\\Quests.lua")
