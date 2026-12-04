-- Learned spots: where each quest objective really gets done, and where caves are entered, as Next Step learns them
-- (Learn.lua, Learned.lua; reused under the author's grant, THIRD-PARTY.txt). A spot is world yards with the world
-- instance, { x, y, inst, sub? } (sub: the spot's name, "Jangolode Mine"), converted onto a map where it is drawn.
-- Three origins, best first: the player's own (Features/Quests/Learn.lua, kept per account in the settings store,
-- 2,000 at most, oldest dropped), Next Step's shipped data (SpotSource), then a spot players in the group or guild
-- shared (Features/Quests/Share.lua): verified, or one sender's marked unverified.
local _, ns = ...

local api = ns.ClientApi

local Spots = { MERGE_YARDS = 60, CAP = 2000, PER_CAVE = 3, CAVES = 200 }

local CAVE_WORDS = { "cave", "cavern", "mine", "den", "grotto", "crypt", "burrow", "tunnel", "hollow", "lair", "pit",
  "catacomb", "barrow", "underground", "depths", "warren" }

--- True when a spot's name sounds underground ("Dustwind Cave", "The Deadmines"), by Next Step's word list.
function Spots.IsCaveName(name)
  if type(name) ~= "string" or name == "" then return false end
  local lower = string.lower(name)
  for _, w in ipairs(CAVE_WORDS) do
    if string.find(lower, "%f[%a]" .. w .. "s?%f[%A]") then return true end
  end
  return false
end

function Spots.Key(questId, index) return questId .. ":o" .. index end

--- Squared yards between two world points, or nil on different instances.
function Spots.Distance2(a, b)
  if a.inst ~= b.inst then return nil end
  local dx, dy = a.x - b.x, a.y - b.y
  return dx * dx + dy * dy
end

local function near(a, b, yards)
  local d = Spots.Distance2(a, b)
  return d ~= nil and d <= yards * yards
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
    if not oldest or (s[field] or 0) < oldest then oldestKey, oldest = key, s[field] or 0 end
  end
  if count > cap then
    own[oldestKey] = nil
    return dropOldest(own, cap, field)
  end
end
Spots.DropOldest = dropOldest

--- Saves where objective `index` of a quest got done. Within the merge radius of the saved spot it moves the spot
--- towards the new one (an average over at most 10); farther away it replaces it. Returns the saved spot.
function Spots:Record(questId, index, point, sub)
  if not (point and point.x and point.y and point.inst) then return nil end
  local own, key = self:Own(), Spots.Key(questId, index)
  local old = own[key]
  sub = (type(sub) == "string" and sub ~= "") and sub or nil
  if type(old) == "table" and near(old, point, Spots.MERGE_YARDS) then
    local n = old.n or 1
    old.x, old.y = old.x + (point.x - old.x) / (n + 1), old.y + (point.y - old.y) / (n + 1)
    old.n, old.t, old.sub = math.min(n + 1, 10), api.Now(), sub or old.sub
    return old
  end
  own[key] = { x = point.x, y = point.y, inst = point.inst, sub = sub, n = 1, t = api.Now() }
  dropOldest(own, Spots.CAP)
  return own[key]
end

--- Saves a cave's entrance (at most three per cave; one within 40 yards of a saved one moves it). Returns whether
--- anything changed.
function Spots:RecordEntrance(name, point)
  if not (Spots.IsCaveName(name) and point and point.x and point.y and point.inst) then return false end
  local caves = self:OwnEntrances()
  local list = caves[name]
  if type(list) ~= "table" then
    local count = 0
    for _ in pairs(caves) do count = count + 1 end
    if count >= Spots.CAVES then return false end
    list = {}
    caves[name] = list
  end
  for _, c in ipairs(list) do
    if near(c, point, 40) then
      local n = c.n or 1
      c.x, c.y, c.n = c.x + (point.x - c.x) / (n + 1), c.y + (point.y - c.y) / (n + 1), math.min(n + 1, 10)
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

--- The best spot for an objective and where it came from: "own", "seed", "shared" (verified, with how many senders
--- it stands for) or, with `unverified` asked for, "unverified" (one sender's, Share.Pick). The route asks for
--- verified spots only, since its arrow carries no Unverified mark; the objective pins ask for both.
function Spots:Best(questId, index, unverified)
  local own = self:Own()[Spots.Key(questId, index)]
  if type(own) == "table" and own.x then return own, "own" end
  local shipped = seed("Spot", questId, index)
  if shipped then return shipped, "seed" end
  local share = ns.QuestShare
  if share then
    local spot, senders = share:Spot(Spots.Key(questId, index))
    if spot and spot.verified then return spot, "shared", senders end
    if spot and unverified then return spot, "unverified", senders end
  end
  return nil
end

--- The entrance of cave `name` nearest to `near` (a world point): the player's own, else Next Step's.
function Spots:Entrance(name, at)
  local function nearest(list)
    local best, bestD
    for _, c in ipairs(type(list) == "table" and list or {}) do
      local d = type(c) == "table" and c.x and Spots.Distance2(c, at)
      if d and (not bestD or d < bestD) then best, bestD = c, d end
    end
    return best
  end
  if type(name) ~= "string" or not at then return nil end
  return nearest(self:OwnEntrances()[name]) or nearest(seed("Entrances", name))
end

--- Counts: own spots, own caves.
function Spots:Counts()
  local spots, caves = 0, 0
  for _ in pairs(self:Own()) do spots = spots + 1 end
  for _ in pairs(self:OwnEntrances()) do caves = caves + 1 end
  return spots, caves
end

ns.QuestSpots = Spots
ns.Boot:Step("Features\\Quests\\Spots.lua")
