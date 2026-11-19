-- NodeSource over GatherLite's Forever node positions (vendored as ns.GatherObjects and ns.GatherNodes).
local _, ns = ...

local NodeSource = {}

--- Every known gathering node on a map, as GatherNode rows, or nil when the map has none.
function NodeSource:NodesOn(uiMapId)
  local out = {}
  for objectId, maps in pairs(ns.GatherNodes or {}) do
    local object = ns.GatherObjects and ns.GatherObjects[objectId]
    local coords = object and maps[uiMapId]
    if coords then
      for i = 1, #coords - 1, 2 do
        out[#out + 1] = { objectId = objectId, kind = object.kind, name = object.name, label = object.label, minSkill = object.minSkill,
          levels = object.levels, icon = object.icon,
          point = { uiMapId = uiMapId, x = coords[i], y = coords[i + 1] } }
      end
    end
  end
  if #out == 0 then return nil end
  table.sort(out, function(a, b)
    if a.objectId ~= b.objectId then return a.objectId < b.objectId end
    return a.point.x < b.point.x or (a.point.x == b.point.x and a.point.y < b.point.y)
  end)
  return out
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.GatherLite = {
  id = "GatherLite",
  trust = "verified",
  provides = { NodeSource = NodeSource },
  probe = function()
    local objects = 0
    for _ in pairs(ns.GatherObjects or {}) do objects = objects + 1 end
    if objects == 0 or not ns.GatherNodes then return false, "no gathering nodes vendored" end
    return true, "objects=" .. objects
  end,
}
ns.Boot:Step("Sources\\GatherLite\\Adapter.lua")
