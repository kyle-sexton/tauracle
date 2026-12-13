local _, ns = ...

local TravelSource = {}

function TravelSource:FlightTimes(faction) return ((ns.RXPTravel or {}).flights or {})[faction] end

function TravelSource:FlightMasterIn(faction, uiMapId)
  local zones = ((ns.RXPTravel or {}).zones or {})[faction]
  return zones and uiMapId and zones[uiMapId]
end

function TravelSource:FlightPlaces(faction) return ((ns.RXPTravel or {}).places or {})[faction] end

local function onMap(p) return { uiMapId = p.uiMapId, x = p.x / 100, y = p.y / 100 } end

function TravelSource:Roads()
  local out = {}
  for i, r in ipairs((ns.RXPTravel or {}).roads or {}) do out[i] = { a = r.a, b = r.b, point = onMap(r) } end
  return out
end

function TravelSource:Boats()
  local out = {}
  for i, b in ipairs((ns.RXPTravel or {}).boats or {}) do out[i] = { kind = b.kind, name = b.name, to = { b.to }, point = onMap(b) } end
  return out
end

function TravelSource:SpiritHealers(instance) return ((ns.RXPTravel or {}).healers or {})[instance] end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.RestedXPTravel = {
  id = "RestedXPTravel",
  trust = "unverified",
  provides = { TravelSource = TravelSource },
  probe = function()
    local data = ns.RXPTravel
    if not data then return false, "no RestedXP travel data in Tauracle_Data (node tools/data.mjs)" end
    local flights = 0
    for _, times in pairs(data.flights or {}) do
      for _ in pairs(times) do flights = flights + 1 end
    end
    return true, "flight masters=" .. flights
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Travel.lua")
