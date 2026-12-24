local _, ns = ...

local api = ns.ClientApi

local function seed() return ns.NextStepSeed end
local function uiMap(areaId)
  local uiMapId = ns.Zones and areaId and ns.Zones:UiMap(areaId)
  return uiMapId ~= 0 and uiMapId or nil
end

local usable, skipped

local function count(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

local function placeable(s)
  local uiMapId = uiMap(s.zone)
  return uiMapId ~= nil and api.WorldToMap(s.inst, s.x, s.y, uiMapId) ~= nil
end

local function check()
  if usable then return usable end
  usable, skipped = {}, {}
  for key, s in pairs(seed() and seed().spots or {}) do
    if placeable(s) then
      usable[key] = true
    else
      skipped[s.inst] = (skipped[s.inst] or 0) + 1
    end
  end
  return usable
end

local function mapPoint(areaId, x, y)
  local uiMapId = uiMap(areaId)
  if not uiMapId then return nil end
  return { uiMapId = uiMapId, x = x / 100, y = y / 100 }
end

local SpotSource = {}

function SpotSource:Spot(questId, index)
  local key = questId .. ":o" .. index
  if not check()[key] then return nil end
  local s = seed().spots[key]
  return { x = s.x, y = s.y, inst = s.inst, sub = s.sub }
end

function SpotSource:Entrances(name)
  local list = seed() and seed().entrances[name]
  return list and #list > 0 and list or nil
end

function SpotSource:Hints(questId)
  local out, prefix = {}, questId .. ":"
  for key, text in pairs(seed() and seed().notes or {}) do
    if string.sub(key, 1, #prefix) == prefix then out[#out + 1] = text end
  end
  table.sort(out)
  return #out > 0 and out or nil
end

function SpotSource:Ports(faction)
  local out = {}
  for _, p in ipairs(seed() and seed().ports or {}) do
    local point = mapPoint(p.zone, p.x, p.y)
    if point and (not p.faction or (faction ~= "Horde" and faction ~= "Alliance") or p.faction == faction) then
      out[#out + 1] = { name = p.name, kind = p.kind, to = p.to or {}, point = point }
    end
  end
  return out
end

function SpotSource:Crossings()
  local out = {}
  for _, c in ipairs(seed() and seed().crossings or {}) do
    local a, b, point = uiMap(c.a), uiMap(c.b), mapPoint(c.zone, c.x, c.y)
    if a and b and point then out[#out + 1] = { a = a, b = b, point = point } end
  end
  return out
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.NextStep = {
  id = "NextStep",
  trust = "unverified",
  provides = { SpotSource = SpotSource },
  probe = function()
    local s = seed()
    if not s then return false, "Sources/NextStep/Data.lua did not load" end
    usable = nil
    local parts = {}
    for inst, n in pairs(check() and skipped) do
      parts[#parts + 1] = "inst" .. tostring(inst) .. "=" .. n
    end
    table.sort(parts)
    return true,
      string.format(
        "version=%s spots=%d/%d skipped=%s caves=%d docks=%d crossings=%d",
        tostring(s.version),
        count(usable),
        count(s.spots),
        #parts > 0 and table.concat(parts, ",") or "0",
        count(s.entrances),
        #s.ports,
        #s.crossings
      )
  end,
}
ns.Boot:Step("Sources\\NextStep\\Adapter.lua")
