local _, ns = ...

local api = ns.ClientApi

local Spots = { MERGE_YARDS = 60, SEED_YARDS = 250, CAP = 2000, PER_CAVE = 3, CAVES = 200 }

local CAVE_WORDS = {
  "cave",
  "cavern",
  "mine",
  "den",
  "grotto",
  "crypt",
  "burrow",
  "tunnel",
  "hollow",
  "lair",
  "pit",
  "catacomb",
  "barrow",
  "underground",
  "depths",
  "warren",
}

function Spots.IsCaveName(name)
  if type(name) ~= "string" or name == "" then return false end
  local lower = string.lower(name)
  for _, w in ipairs(CAVE_WORDS) do
    if string.find(lower, "%f[%a]" .. w .. "s?%f[%A]") then return true end
  end
  return false
end

function Spots.Key(questId, index) return questId .. ":o" .. index end

function Spots.Here()
  local x, y, inst = api.PlayerWorldPosition()
  return x and { x = x, y = y, inst = inst } or nil
end

function Spots.Distance2(a, b)
  if a.inst ~= b.inst then return nil end
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

local function near(a, b, yards)
  local d = Spots.Distance2(a, b)
  return d ~= nil and d <= yards * yards
end

Spots.Near = near

local function blend(spot, point)
  local n = spot.n or 1
  spot.x, spot.y = spot.x + (point.x - spot.x) / (n + 1), spot.y + (point.y - spot.y) / (n + 1)
  spot.n = math.min(n + 1, 10)
end

local session = {}

--- An account table in the settings store, made on first use; a session table before the store is bound.
function Spots.Stored(name)
  local settings = ns.Settings
  if not settings.adapter then
    session[name] = session[name] or {}
    return session[name]
  end
  local t = settings:Remembered(name)
  if type(t) ~= "table" then
    t = {}
    settings:Remember(name, t)
  end
  return t
end

function Spots:Own() return Spots.Stored("learnedSpots") end
function Spots:OwnEntrances() return Spots.Stored("caveEntrances") end

--- Drops the entries of `own` with the oldest `field` (default "t", a time) until at most `cap` are left.
local function dropOldest(own, cap, field)
  field = field or "t"
  local count, oldestKey, oldest = 0, nil, nil
  for key, s in pairs(own) do
    count = count + 1
    if not oldest or (s[field] or 0) < oldest then
      oldestKey, oldest = key, s[field] or 0
    end
  end
  if count > cap then
    own[oldestKey] = nil
    return dropOldest(own, cap, field)
  end
end
Spots.DropOldest = dropOldest

function Spots:Record(questId, index, point, sub)
  if not (point and point.x and point.y and point.inst) then return nil end
  local own, key = self:Own(), Spots.Key(questId, index)
  local old = own[key]
  sub = (type(sub) == "string" and sub ~= "") and sub or nil
  if type(old) == "table" and near(old, point, Spots.MERGE_YARDS) then
    blend(old, point)
    old.t, old.sub = api.Now(), sub or old.sub
    return old
  end
  own[key] = { x = point.x, y = point.y, inst = point.inst, sub = sub, n = 1, t = api.Now() }
  dropOldest(own, Spots.CAP)
  return own[key]
end

function Spots:RecordEntrance(name, point)
  if not (Spots.IsCaveName(name) and point and point.x and point.y and point.inst) then return false end
  local caves = self:OwnEntrances()
  local list = caves[name]
  if type(list) ~= "table" then
    local count = 0
    for _ in pairs(caves) do
      count = count + 1
    end
    if count >= Spots.CAVES then return false end
    list = {}
    caves[name] = list
  end
  for _, c in ipairs(list) do
    if near(c, point, 40) then
      blend(c, point)
      return true
    end
  end
  if #list >= Spots.PER_CAVE then return false end
  list[#list + 1] = { x = point.x, y = point.y, inst = point.inst, n = 1 }
  return true
end

local function seed(method, ...)
  local answer = ns.Sources and ns.Sources:Ask("SpotSource", method, ...)
  return answer and answer.value
end

local agreed, agreedFrom = {}, nil
local function agrees(spot, questId, index)
  if agreedFrom ~= ns.Sources then
    agreed, agreedFrom = {}, ns.Sources
  end
  local key = Spots.Key(questId, index)
  if agreed[key] ~= nil then return agreed[key] end
  local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", questId)
  local o = answer and ns.QuestObjectives and ns.QuestObjectives.At(questId, answer.value.objectives, index)
  local places = o and ns.QuestObjectives.Places(o) or {}
  local ok = #places == 0
  for _, p in ipairs(places) do
    local x, y, inst = api.MapToWorld(p.uiMapId, p.x, p.y)
    if x and near(spot, { x = x, y = y, inst = inst }, Spots.SEED_YARDS) then
      ok = true
      break
    end
  end
  agreed[key] = ok
  return ok
end

function Spots:Best(questId, index, unverified)
  local own = self:Own()[Spots.Key(questId, index)]
  if type(own) == "table" and own.x then return own, "own" end
  local shipped = seed("Spot", questId, index)
  if shipped and agrees(shipped, questId, index) then return shipped, "seed" end
  local share = ns.QuestShare
  if share then
    local spot, senders = share:Spot(Spots.Key(questId, index))
    if spot and spot.verified then return spot, "shared", senders end
    if spot and unverified then return spot, "unverified", senders end
  end
  return nil
end

function Spots:Entrance(name, at)
  local function nearest(list)
    local best, bestD
    for _, c in ipairs(type(list) == "table" and list or {}) do
      local d = type(c) == "table" and c.x and Spots.Distance2(c, at)
      if d and (not bestD or d < bestD) then
        best, bestD = c, d
      end
    end
    return best
  end
  if type(name) ~= "string" or not at then return nil end
  return nearest(self:OwnEntrances()[name]) or nearest(seed("Entrances", name))
end

function Spots:Counts()
  local spots, caves = 0, 0
  for _ in pairs(self:Own()) do
    spots = spots + 1
  end
  for _ in pairs(self:OwnEntrances()) do
    caves = caves + 1
  end
  return spots, caves
end

ns.QuestSpots = Spots
ns.Boot:Step("Features\\Quests\\Spots.lua")
