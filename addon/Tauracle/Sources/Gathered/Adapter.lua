-- NodeSource over the nodes this character gathered (Features/Gathering/Learn.lua, TauracleCharacter.gathered), each
-- drawn with its shipped object's kind, name and icon.
local _, ns = ...

local NodeSource = {}

function NodeSource:NodesOn(uiMapId)
  local c = type(TauracleCharacter) == "table" and TauracleCharacter or {}
  local out = {}
  for _, n in ipairs(c.gathered or {}) do
    local object = ns.GatherObjects and ns.GatherObjects[n.objectId]
    if object and n.uiMapId == uiMapId then
      out[#out + 1] = { objectId = n.objectId, kind = object.kind, name = object.name, label = object.label, minSkill = object.minSkill,
        levels = object.levels, icon = object.icon, point = { uiMapId = uiMapId, x = n.x, y = n.y }, learned = true }
    end
  end
  if #out == 0 then return nil end
  return out
end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.Gathered = {
  id = "Gathered",
  trust = "verified",
  provides = { NodeSource = NodeSource },
  probe = function()
    local c = type(TauracleCharacter) == "table" and TauracleCharacter or {}
    return true, "learned=" .. #(c.gathered or {})
  end,
}
ns.Boot:Step("Sources\\Gathered\\Adapter.lua")
