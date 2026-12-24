local _, ns = ...

local SurvivalSource = {}

function SurvivalSource:Emergency() return ns.RXPEmergency end

function SurvivalSource:DangersOn(faction, uiMapId)
  local byMap = (ns.RXPDangers or {})[faction]
  return byMap and byMap[uiMapId]
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.RestedXPSurvival = {
  id = "RestedXPSurvival",
  trust = "unverified",
  provides = { SurvivalSource = SurvivalSource },
  probe = function()
    if not ns.RXPEmergency then return false, "no RestedXP survival data in Tauracle_Data (node tools/data.mjs)" end
    local maps = 0
    for _, byMap in pairs(ns.RXPDangers or {}) do
      for _ in pairs(byMap) do
        maps = maps + 1
      end
    end
    return true, "danger maps=" .. maps
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Survival.lua")
