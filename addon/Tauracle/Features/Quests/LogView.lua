local _, ns = ...

local View = {}

View.DEFAULT = "next"
View.VIEWS = {
  { value = "next", label = "Next up" }, { value = "zone", label = "By zone" },
  { value = "level", label = "By level" }, { value = "nearest", label = "Nearest" },
}

local KNOWN = {}
for _, v in ipairs(View.VIEWS) do KNOWN[v.value] = true end

function View.Known(view) return KNOWN[view] and view or View.DEFAULT end

local function byLevel(a, b)
  if a.level ~= b.level then
    if not a.level then return false end
    if not b.level then return true end
    return a.level < b.level
  end
  return a.id < b.id
end

local function byDistance(a, b)
  if a.yards ~= b.yards then
    if not a.yards then return false end
    if not b.yards then return true end
    return a.yards < b.yards
  end
  return byLevel(a, b)
end

local function byRank(a, b)
  if a.rank ~= b.rank then return a.rank < b.rank end
  return byDistance(a, b)
end

local function group(key, title, quests, order)
  table.sort(quests, order)
  return { key = key, title = title, quests = quests }
end

local function nextUp(rows)
  local route, way, rest = {}, {}, {}
  for _, r in ipairs(rows) do
    local list = (r.rank and route) or (r.onTheWay and way) or rest
    list[#list + 1] = r
  end
  local out = {}
  if #route > 0 then out[#out + 1] = group("route", "On the route", route, byRank) end
  if #way > 0 then out[#out + 1] = group("way", "On the way", way, byDistance) end
  if #rest > 0 then out[#out + 1] = group("elsewhere", "Elsewhere", rest, byDistance) end
  return out
end

View.NO_ZONE = "Zone not known"

local function byZone(rows)
  local zones, list = {}, {}
  for _, r in ipairs(rows) do
    local name = r.zone or View.NO_ZONE
    local z = zones[name]
    if not z then
      z = { name = name, quests = {} }
      zones[name], list[#list + 1] = z, z
    end
    z.quests[#z.quests + 1] = r
    if r.yards and (not z.yards or r.yards < z.yards) then z.yards = r.yards end
  end
  table.sort(list, function(a, b)
    if (a.name == View.NO_ZONE) ~= (b.name == View.NO_ZONE) then return b.name == View.NO_ZONE end
    if a.yards ~= b.yards then
      if not a.yards then return false end
      if not b.yards then return true end
      return a.yards < b.yards
    end
    return a.name < b.name
  end)
  local out = {}
  for i, z in ipairs(list) do out[i] = group(z.name, z.name, z.quests, byLevel) end
  return out
end

View.COLOURS = { { "trivial", "Grey" }, { "easy", "Green" }, { "fair", "Yellow" }, { "difficult", "Orange" },
  { "impossible", "Red" }, { "unknown", "Level not known" } }

local function byColour(rows)
  local buckets = {}
  for _, r in ipairs(rows) do
    local key = r.difficulty or "unknown"
    buckets[key] = buckets[key] or {}
    local b = buckets[key]
    b[#b + 1] = r
  end
  local out = {}
  for _, c in ipairs(View.COLOURS) do
    if buckets[c[1]] then out[#out + 1] = group(c[1], c[2], buckets[c[1]], byLevel) end
  end
  return out
end

local BUILD = {
  next = nextUp,
  zone = byZone,
  level = byColour,
  nearest = function(rows)
    local all = {}
    for i, r in ipairs(rows) do all[i] = r end
    return #all > 0 and { group("all", "Nearest first", all, byDistance) } or {}
  end,
}

function View.Groups(rows, view)
  return BUILD[View.Known(view)](rows)
end

ns.QuestLogView = View
ns.Boot:Step("Features\\Quests\\LogView.lua")
