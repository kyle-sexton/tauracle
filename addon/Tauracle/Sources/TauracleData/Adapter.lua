local _, ns = ...

local api = ns.ClientApi

local function zones()
  local data = api.Global("TauracleData")
  return type(data) == "table" and data.zones or nil
end

local ZoneSource = {}

function ZoneSource:UiMap(areaId)
  local row = zones() and zones()[areaId]
  return row and row[1] ~= 0 and row[1] or nil
end

function ZoneSource:UiMaps()
  local seen, out = {}, {}
  for _, row in pairs(zones() or {}) do
    local uiMapId = row[1]
    if uiMapId ~= 0 and not seen[uiMapId] then
      seen[uiMapId] = true
      out[#out + 1] = uiMapId
    end
  end
  table.sort(out)
  return out
end

function ZoneSource:AreasOn(uiMapId)
  local out = {}
  for areaId, row in pairs(zones() or {}) do
    if row[1] == uiMapId then out[#out + 1] = areaId end
  end
  table.sort(out)
  return out
end

function ZoneSource:Zone(areaId)
  local row = zones() and zones()[areaId]
  if not row then return nil end
  local function known(v) return v ~= 0 and v or nil end
  return {
    uiMapId = known(row[1]),
    parentAreaId = known(row[2]),
    minLevel = known(row[3]),
    maxLevel = known(row[4]),
    name = row[5],
  }
end

local floors, floorsFrom
function ZoneSource:Floor(uiMapId)
  local rows = zones()
  if floorsFrom ~= rows then
    floors, floorsFrom = {}, rows
    for _, row in pairs(rows or {}) do
      if row[2] == 0 and row[3] > 0 and (not floors[row[1]] or row[3] < floors[row[1]]) then floors[row[1]] = row[3] end
    end
  end
  return floors and floors[uiMapId]
end

local function mobs()
  local data = api.Global("TauracleData")
  return type(data) == "table" and type(data.mobs) == "table" and data.mobs or nil
end

local RANKS = { [0] = "normal", [1] = "elite", [2] = "rareelite", [3] = "boss", [4] = "rare" }
local REACTS = { [1] = "hostile", [2] = "neutral", [3] = "friendly" }

local decoded, decodedFrom = nil, nil
local function digitValues(m)
  if decodedFrom ~= m then
    decoded, decodedFrom = {}, m
    for i = 1, string.len(m.digits) do
      decoded[string.byte(m.digits, i)] = i - 1
    end
  end
  return decoded
end

local MobSource = {}

local known, knownFrom = nil, nil

function MobSource:Mob(npcId)
  local m = mobs()
  if knownFrom ~= m then
    known, knownFrom = {}, m
  end
  local row = m and m.npcs[npcId]
  if not row then return nil end
  known[npcId] = known[npcId]
    or {
      id = npcId,
      minLevel = row[1],
      maxLevel = row[2],
      rank = RANKS[row[3]] or "normal",
      family = m.families[row[5]],
      react = { Alliance = REACTS[math.floor(row[4] / 4)], Horde = REACTS[row[4] % 4] },
      name = row[6],
      grouped = row[7],
    }
  return known[npcId]
end

function MobSource:Near(uiMapId, x, y, dx, dy)
  local m = mobs()
  local map = m and m.maps[uiMapId]
  if not map then return nil end
  local values, side, cell = digitValues(m), 100 / m.cell + 1, m.cell
  local out = {}
  local x0, x1, y0, y1 = (x - dx) * 100, (x + dx) * 100, (y - dy) * 100, (y + dy) * 100
  for cx = math.max(0, math.floor(x0 / cell)), math.min(side - 1, math.floor(x1 / cell)) do
    for cy = math.max(0, math.floor(y0 / cell)), math.min(side - 1, math.floor(y1 / cell)) do
      local packed = map.cells[cx * side + cy]
      for i = 1, packed and string.len(packed) or 0, 4 do
        local a, b, px, py = string.byte(packed, i, i + 3)
        local mx, my = cx * cell + values[px] / 10, cy * cell + values[py] / 10
        if mx >= x0 and mx <= x1 and my >= y0 and my <= y1 then
          out[#out + 1] = { npcId = map.ids[values[a] * string.len(m.digits) + values[b]], x = mx / 100, y = my / 100 }
        end
      end
    end
  end
  return out
end

local spawned = setmetatable({}, { __mode = "k" })

function MobSource:Spawns(npcId)
  local m = mobs()
  if not (m and m.npcs[npcId]) then return nil end
  local lists = spawned[m] or {}
  spawned[m] = lists
  if lists[npcId] then return lists[npcId] end
  local values, side, cell, base = digitValues(m), 100 / m.cell + 1, m.cell, string.len(m.digits)
  local out = {}
  for uiMapId, map in pairs(m.maps) do
    local index
    for i, id in ipairs(map.ids) do
      if id == npcId then index = i end
    end
    if index then
      for key, packed in pairs(map.cells) do
        local cx, cy = math.floor(key / side), key % side
        for i = 1, string.len(packed), 4 do
          local a, b, px, py = string.byte(packed, i, i + 3)
          if values[a] * base + values[b] == index then
            out[#out + 1] =
              { uiMapId = uiMapId, x = (cx * cell + values[px] / 10) / 100, y = (cy * cell + values[py] / 10) / 100 }
          end
        end
      end
    end
  end
  table.sort(out, function(p, q)
    if p.uiMapId ~= q.uiMapId then return p.uiMapId < q.uiMapId end
    if p.x ~= q.x then return p.x < q.x end
    return p.y < q.y
  end)
  lists[npcId] = out
  return out
end

local patrols = setmetatable({}, { __mode = "k" })

function MobSource:Patrols(uiMapId)
  local m = mobs()
  local map = m and m.maps[uiMapId]
  if not (map and map.paths) then return nil end
  if patrols[map] then return patrols[map] end
  local values, base = digitValues(m), string.len(m.digits)
  local out = {}
  for _, packed in ipairs(map.paths) do
    local function at(i) return values[string.byte(packed, i)] * base + values[string.byte(packed, i + 1)] end
    local points = {}
    for i = 3, string.len(packed), 4 do
      points[#points + 1] = { x = at(i) / 1000, y = at(i + 2) / 1000 }
    end
    out[#out + 1] = { npcId = map.ids[at(1)], points = points }
  end
  patrols[map] = out
  return out
end

ns.Zones = ZoneSource
ns.Mobs = MobSource
ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.TauracleData = {
  id = "TauracleData",
  trust = "verified",
  provides = { ZoneSource = ZoneSource, MobSource = MobSource },
  probe = function()
    local n = 0
    for _ in pairs(zones() or {}) do
      n = n + 1
    end
    if n == 0 then return false, "no Tauracle_Data zones" end
    return true, "zones=" .. n
  end,
}
ns.Boot:Step("Sources\\TauracleData\\Adapter.lua")
