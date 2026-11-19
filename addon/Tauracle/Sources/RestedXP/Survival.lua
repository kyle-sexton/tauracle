-- SurvivalSource over RestedXP's low-health tables and dangerous mobs (ns.RXPEmergency and ns.RXPDangers, vendored by
-- tools/vendor.mjs). The mob list is RestedXP's Classic data, unchanged on Forever, so this source is unverified and
-- its pins carry the mark.
local _, ns = ...

local SurvivalSource = {}

--- { items = { [itemId] = name }, spells = { [race token or class file] = { [spellId] = name } } }, or nil.
function SurvivalSource:Emergency() return ns.RXPEmergency end

--- RestedXP's dangerous mobs on a map for a faction, one row per place: { name, min, max, class, move?, notes?, x, y,
--- patrol? } (x and y 0..1), or nil.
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
    if not ns.RXPEmergency then return false, "no RestedXP survival data vendored" end
    local maps = 0
    for _, byMap in pairs(ns.RXPDangers or {}) do
      for _ in pairs(byMap) do maps = maps + 1 end
    end
    return true, "danger maps=" .. maps
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Survival.lua")
