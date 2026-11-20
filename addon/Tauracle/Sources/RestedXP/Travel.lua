-- TravelSource over RestedXP's Forever travel data (ns.RXPTravel, vendored by tools/vendor.mjs): flight times between
-- flight masters, each zone's flight master and the spirit healers. The healer list is RestedXP's Classic data, so this
-- source is unverified.
local _, ns = ...

local TravelSource = {}

--- { [from] = { [to] = seconds } } between flight masters by taxi name for a faction, or nil.
function TravelSource:FlightTimes(faction) return ((ns.RXPTravel or {}).flights or {})[faction] end

--- The taxi name of the flight master in a zone for a faction, or nil.
function TravelSource:FlightMasterIn(faction, uiMapId)
  local zones = ((ns.RXPTravel or {}).zones or {})[faction]
  return zones and uiMapId and zones[uiMapId]
end

--- The spirit healers on a world instance: { { x, y, name } } in world yards, or nil.
function TravelSource:SpiritHealers(instance) return ((ns.RXPTravel or {}).healers or {})[instance] end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.RestedXPTravel = {
  id = "RestedXPTravel",
  trust = "unverified",
  provides = { TravelSource = TravelSource },
  probe = function()
    local data = ns.RXPTravel
    if not data then return false, "no RestedXP travel data vendored" end
    local flights = 0
    for _, times in pairs(data.flights or {}) do
      for _ in pairs(times) do flights = flights + 1 end
    end
    return true, "flight masters=" .. flights
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Travel.lua")
