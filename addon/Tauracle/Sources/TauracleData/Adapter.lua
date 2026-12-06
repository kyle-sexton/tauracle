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

function ZoneSource:Zone(areaId)
  local row = zones() and zones()[areaId]
  if not row then return nil end
  local function known(v) return v ~= 0 and v or nil end
  return { uiMapId = known(row[1]), parentAreaId = known(row[2]), minLevel = known(row[3]), maxLevel = known(row[4]), name = row[5] }
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.TauracleData = {
  id = "TauracleData",
  trust = "verified",
  provides = { ZoneSource = ZoneSource },
  probe = function()
    local n = 0
    for _ in pairs(zones() or {}) do n = n + 1 end
    if n == 0 then return false, "no Tauracle_Data zones" end
    return true, "zones=" .. n
  end,
}
ns.Boot:Step("Sources\\TauracleData\\Adapter.lua")
